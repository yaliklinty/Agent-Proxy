[CmdletBinding()]
param()

# Proves that the launcher's per-process proxy env actually reaches Grok Build:
# start a local CONNECT-recording listener, launch grok through launch-grokbuild.ps1
# with a dummy API key, and check that grok opens a tunnel to api.x.ai through it.
# No real internet access is needed; the listener never answers.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$nl = [Environment]::NewLine

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

$grok = Get-Command grok -ErrorAction SilentlyContinue
if (-not $grok) {
    Write-Host 'SKIP: Grok-Proxy-Test needs grok.exe on PATH.'
    exit 0
}

$tag = [guid]::NewGuid().ToString('N').Substring(0, 8)
$log = Join-Path $env:TEMP ("reagy-grok-proxy-$tag.log")
$stopFile = Join-Path $env:TEMP ("reagy-grok-stop-$tag")

$probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$probe.Start()
$port = $probe.LocalEndpoint.Port
$probe.Stop()

$job = Start-Job -ArgumentList $port, $log, $stopFile -ScriptBlock {
    param($PortNumber, $LogFile, $StopFile)
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $PortNumber)
    $listener.Start()
    try {
        while (-not (Test-Path -LiteralPath $StopFile)) {
            if (-not $listener.Pending()) { Start-Sleep -Milliseconds 50; continue }
            $client = $listener.AcceptTcpClient()
            try {
                $stream = $client.GetStream()
                $stream.ReadTimeout = 1200
                $buffer = New-Object byte[] 4096
                $read = 0
                try { $read = $stream.Read($buffer, 0, $buffer.Length) } catch { }
                $line = ([Text.Encoding]::ASCII.GetString($buffer, 0, $read) -split [char]10)[0].Trim()
                if ($line) { Add-Content -LiteralPath $LogFile -Value $line }
            } catch { } finally { $client.Close() }
        }
    } finally {
        $listener.Stop()
    }
}

Start-Sleep -Milliseconds 500
$proxyUrl = "http://127.0.0.1:$port"
$outFile = Join-Path $env:TEMP ("reagy-grok-out-$tag.txt")
$errFile = Join-Path $env:TEMP ("reagy-grok-err-$tag.txt")
$launcher = $null

try {
    $oldKey = [Environment]::GetEnvironmentVariable('XAI_API_KEY', 'Process')
    [Environment]::SetEnvironmentVariable('XAI_API_KEY', 'xai-dummy-key-for-proxy-test', 'Process')
    try {
        $launcher = Start-Process -FilePath 'powershell.exe' -PassThru -WindowStyle Hidden -RedirectStandardOutput $outFile -RedirectStandardError $errFile -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root 'launch-grokbuild.ps1'),
            '-ReagyProxyUrl', $proxyUrl, '-ReagyNoProbe', '-p', '"say hi"')

        $deadline = (Get-Date).AddSeconds(15)
        $seen = $false
        while ((Get-Date) -lt $deadline) {
            if (Test-Path -LiteralPath $log) {
                if (Select-String -LiteralPath $log -Pattern 'CONNECT' -Quiet -ErrorAction SilentlyContinue) { $seen = $true; break }
            }
            Start-Sleep -Milliseconds 300
        }

        Assert-True $seen 'grok did not open any tunnel through the injected proxy (HTTP(S)_PROXY not honoured?).'
        $lines = Get-Content -LiteralPath $log
        $tunnel = @($lines | Where-Object { $_ -match 'CONNECT ' })
        Write-Host ("observed tunnel: " + ($tunnel | Select-Object -First 1))
        Assert-True (($tunnel -join $nl) -match 'CONNECT\s+(api\.x\.ai|cli-chat-proxy\.grok\.com|accounts\.x\.ai)') 'grok used a proxy but not for an xAI endpoint.'
        Write-Host 'PASS: grok reaches the injected proxy (CONNECT to api.x.ai)'
    } finally {
        [Environment]::SetEnvironmentVariable('XAI_API_KEY', $oldKey, 'Process')
    }
} finally {
    if ($launcher -and !$launcher.HasExited) {
        Get-CimInstance Win32_Process -Filter "Name='grok.exe' AND ParentProcessId=$($launcher.Id)" |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        if (!$launcher.WaitForExit(3000)) { $launcher.Kill() }
    }
    Remove-Item -LiteralPath $outFile, $errFile, $log -Force -ErrorAction SilentlyContinue
    New-Item -ItemType File -Path $stopFile -Force | Out-Null
    Wait-Job $job -Timeout 5 | Out-Null
    Remove-Job $job -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $stopFile -Force -ErrorAction SilentlyContinue
}
