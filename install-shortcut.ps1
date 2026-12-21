[CmdletBinding()]
param(
    [ValidateSet('Antigravity', 'AgyCli', 'CodexCli', 'ClaudeCode', 'GrokBuild', 'ChatGPT', 'Gemini', 'ClaudeApp', 'GrokApp')]
    [string]$Target = 'Antigravity',
    [string]$Name = '',
    [switch]$All,
    [switch]$Force,
    [switch]$InstalledOnly,
    [switch]$SyncIcons,
    [string]$OutputDir = ''
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

. (Join-Path $here 'reagy-targets.ps1')

if ($SyncIcons) {
    & (Join-Path $here 'build-launchers.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'build-launchers.ps1 failed while syncing icons.' }
}

# Every entry is an .exe launcher with the icon embedded (synced from the
# installed harness or bundled fallback), so every shortcut - whether created by
# this script or manually in Explorer - shares the exact same icon source.
$map = @{
    Antigravity = @{ Entry = 'Antigravity-Proxy.exe';  DefaultName = 'Antigravity (Proxy)' }
    AgyCli      = @{ Entry = 'Agy-Proxy.exe';          DefaultName = 'Antigravity CLI (Proxy)' }
    CodexCli    = @{ Entry = 'Codex-Proxy.exe';        DefaultName = 'Codex (Proxy)' }
    ClaudeCode  = @{ Entry = 'ClaudeCode-Proxy.exe';   DefaultName = 'Claude Code (Proxy)' }
    GrokBuild   = @{ Entry = 'GrokBuild-Proxy.exe';    DefaultName = 'Grok Build (Proxy)' }
    ChatGPT     = @{ Entry = 'ChatGPT-Proxy.exe';      DefaultName = 'ChatGPT (Proxy)' }
    Gemini      = @{ Entry = 'Gemini-Proxy.exe';       DefaultName = 'Gemini (Proxy)' }
    ClaudeApp   = @{ Entry = 'Claude-App-Proxy.exe';   DefaultName = 'Claude Code GUI (Proxy)' }
    GrokApp     = @{ Entry = 'Grok-App-Proxy.exe';     DefaultName = 'Grok Build GUI (Proxy)' }
}

function New-ProxyShortcut {
    param([string]$TargetName, [string]$ShortcutName, [switch]$Overwrite)

    if ($InstalledOnly) {
        $detected = Find-TargetExecutable -TargetName $TargetName
        if (-not $detected) {
            Write-Host ("Skipped {0} (not installed on this machine)" -f $TargetName)
            return
        }
    }

    $entry = $map[$TargetName]
    $exePath = Join-Path $here $entry.Entry
    if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        throw "Entry launcher not found: $exePath (run .\build-launchers.ps1 first)"
    }

    if (-not $ShortcutName) { $ShortcutName = $entry.DefaultName }
    $invalid = [IO.Path]::GetInvalidFileNameChars()
    if ($ShortcutName.IndexOfAny($invalid) -ge 0) { throw "Shortcut name contains invalid characters: $ShortcutName" }

    $desktop = if ($OutputDir) { $OutputDir } else { [Environment]::GetFolderPath('Desktop') }
    if (-not $desktop) { throw 'Could not resolve the Desktop folder.' }
    if ($OutputDir -and -not (Test-Path -LiteralPath $desktop -PathType Container)) {
        New-Item -ItemType Directory -Path $desktop -Force | Out-Null
    }
    $lnkPath = Join-Path $desktop ($ShortcutName + '.lnk')
    $ws = New-Object -ComObject WScript.Shell
    if ((Test-Path -LiteralPath $lnkPath) -and -not $Overwrite) {
        $existingTarget = ''
        try { $existingTarget = ($ws.CreateShortcut($lnkPath)).TargetPath } catch { }
        $detail = if ($existingTarget) { " (currently points to: $existingTarget)" } else { '' }
        throw "Shortcut already exists: $lnkPath$detail. Re-run with -Force to replace it."
    }

    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath = $exePath
    $lnk.Arguments = ''
    $lnk.WorkingDirectory = $here
    $lnk.IconLocation = $exePath + ',0'
    $lnk.Description = "Start $TargetName through the reagy per-process proxy launcher"
    $lnk.Save()

    Write-Host ("Shortcut created: {0}" -f $lnkPath)
}

if ($All) {
    foreach ($key in @('Antigravity', 'AgyCli', 'CodexCli', 'ClaudeCode', 'GrokBuild', 'ChatGPT', 'Gemini', 'ClaudeApp', 'GrokApp')) {
        New-ProxyShortcut -TargetName $key -ShortcutName '' -Overwrite:$Force
    }
    return
}

New-ProxyShortcut -TargetName $Target -ShortcutName $Name -Overwrite:$Force
