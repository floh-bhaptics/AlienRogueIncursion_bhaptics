-- AlienRogueIncursion_bhaptics
-- UE4SS Lua mod for Alien: Rogue Incursion VR (Survios, Unreal Engine 5.3, working title "Midnight")
-- Triggers haptic feedback on bHaptics devices via bhaptics_wrapper.dll
--
-- Needs UE4SS 4.0.0 with the reduced hook settings that Configure_UE4SS.ps1 writes:
-- with the default settings the game crashes on startup.
-- HookEndPlay and HookInitGameState must stay off, so this mod uses neither.

local APP_ID  = "6b284fb7e496b30e88543a31"     -- from the bHaptics developer portal
local API_KEY = "fMs0lHZ1mN7LUJSzUjX7"

local MOD_VERSION = "1.0.0"   -- keep in sync with the release tag
local MOD_TAG     = "[AlienRogueIncursion_bhaptics] "
local DEBUG       = false     -- true: log every hook registration and every effect. Set to false for a release!

-- ─── Tuning ───────────────────────────────────────────────────────────────────

local POLL_INTERVAL_MS = 2000   -- how often we look for the player / newly loaded blueprints
local HEARTBEAT_MS     = 1000
local LOW_HEALTH       = 0.3    -- share of max health below which the heartbeat plays at full strength
local SCENE_HEARTBEAT  = 0.3    -- heartbeat intensity while stuck in the resin / with a facehugger on the face

-- Damage: the intensity grows with the share of max health that a hit takes
local DAMAGE_MIN_INTENSITY = 0.4
local DAMAGE_FULL_AT       = 0.25   -- a hit for 25 % of max health plays at full intensity
local DAMAGE_TWIN_MS       = 30     -- the pawn reports every hit twice (base and VR blueprint)

-- Hands: what each hand holds is checked this often
local HAND_TICK_MS      = 50
local HOLSTER_WINDOW_MS = 2000   -- an item that is holstered this soon after it was let go: holstered by hand
local UNHOLSTER_GRACE_MS = 600   -- a hand that grabs an item this soon after it left the holster: unholstered
local SHOULDER_ABOVE    = -45    -- cm relative to the head: holster/grab position above this is a shoulder slot, below the hip
                                 -- (only used for items without a known body slot)

local Slots = {}   -- body slots: config, helpers and state (kept in one table, Lua allows only 200 locals)
-- Every holsterable item has its own body slot on the pawn (component ChildSlot_<name>).
-- The slot name gives the zone, the slot's position left or right of the head the side.
Slots.ITEM = {
    Revolver = "Revolver", Pistol = "Revolver",
    PulseRifle = "PRifle", Smartgun = "PRifle", Flamethrower = "PRifle",
    Shotgun = "Shotgun",
    MotionTracker = "MotionTracker",
    MedInjector = "MedInjector",
}
Slots.ZONE = {
    Revolver = "Hip", Ammo = "Hip",
    PRifle = "Shoulder", Shotgun = "Shoulder",
    MotionTracker = "Arm", MedInjector = "Arm",
    -- Tactical: zone from the height
}
Slots.TACTICAL = { "Concussion", "Grenade", "Flare", "Tactical" }
-- Items of the item shelf return to the shelf when let go: never a holster effect
Slots.SHELF = { "Tablet", "PlasmaTorch", "PowerTool", "PowerBoxTool", "WireStripper", "ClearanceCard" }
-- Items the game replaces by a new object when they go into or come out of their slot
Slots.SWAP = { MedInjector = "BP_MedInjector_VR_C" }
Slots.AMMO_RANGE = 40   -- cm: an ammo item grabbed this close to the ammo slot was taken from the belt

-- Recoil intensity per weapon (matched against the class name)
local RECOIL = {
    { "Revolver",    1.0 },
    { "Pistol",      0.7 },
    { "Shotgun",     1.0 },
    { "PulseRifle",  0.6 },
    { "Smartgun",    0.5 },
    { "PlasmaTorch", 1.0 },   -- plays Torch_L/_R instead of recoil, see TOOLS
}
-- Guns that are tools: their own event instead of recoil. The torch reports a
-- shot about every 250 ms while it burns, so the pattern should be about that long.
local TOOLS = {
    PlasmaTorch = "Torch",
}
local RECOIL_DEFAULT  = 0.8
local RECOIL_OFF_HAND = 0.6     -- factor for the supporting hand
local RECOIL_MIN_GAP  = {       -- ms between two recoil effects of the same gun
    PlasmaTorch = 100,
}

-- Low ammo: less than LOW_AMMO_SHARE of a full magazine left, at least the last shot
local LOW_AMMO_SHARE   = 0.2
local LOW_AMMO_GAP_MS  = 400    -- automatic weapons: at most one LowAmmo effect in this time

-- Facehuggers: closer to the head than this means it sits on the face
local FACEHUGGER_TICK_MS   = 200
local FACEHUGGER_ON_FACE   = 50     -- cm
local FACEHUGGER_SQUEEZE_MS = 1500  -- FacehuggerOnFace repeats this often while it is on the face

-- A tool effect (torch) is stopped when no shot came for this long
local TOOL_STOP_MS = 350

-- Mild ControllerHaptic_L/_R for every controller rumble of the game that has no
-- effect of its own. Intensity: BASE times the game's scale for that rumble.
local CONTROLLER_HAPTIC_BASE  = 0.5
local CONTROLLER_HAPTIC_MIN   = 0.3
local CONTROLLER_HAPTIC_MAX   = 1.0
local CONTROLLER_HAPTIC_GAP   = 60    -- ms between two of them on the same hand
local CONTROLLER_HAPTIC_QUIET = 150   -- ms after another hand effect of the mod: no extra rumble
-- Hands (and items in them) bumping into the world: the game rumbles those from C++,
-- so they are read from the impact component instead. Impulse in the game's units.
local IMPACT = {}
IMPACT.MIN_IMPULSE = 50      -- weaker contacts are ignored (resting contact)
IMPACT.FULL_IMPULSE = 2000   -- impulse for the strongest ControllerHaptic
IMPACT.GAP = 150             -- ms between two of them on the same hand
IMPACT.SUSTAINED = 600       -- ms: contact lasting longer than this (leaning on something) goes quiet...
IMPACT.CONTACT_BREAK = 400   -- ...until there was no contact for this long
IMPACT.contact = {}          -- hand -> { start, last }
IMPACT.lastKey, IMPACT.lastAt = nil, -10000
-- Rumbles that already have their own effect (matched against the start of the asset name)
local CONTROLLER_HAPTIC_SKIP = {
    "HA_GunFire_",          -- recoil
    "HA_Damage", "HA_HeadImpact", "HA_Collision_Damage",   -- impact
    "HA_StartHolster",      -- holster
    "HA_HandlePulled",      -- door
    "HA_MedInjector_OnInject",   -- heal
    "HA_PulseRifle_LoadClip",    -- reload
    "HA_Facehugger_", "HA_Curve_Facehugger_",   -- facehugger
    "HA_WakingUp_",         -- ship crash
}
-- Factor on top of the game's scale, for rumbles that come very often
local CONTROLLER_HAPTIC_FACTOR = {
    HA_Sprint_Footstep = 0.5,
    HA_MenuButtonHover = 0.5,
}

-- Camera shakes the game plays on the player's camera, by class name. Shakes that
-- another effect already covers are skipped (gun fire, hits).
local CAMERA_SHAKE_SKIP = { "GunFire", "OnHit", "XenoImpact" }
local CAMERA_SHAKE_MIN  = 0.3   -- intensity range, from the shake's ShakeScale
local CAMERA_SHAKE_MAX  = 1.0

-- Explosions (barrels, concussion grenades and mines): full strength up to
-- EXPLOSION_FULL_AT, then fading to EXPLOSION_MIN at EXPLOSION_MAX_DISTANCE, nothing beyond
local EXPLOSION_FULL_AT      = 300    -- cm
local EXPLOSION_MAX_DISTANCE = 2500   -- cm
local EXPLOSION_MIN          = 0.3

-- The chestburster in the nest: plays ChestBurst when it shows up this close to the player
local CHESTBURSTER_DISTANCE = 80   -- cm
local CONTRACTION_HEARTBEAT_MS = 10000

-- ─── Logging ──────────────────────────────────────────────────────────────────

local function Log(msg)
    print(MOD_TAG .. tostring(msg) .. "\n")
end

local function Debug(fmt, ...)
    if DEBUG then Log(string.format(fmt, ...)) end
end

local reportedErrors = {}
local function LogOnce(msg)
    if reportedErrors[msg] then return end
    reportedErrors[msg] = true
    Log(msg)
end

if LoopInGameThreadWithDelay == nil or ExecuteInGameThreadWithDelay == nil then
    Log("ERROR: This mod needs UE4SS 4.0.0 or newer.")
    return
end

-- ─── Load wrapper ─────────────────────────────────────────────────────────────

local ok, bhaptics = pcall(require, "bhaptics_wrapper")
if not ok then
    Log("ERROR: Could not load bhaptics_wrapper.dll")
    Log(tostring(bhaptics))
    return
