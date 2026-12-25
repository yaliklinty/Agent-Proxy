# Keep DNS with the HTTP CONNECT proxy for clients that honor proxy variables.
# Never set user/machine variables or intercept DNS for unrelated applications.
function New-RelayProcess([string]$Path) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $Path
    $info.WorkingDirectory = Split-Path -Parent $Path
    $info.UseShellExecute = $false
    foreach ($key in 'HTTP_PROXY','HTTPS_PROXY','ALL_PROXY') {
        $info.EnvironmentVariables[$key] = 'http://127.0.0.1:17897'
    }
    $info.EnvironmentVariables['NO_PROXY'] = 'localhost,127.0.0.1,::1,127.0.0.0/8,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,.local'
    return $info
}
function Get-ManagedMagpie([uri]$Endpoint,[string]$Harness,[string]$RuleFile) {
    if (!$Endpoint -or $Endpoint.Port -ne 3425 -or !$Endpoint.IsLoopback -or
        $Harness -notin @('ChatGPT','CodexCli') -or
        $Endpoint.AbsolutePath.TrimEnd('/') -ne '/backend-api/codex') { return }
    if (!(Test-Path -LiteralPath $RuleFile -PathType Leaf)) { return }
    $config = [IO.File]::ReadAllText($RuleFile) | ConvertFrom-Json
    $paths = @($config.proxies | Where-Object {
        $_.id -eq 'agent-proxy-auto-gateways' -and $_.enabled -ne $false -and
        $_.socks5ProxyEndpoint -eq '127.0.0.1:17897'
    } | ForEach-Object { $_.appNames } | Where-Object {
        $_ -match '^[a-z]:\\.+\\magpie\.exe$' -and (Test-Path -LiteralPath $_ -PathType Leaf)
    } | Select-Object -Unique)
    if ($paths.Count -eq 1) { return $paths[0] }
}

function Get-GatewayRecordPath([uri]$Endpoint,[string]$RuleId) {
    if (!$Endpoint -or !$Endpoint.IsLoopback -or $Endpoint.UserInfo -or
        $Endpoint.Scheme -notin @('http','https') -or $RuleId -notmatch '^agent-proxy-auto-gateways(-[a-z]+)?$') { return }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes("$RuleId|$($Endpoint.AbsoluteUri)")
        $key = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')
        Join-Path $env:LOCALAPPDATA "reagy\gateways\$key.json"
    } finally { $sha.Dispose() }
}

function Save-GatewayRegistration($Plan) {
    $exe = $Plan.Listener
    if (!$exe -or $exe -notin $Plan.Paths -or !(Test-DedicatedGateway $exe)) { return }
    $file = Get-GatewayRecordPath $Plan.Endpoint $Plan.RuleId
    if (!$file) { return }
    $ownerIds = @(Get-NetTCPConnection -State Listen -LocalPort $Plan.Endpoint.Port -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty OwningProcess -Unique)
    if ($ownerIds.Count -ne 1) { return }
    $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($ownerIds[0])" -Property ExecutablePath,CommandLine,SessionId
    if ($owner.ExecutablePath -ne $exe -or $owner.SessionId -ne [Diagnostics.Process]::GetCurrentProcess().SessionId) { return }
    # Never store or replay command lines, credentials or service arguments.
    $plain = $owner.CommandLine -match '^\s*(?:"[^"]+"|\S+)\s*$'
    $magpie = [IO.Path]::GetFileName($exe) -eq 'magpie.exe' -and $owner.CommandLine -match '^\s*(?:"[^"]+"|\S+)\s+(tray|gui)\s*$'
    $record = @{ Path=$exe; Hash=(Get-FileHash -LiteralPath $exe).Hash; CanStart=($plain -or $magpie) }
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $file)
    [IO.File]::WriteAllText($file,($record | ConvertTo-Json -Compress))
}

function Get-RegisteredGateway([uri]$Endpoint,[string]$Harness,[string]$RuleFile) {
    $id = 'agent-proxy-auto-gateways'
    if ($Harness -notin @('ChatGPT','CodexCli')) { $id += '-' + $Harness.ToLowerInvariant() }
    $file = Get-GatewayRecordPath $Endpoint $id
    if (!$file -or !(Test-Path -LiteralPath $RuleFile -PathType Leaf)) { return }
    if (!(Test-Path -LiteralPath $file)) { return Get-ManagedMagpie $Endpoint $Harness $RuleFile }
    $record = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    $exe = $record.Path
    if ($record.CanStart -isnot [bool] -or !$record.CanStart -or !(Test-DedicatedGateway $exe)) { return }
    $config = [IO.File]::ReadAllText($RuleFile) | ConvertFrom-Json
    $rules = @($config.proxies | Where-Object { $_.id -eq $id })
    if ($rules.Count -ne 1 -or $rules[0].enabled -eq $false -or
        $rules[0].socks5ProxyEndpoint -ne '127.0.0.1:17897' -or $exe -notin $rules[0].appNames) { return }
    if ((Test-Path -LiteralPath $exe -PathType Leaf) -and (Get-FileHash -LiteralPath $exe).Hash -eq $record.Hash) { return $exe }
}

function Start-GatewayProxyService {
    $service = Get-Service ProxiFyreService -ErrorAction SilentlyContinue
    if (!$service) { throw 'ProxiFyre is missing. Run environment setup first.' }
    if ($service.Status -eq 'Running') { return }
    if ($service.StartType -eq 'Disabled') { throw 'ProxiFyreService is disabled. Check Windows Services.' }
    if ($service.Status -eq 'StopPending') { $service.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(15)) }
    if ($service.Status -eq 'Stopped') {
        Write-Host 'Starting ProxiFyreService. Windows may request administrator permission.'
        $p = Start-Process -FilePath "$env:SystemRoot\System32\sc.exe" -ArgumentList 'start ProxiFyreService' -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        if ($p.ExitCode -notin @(0,1056)) { throw "ProxiFyreService start failed (Windows error $($p.ExitCode)). Check NDISRD and app-config.json." }
    }
    $service.WaitForStatus('Running',[TimeSpan]::FromSeconds(20))
    Start-Sleep -Seconds 2
    if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'ProxiFyreService exited after startup. Check the ProxiFyre logs.' }
}

function Start-RegisteredGateway([string]$Exe,[uri]$Endpoint,[string]$Harness) {
    $gate = [Threading.Mutex]::new($false,"Local\AgentProxy-Gateway-$($Endpoint.Port)")
    $held = $false
    try {
        try { $held = $gate.WaitOne(30000) } catch [Threading.AbandonedMutexException] { $held = $true }
        if (!$held) { throw 'Gateway startup is already in progress.' }
        if (Get-NetTCPConnection -State Listen -LocalPort $Endpoint.Port -ErrorAction SilentlyContinue) { return }
        if (!(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($Exe)) -ErrorAction SilentlyContinue | Where-Object Path -eq $Exe)) {
            $info = New-RelayProcess $Exe
            if ([IO.Path]::GetFileName($Exe) -eq 'magpie.exe') { $info.Arguments = 'tray' }
            $null = [Diagnostics.Process]::Start($info)
        }
        for ($i=0; $i -lt 20; $i++) {
            if (Test-GatewayApi $Endpoint) { return }
            Start-Sleep -Milliseconds 400
        }
        throw "Gateway did not expose a model API on port $($Endpoint.Port)."
    } finally {
        if ($held) { $gate.ReleaseMutex() }
        $gate.Dispose()
    }
}
