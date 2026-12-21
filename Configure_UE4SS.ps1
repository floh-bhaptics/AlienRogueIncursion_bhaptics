# Puts UE4SS into the setup that Alien: Rogue Incursion VR runs with.
#
# With the default UE4SS 4.0.0 settings the game crashes on startup (most likely the
# InitGameState hook) or shows a black screen (EndPlay hook). This script
#   - turns off the hooks that break the game, and the ones the mod doesn't need
#   - turns off the debug console, the GUI console and hot reloading
#   - turns off all sample mods that come with UE4SS (including Keybinds)
#   - turns on AlienRogueIncursion_bhaptics in mods.txt
# Other mods in mods.txt are left alone.
#
# Called by Install.bat; can also be run by hand:
#   powershell -ExecutionPolicy Bypass -File Configure_UE4SS.ps1 -GameWin64 "<...>\AlienRogueIncursion\Midnight\Binaries\Win64"

param(
    [Parameter(Mandatory = $true)][string]$GameWin64,
    [string]$ModName = "AlienRogueIncursion_bhaptics"
)

$ErrorActionPreference = "Stop"

$ue4ssDir = Join-Path $GameWin64 "ue4ss"
$iniPath  = Join-Path $ue4ssDir "UE4SS-settings.ini"
$modsTxt  = Join-Path $ue4ssDir "Mods\mods.txt"

if (-not (Test-Path $iniPath)) {
    Write-Error "UE4SS-settings.ini not found in $ue4ssDir - is UE4SS 4.0.0 installed?"
}

# -- 1) UE4SS-settings.ini --
# Tested in Dec 2026. Every hook is set explicitly, so a fresh UE4SS install ends up
# with exactly this setup.

$settings = [ordered]@{
    "General" = [ordered]@{
        "EnableHotReloadSystem"      = "0"
        "EnableAutoReloadingLuaMods" = "0"
        "bUseUObjectArrayCache"      = "true"
    }
    "Debug" = [ordered]@{
        "ConsoleEnabled"    = "0"
        "GuiConsoleEnabled" = "0"
        "GuiConsoleVisible" = "0"
    }
    "Hooks" = [ordered]@{
        "HookProcessInternal"                 = "1"
        "HookProcessLocalScriptFunction"      = "1"
        "HookInitGameState"                   = "0"   # most likely cause of the crash on startup
        "HookLoadMap"                         = "1"
        "HookCallFunctionByNameWithArguments" = "0"
        "HookBeginPlay"                       = "1"
        "HookEndPlay"                         = "0"   # black screen in the headset
        "HookLocalPlayerExec"                 = "0"
        "HookAActorTick"                      = "0"
        "HookEngineTick"                      = "1"
        "HookGameViewportClientTick"          = "1"
        "HookUObjectProcessEvent"             = "1"
        "HookProcessConsoleExec"              = "1"
        "HookUStructLink"                     = "1"
    }
}

# Keep the file's encoding (UE4SS ships it as UTF-8 without BOM)
$lines = [System.Collections.Generic.List[string]]::new()
foreach ($l in [System.IO.File]::ReadAllLines($iniPath)) { $lines.Add($l) }

foreach ($section in $settings.Keys) {
    # Find the section
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq "[$section]") { $start = $i; break }
    }
    if ($start -lt 0) {
        $lines.Add("")
        $lines.Add("[$section]")
        $start = $lines.Count - 1
    }
    # The section ends at the next [Section] line
    $end = $lines.Count
    for ($i = $start + 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -match '^\[.+\]$') { $end = $i; break }
    }

    foreach ($key in $settings[$section].Keys) {
        $value = $settings[$section][$key]
        $found = $false
        for ($i = $start + 1; $i -lt $end; $i++) {
            if ($lines[$i] -match "^\s*$([regex]::Escape($key))\s*=") {
                $lines[$i] = "$key = $value"
                $found = $true
                break
            }
        }
        if (-not $found) {
            # Insert at the end of the section, before trailing empty lines
            $insertAt = $end
            while ($insertAt -gt $start + 1 -and $lines[$insertAt - 1].Trim() -eq "") { $insertAt-- }
            $lines.Insert($insertAt, "$key = $value")
            $end++
        }
    }
}

$backup = "$iniPath.bak"
if (-not (Test-Path $backup)) { Copy-Item $iniPath $backup }
[System.IO.File]::WriteAllLines($iniPath, $lines, [System.Text.UTF8Encoding]::new($false))
Write-Host "UE4SS-settings.ini updated (original saved as UE4SS-settings.ini.bak)."

# -- 2) mods.txt --

$sampleMods = @(
    "CheatManagerEnablerMod", "ConsoleCommandsMod", "ConsoleEnablerMod", "SplitScreenMod",
    "LineTraceMod", "BPML_GenericFunctions", "BPModLoaderMod", "jsbLuaProfilerMod",
    "ActorDumperMod", "Keybinds"
)

$modLines = [System.Collections.Generic.List[string]]::new()
if (Test-Path $modsTxt) {
    foreach ($l in [System.IO.File]::ReadAllLines($modsTxt)) { $modLines.Add($l) }
}

$hasMod = $false
for ($i = 0; $i -lt $modLines.Count; $i++) {
    if ($modLines[$i] -match '^\s*([^:;]+?)\s*:\s*\d+\s*$') {
        $name = $Matches[1]
        if ($name -eq $ModName) {
            $modLines[$i] = "$ModName : 1"
            $hasMod = $true
        } elseif ($sampleMods -contains $name) {
            $modLines[$i] = "$name : 0"
        }
    }
}
if (-not $hasMod) {
    # UE4SS wants Keybinds to stay last, so go in before its block
    $idx = -1
    for ($i = 0; $i -lt $modLines.Count; $i++) {
        if ($modLines[$i] -match 'Built-in keybinds' -or $modLines[$i] -match '^\s*Keybinds\s*:') { $idx = $i; break }
    }
    if ($idx -lt 0) { $modLines.Add("$ModName : 1") } else { $modLines.Insert($idx, "$ModName : 1") }
}

New-Item -ItemType Directory -Force (Split-Path $modsTxt) | Out-Null
[System.IO.File]::WriteAllLines($modsTxt, $modLines, [System.Text.UTF8Encoding]::new($false))
Write-Host "mods.txt updated: $ModName on, UE4SS sample mods off."

# Sample mods can also be switched on by an enabled.txt in their folder
foreach ($name in $sampleMods) {
    $enabled = Join-Path $ue4ssDir "Mods\$name\enabled.txt"
    if (Test-Path $enabled) {
        Move-Item $enabled "$enabled.off" -Force
        Write-Host "Disabled $name (enabled.txt renamed)."
    }
}