end

-- ─── bHaptics play helpers ────────────────────────────────────────────────────
-- Event names are CamelCase here for readability; the wrapper converts them to
-- lower case before they go to the SDK.

-- Effect(name [, intensity, duration, angleX, offsetY])
local lastHandEffect = { Left = -10000, Right = -10000 }   -- time of the last _L/_R effect

local function Effect(eventName, intensity, duration, angleX, offsetY)
    intensity = intensity or 1.0
    if not eventName:find("^ControllerHaptic") then
        local now = os.clock() * 1000
        if eventName:find("_L$") then lastHandEffect.Left = now end
        if eventName:find("_R$") then lastHandEffect.Right = now end
    end
    angleX    = (angleX or 0.0) % 360
    Debug("Effect %s (intensity %.2f, angle %.0f)", eventName, intensity, angleX)
    local reqId = bhaptics.play_param(eventName, 0, intensity, duration or 1.0, angleX, offsetY or 0.0)
    if type(reqId) == "number" and reqId < 0 then
        LogOnce("Could not play '" .. eventName .. "' - does the event exist in the developer portal?")
    end
    return reqId
end

local function Suffix(hand)
    return hand == "Left" and "_L" or "_R"
end

local function HandEffect(eventName, hand, intensity)
    if hand == nil then return end
    return Effect(eventName .. Suffix(hand), intensity)
end

-- Stops an effect that is still playing
local function StopEffect(reqId, eventName)
    if type(reqId) == "number" and reqId > 0 and bhaptics.stop then
        pcall(bhaptics.stop, reqId)
    elseif eventName and bhaptics.stop_by_event_id then
        pcall(bhaptics.stop_by_event_id, string.lower(eventName))
    end
end

-- ─── Connect to bHaptics Player ───────────────────────────────────────────────

local function Connect()
    local initOk, initErr = bhaptics.registry_and_init(API_KEY, APP_ID, "{}")
    if not initOk then
        Log("ERROR: Init failed: " .. tostring(initErr))
        return
    end
    Log("Connected.")
    ExecuteInGameThreadWithDelay(500, function() Effect("HeartBeat") end)
end

if bhaptics.is_player_installed() and not bhaptics.is_player_running() then
    Log("bHaptics Player not running, launching it...")
    bhaptics.launch_player(true)
    ExecuteInGameThreadWithDelay(3000, Connect)
else
    Connect()
end

-- ─── General helpers ──────────────────────────────────────────────────────────

local function Clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function NowMs()
    return os.clock() * 1000
end

-- True if the same key was used less than ms ago
local lastUse = {}
local function Throttled(key, ms)
    local now = NowMs()
    if lastUse[key] and now - lastUse[key] < ms then return true end
    lastUse[key] = now
    return false
end

local function IsValid(obj)
    if obj == nil then return false end
    local ran, valid = pcall(function() return obj:IsValid() end)
    return ran and valid == true
end

-- Value of a hook parameter, nil if it can't be read
local function Get(param)
    if param == nil then return nil end
    local ran, value = pcall(function() return param:get() end)
    if ran then return value end
    return nil
end

-- Object property, nil if it isn't a valid object
local function Prop(obj, name)
    local ran, value = pcall(function() return obj[name] end)
    if ran and IsValid(value) then return value end
    return nil
end

-- Plain property (number, bool, ...), nil if it can't be read
local function Value(obj, name)
    local ran, value = pcall(function() return obj[name] end)
    if ran and type(value) ~= "userdata" then return value end
    return nil
end

-- Calls a function without arguments that returns a number or a bool
local function Call(obj, name)
    local ran, value = pcall(function() return obj[name](obj) end)
    if ran and type(value) ~= "userdata" then return value end
    return nil
end

-- Copies X/Y/Z out of whatever UE4SS hands us (struct userdata or table)
local function ToVector(v)
    if v == nil then return nil end
    local ran, x, y, z = pcall(function() return v.X, v.Y, v.Z end)
    if ran and type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return { X = x, Y = y, Z = z }
    end
    return nil
end

local function ActorLocation(actor)
    if not IsValid(actor) then return nil end
    local ran, location = pcall(function() return actor:K2_GetActorLocation() end)
    return ran and ToVector(location) or nil
end

local function ComponentLocation(component)
    if not IsValid(component) then return nil end
    local ran, location = pcall(function() return component:K2_GetComponentLocation() end)
    return ran and ToVector(location) or nil
end

local function Distance(a, b)
    if a == nil or b == nil then return nil end
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Full path of an object without the class name in front
local function PathOf(obj)
    if not IsValid(obj) then return nil end
    local ran, name = pcall(function() return obj:GetFullName() end)
    if not ran or type(name) ~= "string" then return nil end
    return name:match("^%S+%s+(.+)$") or name
end

-- "Left" / "Right" for an ESVRHandSide value
local function HandOfSide(side)
    if side == 0 then return "Left" end
    if side == 1 then return "Right" end
    return nil
end

local function OtherHand(hand)
    if hand == "Left" then return "Right" end
    if hand == "Right" then return "Left" end
    return nil
end

-- ─── Player ───────────────────────────────────────────────────────────────────
-- Only object paths are kept between frames, never the objects themselves: a
-- stale object reference can crash the game after a level change.

local HANDS = { "Left", "Right" }
local playerPath  = nil
local playerSince = 0

local function Player()
    if playerPath == nil then return nil end
    local player = StaticFindObject(playerPath)
    if IsValid(player) then return player end
    return nil
end

