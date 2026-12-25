[CmdletBinding()]
param(
    [switch]$UseBundledIcons,
    [switch]$SkipIconRefresh
)

# Rebuild the entry .exe launchers and the detached GUI spawner helper.
# By default, each launcher reuses the official embedded icon extracted from the
# matching harness installed on this machine, falling back to icons\*.ico when
# the harness is absent or has no embedded icon (e.g. CLI tools). Pass
# -UseBundledIcons to force using only the bundled icons\*.ico files.

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$srcDir = Join-Path $here 'src\launchers'
$iconDir = Join-Path $here 'icons'
$binDir = Join-Path $here 'bin'

. (Join-Path $here 'reagy-targets.ps1')

$csc = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $csc) { throw 'csc.exe (.NET Framework 4.x) was not found.' }

$manager = Join-Path $here 'Agent-Proxy.exe'
$managerIcon = Join-Path $iconDir 'agent-proxy.ico'
& "$srcDir\build-manager-icon.ps1" -Destination $managerIcon
& $csc /nologo /target:winexe /platform:anycpu /r:System.Windows.Forms.dll /out:$manager /win32icon:$managerIcon "$srcDir\Agent-Proxy.exe.cs"
if ($LASTEXITCODE -ne 0) { throw 'csc failed for Agent-Proxy.exe' }
Write-Host 'Built Agent-Proxy.exe'

$shared = Join-Path $srcDir 'ProxyEntry.cs'
if (-not (Test-Path -LiteralPath $shared)) { throw "Missing shared source: $shared" }

$spawnSource = Join-Path $srcDir 'reagy-spawn.exe.cs'
if (-not (Test-Path -LiteralPath $spawnSource)) { throw "Missing source: $spawnSource" }
New-Item -ItemType Directory -Path $binDir -Force | Out-Null
$spawnOut = Join-Path $binDir 'reagy-spawn.exe'
& $csc /nologo /target:winexe /platform:anycpu /out:$spawnOut $spawnSource
if ($LASTEXITCODE -ne 0) { throw 'csc failed for bin\reagy-spawn.exe' }
Write-Host ("Built bin\reagy-spawn.exe ({0} bytes)" -f (Get-Item $spawnOut).Length)

. "$PSScriptRoot\app-catalog.ps1"
$map = $AgentApps.Values

$tempIcons = New-Object System.Collections.Generic.List[string]
try {
    foreach ($item in $map) {
        $source = Join-Path $srcDir ($item.Entry + '.cs')
        $fallbackIcon = Join-Path $iconDir $item.Icon
        $out = Join-Path $here $item.Entry
        if (-not (Test-Path -LiteralPath $source)) { throw "Missing source: $source" }
        if (-not (Test-Path -LiteralPath $fallbackIcon)) { throw "Missing icon: $fallbackIcon" }

        $chosenIcon = $fallbackIcon
        $iconOrigin = 'bundled:' + $item.Icon
        if (-not $UseBundledIcons) {
            foreach ($srcTarget in $item.Sources) {
                $targetExe = Find-TargetExecutable -TargetName $srcTarget
                if (-not $targetExe) { continue }
                $tmpIco = Join-Path $env:TEMP ('reagy-sync-icon-' + [guid]::NewGuid().ToString('N') + '.ico')
                if (Export-ExecutableMainIcon -ExecutablePath $targetExe -OutputIcoPath $tmpIco) {
                    $tempIcons.Add($tmpIco)
                    $chosenIcon = $tmpIco
                    $iconOrigin = 'synced:' + $targetExe
                    break
                }
            }
        }

        & $csc /nologo /target:exe /platform:anycpu /out:$out /win32icon:$chosenIcon $shared $source
        if ($LASTEXITCODE -ne 0) { throw "csc failed for $($item.Entry)" }
        Write-Host ("Built {0} ({1} bytes) [{2}]" -f $item.Entry, (Get-Item $out).Length, $iconOrigin)
    }

    $ie4uinit = Join-Path $env:SystemRoot 'System32\ie4uinit.exe'
    if (!$SkipIconRefresh -and (Test-Path -LiteralPath $ie4uinit -PathType Leaf)) {
        try { & $ie4uinit -show | Out-Null } catch { }
    }
} finally {
    foreach ($tmp in $tempIcons) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}
