[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$MihomoPath,
    [Parameter(Mandatory)][string]$NetDetourProfile,
    [switch]$DryRun,
    [switch]$LoginBrowser,
    [string[]]$TargetArgs = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'reagy-targets.ps1')
. (Join-Path $PSScriptRoot 'gemini-relay-core.ps1')

try {
    foreach ($name in @('ndetourd', 'ndtwfp')) {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $service -or $service.Status -ne 'Running') { throw "NetDetour service or WFP driver is stopped: $name" }
    }

    $geminiPath = Find-TargetExecutable -TargetName Gemini
    if (-not $geminiPath) { throw 'Gemini for Windows was not found.' }
    $profile = [xml](Get-Content -LiteralPath $NetDetourProfile -Raw)
    $rule = @($profile.NPSX.rules.rule | Where-Object { $_.name -eq 'Gemini TCP' -and $_.isDisabled -ne 'true' })
    if ($rule.Count -ne 1 -or $geminiPath -notin @($rule[0].programs.program.value)) {
        throw 'The NetDetour rule needs to be updated for this Gemini installation.'
    }
    $mihomo = (Resolve-Path -LiteralPath $MihomoPath).Path
    $config = Join-Path $PSScriptRoot 'gemini-relay.yaml'
    $port = 17897
    if ($DryRun) {
        Write-Host "Gemini: $geminiPath"
        Write-Host "NetDetour profile: $NetDetourProfile"
        Write-Host "Relay: 127.0.0.1:$port with Clash Verge 7897 and the backup proxy 12450"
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
                (-not (Test-Path -LiteralPath $runningConfig -PathType Leaf)) -or
                [IO.File]::ReadAllText($runningConfig) -cne [IO.File]::ReadAllText($config)) {
                throw "Port $port already belongs to another listener."
            }
            if ($relay.ExecutablePath -ine $relayExe) {
                Write-Warning 'Legacy Gemini relay detected. Sign out and back in to switch to the isolated relay.'
            }
        } else {
            Install-GeminiRelayCore -Source $mihomo -Destination $relayExe
            $relayArgs = '-d "' + $runtimeDir + '" -f "' + $config + '"'
            $null = Start-Process -FilePath $relayExe -ArgumentList $relayArgs -WindowStyle Hidden -PassThru `
                -RedirectStandardOutput (Join-Path $runtimeDir 'relay.log') `
                -RedirectStandardError (Join-Path $runtimeDir 'relay-error.log')
        }

        $curl = (Get-Command curl.exe -CommandType Application -ErrorAction Stop).Source
        $ready = $false
        for ($attempt = 0; $attempt -lt 8; $attempt++) {
            $code = & $curl --proxy "socks5h://127.0.0.1:$port" --noproxy '__reagy_force_proxy__' --connect-timeout 2 --max-time 4 --silent --output NUL --write-out '%{http_code}' 'https://www.gstatic.com/generate_204'
            if ($LASTEXITCODE -eq 0 -and $code -eq '204') { $ready = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) { throw 'Gemini relay cannot reach Google. Start Clash Verge or the backup proxy in local proxy mode.' }
    } finally {
        if ($locked) { $startLock.ReleaseMutex() }
        $startLock.Dispose()
    }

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
        if ($TargetArgs.Count -gt 0) { throw 'The Gemini NetDetour entry starts Gemini with its standard arguments.' }
        Start-Process -FilePath $geminiPath -WorkingDirectory (Split-Path -Parent $geminiPath)
    }
    exit 0
} catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    exit 5
}
