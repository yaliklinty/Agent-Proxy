[CmdletBinding()]
param(
    [switch]$RelayOnly,
    [switch]$Restart,
    [switch]$NoRestart,
    [ValidateRange(1,120)][int]$RestartTimeoutSec = 10,
    [switch]$GenericProbe,
    [string]$MihomoPath,
    [string]$NetDetourProfile,
    [switch]$DryRun,
    [switch]$LoginBrowser,
    [string[]]$TargetArgs = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'reagy-targets.ps1')
. (Join-Path $PSScriptRoot 'gemini-relay-core.ps1')

. "$PSScriptRoot\agent-settings.ps1"
try {
    $settings = Get-AgentSettings
    $expectedConfig = Get-RelayConfigText $settings
    if (-not $RelayOnly) {
        $geminiPath = Find-TargetExecutable -TargetName Gemini
        if (-not $geminiPath) { throw 'Gemini for Windows was not found.' }
    }
    if (-not $MihomoPath) { $MihomoPath = Find-Mihomo }
    if (-not $MihomoPath) { $MihomoPath = Join-Path $env:LOCALAPPDATA 'reagy\gemini-relay\reagy-gemini-relay.exe' }
    if (-not $NetDetourProfile -and -not $RelayOnly) {
        $null = Get-Service ProxiFyreService
        if (-not $DryRun) { & (Join-Path $PSScriptRoot 'setup-gemini-proxifyre.ps1') }
    }
    $mihomo = (Resolve-Path -LiteralPath $MihomoPath).Path
    $config = Join-Path $PSScriptRoot 'gemini-relay.yaml'
    $port = 17897
    if ($DryRun) {
        Write-Host "Gemini: $geminiPath"
        if ($NetDetourProfile) { Write-Host "NetDetour profile: $NetDetourProfile" } else { Write-Host "ProxiFyre: Gemini TCP/UDP" }
        Write-Host "Relay: 127.0.0.1:$port with SOCKS5 $($settings.primary) / $($settings.backup)"
        if ($Restart) { Write-Host 'Restart: close the Gemini process tree after relay verification' }
        exit 0
    }

    $runtimeDir = Join-Path $env:LOCALAPPDATA 'reagy\gemini-relay'
    $null = New-Item -ItemType Directory -Path $runtimeDir -Force
    $startLock = [Threading.Mutex]::new($false, 'Local\reagy-gemini-relay-start')
    try {
        try { $locked = $startLock.WaitOne(15000) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw 'Timed out waiting for the Gemini relay to start.' }
        $relayExe = Join-Path $runtimeDir 'reagy-gemini-relay.exe'
        $listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($listener) {
            $relay = Get-CimInstance Win32_Process -Filter "ProcessId = $($listener.OwningProcess)"
            $pattern = '(?:^|\s)-d\s+"' + [regex]::Escape($runtimeDir) + '"\s+-f\s+"([^"]+)"(?:\s|$)'
            $runningArgs = [regex]::Match([string]$relay.CommandLine, $pattern, 'IgnoreCase')
            $runningConfig = $runningArgs.Groups[1].Value
            if ($listener.LocalAddress -ne '127.0.0.1' -or $relay.ExecutablePath -notin @($relayExe, $mihomo) -or -not $runningArgs.Success -or
                (-not (Test-Path -LiteralPath $runningConfig -PathType Leaf))) {
                throw "Port $port already belongs to another listener."
            }
            if ([IO.File]::ReadAllText($runningConfig) -cne $expectedConfig) {
                throw 'Relay settings changed. Sign out of Windows and back in before relaunching.'
            }
            if ($relay.ExecutablePath -ine $relayExe) {
                Write-Warning 'Legacy Gemini relay detected. Sign out and back in to switch to the isolated relay.'
            }
        } else {
            if ($settings.primary -ne 7897 -or $settings.backup -ne 12450) {
                $config = Join-Path $runtimeDir "upstream-$($settings.primary)-$($settings.backup).yaml"
                [IO.File]::WriteAllText($config,$expectedConfig,[Text.UTF8Encoding]::new($false))
            }
            Install-GeminiRelayCore -Source $mihomo -Destination $relayExe
            $relayArgs = '-d "' + $runtimeDir + '" -f "' + $config + '"'
            $null = Start-Process -FilePath $relayExe -ArgumentList $relayArgs -WindowStyle Hidden -PassThru `
                -RedirectStandardOutput (Join-Path $runtimeDir 'relay.log') `
                -RedirectStandardError (Join-Path $runtimeDir 'relay-error.log')
        }

        $curl = (Get-Command curl.exe -CommandType Application -ErrorAction Stop).Source
        $ready = $false
        $probe = if ($RelayOnly -and !$GenericProbe) { 'https://chatgpt.com/backend-api/codex/models' } else { 'https://www.gstatic.com/generate_204' }
        for ($attempt = 0; $attempt -lt 8; $attempt++) {
            $code = & $curl -q --proxy "socks5h://127.0.0.1:$port" --noproxy '__reagy_force_proxy__' --connect-timeout 2 --max-time 4 --silent --output NUL --write-out '%{http_code}' $probe
            if ($LASTEXITCODE -eq 0 -and ($code -eq '204' -or ($RelayOnly -and $code -in @('200','401')))) { $ready = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) { throw "Relay cannot reach $probe. Check local SOCKS5 ports $($settings.primary) and $($settings.backup)." }
    } finally {
        if ($locked) { $startLock.ReleaseMutex() }
        $startLock.Dispose()
    }

    if ($RelayOnly) { exit 0 }
    if ($LoginBrowser) {
        $browser = @(
            (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe')
            (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
            (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
            $(if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe' })
        ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
        if (-not $browser) { throw 'Google Chrome or Microsoft Edge is required for the isolated login browser.' }
        $browserProfile = Join-Path $runtimeDir ([IO.Path]::GetFileNameWithoutExtension($browser) + '-profile')
        Start-Process -FilePath $browser -ArgumentList ('--user-data-dir="' + $browserProfile + '" --proxy-server=http://127.0.0.1:' + $port)
    } else {
        if ($TargetArgs.Count -gt 0) { throw 'The Gemini relay entry starts Gemini with its standard arguments.' }
        if ($NetDetourProfile) {
            Start-Process -FilePath $geminiPath -WorkingDirectory (Split-Path -Parent $geminiPath)
        } else {
            . "$PSScriptRoot\relay-process.ps1"
            if ($Restart) {
                . "$PSScriptRoot\process-manager.ps1"
                function Write-Log([string]$Message) { Write-Host $Message }
                $Target = 'Gemini'
                Stop-TargetTree -ExecutablePath $geminiPath -TimeoutSec $RestartTimeoutSec
            } elseif (Get-Process Gemini -ErrorAction SilentlyContinue) {
                Write-Warning 'Existing Gemini processes retain their original network settings. Quit from the tray once to apply the new environment.'
            }
            $null = [Diagnostics.Process]::Start((New-RelayProcess $geminiPath))
        }
    }
    exit 0
} catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    exit 5
}
