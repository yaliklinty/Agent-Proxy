[CmdletBinding()]
param([switch]$Apply,[switch]$MigrateMagpie,[string]$ActiveProvider,[string]$ActiveProfile,
    [ValidateSet('ChatGPT','CodexCli','ClaudeCode','ClaudeApp','GrokBuild','GrokApp','Antigravity','AgyCli')]
    [string]$Harness = 'CodexCli')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'gateway-discovery.ps1')
$endpoints = @{}
$ports = @(Get-HarnessGatewayPorts $Harness $endpoints $ActiveProfile $ActiveProvider)
$paths = @()
if ($ports.Count) {
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $ports -ErrorAction SilentlyContinue)
    if (!$listeners.Count) { return }
    $processes = Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,CreationDate,ExecutablePath
    $found = @(Find-GatewayPaths $ports $listeners $processes $endpoints)
    $paths = @($found | Sort-Object -Unique)
}
if (!$paths.Count) { return }
$file = Join-Path $env:ProgramFiles 'ProxiFyre\app-config.json'
$original = [IO.File]::ReadAllText($file)
$config = $original | ConvertFrom-Json
$before = $config | ConvertTo-Json -Depth 64 -Compress
$ruleId = 'agent-proxy-auto-gateways'
if ($Harness -notin @('ChatGPT','CodexCli')) { $ruleId += '-' + $Harness.ToLowerInvariant() }
Update-GatewayRules $config $paths -MigrateMagpie:$MigrateMagpie -Id $ruleId
$managed = @($config.proxies | Where-Object id -eq $ruleId | ForEach-Object { $_.appNames })
if (!$managed.Count) {
    $manual = @($config.proxies | Where-Object { $_.enabled -ne $false -and $_.socks5ProxyEndpoint -eq '127.0.0.1:17897' } | ForEach-Object { $_.appNames })
    if (!($paths | Where-Object { $_ -in $manual -or [IO.Path]::GetFileName($_) -in $manual })) { return }
}
$changed = ($config | ConvertTo-Json -Depth 64 -Compress) -cne $before
if ($Apply -and $changed) {
    if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'ProxiFyre service is stopped.' }
    if ($managed.Count -and !(Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 17897 -State Listen -ErrorAction SilentlyContinue)) { throw 'Relay unavailable.' }
    $check = @{}
    $null = Get-HarnessGatewayPorts $Harness $check $ActiveProfile $ActiveProvider
    if ([IO.File]::ReadAllText($file) -cne $original -or $check[$ports[0]] -ne $endpoints[$ports[0]]) { throw 'Configuration changed. Retry.' }
    $backup = $file + '.' + (Get-Date -Format yyyyMMddHHmmssfff) + '.bak'
    $temp = $file + '.' + [guid]::NewGuid() + '.tmp'
    [IO.File]::WriteAllText($temp,($config | ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
    [IO.File]::Replace($temp,$file,$backup)
    try {
        Restart-Service ProxiFyreService
        Start-Sleep -Seconds 2
        if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'Service failed to start.' }
    } catch {
        [IO.File]::Copy($backup,$file,$true)
        Restart-Service ProxiFyreService
        throw
    }
}
# Discovery returns the verified listener first, before any helper processes.
[pscustomobject]@{Changed=$changed; Paths=$managed; Ports=$ports; Listener=$found[0]; Endpoint=$endpoints[$ports[0]]; RuleId=$ruleId}
