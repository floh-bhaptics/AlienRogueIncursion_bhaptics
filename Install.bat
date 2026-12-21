@echo off
setlocal EnableDelayedExpansion

echo ================================================
echo  AlienRogueIncursion_bhaptics - bHaptics Mod Installer
echo  Alien: Rogue Incursion VR
echo ================================================
echo.

set "MOD_NAME=AlienRogueIncursion_bhaptics"
set "STEAM_SUBDIR=steamapps\common\AlienRogueIncursion\Midnight\Binaries\Win64"
set "GAME_EXE=Midnight-Win64-Shipping.exe"

:: -- Locate the game --

set "GAME_DIR="

if exist "C:\Program Files (x86)\Steam\!STEAM_SUBDIR!\!GAME_EXE!" (
    set "GAME_DIR=C:\Program Files (x86)\Steam\!STEAM_SUBDIR!"
)
for %%D in (C D E F G H I J K) do (
    if exist "%%D:\SteamLibrary\!STEAM_SUBDIR!\!GAME_EXE!" (
        set "GAME_DIR=%%D:\SteamLibrary\!STEAM_SUBDIR!"
    )
)

if not defined GAME_DIR (
    echo Could not find the game automatically.
    echo Please enter the full path to the game's Win64 folder.
    echo Example: D:\SteamLibrary\!STEAM_SUBDIR!
    echo.
    set /p "GAME_DIR=Path: "
)

if not exist "!GAME_DIR!\!GAME_EXE!" (
    echo ERROR: !GAME_EXE! not found in:
    echo   !GAME_DIR!
    echo Please re-run the installer and enter the correct path.
    pause
    exit /b 1
)

echo Game found at:
echo   !GAME_DIR!
echo.

:: -- Check UE4SS is installed --

if not exist "!GAME_DIR!\ue4ss\UE4SS.dll" (
    echo ERROR: UE4SS v4.0.0 does not appear to be installed.
    echo Please install UE4SS first:
    echo   1. Download https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v4.0.0/UE4SS_v4.0.0.zip
    echo   2. Extract the zip into:
    echo      !GAME_DIR!
    echo   3. Re-run this installer.
    echo.
    pause
    exit /b 1
)

echo UE4SS detected.
echo.

:: -- Copy mod files --

set "MOD_DIR=!GAME_DIR!\ue4ss\Mods\!MOD_NAME!\Scripts"

echo Installing mod files to:
echo   !MOD_DIR!
echo.

if not exist "!MOD_DIR!" mkdir "!MOD_DIR!"

copy /Y "%~dp0scripts\main.lua"         "!MOD_DIR!\" > nul
copy /Y "%~dp0lib\bhaptics_library.dll" "!MOD_DIR!\" > nul
copy /Y "%~dp0lib\bhaptics_wrapper.dll" "!MOD_DIR!\" > nul

echo Mod files copied.
echo.

:: -- UE4SS settings and mods.txt --
:: The game crashes with the default UE4SS settings. Configure_UE4SS.ps1 turns off the
:: hooks that break it, the console and the UE4SS sample mods, and turns this mod on.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Configure_UE4SS.ps1" -GameWin64 "!GAME_DIR!" -ModName "!MOD_NAME!"
if errorlevel 1 (
    echo.
    echo ERROR: Could not update the UE4SS settings. The game will crash on startup
    echo without them. See README.md for the settings to change by hand.
    pause
    exit /b 1
)

echo.
echo ================================================
echo  Installation complete!
echo  Start the bHaptics Player, then launch the game
echo  normally and listen for the heartbeat.
echo ================================================
echo.
pause