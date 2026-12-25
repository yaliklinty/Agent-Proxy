[CmdletBinding()]
param(
    [ValidateSet('Antigravity', 'AgyCli', 'CodexCli', 'ClaudeCode', 'GrokBuild', 'ChatGPT', 'Gemini', 'GeminiLogin', 'ClaudeApp', 'GrokApp')]
    [string]$Target = 'Antigravity',
    [string]$Name = '',
    [switch]$All,
    [switch]$Force,
    [switch]$Remove,
    [switch]$InstalledOnly,
    [switch]$SyncIcons,
    [string]$OutputDir = ''
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\agent-settings.ps1"
. "$PSScriptRoot\app-catalog.ps1"
$here = $AgentRoot

. (Join-Path $PSScriptRoot 'reagy-targets.ps1')

if ($SyncIcons) {
    & (Join-Path $here 'build-launchers.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'build-launchers.ps1 failed while syncing icons.' }
}

# Every entry is an .exe launcher with the icon embedded (synced from the
# installed harness or bundled fallback), so every shortcut - whether created by
# this script or manually in Explorer - shares the exact same icon source.
$map = $AgentApps
$map.GeminiLogin = @{ Entry='Gemini-Proxy.exe'; DefaultName='Gemini Login (Proxy)'; Arguments='-LoginBrowser' }

function New-ProxyShortcut {
    param([string]$TargetName, [string]$ShortcutName, [switch]$Overwrite)

    if ($InstalledOnly -and !$Remove) {
        $appName = if ($TargetName -eq 'GeminiLogin') { 'Gemini' } else { $TargetName }
        $detected = Find-TargetExecutable -TargetName $appName
        if (-not $detected) {
            Write-Host ("Skipped {0} (not installed on this machine)" -f $TargetName)
            return
        }
    }

    $entry = $map[$TargetName]
    $exePath = Join-Path $here $entry.Entry
    if (!$Remove -and -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        throw "Entry launcher not found: $exePath (run .\build-launchers.ps1 first)"
    }

    if (-not $ShortcutName) { $ShortcutName = $entry.DefaultName }
    $invalid = [IO.Path]::GetInvalidFileNameChars()
    if ($ShortcutName.IndexOfAny($invalid) -ge 0) { throw "Shortcut name contains invalid characters: $ShortcutName" }

    $desktop = if ($OutputDir) { $OutputDir } else { [Environment]::GetFolderPath('Desktop') }
    if (-not $desktop) { throw 'Could not resolve the Desktop folder.' }
    if (!$Remove -and $OutputDir -and -not (Test-Path -LiteralPath $desktop -PathType Container)) {
        New-Item -ItemType Directory -Path $desktop -Force | Out-Null
    }
    $lnkPath = Join-Path $desktop ($ShortcutName + '.lnk')
    $ws = New-Object -ComObject WScript.Shell
    if ($Remove) {
        if (!(Test-Path -LiteralPath $lnkPath -PathType Leaf)) { return }
        $old = $ws.CreateShortcut($lnkPath)
        if ($old.TargetPath -eq $exePath -and $old.Arguments -eq [string]$entry.Arguments -and
            $old.WorkingDirectory -eq $here -and $old.Description -eq "Start $TargetName through the reagy per-process proxy launcher") {
            Remove-Item -LiteralPath $lnkPath -ErrorAction Stop
        }
        return
    }
    if ((Test-Path -LiteralPath $lnkPath) -and -not $Overwrite) {
        $existingTarget = ''
        try {
            $old = $ws.CreateShortcut($lnkPath)
            $existingTarget = $old.TargetPath
            if ($existingTarget -eq $exePath -and $old.Arguments -eq [string]$entry.Arguments -and $old.WorkingDirectory -eq $here) {
                Write-Host "Already installed: $ShortcutName"
                return
            }
        } catch { }
        if ($All) { Write-Warning "Existing shortcut preserved: $ShortcutName"; return }
        $detail = if ($existingTarget) { " (currently points to: $existingTarget)" } else { '' }
        throw "Shortcut already exists: $lnkPath$detail. Re-run with -Force to replace it."
    }

    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath = $exePath
    $lnk.Arguments = [string]$entry.Arguments
    $lnk.WorkingDirectory = $here
    $lnk.IconLocation = $exePath + ',0'
    $lnk.Description = "Start $TargetName through the reagy per-process proxy launcher"
    $lnk.Save()

    Write-Host ("Shortcut created: {0}" -f $lnkPath)
}

if ($All) {
    foreach ($key in $map.Keys) {
        New-ProxyShortcut -TargetName $key -ShortcutName '' -Overwrite:$Force
    }
    return
}

New-ProxyShortcut -TargetName $Target -ShortcutName $Name -Overwrite:$Force