-- True for the player pawn itself and everything that belongs to it
local function BelongsToPlayer(obj)
    if playerPath == nil then return false end
    local path = PathOf(obj)
    if path == nil then return false end
    return path == playerPath or path:sub(1, #playerPath + 1) == playerPath .. "."
end

local function Health()
    local player = Player()
    return player and Prop(player, "DamageableComponent") or nil
end

local lastDeath = -10000
local function IsDead()
    if NowMs() - lastDeath < 500 then return true end
    local health = Health()
    if health == nil then return false end
    return Value(health, "bIsAlive") == false
end

-- Share of max health, nil if unknown
local function HealthShare()
    local health = Health()
    if health == nil then return nil end
    local share = Call(health, "GetNormalizedHealth")
    if type(share) == "number" and share == share then return share end
    local current, max = Value(health, "CurrentHealth"), Value(health, "MaxHealth")
    if type(current) == "number" and type(max) == "number" and max > 0 then return current / max end
    return nil
end

local function MaxHealth()
    local health = Health()
    if health == nil then return nil end
    local max = Value(health, "MaxHealth")
    if type(max) == "number" and max > 0 then return max end
    local current, share = Call(health, "GetHealth"), HealthShare()
    if type(current) == "number" and share ~= nil and share > 0.01 then return current / share end
    return nil
end

local function Camera()
    local player = Player()
    return player and Prop(player, "CameraComponent") or nil
end

local function HeadLocation()
    return ComponentLocation(Camera()) or ActorLocation(Player())
end

-- ─── Hands ────────────────────────────────────────────────────────────────────
-- Each hand of the player is an SVRInteractorHand. Its CurrentGripData names the
-- interactable component it holds; the owner of that is the item.

local function InteractorHand(hand)
    if playerPath == nil then return nil end
    local obj = StaticFindObject(playerPath .. ".InteractorPawnComponent.SVRInteractorHand_" .. hand)
    if IsValid(obj) then return obj end
    local player = Player()
    local pawnComponent = player and Prop(player, "InteractorPawnComponent")
    return pawnComponent and Prop(pawnComponent, hand .. "Interactor") or nil
end

-- Actor held by the hand, or nil
local function HeldBy(hand)
    local interactor = InteractorHand(hand)
    if interactor == nil then return nil end
    local ran, interactable = pcall(function() return interactor.CurrentGripData.Interactable end)
    if not ran or not IsValid(interactable) then return nil end
    local ran2, owner = pcall(function() return interactable:GetOwner() end)
    if ran2 and IsValid(owner) then return owner end
    return nil
end

-- List of the player's hands that hold the actor
local function HandsHolding(actor)
    local hands = {}
    local actorPath = PathOf(actor)
    if actorPath == nil then return hands end
    for _, hand in ipairs(HANDS) do
        if PathOf(HeldBy(hand)) == actorPath then hands[#hands + 1] = hand end
    end
    return hands
end

-- The hand on the trigger, if the game knows it
local function TriggerHand(item)
    local userMode = Prop(item, "UserMode")
    local initiator = userMode and Prop(userMode, "PrimaryInitiatorHand")
    if initiator == nil then return nil end
    if Call(initiator, "IsLeft") == true then return "Left" end
    if Call(initiator, "IsRight") == true then return "Right" end
    return nil
end

-- Height of a location relative to the head, in cm
local function BelowHead(location)
    local head = HeadLocation()
    if location == nil or head == nil then return nil end
    return location.Z - head.Z
end

local function ZoneOf(height, itemPath)
    if height ~= nil then return height > SHOULDER_ABOVE and "Shoulder" or "Hip" end
    -- Height unknown: the revolver sits on the hip, long guns on the shoulder
    if itemPath and (itemPath:find("Revolver", 1, true) or itemPath:find("Pistol", 1, true)) then return "Hip" end
    return "Shoulder"
end

-- Short class name of an item path: ".../BP_MedInjector_VR_C_Dynamic_0" -> "MedInjector"
function Slots.ItemKey(path)
    return path and path:match("BP_(%w+)_VR_C") or nil
end

function Slots.PathHasAny(path, words)
    for _, word in ipairs(words) do
        if path:find(word, 1, true) then return true end
    end
    return false
end

function Slots.IsShelfItem(path)
    return path ~= nil and Slots.PathHasAny(path, Slots.SHELF)
end

function Slots.SlotOf(path)
    if path == nil then return nil end
    local key = Slots.ItemKey(path)
    if key and Slots.ITEM[key] then return Slots.ITEM[key] end
    if Slots.PathHasAny(path, Slots.TACTICAL) then return "Tactical" end
    return nil
end

-- ─── Direction helpers ────────────────────────────────────────────────────────

local function HeadYaw()
    local ran, yaw = pcall(function() return Camera():K2_GetComponentRotation().Yaw end)
    if ran and type(yaw) == "number" then return yaw end
    ran, yaw = pcall(function() return Player():K2_GetActorRotation().Yaw end)
    if ran and type(yaw) == "number" then return yaw end
    return nil
end

function Slots.SlotComponent(slot)
    if playerPath == nil then return nil end
    local component = StaticFindObject(playerPath .. ".ChildSlot_" .. slot)
    if IsValid(component) then return component end
    local player = Player()
    return player and Prop(player, "ChildSlot_" .. slot) or nil
end

function Slots.SlotLocation(slot)
    return ComponentLocation(Slots.SlotComponent(slot))
end

-- "Left"/"Right": which side of the head the slot is on, nil if unknown
function Slots.SlotSide(slot)
    local location, head, yaw = Slots.SlotLocation(slot), HeadLocation(), HeadYaw()
    if location == nil or head == nil or yaw == nil then return nil end
    local r = math.rad(yaw)
    local right = -math.sin(r) * (location.X - head.X) + math.cos(r) * (location.Y - head.Y)
    return right >= 0 and "Right" or "Left"
end

-- Zone and side of the holster an item goes into / comes out of
function Slots.HolsterOf(path, hand, height)
    local slot = Slots.SlotOf(path)
    local zone = slot and Slots.ZONE[slot] or ZoneOf(height, path)
    local side = slot and Slots.SlotSide(slot) or hand
    return zone, side, slot
end

function Slots.HolsterEffect(kind, path, hand, height)
    if path == nil or Slots.IsShelfItem(path) then return end
    local zone, side, slot = Slots.HolsterOf(path, hand, height)
    Debug("%s %s: slot %s, %s %s", kind, Slots.ItemKey(path) or path, tostring(slot), zone, tostring(side))
    HandEffect(kind .. zone, side)
end

-- bHaptics angle of a world direction that points from the player to the source.
-- 0 = front, counter-clockwise: 90 = left, 180 = back, 270 = right
local function VestAngle(direction)
    if direction == nil then return nil end
    if math.abs(direction.X) < 0.001 and math.abs(direction.Y) < 0.001 then return nil end
    local yaw = HeadYaw()
    if yaw == nil then return nil end
    local sourceYaw = math.deg(math.atan(direction.Y, direction.X))
    return (yaw - sourceYaw) % 360
end

-- Same for a location; nil if it is too close to the player to tell
local function VestAngleTo(location, minDistance)
    local playerLocation = HeadLocation()
    if location == nil or playerLocation == nil then return nil end
    local dx, dy = location.X - playerLocation.X, location.Y - playerLocation.Y
    if math.sqrt(dx * dx + dy * dy) < (minDistance or 20) then return nil end
    return VestAngle({ X = dx, Y = dy, Z = 0 })
end

-- ─── Damage ───────────────────────────────────────────────────────────────────

local lastDamage = -1000

-- Reads what we need out of an FSVRDamageResult
local function ReadDamage(result)
    local info = {}
    pcall(function() info.damage = result.EffectiveDamageMagnitude end)
    pcall(function() info.killed = result.bKilled end)
    local event = nil
    pcall(function() event = result.DamageEvent end)
    if event ~= nil then
        if type(info.damage) ~= "number" or info.damage <= 0 then
            pcall(function() info.damage = event.DamageMagnitude end)
        end
        pcall(function() info.causer = event.DamageCauser end)
        pcall(function() info.direction = ToVector(event.Direction) end)
        pcall(function() info.impact = ToVector(event.HitInfo.ImpactPoint) end)
    end
    return info
end

local function OnDamage(Context, DamageResult)
    if not BelongsToPlayer(Get(Context)) then return end
    local now = NowMs()
    if now - lastDamage < DAMAGE_TWIN_MS then return end   -- same hit, reported by the other blueprint
    lastDamage = now

    local info = ReadDamage(Get(DamageResult))
    local damage = type(info.damage) == "number" and info.damage or 0
    if damage <= 0 or info.killed == true then return end

    -- Direction: where the attacker is; else the hit point; else the reverse of the damage direction
    local angle = VestAngleTo(ActorLocation(info.causer), 30)
        or VestAngleTo(info.impact, 10)
        or (info.direction and VestAngle({ X = -info.direction.X, Y = -info.direction.Y, Z = 0 }))

    local maxHealth = MaxHealth() or 100
    local share = Clamp(damage / (maxHealth * DAMAGE_FULL_AT), 0, 1)
    local intensity = DAMAGE_MIN_INTENSITY + (1 - DAMAGE_MIN_INTENSITY) * share
    if DEBUG then
        local d = info.direction
        Debug("Damage %.1f of %.0f max health, causer %s, direction %s, %s", damage, maxHealth,
            tostring(PathOf(info.causer)),
            d and string.format("(%.2f, %.2f, %.2f)", d.X, d.Y, d.Z) or "none",
            angle and string.format("angle %.0f", angle) or "no angle")
    end
    Effect("Impact", intensity, 1, angle or 0)
end

local function OnDeath(Context)
    if not BelongsToPlayer(Get(Context)) then return end
    lastDeath = NowMs()
    if Throttled("Death", 1000) then return end
    Effect("Death")
end

local function OnHeal(Context, HealAmount)
    if not BelongsToPlayer(Get(Context)) then return end
    Debug("Healed %s", tostring(Get(HealAmount)))
    if Throttled("Heal", 1000) then return end
    Effect("Heal")
end

-- Tool effects still playing: hand -> { reqId, event, last }
local toolEffects = {}

-- ─── Guns ─────────────────────────────────────────────────────────────────────

local function AmmoSlot(gun)
    return Prop(gun, "SVRAmmoSlot_Primary") or Prop(gun, "AmmoSlotPrimary")
end

-- Rounds in the gun and magazine size, nil if unknown
local function Ammo(gun)
    local slot = AmmoSlot(gun)
    if slot == nil then return nil end
    local count = Call(slot, "GetCurrentAmmoCount")
    if type(count) ~= "number" then count = Value(slot, "CurrentAmmoCount") end
    local max = Call(slot, "GetMaxAmmoCount")
    if type(count) ~= "number" then return nil end
    if type(max) ~= "number" or max <= 0 then max = nil end
    return count, max
end

local function IsLowAmmo(count, max)
    if count == nil then return false end
    local threshold = 1
    if max ~= nil then threshold = math.max(1, math.ceil(max * LOW_AMMO_SHARE) - 1) end
    return count <= threshold
end

local function GunType(path)
    for _, entry in ipairs(RECOIL) do
        if path:find(entry[1], 1, true) then return entry[1], entry[2] end
    end
    return nil, RECOIL_DEFAULT
end

local function CheckLowAmmo(gunPath, hand)
    local gun = StaticFindObject(gunPath)
    if not IsValid(gun) then return end
    local count, max = Ammo(gun)
    if not IsLowAmmo(count, max) then return end
    Debug("Low ammo: %s of %s", tostring(count), tostring(max))
    if Throttled("LowAmmo" .. hand, LOW_AMMO_GAP_MS) then return end
    HandEffect("LowAmmo", hand)
end

-- The torch reports no "stopped" event: its effect is cut off when the shots stop
local function ToolTick()
    local now = NowMs()
    for hand, playing in pairs(toolEffects) do
        if now - playing.last > TOOL_STOP_MS then
            toolEffects[hand] = nil
            StopEffect(playing.reqId, playing.event)
            Debug("Stopped %s", playing.event)
        end
    end
end

local function OnGunFired(Context)
    local gun = Get(Context)
    local hands = HandsHolding(gun)
    if #hands == 0 then return end              -- not in the player's hands
    local path = PathOf(gun)
    local gunType, intensity = GunType(path)
    -- Several blueprint events can report the same shot
    if Throttled("Fire " .. path, (gunType and RECOIL_MIN_GAP[gunType]) or 45) then return end

    local mainHand = hands[1]
    if #hands == 2 then mainHand = TriggerHand(gun) or mainHand end
    local tool = gunType and TOOLS[gunType]
    local eventName = tool or (#hands == 2 and "RecoilTwoHanded" or "Recoil")
    for _, hand in ipairs(hands) do
        local factor = hand == mainHand and 1 or RECOIL_OFF_HAND
        local reqId = HandEffect(eventName, hand, intensity * factor)
        if tool then
            toolEffects[hand] = { reqId = reqId, event = eventName .. Suffix(hand), last = NowMs() }
        end
    end

    -- The ammo count drops right after the event
    ExecuteInGameThreadWithDelay(80, function()
        local ran, err = pcall(CheckLowAmmo, path, mainHand)
        if not ran then LogOnce("Low ammo check failed: " .. tostring(err)) end
    end)
end

-- ─── Hand tick: holsters and reloading ────────────────────────────────────────
-- Holstering is a state of the item (UserMode.bIsHolstered), not an event we can
-- hook. Every item that was in one of the player's hands is watched:
--   held -> let go -> holstered soon after: Holster (zone from where it was let go)
--   holstered -> in a hand: Unholster (zone from where it was grabbed)
-- The ammo count of a gun in a hand going up is a reload: a bullet, shell or magazine went in.

local items = {}   -- path -> { holstered, hand, lastHeldAt, lastHeight, releasedFrom, unholsteredAt, ammo }
local heldNow = { Left = nil, Right = nil }   -- hand -> item path
local lastSelect = -10000                     -- time an item was taken from the item shelf
-- Items the game swaps for a new object at the slot (Slots.SWAP)
Slots.pendingSwap = {}   -- key -> { hand, height, path, at }: let go, maybe into its slot
Slots.vanished    = {}   -- key -> time a holstered one of them disappeared
Slots.ammoHeld    = { Left = nil, Right = nil }   -- hand -> path of an ammo item in it

local function IsHolstered(item)
    local userMode = Prop(item, "UserMode")
    if userMode == nil then return nil end
    local holstered = Value(userMode, "bIsHolstered")
    if type(holstered) ~= "boolean" then return nil end
    return holstered
end

local function IsUnholstering(item)
    local userMode = Prop(item, "UserMode")
    return userMode ~= nil and Value(userMode, "bIsCurrentlyUnholstering") == true
end

local function PlayUnholster(hand, height, path, now)
    if IsDead() or now - lastSelect < 1000 then return end   -- taken from the item shelf: that already played
    Slots.HolsterEffect("Unholster", path, hand, height)
end

local function ItemGrabbed(hand, item, path, state, now)
    local height = BelowHead(ActorLocation(item))
    -- Already in the other hand: that's a second grip, not taking it out of the holster
    if heldNow[OtherHand(hand)] == path then
        Debug("%s hand takes hold of %s as well", hand, path)
        return
    end
    -- The game may clear the holstered flag a moment after the grab: WatchItem catches that
    if state.holstered == nil then state.holstered = IsHolstered(item) end
    local key = Slots.ItemKey(path)
    local fromHolster = state.holstered == true or IsUnholstering(item)
        or (state.unholsteredAt ~= nil and now - state.unholsteredAt < UNHOLSTER_GRACE_MS)
        or (key ~= nil and Slots.vanished[key] ~= nil and now - Slots.vanished[key] < UNHOLSTER_GRACE_MS)
    if key then Slots.vanished[key] = nil end
    Debug("%s hand takes %s (height %s cm, from holster %s)", hand, path,
        height and string.format("%.0f", height) or "?", tostring(fromHolster))
    state.unholsteredAt = nil
    -- Items from the item shelf go back to the shelf when let go: no holster effects for them
    state.fromShelf = now - lastSelect < 1000
    if fromHolster then
        state.grab = nil
        PlayUnholster(hand, height, path, now)
    else
        state.grab = { hand = hand, height = height, at = now }
    end
end

local function ItemReleased(hand, path, state, now)
    state.releasedFrom = hand
    local key = Slots.ItemKey(path)
    if key and Slots.SWAP[key] and not state.fromShelf then
        Slots.pendingSwap[key] = { hand = hand, height = state.lastHeight, path = path, at = now }
    end
    Debug("%s hand lets go of %s (height %s cm)", hand, path,
        state.lastHeight and string.format("%.0f", state.lastHeight) or "?")
end

local function WatchItem(path, state, now)
    local item = StaticFindObject(path)
    if not IsValid(item) then
        local key = Slots.ItemKey(path)
        if state.holstered == true and key and Slots.SWAP[key] then
            -- Taken out of its slot as a new object: the hand that just grabbed one plays the effect
            Slots.vanished[key] = now
            for _, hand in ipairs(HANDS) do
                local held = heldNow[hand]
                local heldState = held and items[held]
                if Slots.ItemKey(held) == key and heldState and heldState.grab and now - heldState.grab.at < UNHOLSTER_GRACE_MS then
                    heldState.grab = nil
                    Slots.vanished[key] = nil
                    PlayUnholster(hand, BelowHead(ActorLocation(StaticFindObject(held))), held, now)
                end
            end
        end
        items[path] = nil
        return
    end
    local holstered = IsHolstered(item)
    if holstered == nil then return end
    local before = state.holstered
    state.holstered = holstered
    if before == nil or before == holstered then return end
    Debug("%s %s", path, holstered and "holstered" or "left the holster")
    if holstered then
        if state.releasedFrom ~= nil and state.lastHeldAt ~= nil and now - state.lastHeldAt < HOLSTER_WINDOW_MS
            and not state.fromShelf and not IsDead() then
            Slots.HolsterEffect("Holster", path, state.releasedFrom, state.lastHeight)
            Slots.pendingSwap[Slots.ItemKey(path) or ""] = nil
        end
        state.releasedFrom = nil
    else
        local grab = state.grab
        state.grab = nil
        if grab ~= nil and now - grab.at < UNHOLSTER_GRACE_MS then
            PlayUnholster(grab.hand, grab.height, path, now)   -- grabbed a moment before the flag went off
        else
            state.unholsteredAt = now                           -- a hand may take it in the next moment
        end
    end
end

local function WatchAmmo(path, item, hands, state)
    local count = Ammo(item)
    if count == nil then return end
    local before = state.ammo
    state.ammo = count
    if before == nil or count <= before or IsDead() then return end
    Debug("Ammo %s -> %s in %s", tostring(before), tostring(count), path)
    if Throttled("Reload " .. path, 100) then return end
    -- The hand holding the gun feels the round going in
    local gunHand = hands[1]
    if #hands == 2 then gunHand = TriggerHand(item) or gunHand end
    HandEffect("Reload", gunHand)
end

-- An item of a swapping class was let go: a new holstered object of that class
-- appearing in the next moment means it went into its slot
function Slots.CheckSwaps(now)
    for key, pending in pairs(Slots.pendingSwap) do
        if now - pending.at > HOLSTER_WINDOW_MS then
            Slots.pendingSwap[key] = nil
        else
            for _, item in ipairs(FindAllOf(Slots.SWAP[key]) or {}) do
                local path = PathOf(item)
                local state = path and items[path]
                if path and (state == nil or state.holstered ~= true) and not path:find("DESTROYED_", 1, true)
                    and IsHolstered(item) == true then
                    Debug("%s appeared in its holster", path)
                    items[path] = { holstered = true }
                    Slots.pendingSwap[key] = nil
                    if not IsDead() then Slots.HolsterEffect("Holster", path, pending.hand, pending.height) end
                    break
                end
            end
        end
    end
end

-- Ammo comes out of the ammo slot as a new item in the hand
function Slots.CheckAmmo(now)
    for _, hand in ipairs(HANDS) do
        local item = HeldBy(hand)
        local path = item and PathOf(item)
        if path and not path:find("BP_AmmoItem_", 1, true) then path = nil end
        if path ~= Slots.ammoHeld[hand] then
            Slots.ammoHeld[hand] = path
            if path ~= nil and Slots.ammoHeld[OtherHand(hand)] ~= path and not IsDead() then
                local distance = Distance(ActorLocation(item), Slots.SlotLocation("Ammo"))
                Debug("%s hand takes ammo %s (%s cm from the ammo slot)", hand, path,
                    distance and string.format("%.0f", distance) or "?")
                if distance ~= nil and distance <= Slots.AMMO_RANGE then
                    HandEffect("UnholsterHip", Slots.SlotSide("Ammo") or hand)
                end
            end
        end
    end
end

local function HandTick()
    if Player() == nil then return end
    local now = NowMs()
    Slots.CheckSwaps(now)
    Slots.CheckAmmo(now)
    local holdingHands = {}   -- path -> list of hands
    for _, hand in ipairs(HANDS) do
        local item = HeldBy(hand)
        local path = item and IsHolstered(item) ~= nil and PathOf(item) or nil   -- only equippables
        local before = heldNow[hand]
        if path ~= before then
            if before ~= nil and items[before] ~= nil then ItemReleased(hand, before, items[before], now) end
            if path ~= nil then
                items[path] = items[path] or {}
                ItemGrabbed(hand, item, path, items[path], now)
            end
            heldNow[hand] = path
        end
        if path ~= nil then
            local state = items[path]
            state.lastHeldAt = now
            state.lastHeight = BelowHead(ActorLocation(item)) or state.lastHeight
            holdingHands[path] = holdingHands[path] or {}
            table.insert(holdingHands[path], hand)
        end
    end

    for path, state in pairs(items) do
        WatchItem(path, state, now)
        local hands = holdingHands[path]
        if hands ~= nil then
            local item = StaticFindObject(path)
            if IsValid(item) then WatchAmmo(path, item, hands, state) end
        end
    end
end

-- ─── Item shelf and wheel ─────────────────────────────────────────────────────
-- The item shelf opens over a hand. The ability knows the hand, the HUD shows the shelf.

local selectorHand = nil
local selectorHandAt = -10000

local function SelectorHand(hand)
    return function()
        selectorHand, selectorHandAt = hand, NowMs()
        Debug("Item shelf requested for the %s hand", hand)
    end
end

local function OnShelfAbility(Context)
    local hand = HandOfSide(Value(Get(Context), "RequestedHandSide"))
    if hand == nil then return end
    selectorHand, selectorHandAt = hand, NowMs()
    Debug("Item shelf requested for the %s hand (from the ability)", hand)
end

local function OnWheelHand(Context, HandSide)
    local hand = HandOfSide(Get(HandSide))
    if hand == nil then return end
    selectorHand, selectorHandAt = hand, NowMs()
    Debug("Wheel for the %s hand", hand)
end

local function SelectorOpened(source)
    return function()
        if IsDead() then return end
        local hand = selectorHand
        if hand == nil or NowMs() - selectorHandAt > 3000 then hand = "Right" end
        Debug("Selector shown (%s)", source)
        if Throttled("SelectorOpen", 500) then return end
        HandEffect("SelectorOpen", hand)
    end
end

local function OnShelfWheelShown(Context, bInShowWheel)
    if Get(bInShowWheel) ~= true then return end
    SelectorOpened("shelf wheel")()
end

local function OnShelfItemGrabbed(Context, InHandSide)
    local hand = HandOfSide(Get(InHandSide)) or selectorHand
    lastSelect = NowMs()
    Debug("Item taken from the shelf with the %s hand", tostring(hand))
    if Throttled("SelectorSelect", 300) then return end
    HandEffect("SelectorSelect", hand)
end

-- ─── Facehuggers ──────────────────────────────────────────────────────────────
-- Fighting facehuggers attach through their attack ability. The scripted one in
-- the nest is placed on the face by the level, so the distance to the head is
-- watched as well.

local FACEHUGGER_CLASSES = { "BP_Facehugger_C", "BP_Facehugger_M3_Dead_C", "BP_Facehugger_ShootoutAndShutup_C" }
local facehuggerPaths = {}
local attachedByAbility = 0      -- number of fighting facehuggers attached right now
local onFace = false
local lastSqueeze = -10000
local closestLogged = nil

local function FindFacehuggers()
    local seen, paths = {}, {}
    for _, className in ipairs(FACEHUGGER_CLASSES) do
        for _, obj in ipairs(FindAllOf(className) or {}) do
            local path = PathOf(obj)
            -- Templates inside level sequences are not in the world
            if path and not seen[path] and not path:find(":MovieScene", 1, true) then
                seen[path] = true
                paths[#paths + 1] = path
            end
        end
    end
    facehuggerPaths = paths
end

local function SetOnFace(now, source)
    if now == onFace then return end
    onFace = now
    Debug("Facehugger %s (%s)", now and "on the face" or "gone", source)
    if IsDead() then return end
    if now then
        lastSqueeze = NowMs()
        Effect("FacehuggerAttach")
    else
        Effect("FacehuggerDetach")
    end
end

local function OnFacehuggerAttach()
    attachedByAbility = attachedByAbility + 1
    SetOnFace(true, "attack")
end

local function OnFacehuggerDetach()
    attachedByAbility = math.max(0, attachedByAbility - 1)
end

local function FacehuggerTick()
    if Player() == nil then return end
    local head = HeadLocation()
    local closest = nil
    for _, path in ipairs(facehuggerPaths) do
        local facehugger = StaticFindObject(path)
        local distance = Distance(ActorLocation(facehugger), head)
        if distance ~= nil and (closest == nil or distance < closest) then closest = distance end
    end
    if DEBUG and closest ~= nil and closest < 150 then
        local bucket = math.floor(closest / 10)
        if bucket ~= closestLogged then
            closestLogged = bucket
            Debug("Closest facehugger %.0f cm from the head", closest)
        end
    end
    local near = closest ~= nil and closest < FACEHUGGER_ON_FACE
    SetOnFace(near or attachedByAbility > 0, (near or attachedByAbility == 0) and "distance" or "attack")
    if onFace and NowMs() - lastSqueeze > FACEHUGGER_SQUEEZE_MS and not IsDead() then
        lastSqueeze = NowMs()
        Effect("FacehuggerOnFace")
    end
end

-- ─── Crouching and doors ─────────────────────────────────────────────────────

local function OnCrouch(crouching)
    return function()
        if IsDead() or Throttled("Crouch", 300) then return end
        Effect(crouching and "Crouch" or "Uncrouch")
    end
end

-- The player pulls a door handle down: the door opens
local function OnDoorHandlePulled(Context)
    local handle = Get(Context)
    local hands = HandsHolding(handle)
    Debug("Door handle pulled (%s)", #hands > 0 and table.concat(hands, ", ") or "no hand found")
    if IsDead() or Throttled("DoorOpen", 500) then return end
    if #hands == 0 then hands = { heldNow.Right == nil and "Right" or (heldNow.Left == nil and "Left" or "Right") } end
    for _, hand in ipairs(hands) do HandEffect("DoorOpen", hand) end
end

-- ─── Camera shakes ───────────────────────────────────────────────────────────
-- Every camera shake the game starts on the player's camera shows up in the
-- ActiveShakes list of its CameraModifier_CameraShake. New entries play CameraShake.

local shakeModifierPaths = {}
local activeShakes = {}   -- shake instance path -> true

local function FindShakeModifiers()
    local paths = {}
    for _, obj in ipairs(FindAllOf("CameraModifier_CameraShake") or {}) do
        local path = PathOf(obj)
        if path and not path:find("Default__", 1, true) and not path:find("PauseMenu", 1, true) then
            paths[#paths + 1] = path
        end
    end
    shakeModifierPaths = paths
end

local function ShakeSkipped(path)
    for _, name in ipairs(CAMERA_SHAKE_SKIP) do
        if path:find(name, 1, true) then return true end
    end
    return false
end

local function CameraShakeTick()
    if #shakeModifierPaths == 0 then return end
    local now = {}
    local newShakes = {}
    for _, modifierPath in ipairs(shakeModifierPaths) do
        local modifier = StaticFindObject(modifierPath)
        if IsValid(modifier) then
            local ran, shakes = pcall(function() return modifier.ActiveShakes end)
            if ran and shakes ~= nil then
                pcall(function()
                    shakes:ForEach(function(_, element)
                        local info = element:get()
                        local instance = info.ShakeInstance
                        local path = PathOf(instance)
                        if path then
                            now[path] = true
                            if not activeShakes[path] then newShakes[#newShakes + 1] = { path = path, instance = instance } end
                        end
                    end)
                end)
            end
        end
    end
    activeShakes = now
    for _, shake in ipairs(newShakes) do
        local scale = Value(shake.instance, "ShakeScale")
        Debug("Camera shake %s (scale %s)", shake.path, tostring(scale))
        if not ShakeSkipped(shake.path) and not IsDead() and not Throttled("CameraShake", 300) then
            local intensity = type(scale) == "number" and Clamp(scale, CAMERA_SHAKE_MIN, CAMERA_SHAKE_MAX) or CAMERA_SHAKE_MAX
            Effect("CameraShake", intensity)
        end
    end
end

-- Debug only: shake controllers make chains, pipes and props rattle (e.g. in the ship
-- at the start). Logged with their distance to find out whether they mark the impacts.
local function OnShakeController(source)
    return function(Context)
        if not DEBUG then return end
        local controller = Get(Context)
        local distance = Distance(ActorLocation(controller), HeadLocation())
        Debug("Shake controller %s: %s (%s cm away, magnitude %s)", source, tostring(PathOf(controller)),
            distance and string.format("%.0f", distance) or "?", tostring(Value(controller, "Magnitude")))
    end
end

-- ─── Ship crash at the start ─────────────────────────────────────────────────
-- The crash sequence has its own director blueprint (Ship_Motion2) with events for
-- the asteroid hit and the crash, and a PlayHaptics call for the controller rumble.

local function OnShipEvent(eventName, source)
    return function()
        Debug("Ship sequence: %s", source)
        if eventName == nil or Player() == nil or Throttled("Ship" .. eventName, 1000) then return end
        Effect(eventName)
    end
end

-- Controller rumbles of the sequence: the explosion comes right with OnHitEvent and
-- the slide after the crash, but the final crash into the station only has its rumble
local SHIP_HAPTICS = {
    HA_WakingUp_Crash = "ShipCrash",
}

local function OnShipHaptics(Context, InHaptics)
    local path = PathOf(Get(InHaptics)) or ""
    Debug("Ship sequence: controller haptics %s", path)
    local name = path:match("([%w_]+)$")
    local eventName = name and SHIP_HAPTICS[name]
    if eventName == nil or Player() == nil or Throttled("Ship" .. eventName, 1000) then return end
    Effect(eventName)
end

-- ─── Controller rumble ───────────────────────────────────────────────────────
-- The game rumbles the controllers through a few static functions. Every rumble
-- without an effect of its own plays a mild ControllerHaptic on that hand.
-- Only rumbles started from blueprints come through here, not those from C++.

local function HapticName(asset)
    local path = PathOf(asset)
    return path and path:match("([%w_]+)$") or nil
end

local function HapticSkipped(name)
    for _, prefix in ipairs(CONTROLLER_HAPTIC_SKIP) do
        if name:sub(1, #prefix) == prefix then return true end
    end
    return false
end

-- Scale from FSVRPlayHapticEffectArgs; 1.0 if it can't be read
local function HapticScale(args)
    local ran, scale = pcall(function() return args.Scale end)
    if ran and type(scale) == "number" and scale > 0 then return scale end
    return 1.0
end

local function ControllerHaptic(hand, asset, args, source)
    if hand == nil or Player() == nil or IsDead() then return end
    local name = HapticName(asset)
    if name == nil then return end
    if HapticSkipped(name) then
        Debug("Controller rumble %s on %s (%s): has its own effect", name, hand, source)
        return
    end
    local now = NowMs()
    if now - lastHandEffect[hand] < CONTROLLER_HAPTIC_QUIET then return end
    if Throttled("ControllerHaptic" .. hand, CONTROLLER_HAPTIC_GAP) then return end
    local scale = HapticScale(args) * (CONTROLLER_HAPTIC_FACTOR[name] or 1.0)
    local intensity = Clamp(CONTROLLER_HAPTIC_BASE * scale, CONTROLLER_HAPTIC_MIN, CONTROLLER_HAPTIC_MAX)
    Debug("Controller rumble %s on %s (%s, scale %.2f)", name, hand, source, scale)
    HandEffect("ControllerHaptic", hand, intensity)
end

-- ESVRHapticsDevice: 0 left controller, 1 right controller, 2 headset (ignored)
local function OnPlayHapticEffect(Context, InFirst, InHapticEffect, InHapticDevice, InPlayArgs)
    ControllerHaptic(HandOfSide(Get(InHapticDevice)), Get(InHapticEffect), Get(InPlayArgs), "device")
end

-- Hand of an interactor: its name ends in _Left/_Right, otherwise ask it
local function HandOfInteractor(interactor)
    local path = PathOf(interactor) or ""
    if path:find("_Left$") then return "Left" end
    if path:find("_Right$") then return "Right" end
    if Call(interactor, "IsLeft") == true then return "Left" end
    if Call(interactor, "IsRight") == true then return "Right" end
    return nil
end

local function OnPlayForInteractor(Context, InInteractor, InHapticEffect, InPlayArgs)
    ControllerHaptic(HandOfInteractor(Get(InInteractor)), Get(InHapticEffect), Get(InPlayArgs), "interactor")
end

-- An interactable rumbles every hand that holds it
local function OnPlayForInteractable(Context, InInteractable, InHapticEffect, InPlayArgs)
    local interactable = Get(InInteractable)
    local path = PathOf(interactable)
    if path == nil then return end
    local asset, args = Get(InHapticEffect), Get(InPlayArgs)
    for _, hand in ipairs(HANDS) do
        local interactor = InteractorHand(hand)
        local ran, held = pcall(function() return interactor.CurrentGripData.Interactable end)
        if ran and PathOf(held) == path then ControllerHaptic(hand, asset, args, "interactable") end
    end
end

-- Hands and held items bumping into things. The impact component reports every hit;
-- only the player's hand components and items in the player's hands count.
-- Bone names: is it a bone of an arm or hand, and of which side?
local function BoneSide(bone)
    local name = bone:lower()
    if not (name:find("hand") or name:find("arm") or name:find("wrist") or name:find("palm")
        or name:find("finger") or name:find("thumb") or name:find("index") or name:find("middle")
        or name:find("ring") or name:find("pinky")) then
        return nil, false
    end
    if name:find("_l$") or name:find("^l_") or name:find("left") or name:find("_l_") then return "Left", true end
    if name:find("_r$") or name:find("^r_") or name:find("right") or name:find("_r_") then return "Right", true end
    return nil, true
end

local function NameOf(fname)
    local ran, text = pcall(function() return fname:ToString() end)
    if ran and type(text) == "string" and text ~= "None" and text ~= "" then return text end
    return nil
end

-- True while a hand has been in contact for longer than IMPACT.SUSTAINED
local function SustainedContact(hand, now)
    local contact = IMPACT.contact[hand]
    if contact == nil or now - contact.last > IMPACT.CONTACT_BREAK then
        contact = { start = now }
        IMPACT.contact[hand] = contact
    end
    contact.last = now
    return now - contact.start > IMPACT.SUSTAINED
end

local function OnImpact(Context, HitComponent, OtherActor, OtherComp, NormalImpulse, Hit)
    if playerPath == nil then return end
    local component = Get(Context)
    local path = PathOf(component)
    if path == nil then return end
    local impulse = ToVector(Get(NormalImpulse))
    local strength = impulse and math.sqrt(impulse.X ^ 2 + impulse.Y ^ 2 + impulse.Z ^ 2) or 0
    if strength < IMPACT.MIN_IMPULSE or IsDead() then return end
    local now = NowMs()

    local hand, bone = nil, nil
    if path:sub(1, #playerPath) == playerPath then
        -- Both hand impact components get every hit of the player's body: handle it once,
        -- and let the bone that was hit decide the hand
        local key = string.format("%.2f", strength)
        if IMPACT.lastKey == key and now - IMPACT.lastAt < 20 then return end
        IMPACT.lastKey, IMPACT.lastAt = key, now
        local hit = Get(Hit)
        bone = hit and NameOf(hit.MyBoneName) or nil
        if bone ~= nil then
            local side, isArm = BoneSide(bone)
            if not isArm then
                if not Throttled("ImpactBodyLog", 1000) then
                    Debug("Impact on bone %s (impulse %.0f): not a hand, ignored", bone, strength)
                end
                return
            end
            hand = side
        end
        if hand == nil then
            if path:find("LeftHandImpactComponent$") then hand = "Left"
            elseif path:find("RightHandImpactComponent$") then hand = "Right" end
        end
    elseif heldNow.Left ~= nil or heldNow.Right ~= nil then
        local ran, owner = pcall(function() return component:GetOwner() end)
        local ownerPath = ran and PathOf(owner) or nil
        if ownerPath ~= nil then
            if heldNow.Left == ownerPath then hand = "Left" elseif heldNow.Right == ownerPath then hand = "Right" end
        end
    end
    if hand == nil then return end
    if SustainedContact(hand, now) then return end
    if now - lastHandEffect[hand] < CONTROLLER_HAPTIC_QUIET then return end
    if Throttled("Impact" .. hand, IMPACT.GAP) then return end
    local share = Clamp(strength / IMPACT.FULL_IMPULSE, 0, 1)
    local intensity = CONTROLLER_HAPTIC_MIN + share * (CONTROLLER_HAPTIC_MAX - CONTROLLER_HAPTIC_MIN)
    Debug("Impact on %s hand (impulse %.0f, bone %s, hit %s)", hand, strength, tostring(bone),
        tostring(PathOf(Get(OtherActor)) or "?"):match("[^%.:]+$") or "?")
    HandEffect("ControllerHaptic", hand, intensity)
end

-- ─── Ladder mantle ───────────────────────────────────────────────────────────
-- At the top of a ladder (or a ledge) the game pulls the player up; the pawn
-- gets OnStartMantle from the climb movement mode.

local function OnStartMantle()
    if Player() == nil or IsDead() or Throttled("Mantle", 1000) then return end
    Effect("LadderMantle")
end

-- ─── Explosions ──────────────────────────────────────────────────────────────

local exploded = {}   -- path -> time, so one explosion plays once

-- Plays the explosion for an actor; location given separately because a
-- barrel may be gone by the time we notice it exploded
local function ExplosionAt(path, location, source)
    if path == nil or location == nil or Player() == nil or IsDead() then return end
    local now = NowMs()
    if exploded[path] and now - exploded[path] < 3000 then return end
    exploded[path] = now

    local distance = Distance(location, HeadLocation())
    if distance == nil then return end
    Debug("Explosion (%s) %.0f cm away", source, distance)
    if distance > EXPLOSION_MAX_DISTANCE then return end
    local intensity = 1.0
    if distance > EXPLOSION_FULL_AT then
        local t = (distance - EXPLOSION_FULL_AT) / (EXPLOSION_MAX_DISTANCE - EXPLOSION_FULL_AT)
        intensity = 1.0 - (1.0 - EXPLOSION_MIN) * t
    end
    Effect("Explosion", intensity, 1, VestAngleTo(location, 50) or 0)
end

local function Explosion(actor, source)
    ExplosionAt(PathOf(actor), ActorLocation(actor), source)
end

local function BarrelExploded(barrel)
    if not IsValid(barrel) then return true end
    if Value(barrel, "bHidden") == true then return true end
    local health = Value(barrel, "Health")
    if type(health) == "number" and health <= 0 then return true end
    local damageable = Prop(barrel, "SVRDamageable_Simple")
    return damageable ~= nil and Value(damageable, "bIsAlive") == false
end

-- A burning barrel may go off on its own timer: watch it for a while after a hit
local watchedBarrels = {}   -- path -> { location, untilMs }

local function WatchBarrels()
    local now = NowMs()
    for path, watch in pairs(watchedBarrels) do
        local barrel = StaticFindObject(path)
        if BarrelExploded(barrel) then
            watchedBarrels[path] = nil
            ExplosionAt(path, ActorLocation(barrel) or watch.location, "barrel")
        elseif now > watch.untilMs then
            watchedBarrels[path] = nil
        else
            watch.location = ActorLocation(barrel) or watch.location
        end
    end
end

-- Barrels report every hit; the one that kills them is the explosion
local function OnBarrelDamage(Context, DamageResult)
    local barrel = Get(Context)
    local path = PathOf(barrel)
    if path == nil then return end
    local result = Get(DamageResult)
    local killed = nil
    pcall(function() killed = result.bKilled end)
    Debug("Barrel hit: killed %s, health %s", tostring(killed), tostring(Value(barrel, "Health")))
    if killed == true or BarrelExploded(barrel) then
        watchedBarrels[path] = nil
        Explosion(barrel, "barrel")
        return
    end
    local fireDuration = Value(barrel, "FireDuration")
    if type(fireDuration) ~= "number" or fireDuration < 0 then fireDuration = 0 end
    watchedBarrels[path] = { location = ActorLocation(barrel), untilMs = NowMs() + fireDuration * 1000 + 3000 }
end

local function OnTacticalExplosion(source)
    return function(Context)
        Explosion(Get(Context), source)
    end
end

-- ─── Nest: resin, contractions, chestburster ──────────────────────────────────

local anchored = false
local contractionUntil = -10000
local chestbursterPaths = {}
local chestburstPlayed = {}

local function OnAnchored(Context)
    anchored = true
    Debug("Player stuck in the resin")
end

local function OnReleased(source)
    return function()
        if anchored then Debug("Player free (%s)", source) end
        anchored = false
    end
end

local function OnContraction(Context)
    local delay = Value(Get(Context), "SequenceStartDelay")
    if type(delay) ~= "number" or delay < 0 then delay = 0 end
    Debug("Contraction volume entered, sequence in %.1f s", delay)
    if Throttled("Contraction", 5000) then return end
    ExecuteInGameThreadWithDelay(math.max(1, math.floor(delay * 1000)), function()
        if Player() == nil or IsDead() then return end
        contractionUntil = NowMs() + CONTRACTION_HEARTBEAT_MS
        Effect("Contraction")
    end)
end

local function ChestbursterTick()
    if #chestbursterPaths == 0 or Player() == nil then return end
    local head = HeadLocation()
    for _, path in ipairs(chestbursterPaths) do
        local burster = StaticFindObject(path)
        if IsValid(burster) and not chestburstPlayed[path] then
            local hidden = Value(burster, "bHidden")
            local distance = Distance(ActorLocation(burster), head)
            if DEBUG and hidden ~= true and distance ~= nil and distance < 300 and not Throttled("ChestbursterLog", 1000) then
                Debug("Chestburster %.0f cm from the head", distance)
            end
            if hidden ~= true and distance ~= nil and distance < CHESTBURSTER_DISTANCE then
                chestburstPlayed[path] = true
                contractionUntil = NowMs() + CONTRACTION_HEARTBEAT_MS
                Effect("ChestBurst")
            end
        end
    end
end

local function FindNestActors()
    chestbursterPaths = {}
    for _, obj in ipairs(FindAllOf("BP_M3_Nest_Chestburster_C") or {}) do
        local path = PathOf(obj)
        if path then chestbursterPaths[#chestbursterPaths + 1] = path end
    end
    local anchor = FindFirstOf("BP_PlayerWebbingAnchor_C")
    if IsValid(anchor) then
        local now = Value(anchor, "IsPlayerAnchored") == true
        if now ~= anchored then Debug("Resin anchor says anchored = %s", tostring(now)) end
        anchored = now
    else
        anchored = false
    end
end

-- ─── Hook list ────────────────────────────────────────────────────────────────
-- Each hook is registered as soon as its class is loaded.

local PAWN_BASE = "/Game/Player/BP_PlayerPawn_Base.BP_PlayerPawn_Base_C:"
local PAWN_VR   = "/Game/Player/BP_PlayerPawn_VR.BP_PlayerPawn_VR_C:"
local GUNS      = "/Game/Player/Equippables/Guns/"
local EQUIPPING = "/Game/Player/GA/Equipping/"
local HUD       = "/Game/UI/HUD/BP_InGameHUD_VR.BP_InGameHUD_VR_C:"
local ANCHOR    = "/Game/Blueprints/Sequences/Mission3/ShootupAndShutup/BP_PlayerWebbingAnchor.BP_PlayerWebbingAnchor_C:"
local SHIP      = "/Game/Art/Cinematics_Vignettes/Cinematics/01_02_Seq_Waking_Up/Seq/Ship_Motion2.Ship_Motion2_DirectorBP_C:"
local FH_ATTACK = "/Game/Blueprints/Facehugger/Abilities/GA/GA_Facehugger_Attack.GA_Facehugger_Attack_C:"

local HOOKS = {
    -- Player health
    { PAWN_BASE .. "BndEvt__BP_PlayerPawn_Base_DamageableComponent_K2Node_ComponentBoundEvent_1_DamageDynamicSignature__DelegateSignature", OnDamage },
    { PAWN_VR   .. "BndEvt__BP_PlayerPawn_VR_DamageableComponent_K2Node_ComponentBoundEvent_2_DamageDynamicSignature__DelegateSignature",     OnDamage },
    { PAWN_BASE .. "BndEvt__BP_PlayerPawn_FS_DamageableComponent_K2Node_ComponentBoundEvent_0_DeathDynamicSignature__DelegateSignature",   OnDeath },
    { PAWN_VR   .. "BndEvt__BP_PlayerPawn_VR_DamageableComponent_K2Node_ComponentBoundEvent_0_HealDynamicSignature__DelegateSignature",     OnHeal },

    -- Guns: the base blueprint reports every shot of every gun, two guns have their own event as well
    { GUNS .. "BP_Weapon_Base.BP_Weapon_Base_C:BndEvt__BP_Weapon_FS_GunEventsComponent_K2Node_ComponentBoundEvent_0_SVRFireDynamicSignature__DelegateSignature", OnGunFired },
    { GUNS .. "Shotgun/BP_Shotgun_VR.BP_Shotgun_VR_C:BndEvt__BP_Shotgun_VR_GunEventsComponent_K2Node_ComponentBoundEvent_0_SVRFireDynamicSignature__DelegateSignature", OnGunFired },
    { GUNS .. "PulseRifle/BP_PulseRifle_VR.BP_PulseRifle_VR_C:BndEvt__BP_PulseRifle_VR_GunEventsComponent_K2Node_ComponentBoundEvent_5_SVRFireDynamicSignature__DelegateSignature", OnGunFired },

    -- Item shelf over the hand, consumable wheel
    { EQUIPPING .. "GA_OpenItemShelf_Left.GA_OpenItemShelf_Left_C:K2_ActivateAbility",   SelectorHand("Left") },
    { EQUIPPING .. "GA_OpenItemShelf_Right.GA_OpenItemShelf_Right_C:K2_ActivateAbility", SelectorHand("Right") },
    { EQUIPPING .. "GA_OpenItemShelf.GA_OpenItemShelf_C:K2_ActivateAbility",             OnShelfAbility },
    { HUD .. "Cache Tracker Transforms for Wheel",                                       OnWheelHand },
    { HUD .. "ShowItemShelf",                                                            SelectorOpened("item shelf") },
    { HUD .. "RequestItemSelectorShow",                                                  SelectorOpened("wheel") },
    { "/Game/Player/VR/BP_ItemShelf.BP_ItemShelf_C:ShowWheel",                           OnShelfWheelShown },
    { "/Game/Player/BodySlot/BP_GrabSlot_Equippable_ItemShelf.BP_GrabSlot_Equippable_ItemShelf_C:OnGrabbed", OnShelfItemGrabbed },

    -- Crouching, doors
    { "/Game/Player/GA/GA_Crouch.GA_Crouch_C:Crouch",   OnCrouch(true) },
    { "/Game/Player/GA/GA_Crouch.GA_Crouch_C:UnCrouch", OnCrouch(false) },
    { "/Game/Blueprints/Interactables/BP_GrabbableDoorHandle_Base.BP_GrabbableDoorHandle_Base_C:OnHandlePulled", OnDoorHandlePulled },

    -- Ship crash at the start
    { SHIP .. "OnHitEvent",                  OnShipEvent("ShipImpact", "hit") },
    { SHIP .. "OnCrashIncoming",             OnShipEvent("ShipCrash", "crash") },
    { SHIP .. "OnImpactIncomingBeforeFlare", OnShipEvent(nil, "impact incoming (before flare)") },
    -- Controller rumble of the game
    { "/Script/SVRHaptics.SVRHapticsStatics:PlayHapticEffect", OnPlayHapticEffect },
    { "/Script/SVRHaptics.SVRHapticsStatics:PlayHapticEffectOnFirstLocalPlayerController", OnPlayHapticEffect },
    { "/Script/SVRInteractionHaptics.SVRInteractionHapticsStatics:PlayHapticEffectForInteractor", OnPlayForInteractor },
    { "/Script/SVRInteractionHaptics.SVRInteractionHapticsStatics:PlayHapticEffectForInteractable", OnPlayForInteractable },
    { "/Script/SVRImpactEffectExtras.SVRCollisionImpactEffectComponent:OnImpact", OnImpact },
    { "/Game/Player/BP_PlayerPawn_VR.BP_PlayerPawn_VR_C:OnStartMantle", OnStartMantle },

    { SHIP .. "PlayHaptics",                 OnShipHaptics },

    -- Debug: props shaking (ship crash at the start?)
    { "/Game/Art/VFX/Assets/Physics_Assets/chain/BP_Shake_Controller.BP_Shake_Controller_C:StartShaking", OnShakeController("start") },
    { "/Game/Art/VFX/Assets/Physics_Assets/chain/BP_Shake_Controller.BP_Shake_Controller_C:TriggerShake", OnShakeController("trigger") },

    -- Explosions
    { "/Game/Art/Env/Props/Barrels/BP_BarrelExplosive.BP_BarrelExplosive_C:BndEvt__BP_BarrelExplosive_SVRDamageable_Simple_K2Node_ComponentBoundEvent_6_DamageDynamicSignature__DelegateSignature", OnBarrelDamage },
    { "/Game/Player/Equippables/Tacticals/BP_Tactical_Base.BP_Tactical_Base_C:PlayExplosionEffects",                 OnTacticalExplosion("grenade") },
    { "/Game/Player/Equippables/Tacticals/Concussion/BP_Concussion_Base.BP_Concussion_Base_C:OnMineExploded",         OnTacticalExplosion("mine") },

    -- Facehuggers in a fight
    { FH_ATTACK .. "AttachToHead",   OnFacehuggerAttach },
    { FH_ATTACK .. "DetachFromFace", OnFacehuggerDetach },

    -- Nest: stuck in the resin, contractions
    { ANCHOR .. "AnchorPlayer",        OnAnchored },
    { ANCHOR .. "ReleasePlayer",       OnReleased("released") },
    { ANCHOR .. "OnCompleteBreakout",  OnReleased("breakout") },
    { "/Game/Blueprints/MissionObjects/ChestbursterContraction/BP_QuestTrigger_ZulaChestbursterContractionVolume.BP_QuestTrigger_ZulaChestbursterContractionVolume_C:OnTriggerBeginOverlap", OnContraction },
}

-- ─── Deferred hook registration ───────────────────────────────────────────────
-- Nothing is hooked at startup. A poll loop waits until the player exists, then
-- registers every hook whose class is loaded. Classes that load later are picked
-- up on a later pass.
-- Every hook is registered only once: UE4SS 4 finds hooks by the function's name,
-- so they keep working when a level change reloads the class. Registering them
-- again would play every effect twice.

local registered = {}   -- path -> true
local failed     = {}   -- path -> class address at the time registration failed

local function ObjectAddress(obj)
    local ran, addr = pcall(function() return obj:GetAddress() end)
    if ran and addr ~= nil then return addr end
    return 1   -- unknown: treat the class as unchanged
end

-- Errors in a callback are logged once. Never returns a value, because UE4SS
-- would use it as the return value of the hooked function.
local function Safe(path, callback)
    return function(...)
        local ran, err = pcall(callback, ...)
        if not ran then LogOnce("Error in hook " .. path .. ": " .. tostring(err)) end
    end
end

local function RegisterAvailableHooks()
    local added = 0
    for _, entry in ipairs(HOOKS) do
        local path, callback = entry[1], entry[2]
        local cls = StaticFindObject(path:match("^(.-):"))
        if IsValid(cls) then
            local addr = ObjectAddress(cls)
            if not registered[path] and failed[path] ~= addr then
                local ran, err = pcall(RegisterHook, path, Safe(path, callback))
                if ran then
                    registered[path] = true
                    failed[path] = nil
                    added = added + 1
                    Debug("Hooked %s", path)
                else
                    failed[path] = addr
                    Log("Hook failed: " .. path .. " (" .. tostring(err) .. ")")
                end
            end
        end
    end
    if added > 0 then
        local total = 0
        for _ in pairs(registered) do total = total + 1 end
        Log("Registered " .. added .. " new hooks (" .. total .. "/" .. #HOOKS .. " active).")
    end
end

local function UpdatePlayer()
    if Player() ~= nil then return true end

    local player = FindFirstOf("BP_PlayerPawn_VR_C")
    local path = IsValid(player) and PathOf(player) or nil
    if path == playerPath then return path ~= nil end

    playerPath, playerSince = path, NowMs()
    items, heldNow = {}, { Left = nil, Right = nil }
    Slots.pendingSwap, Slots.vanished, Slots.ammoHeld = {}, {}, {}
    facehuggerPaths, attachedByAbility, onFace = {}, 0, false
    chestbursterPaths, chestburstPlayed = {}, {}
    anchored, contractionUntil = false, -10000
    exploded, watchedBarrels = {}, {}
    activeShakes = {}
    if path == nil then
        Debug("Player gone, waiting for the next one.")
        return false
    end
    Debug("Player found: %s", path)
    return true
end

-- Items in the player's holsters are watched from the start, so that the first
-- time one is taken out is noticed as well. Items in the world are never holstered.
local HOLSTERABLE = {
    "BP_Revolver_VR_C", "BP_Pistol_VR_C", "BP_Shotgun_VR_C", "BP_PulseRifle_VR_C", "BP_Smartgun_VR_C",
    "BP_PlasmaTorch_VR_C", "BP_Flamethrower_VR_C", "BP_MotionTracker_VR_C", "BP_PowerTool_VR_C",
    "BP_MedInjector_VR_C", "BP_Tablet_VR_C", "BP_WireStripper_VR_C",
}

local function FindHolsteredItems()
    for _, className in ipairs(HOLSTERABLE) do
        for _, item in ipairs(FindAllOf(className) or {}) do
            local path = PathOf(item)
            if path and items[path] == nil and not path:find("DESTROYED_", 1, true)
                and Slots.pendingSwap[Slots.ItemKey(path) or ""] == nil and IsHolstered(item) == true then
                items[path] = { holstered = true }
                Debug("Watching %s in its holster", path)
            end
        end
    end
end

local function PollTick()
    if not UpdatePlayer() then return end
    RegisterAvailableHooks()
    FindHolsteredItems()
    FindShakeModifiers()
    FindFacehuggers()
    FindNestActors()
end

-- ─── Heartbeat ────────────────────────────────────────────────────────────────
-- Full strength at low health, softer while the nest scenes are on.

local function HeartbeatTick()
    local player = Player()
    if player == nil or IsDead() then return end
    local share = HealthShare()
    local health = Health()
    local critical = health and Value(health, "bIsCriticalHealth") == true
    if critical or (share ~= nil and share > 0 and share < LOW_HEALTH) then
        Effect("HeartBeat")
    elseif anchored or onFace or NowMs() < contractionUntil then
        Effect("HeartBeat", SCENE_HEARTBEAT)
    end
end

-- ─── Loops ────────────────────────────────────────────────────────────────────

local function Loop(name, intervalMs, tick)
    LoopInGameThreadWithDelay(intervalMs, function()
        local ran, err = pcall(tick)
        if not ran then LogOnce(name .. " failed: " .. tostring(err)) end
    end)
end

Loop("Poll",        POLL_INTERVAL_MS,   PollTick)
Loop("Heartbeat",   HEARTBEAT_MS,       HeartbeatTick)
Loop("Hands",       HAND_TICK_MS,       HandTick)
Loop("Facehugger",  FACEHUGGER_TICK_MS, FacehuggerTick)
Loop("Chestburster", FACEHUGGER_TICK_MS, ChestbursterTick)
Loop("Barrels",     100,                WatchBarrels)
Loop("Tools",       50,                 ToolTick)
Loop("CameraShake", 50,                 CameraShakeTick)

Log("Version " .. MOD_VERSION .. " loaded" .. (DEBUG and " (debug logging on)" or "") .. ", waiting for the player...")