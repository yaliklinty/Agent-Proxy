[CmdletBinding()]
param(
    [string]$MihomoPath,
    [switch]$DryRun,
    [switch]$LoginBrowser,
    [string[]]$TargetArgs = @()
)

. "$PSScriptRoot\agent-settings.ps1"
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'reagy-targets.ps1')

function Get-FileFingerprint {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $file = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash($file)).Replace('-', '') }
    finally { $sha.Dispose(); $file.Dispose() }
}

function Get-VerifiedTool {
    param([string]$Url, [string]$Sha256, [string]$EntryPattern, [string]$ToolName)
    $toolDir = Join-Path $settingsDir $ToolName
    $null = New-Item -ItemType Directory -Path $toolDir -Force
    $archive = Join-Path $toolDir ([IO.Path]::GetFileName($Url))
    if ((Get-FileFingerprint $archive) -ne $Sha256) {
        $partial = $archive + '.download'
        try {
             $settings = Get-AgentSettings
            foreach ($port in $settings.primary,$settings.backup) {
                & $curl --fail --silent --show-error --location --max-redirs 5 --proto '=https' --proto-redir '=https' `
                    --connect-timeout 4 --max-time 180 --proxy "http://127.0.0.1:$port" --noproxy '__reagy_force_proxy__' --output $partial $Url
                if ($LASTEXITCODE -ne 0) { continue }
                if ((Get-FileFingerprint $partial) -ne $Sha256) { throw "The downloaded $ToolName archive did not match its pinned SHA-256." }
                Move-Item -LiteralPath $partial -Destination $archive -Force
                break
            }
            if ((Get-FileFingerprint $archive) -ne $Sha256) {
                throw "Could not download $ToolName. Start the local proxy on $($settings.primary) or $($settings.backup) and try again."
            }
        } finally {
            Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
        }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        $entries = @($zip.Entries | Where-Object { $_.Name -match $EntryPattern })
        if ($entries.Count -ne 1) { throw "Unexpected executable entries in the verified $ToolName archive." }
        $entry = $entries[0]
        $exe = Join-Path $toolDir $entry.Name
        $source = $entry.Open()
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $exeHash = [BitConverter]::ToString($sha.ComputeHash($source)).Replace('-', '') }
        finally { $sha.Dispose(); $source.Dispose() }

        if ((Get-FileFingerprint $exe) -ne $exeHash) {
            $staged = $exe + '.tmp'
            try {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $staged, $true)
                if ((Get-FileFingerprint $staged) -ne $exeHash) { throw "Could not verify extracted $ToolName." }
                Move-Item -LiteralPath $staged -Destination $exe -Force
            } finally {
                Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
            }
        }
        return @{ Path = $exe; Sha256 = $exeHash }
    } finally { $zip.Dispose() }
}

function Find-Mihomo {
    $running = Get-Process -Name 'verge-mihomo','verge-mihomo-alpha' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and (Test-Path -LiteralPath $_.Path -PathType Leaf) } | Select-Object -First 1
    if ($running) { return $running.Path }
    $clash = Find-ExecutableByName -ExeNames @('clash-verge.exe')
    if ($clash) {
        $exe = Join-Path (Split-Path -Parent $clash) 'verge-mihomo.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    }
}

function New-GeminiProfile {
    param([string[]]$Executables)
    [xml]$profile = @'
<?xml version="1.0" encoding="utf-8"?>
<NPSX version="1.1">
  <proxies><proxy name="Gemini relay" type="SOCKS5" host="127.0.0.1" port="17897" isDefault="true" /></proxies>
  <rules>
    <rule name="Gemini UDP" action="blockUDP"><programs /></rule>
    <rule name="Gemini TCP" action="tunnelThroughProxy"><programs /><proxyOrChain name="Gemini relay" /></rule>
  </rules>
  <DNS value="resolveNamesLocally" namesToResolveRemotely="*.google.com,*.googleapis.com,*.gstatic.com,*.googleusercontent.com" />
</NPSX>
'@
    foreach ($list in $profile.SelectNodes('/NPSX/rules/rule/programs')) {
        foreach ($exe in $Executables) {
            $program = $profile.CreateElement('program')
            $program.SetAttribute('type', 'filePath')
            $program.SetAttribute('value', $exe)
            $null = $list.AppendChild($program)
        }
    }
    return $profile
}

try {
    if ($TargetArgs.Count -gt 0) { throw 'The NetDetour entry uses the standard Gemini startup arguments.' }
    foreach ($name in @('ndetourd', 'ndtwfp')) {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $service -or $service.Status -ne 'Running') {
            throw 'Install NetDetour with Use WFP selected and ensure its background service is running.'
        }
    }

    $gemini = Find-TargetExecutable -TargetName Gemini
    if (-not $gemini) { throw 'Gemini for Windows was not found.' }
    $geminiDir = Split-Path -Parent $gemini
    $executables = @($gemini) + @(foreach ($name in @('GeminiAppLauncher.exe','GeminiConnector.exe','GeminiCrashpadHandler.exe')) {
        $exe = Join-Path $geminiDir $name
        if (Test-Path -LiteralPath $exe -PathType Leaf) { $exe }
    })

    $settingsDir = Join-Path $env:LOCALAPPDATA 'reagy\gemini-netdetour'
    $profilePath = Join-Path $settingsDir 'profile.npsx'
    $statePath = Join-Path $settingsDir 'state.json'
    $livePath = Join-Path $env:ProgramData 'NetDetour\config.nps'
    $mutex = [Threading.Mutex]::new($false, 'Local\reagy-gemini-netdetour-setup')
    try {
        try { $locked = $mutex.WaitOne(5000) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw 'Another window is configuring Gemini proxy. Try again after it finishes.' }

        $liveHash = Get-FileFingerprint $livePath
        $profileHash = Get-FileFingerprint $profilePath
        $owned = $false
        if ($liveHash -and $profileHash -and (Test-Path -LiteralPath $statePath -PathType Leaf)) {
            $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            $owned = $state.LiveSha256 -eq $liveHash -and $state.ProfileSha256 -eq $profileHash
        }
        if ($liveHash -and -not $owned) {
            throw 'NetDetour already has a configuration. Automatic setup preserves it. Use an existing Gemini NetDetour profile or add the Gemini rules in NetDetour.'
        }
        $apply = -not $owned
        if ($owned) {
            $current = [xml](Get-Content -LiteralPath $profilePath -Raw)
            $currentPaths = @($current.SelectNodes('/NPSX/rules/rule[@name="Gemini TCP"]/programs/program') | ForEach-Object { $_.value })
            $apply = (($currentPaths | Sort-Object -Unique) -join [char]0) -ine (($executables | Sort-Object -Unique) -join [char]0)
        }
        if ($DryRun) {
            $action = if ($apply) { 'apply Gemini-only rules' } else { 'reuse the applied Gemini rules' }
            Write-Host "Gemini: $gemini"
            Write-Host "NetDetour: would $action"
            $settings = Get-AgentSettings
            Write-Host "SOCKS5 ports: $($settings.primary), $($settings.backup)"
            exit 0
        }

        $curl = (Get-Command curl.exe -CommandType Application -ErrorAction Stop).Source
        if (-not $MihomoPath) { $MihomoPath = Find-Mihomo }
        if (-not $MihomoPath) {
            $architecture = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
            $asset = switch ($architecture) {
                'AMD64' { @('amd64-compatible','EF7DD4DFD66A3C0F89325B6A69A946CA0962F5419C2E35DF70D64647CDE5DC6A') }
                'ARM64' { @('arm64','1C97CA17A867BAD9A5052CB3A3E2773C7AE6DA814ACB662C6047549ED7C243D2') }
                'x86' { @('386','0B1C077A61C8580AE5D679F48FF8366B8BFDDD8862DFBDC9319B86CCCE816527') }
                default { throw "Unsupported Windows architecture: $architecture" }
            }
            $url = 'https://github.com/MetaCubeX/mihomo/releases/download/v1.19.35/mihomo-windows-' + $asset[0] + '-v1.19.35.zip'
            $MihomoPath = (Get-VerifiedTool $url $asset[1] '^mihomo(?:-[a-zA-Z0-9.-]+)?\.exe$' 'mihomo').Path
        }
        $null = Resolve-Path -LiteralPath $MihomoPath

        if ($apply) {
            $null = New-Item -ItemType Directory -Path $settingsDir -Force
            & $MihomoPath -t -d $settingsDir -f (Join-Path $PSScriptRoot 'gemini-relay.yaml')
            if ($LASTEXITCODE -ne 0) { throw 'Mihomo could not validate the Gemini relay configuration.' }
            $tool = Get-VerifiedTool 'https://www.netdetour.com/download/npsxutil11u.zip' `
                '2760ED5475DB9A1E1EE8A1CF67502809420F2DAC9B7927BDE10FA5F77BB9486C' '^npsxutil\.exe$' 'npsxutil'
            $stagedProfile = Join-Path $settingsDir 'profile.pending.npsx'
            $profile = New-GeminiProfile -Executables $executables
            $profile.Save($stagedProfile)
            $toolLock = [IO.File]::Open($tool.Path, 'Open', 'Read', 'Read')
            try {
                if ((Get-FileFingerprint $tool.Path) -ne $tool.Sha256) { throw 'NetDetour configuration tool changed before execution.' }
                if ((Get-FileFingerprint $livePath) -ne $liveHash) { throw 'NetDetour settings changed during setup. Run the launcher again.' }
                Write-Host 'Applying Gemini-only NetDetour rules. Windows may request administrator permission.'
                & $tool.Path ApplySettings $stagedProfile
                if ($LASTEXITCODE -ne 0) {
                    if ((Get-FileFingerprint $livePath) -ne $liveHash) { throw 'NetDetour changed its settings during the failed import.' }
                    $process = Start-Process -FilePath $tool.Path -ArgumentList ('ApplySettings "' + $stagedProfile + '"') `
                        -Verb RunAs -WindowStyle Hidden -Wait -PassThru
                    if ($process.ExitCode -ne 0) { throw "NetDetour rejected the Gemini rules (exit $($process.ExitCode))." }
                }
            } finally { $toolLock.Dispose() }

            $installedHash = Get-FileFingerprint $livePath
            if (-not $installedHash) { throw 'NetDetour did not create its active configuration.' }
            Move-Item -LiteralPath $stagedProfile -Destination $profilePath -Force
            $record = @{ LiveSha256 = $installedHash; ProfileSha256 = (Get-FileFingerprint $profilePath) }
            [IO.File]::WriteAllText($statePath + '.tmp', ($record | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
            Move-Item -LiteralPath ($statePath + '.tmp') -Destination $statePath -Force
        }
    } finally {
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }

    if ($apply) {
        try {
            $desktop = [Environment]::GetFolderPath('Desktop')
            $entry = Join-Path $AgentRoot 'Gemini-Proxy.exe'
            if ($desktop -and (Test-Path -LiteralPath $entry -PathType Leaf)) {
                $loginLink = Join-Path $desktop 'Gemini Login (Proxy).lnk'
                if (-not (Test-Path -LiteralPath $loginLink)) {
                    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($loginLink)
                    $shortcut.TargetPath = $entry
                    $shortcut.Arguments = '-NetDetour -LoginBrowser'
                    $shortcut.WorkingDirectory = $PSScriptRoot
                    $shortcut.IconLocation = $entry + ',0'
                    $shortcut.Save()
                }
            }
        } catch {
            Write-Host 'Run Gemini-Proxy.exe -LoginBrowser to open the isolated sign-in browser.'
        }
    }

    & (Join-Path $PSScriptRoot 'launch-gemini-netdetour.ps1') -MihomoPath $MihomoPath -NetDetourProfile $profilePath -LoginBrowser:$LoginBrowser
    exit $LASTEXITCODE
} catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    exit 5
}
