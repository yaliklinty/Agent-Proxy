param([switch]$Apply, [switch]$AutoStart)
$ErrorActionPreference = 'Stop'
$file = Join-Path $env:ProgramFiles 'ProxiFyre\app-config.json'
$apps = @('Gemini.exe','GeminiConnector.exe','GeminiAppLauncher.exe','GeminiCrashpadHandler.exe')
$endpoint = '127.0.0.1:17897'
$service = Get-Service ProxiFyreService
if ($service.StartType -eq 'Disabled') { throw 'ProxiFyreService is disabled. Enable it in services.msc before running setup.' }
if (Test-Path -LiteralPath $file) {
    $config = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    $rule = @($config.proxies | Where-Object { $_.socks5ProxyEndpoint -eq $endpoint -and $_.enabled -ne $false })[0]
    if (-not $rule -or 'TCP' -notin $rule.supportedProtocols -or 'UDP' -notin $rule.supportedProtocols -or
        @($apps | Where-Object { $_ -notin $rule.appNames }).Count) {
        throw "Existing ProxiFyre configuration preserved. Add TCP/UDP for $apps to $endpoint in ProxiFyre and restart its service."
    }
    if ($service.Status -eq 'Running' -and (!$AutoStart -or $service.StartType -eq 'Automatic')) { return }
} elseif ($service.Status -ne 'Stopped') {
    throw 'ProxiFyre is active without a local config. Check the service configuration.'
}
if (-not $Apply) {
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Apply'
    if ($AutoStart) { $arguments += ' -AutoStart' }
    $p = Start-Process "$PSHOME\powershell.exe" -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList $arguments
    if ($p.ExitCode -ne 0) { throw 'ProxiFyre setup failed. Check the NDISRD driver and ProxiFyre logs.' }
} else {
    if (-not (Test-Path -LiteralPath $file)) {
        $json = @{
            logLevel='Error'; bypassLan=$false; excludes=@()
            proxies=@(@{id='gemini'; appNames=$apps; socks5ProxyEndpoint=$endpoint
                supportedProtocols=@('TCP','UDP'); supportedAddressFamilies=@('IPv4','IPv6')})
            dns=@{mode='Direct'; proxyId='gemini'}
        } | ConvertTo-Json -Depth 6
        $stream = [IO.File]::Open($file,'CreateNew','Write','None')
        try {
            $bytes = [Text.Encoding]::UTF8.GetBytes($json)
            $stream.Write($bytes,0,$bytes.Length)
        } finally { $stream.Dispose() }
    }
    if ($service.Status -ne 'Running') {
        Start-Service ProxiFyreService
        Start-Sleep -Seconds 2
    }
    if ($AutoStart -and $service.StartType -ne 'Automatic' -and (Get-Service ProxiFyreService).Status -eq 'Running') {
        Set-Service -Name ProxiFyreService -StartupType Automatic
    }
}
if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'ProxiFyre failed to start.' }
if ($AutoStart -and (Get-Service ProxiFyreService).StartType -ne 'Automatic') { throw 'ProxiFyreService automatic startup was not applied.' }
