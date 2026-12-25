param([switch]$Apply)
$ErrorActionPreference = 'Stop'
$file = Join-Path $env:ProgramFiles 'ProxiFyre\app-config.json'
$apps = @('Gemini.exe','GeminiConnector.exe','GeminiAppLauncher.exe','GeminiCrashpadHandler.exe')
$endpoint = '127.0.0.1:17897'
$service = Get-Service ProxiFyreService
if (Test-Path -LiteralPath $file) {
    $config = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    $rule = @($config.proxies | Where-Object { $_.socks5ProxyEndpoint -eq $endpoint -and $_.enabled -ne $false })[0]
    if (-not $rule -or 'TCP' -notin $rule.supportedProtocols -or 'UDP' -notin $rule.supportedProtocols -or
        @($apps | Where-Object { $_ -notin $rule.appNames }).Count) {
        throw "Existing ProxiFyre configuration preserved. Add TCP/UDP for $apps to $endpoint in ProxiFyre and restart its service."
    }
    if ($service.Status -eq 'Running') { return }
} elseif ($service.Status -ne 'Stopped') {
    throw 'ProxiFyre is active without a local config. Check the service configuration.'
}
if (-not $Apply) {
    $p = Start-Process "$PSHOME\powershell.exe" -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Apply')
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
    Start-Service ProxiFyreService
    Start-Sleep -Seconds 2
}
if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'ProxiFyre failed to start.' }
