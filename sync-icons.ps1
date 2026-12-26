[CmdletBinding()]
param(
    [hashtable]$TargetPaths,
    [string]$ShortcutDir = [Environment]::GetFolderPath('Desktop'),
    [switch]$Rebuild,
    [switch]$UseBundledIcons,
    [switch]$SkipIconRefresh
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\agent-settings.ps1"
. "$PSScriptRoot\app-catalog.ps1"
. "$PSScriptRoot\reagy-targets.ps1"
. "$PSScriptRoot\shortcut-icons.ps1"

$src = "$PSScriptRoot\src\launchers"
$csc = @('Framework64','Framework') | ForEach-Object {
    "$env:WINDIR\Microsoft.NET\$_\v4.0.30319\csc.exe"
} | Where-Object { [IO.File]::Exists($_) } | Select-Object -First 1

# Reuse discovery from the manager and extract each harness at most once.
$cache = @{}
function Get-HarnessIcon([string]$Key) {
    if (!$cache.ContainsKey($Key)) {
        $cache[$Key] = $null
        $path = if ($null -ne $TargetPaths) { $TargetPaths[$Key] } else { Find-TargetExecutable $Key }
        if ($path -and (Export-ExecutableMainIcon $path "$work\$Key.ico")) {
            $cache[$Key] = "$work\$Key.ico"
        }
    }
    $cache[$Key]
}

function Test-LauncherIcon([string]$Exe,[string]$Icon) {
    if (!(Export-ExecutableMainIcon $Exe "$work\check.ico")) { return $false }
    (Get-FileHash -LiteralPath "$work\check.ico").Hash -eq (Get-FileHash -LiteralPath $Icon).Hash
}

$leaf = '.icons-' + [guid]::NewGuid().ToString('N')
$work = Join-Path $AgentRoot $leaf
$changed = 0
$null = New-Item -ItemType Directory -Path $work
try {
    foreach ($app in $AgentApps.Values) {
        $exe = Join-Path $AgentRoot $app.Entry
        try {
            $icon = $null
            if (!$UseBundledIcons) {
                foreach ($key in $app.Sources) {
                    $icon = Get-HarnessIcon $key
                    if ($icon) { break }
                }
            }
            # Preserve the last good icon if the app is absent or being updated.
            if (!$icon) {
                if (!$Rebuild -and !$UseBundledIcons) { continue }
                $icon = "$PSScriptRoot\icons\$($app.Icon)"
            }
            if (!$Rebuild -and (Test-LauncherIcon $exe $icon)) { continue }
            if (!$csc) { throw 'Missing .NET Framework compiler.' }
            $next = Join-Path $work $app.Entry
            $output = & $csc /nologo /target:exe /platform:anycpu /out:$next /win32icon:$icon "$src\ProxyEntry.cs" "$src\$($app.Entry).cs"
            if ($LASTEXITCODE) { throw "Compiler failed: $output" }
            if (!(Test-LauncherIcon $next $icon)) { throw 'Embedded icon mismatch.' }
            if ([IO.File]::Exists($exe)) {
                [IO.File]::Replace($next,$exe,"$next.bak")
            } else {
                [IO.File]::Move($next,$exe)
            }
            $changed++
            Write-Host ("Updated {0} [{1}]" -f $app.Entry,[IO.Path]::GetFileName($icon))
        } catch {
            if ($Rebuild) { throw }
            Write-Warning "Could not update $($app.Entry). Close the launcher and retry in a writable folder."
        }
    }
} finally {
    if ((Split-Path $work -Parent) -eq $AgentRoot -and (Split-Path $work -Leaf) -ceq $leaf) {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
# Also repair existing links when a launcher already has the right icon.
# A headless release rebuild must not modify the builder's desktop.
if (!($Rebuild -and $SkipIconRefresh)) {
    $launchers = $AgentApps.Values | ForEach-Object { Join-Path $AgentRoot $_.Entry }
    Sync-LauncherShortcuts -Directory $ShortcutDir -Launchers $launchers -SkipIconRefresh:$SkipIconRefresh
}
if ($changed -and !$SkipIconRefresh) {
    $refresh = "$env:SystemRoot\System32\ie4uinit.exe"
    if ([IO.File]::Exists($refresh)) { try { & $refresh -show | Out-Null } catch { } }
}
