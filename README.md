# AlienRogueIncursion_bhaptics
bhaptics support for Alien: Rogue Incursion VR

## Installation
1. Download [UE4SS v4.0.0](https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v4.0.0/UE4SS_v4.0.0.zip) and unzip the contents into the folder `Midnight\Binaries\Win64` in your game folder (in Steam, right-click the game and go to "Manage" → "Browse local files"). You should then have `dwmapi.dll` and a folder `ue4ss` next to `Midnight-Win64-Shipping.exe`. ("Midnight" was the game's working title.)
2. Download the [latest release](https://github.com/floh-bhaptics/AlienRogueIncursion_bhaptics/releases/latest/download/AlienRogueIncursion_bhaptics.zip) of the mod, unzip it anywhere and run `Install.bat`. It finds the game (or asks you for the folder), copies the mod into it and changes the UE4SS settings so that the game runs with it.
3. Start the bHaptics Player, then the game. There should be a heartbeat on startup to show you that the mod is working.

**Important:** with the default settings of UE4SS, the game crashes on startup. `Install.bat` fixes that, so run it again whenever you reinstall or update UE4SS.

If you'd rather change the settings by hand, set these in `Midnight\Binaries\Win64\ue4ss\UE4SS-settings.ini`:
- `HookInitGameState = 0`, `HookCallFunctionByNameWithArguments = 0`, `HookLocalPlayerExec = 0`, `HookAActorTick = 0` (with these on, the game crashes on startup)
- `HookEndPlay = 0` (otherwise the screen in the headset stays black)
- `GuiConsoleEnabled = 0`

and in `ue4ss\Mods\mods.txt`, set everything except `AlienRogueIncursion_bhaptics` to `0`. Those are sample mods that come with UE4SS, and this mod doesn't need them.

## Supported effects
- **Guns:** recoil, one- and two-handed, reloading, a warning when the magazine runs low
- **Plasma torch:** its own effect on the arm while it burns
- **Crouching, doors, ladders:** crouching and standing up, pulling a door handle, being pulled up at the top of a ladder
- **The crash at the start:** the asteroid hit and the crash into the station
- **Camera shakes:** when the game shakes the camera
- **Controller rumble:** a mild effect on the hand for every small interaction the game rumbles the controller for, and when a hand bumps into something
- **Explosions:** barrels, grenades and mines, by distance and direction
- **Holsters:** taking items out of and putting them back into the slots on the hips, shoulders and arms, and taking ammo from the belt
- **Item shelf:** opening the item shelf over the hand and taking something from it
- **Damage:** directional hits, heartbeat at low health, healing, death
- **Facehuggers:** a facehugger jumping on your face, and while it's there
- **The nest:** heartbeat while you're stuck in the resin, contractions