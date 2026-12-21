# AlienRogueIncursion_bhaptics: events and building

Information for developers. To install the mod, see [README.md](README.md).

## Events in the developer portal

`_L` / `_R` events play on the side of the hand that does the action. Names are lower case in the portal.

| Event | Plays when | Intensity | Direction |
|---|---|---|---|
| `heartbeat` | Mod connected; every second below 30 % health or at critical health | 1.0 | – |
| `heartbeat` | Every second while stuck in the resin, with a facehugger on the face, and for 10 s after a contraction | 0.3 | – |
| `impact` | Any damage | 0.4 – 1.0 by damage | angle of the attacker |
| `death` | Player dies | 1.0 | – |
| `heal` | Healed (med injector) | 1.0 | – |
| `recoil_l`, `recoil_r` | Gun fired with one hand on it | revolver / shotgun 1.0, pistol 0.7, pulse rifle 0.6, smartgun 0.5 | – |
| `recoiltwohanded_l`, `recoiltwohanded_r` | Gun fired with both hands on it | as above, × 0.6 for the supporting hand | – |
| `torch_l`, `torch_r` | Plasma torch burning; repeats about every 250 ms and is stopped 350 ms after the last shot | 1.0 (0.6 for a supporting hand) | – |
| `laddermantle` | The game pulls the player up over the top of a ladder or a ledge (`BP_PlayerPawn_VR:OnStartMantle`) | 1.0 | – |
| `crouch`, `uncrouch` | Crouching / standing up with the crouch button | 1.0 | – |
| `dooropen_l`, `dooropen_r` | Door handle pulled down, on the hand holding it | 1.0 | – |
| `shipimpact` | Crash sequence at the start: the asteroid hits the ship (`Ship_Motion2` director, `OnHitEvent`) | 1.0 | – |
| `shipcrash` | Crash sequence at the start: the ship scrapes across a hill (`OnCrashIncoming`), and again when it crashes into the station (the game's controller rumble `HA_WakingUp_Crash`) | 1.0 | – |
| `controllerhaptic_l`, `controllerhaptic_r` | The game rumbles a controller for something without its own effect (buttons, terminals, tools, ...), or a hand or an item in it bumps into something (0.1 – 0.5 by impulse). Rumbles that already have an effect (gun fire, damage, holster, door, heal, reload, facehugger, ship crash) are skipped, as is any rumble within 150 ms of another effect on that hand | 0.3 × the game's scale, 0.1 – 0.5 | – |
| `camerashake` | The game shakes the camera (except gun fire and hits, which have their own effects) | 0.3 – 1.0 by the shake's scale | – |
| `reload_l`, `reload_r` | A round, shell or magazine goes into the gun, on the hand holding the gun | 1.0 | – |
| `lowammo_l`, `lowammo_r` | After a shot, when less than 20 % of a magazine is left (at least the last shot, and when empty) | 1.0 | – |
| `holsterhip_l`, `holsterhip_r` | Item put into a hip slot (sidearm) | 1.0 | – |
| `unholsterhip_l`, `unholsterhip_r` | Item taken out of a hip slot (sidearm, ammo from the belt) | 1.0 | – |
| `holstershoulder_l`, `holstershoulder_r` | Item put into a shoulder slot (pulse rifle, shotgun) | 1.0 | – |
| `unholstershoulder_l`, `unholstershoulder_r` | Item taken out of a shoulder slot | 1.0 | – |
| `holsterarm_l`, `holsterarm_r` | Item put into an arm slot (med injector on the forearm, motion tracker on the upper arm) | 1.0 | – |
| `unholsterarm_l`, `unholsterarm_r` | Item taken out of an arm slot | 1.0 | – |
| `selectoropen_l`, `selectoropen_r` | Item shelf (or consumable wheel) shown over the hand | 1.0 | – |
| `selectorselect_l`, `selectorselect_r` | Item taken from the item shelf | 1.0 | – |
| `explosion` | Explosive barrel, concussion grenade or mine goes off within 25 m | 1.0 up to 3 m, fading to 0.3 at 25 m | angle of the explosion |
| `facehuggerattach` | A facehugger lands on the face | 1.0 | – |
| `facehuggeronface` | Every 1.5 s while it is on the face | 1.0 | – |
| `facehuggerdetach` | It's gone | 1.0 | – |
| `contraction` | Contraction in the nest, when its sequence starts | 1.0 | – |
| `chestburst` | The chestburster in the nest shows up within 80 cm of the head (a guess, see below) | 1.0 | – |

Directional patterns should be drawn on the **front** of the vest; the mod rotates them. Every holsterable item has its own body slot on the pawn (`ChildSlot_Revolver`, `_PRifle`, `_Shotgun`, `_MotionTracker`, `_MedInjector`, `_Ammo`, `_Tactical`). The slot gives the zone (`Slots.ZONE`), and its position left or right of the head the side, so left-handed setups work too. Only items without a known slot fall back to the height (`SHOULDER_ABOVE`, −45 cm). Items taken from the item shelf go back to it when let go; that plays no holster effect.

## UE4SS settings

The game only runs with a reduced UE4SS setup (tested Dec. 2026 with UE4SS 4.0.0):

| Setting | Value | Why |
|---|---|---|
| `HookInitGameState` | 0 | Most likely cause of the crash on startup (null pointer during map loading); never turned back on |
| `HookEndPlay` | 0 | Black screen in the headset |
| `HookCallFunctionByNameWithArguments`, `HookLocalPlayerExec`, `HookAActorTick` | 0 | Not needed; also off since the crash and never tested again |
| `ConsoleEnabled`, `GuiConsoleEnabled`, `EnableHotReloadSystem` | 0 | Not needed by users |
| `HookProcessInternal`, `HookProcessLocalScriptFunction`, `HookLoadMap`, `HookBeginPlay`, `HookEngineTick`, `HookGameViewportClientTick`, `HookUObjectProcessEvent`, `HookProcessConsoleExec`, `HookUStructLink` | 1 | Tested and working; the first two are needed for blueprint hooks, `HookEngineTick` for the loops |

`Configure_UE4SS.ps1` writes all of these, turns off the UE4SS sample mods (including `Keybinds`) and turns on this mod. `Install.bat` runs it. The original settings are saved as `UE4SS-settings.ini.bak`.

The `ConsoleManagerSingleton` scan fails in this game (2 candidates); that only affects UE4SS console commands.

## Building

Open `AlienRogueIncursion_bhaptics.sln` in Visual Studio and build the `Deploy|x64` configuration. This runs `build\deploy.ps1`, which
- copies `scripts\main.lua` and the DLLs into the game's `ue4ss\Mods\AlienRogueIncursion_bhaptics\Scripts\` folder (path set in `GameWin64` in the `.vcxproj`)
- adds the mod to `mods.txt` if needed
- creates `release\AlienRogueIncursion_bhaptics.zip`

The deploy leaves the UE4SS settings alone. For development, keep `ConsoleEnabled = 1` and `EnableHotReloadSystem = 1` (Ctrl+R reloads the mod); for dumps, set `Keybinds : 1` in `mods.txt` for that session.

For a release:
- `APP_ID` and `API_KEY` at the top of `scripts\main.lua` have to be set
- `MOD_VERSION` at the top of `scripts\main.lua` has to match the release tag
- `DEBUG` has to be `false`

## Debugging

Set `DEBUG = true` at the top of `scripts\main.lua`. Every hook registration and every effect is then written to `Win64\ue4ss\UE4SS.log`, along with what each hand takes and lets go of (with its height relative to the head), ammo changes, the direction data of every hit and the distance of the closest facehugger.

Hooks are registered only once per game start. UE4SS finds them by the function's name, so they keep working after a level change; registering them again would play every effect twice.

## How the effects are found

- **Recoil:** the `Fire` event of `BP_Weapon_Base` (all guns), plus the own fire events of the shotgun and pulse rifle. The hands holding the gun come from each hand's `SVRInteractorHand.CurrentGripData`; with two hands, the trigger hand is the gun's `UserMode.PrimaryInitiatorHand`.
- **Reload and low ammo:** the ammo count of `SVRAmmoSlot_Primary` of the guns in the player's hands, checked every 50 ms (reload) and right after each shot (low ammo).
- **Holsters:** `UserMode.bIsHolstered` of every item that was in a hand or is in a holster, checked every 50 ms. There is no event for it. The med injector is swapped for a new object at its slot, so for it a holstered injector disappearing as a hand grabs one counts as taking it out, and a new holstered injector appearing after one was let go as putting it back. Ammo grabbed within 40 cm of the ammo slot counts as taken from the belt.
- **Hand impacts:** `SVRCollisionImpactEffectComponent:OnImpact` of the pawn's two hand impact components and of the items in the player's hands, intensity by `NormalImpulse`. Both hand components get every hit of the player's body, so each hit is handled once and `Hit.MyBoneName` decides the hand; hits on other bones are ignored. Contact lasting longer than 600 ms (leaning on something) goes quiet until it stops for 400 ms.
- **Item shelf:** `GA_OpenItemShelf_Left/_Right` (hand), `BP_InGameHUD_VR:ShowItemShelf` (shown), `BP_GrabSlot_Equippable_ItemShelf:OnGrabbed` (taken).
- **Torch:** the plasma torch is a gun to the game; its shots play `torch_l/_r` instead of recoil (`TOOLS` in `main.lua`).
- **Explosions:** the damage event of `BP_BarrelExplosive` (the hit that kills it), plus watching a hit barrel for its `FireDuration` + 3 s in case it goes off on its own; `BP_Tactical_Base:PlayExplosionEffects` and `BP_Concussion_Base:OnMineExploded` for concussion grenades and mines. The grenade launcher of the pulse rifle is not covered yet.
- **Crouching:** `GA_Crouch:Crouch` / `UnCrouch` (the crouch button; crouching down for real plays nothing).
- **Doors:** `BP_GrabbableDoorHandle_Base:OnHandlePulled`; the hand is the one holding the handle.
- **Camera shakes:** the `ActiveShakes` list of every `CameraModifier_CameraShake`, checked every 50 ms; each new shake plays `camerashake`. The debug log names every shake, so ones that turn out to be noise can go into `CAMERA_SHAKE_SKIP`.
- **Torch stop:** the torch has no "stopped" event, so its effect is stopped by request ID 350 ms after the last shot (`TOOL_STOP_MS`).
- **Damage:** the damage events of `BP_PlayerPawn_Base` and `BP_PlayerPawn_VR` (both report every hit; the second is skipped). Direction from the `DamageCauser`, else the hit point, else the damage direction.
- **Facehuggers:** `GA_Facehugger_Attack:AttachToHead` for fighting facehuggers, plus the distance of every facehugger to the head (50 cm), because the one in the nest is placed by the level.
- **Nest:** `BP_PlayerWebbingAnchor` (`AnchorPlayer`, `ReleasePlayer`, `OnCompleteBreakout`, `IsPlayerAnchored`) for being stuck in the resin; `BP_QuestTrigger_ZulaChestbursterContractionVolume:OnTriggerBeginOverlap` for contractions, played after the volume's `SequenceStartDelay`.
- **Chestburst:** a guess. The nest has a `BP_M3_Nest_Chestburster_C` (a plain skeletal mesh) in the same scripting level as the contraction volume. The mod plays `chestburst` once when it is visible within 80 cm of the head. The debug log shows its distance whenever it is within 3 m.

## Credits

- Built with [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) and the [bHaptics SDK](https://www.bhaptics.com/develop)