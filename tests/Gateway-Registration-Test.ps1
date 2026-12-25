$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\gateway-discovery.ps1"
. "$PSScriptRoot\..\relay-process.ps1"
$original = $env:LOCALAPPDATA
$root = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null = New-Item -ItemType Directory -Path $root
try {
    $env:LOCALAPPDATA = $root
    $exe = Join-Path $root 'Example Gateway.exe'
    $ruleFile = Join-Path $root 'rules.json'
    [IO.File]::WriteAllText($exe,'fixture only')
    $endpoint = [uri]'http://localhost:9137/custom/v1'
    $id = 'agent-proxy-auto-gateways-claudecode'
    $plan = [pscustomobject]@{Listener=$exe;Paths=@($exe);Endpoint=$endpoint;RuleId=$id}
    $rule = @{id=$id;enabled=$true;appNames=@($exe);socks5ProxyEndpoint='127.0.0.1:17897'}
    function Write-TestRule { [IO.File]::WriteAllText($ruleFile,(@{proxies=@($rule)} | ConvertTo-Json -Depth 6)) }
    function Get-NetTCPConnection { [pscustomobject]@{OwningProcess=1234} }
    function Get-CimInstance { [pscustomobject]@{ExecutablePath=$exe;CommandLine=$line;SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId} }
    Write-TestRule
    $line = '"' + $exe + '"'
    Save-GatewayRegistration $plan
    if ((Get-RegisteredGateway $endpoint ClaudeCode $ruleFile) -ne $exe) { throw 'Custom gateway lookup failed' }
    if (Get-RegisteredGateway $endpoint GrokBuild $ruleFile) { throw 'Wrong client' }
    foreach ($url in 'http://localhost:9137/other','http://localhost:8137/custom/v1','http://example.org:9137/custom/v1') {
        if (Get-RegisteredGateway $url ClaudeCode $ruleFile) { throw 'Endpoint mismatch' }
    }
    $rule.enabled=$false
    Write-TestRule
    if (Get-RegisteredGateway $endpoint ClaudeCode $ruleFile) { throw 'Disabled rule' }
    $rule.enabled=$true
    Write-TestRule
    [IO.File]::WriteAllText($exe,'different')
    if (Get-RegisteredGateway $endpoint ClaudeCode $ruleFile) { throw 'Changed executable' }
    $line += ' --config private-example'
    Save-GatewayRegistration $plan
    if (Get-RegisteredGateway $endpoint ClaudeCode $ruleFile) { throw 'Arguments replayed' }
    $file = Get-GatewayRecordPath $endpoint $id
    if ([IO.File]::ReadAllText($file) -match 'private-example|localhost') { throw 'Private arguments or endpoint persisted' }
    'Gateway registration tests passed'
} finally {
    $env:LOCALAPPDATA=$original
    if ((Split-Path $root) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and (Split-Path $root -Leaf) -match '^[a-f0-9-]{36}$') {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
