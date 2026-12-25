[CmdletBinding()]
param([string[]]$Apps = @('magpie.exe','magpie-bun.exe'), [switch]$Remove, [switch]$Apply)
$ErrorActionPreference = 'Stop'
$file = Join-Path $env:ProgramFiles 'ProxiFyre\app-config.json'
$original = [IO.File]::ReadAllText($file)
$config = $original | ConvertFrom-Json
$rules = @($config.proxies | Where-Object { $_.id -notlike 'agent-proxy-auto-gateways*' -and $_.socks5ProxyEndpoint -eq '127.0.0.1:17897' -and $_.enabled -ne $false -and 'TCP' -in $_.supportedProtocols -and 'UDP' -in $_.supportedProtocols })
if ($rules.Count -ne 1) { throw 'Expected one active TCP/UDP relay rule on 17897.' }
$rule = $rules[0]
foreach ($name in $Apps) {
    if ($name -notmatch '^[a-z0-9][a-z0-9_. -]+\.exe$' -or $name -match '^(gemini.*|.*mihomo.*|reagy-.*|proxifyre|node|bun|pythonw?|cmd|powershell|pwsh|svchost|javaw?)\.exe$') { throw "Use a dedicated gateway executable name: $name" }
    if (@($config.proxies | Where-Object { $_ -ne $rule -and $name -in $_.appNames }).Count -or $name -in $config.excludes) { throw "Conflicting rule for $name" }
}
$before = $rule.appNames -join '|'
if ($Remove) { $rule.appNames = @($rule.appNames | Where-Object { $_ -notin $Apps }) }
else { foreach ($name in $Apps) { if ($name -notin $rule.appNames) { $rule.appNames += $name } } }
if (!$rule.appNames.Count) { throw 'Cannot empty the proxy rule.' }
Write-Host "127.0.0.1:17897 TCP/UDP -> $($rule.appNames -join ', ')"
if (!$Apply -or $before -eq ($rule.appNames -join '|')) { return }
if (!$Remove -and !(Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 17897 -State Listen -ErrorAction SilentlyContinue)) { throw 'Start launch-gemini-relay.ps1 -RelayOnly first.' }
if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'Start ProxiFyreService first.' }
$backup = $file + '.' + (Get-Date -Format yyyyMMddHHmmssfff) + '.bak'
if ([IO.File]::ReadAllText($file) -cne $original) { throw 'Configuration changed. Retry.' }
[IO.File]::Copy($file,$backup)
Write-Host "Backup: $backup"
try {
    [IO.File]::WriteAllText($file,($config | ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
    Restart-Service ProxiFyreService
    Start-Sleep -Seconds 2
    if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'Service failed to start.' }
} catch {
    [IO.File]::Copy($backup,$file,$true)
    Restart-Service ProxiFyreService
    throw
}
