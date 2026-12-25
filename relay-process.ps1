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

function Start-ManagedMagpie([string]$Exe,[uri]$Endpoint) {
    $gate = [Threading.Mutex]::new($false,'Local\AgentProxy-Magpie-Start')
    $held = $false
    try {
        try { $held = $gate.WaitOne(30000) } catch [Threading.AbandonedMutexException] { $held = $true }
        if (!$held) { throw 'Magpie startup is already in progress.' }
        if (Get-NetTCPConnection -State Listen -LocalPort $Endpoint.Port -ErrorAction SilentlyContinue) { return }
        if (!(Get-Process magpie -ErrorAction SilentlyContinue)) {
            & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\launch-gemini-relay.ps1" -RelayOnly
            if ($LASTEXITCODE) { throw 'Cannot start the Magpie relay.' }
            $info = New-RelayProcess $Exe
            $info.Arguments = 'tray'
            $null = [Diagnostics.Process]::Start($info)
        }
        for ($i=0; $i -lt 20; $i++) {
            if (Test-GatewayApi $Endpoint) { return }
            Start-Sleep -Milliseconds 400
        }
        throw 'Magpie did not expose a model API on port 3425.'
    } finally {
        if ($held) { $gate.ReleaseMutex() }
        $gate.Dispose()
    }
}
