$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\gateway-discovery.ps1')
$lines = @(
 'openai_base_url = "http://127.0.0.1:3425/backend-api/codex"'
 '[projects.test]'
 'base_url = "http://localhost:7000"'
 '[model_providers.new]'
 'base_url = "http://[::1]:9123/v1" # test'
 '[model_providers.cloud]'
 'base_url = "https://example.com:8900"'
 '[model_providers.proxy]'
 'base_url = "http://localhost:17897"'
)
if (((Get-GatewayPorts $lines) -join ',') -ne '3425') { throw 'Inactive provider included' }
if (Get-GatewayPorts $lines[1..9]) { throw 'Official direct route' }
if (Get-GatewayPorts (@('model_provider="cloud"') + $lines)) { throw 'Remote provider' }
if (Get-GatewayPorts $lines -ActiveProvider proxy) { throw 'Relay loop' }
$profileLines = $lines + @('[profiles.work]','model_provider="new"')
$selection = Get-GatewaySelection @('-p','work')
if ((Get-GatewayPorts $profileLines @selection) -ne 9123) { throw 'Profile selection' }
$selection = Get-GatewaySelection @('--profile=work','-c','model_provider=cloud')
if (Get-GatewayPorts $profileLines @selection) { throw 'CLI provider override' }
$oldHome = $env:CODEX_HOME
$oldPrograms = $env:ProgramFiles
$dir = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ([guid]::NewGuid().ToString())))
try {
    $env:CODEX_HOME = $env:ProgramFiles = $dir.FullName
    $file = Join-Path $dir.FullName 'config.toml'
    $sync = Join-Path $PSScriptRoot '..\sync-gateway-proxifyre.ps1'
    function Get-NetTCPConnection { return }
    function Get-CimInstance { throw 'Unexpected process lookup' }
    function Get-Service { throw 'Unexpected ProxiFyre dependency' }
    Set-Content $file $lines
    if (& $sync -Apply) { throw 'Offline gateway' }
    function Get-NetTCPConnection { throw 'Unexpected listener lookup' }
    if (& $sync -ActiveProvider cloud -Apply) { throw 'Remote provider plan' }
    foreach ($target in 'ClaudeCode','ClaudeApp','GrokBuild','GrokApp','Antigravity','AgyCli') {
        $key = "REAGY_$($target.ToUpperInvariant())_GATEWAY_URL"
        $oldValue = [Environment]::GetEnvironmentVariable($key)
        try {
            [Environment]::SetEnvironmentVariable($key,'https://example.org/v1')
            if (& $sync -Harness $target -Apply) { throw "$target used a different client's configuration" }
            [Environment]::SetEnvironmentVariable($key,'http://localhost:6543/v1')
            if ((Get-HarnessGatewayPorts $target @{}) -ne 6543) { throw "$target local selection failed" }
        } finally { [Environment]::SetEnvironmentVariable($key,$oldValue) }
    }
    Set-Content $file $lines[1..9]
    if (& $sync -Apply) { throw 'Inactive local provider plan' }
    if (& $sync -Harness ChatGPT -Apply) { throw 'Inactive ChatGPT provider plan' }
} finally {
    $env:CODEX_HOME = $oldHome
    $env:ProgramFiles = $oldPrograms
    Remove-Item -LiteralPath $file
    $dir.Delete()
}
$listener = [pscustomobject]@{LocalPort=3425;LocalAddress='127.0.0.1';OwningProcess=123}
$root = [pscustomobject]@{ProcessId=123;ExecutablePath='D:\Tools\Example.exe';CreationDate=2}
$worker = [pscustomobject]@{ParentProcessId=123;ExecutablePath='D:\Tools\Example-worker.exe';CreationDate=3}
$other = [pscustomobject]@{ParentProcessId=123;ExecutablePath='D:\Tools\chrome.exe';CreationDate=3}
$paths = @(Find-GatewayPaths 3425 $listener @($root,$worker,$other))
if ($paths.Count -ne 2 -or $other.ExecutablePath -in $paths) { throw 'Child filtering' }
foreach ($exe in 'node','python3.12','bun','java','dotnet','wsl','verge-mihomo','chrome','pwsh','docker') {
    if (Test-DedicatedGateway "C:\Tools\$exe.exe") { throw $exe }
}
$config = [pscustomobject]@{proxies=@([pscustomobject]@{id='manual';appNames=@('Gemini.exe')});excludes=@('Example-worker.exe')}
Update-GatewayRules $config $paths
if ($config.proxies.Count -ne 2 -or $config.proxies[1].appNames.Count -ne 1) { throw 'Conflict filtering' }
$last = $config | ConvertTo-Json -Depth 12
Update-GatewayRules $config $paths
if (($config | ConvertTo-Json -Depth 12) -cne $last) { throw 'Idempotence' }
Update-GatewayRules $config @('D:\new\Other.exe')
if ($config.proxies[1].appNames[0] -ne 'D:\new\Other.exe') { throw 'Replacement' }
Update-GatewayRules $config @('D:\other\Gateway.exe') -Id 'agent-proxy-auto-gateways-claudecode'
$last = $config | ConvertTo-Json -Depth 12
Update-GatewayRules $config @('D:\new\Other.exe')
if (($config | ConvertTo-Json -Depth 12) -cne $last) { throw 'Cross-harness restart' }
Update-GatewayRules $config @() -Id 'agent-proxy-auto-gateways-claudecode'
Update-GatewayRules $config @()
if ($config.proxies.Count -ne 1 -or $config.proxies[0].appNames[0] -ne 'Gemini.exe') { throw 'Manual rule changed' }
function Test-GatewayApi { return $false }
if (@(Find-GatewayPaths 3425 $listener @($root) @{3425=[uri]'http://127.0.0.1:3425'} -WarningAction SilentlyContinue).Count) { throw 'Unrelated listener accepted' }
'Gateway tests passed'
