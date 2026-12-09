[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$nl = [Environment]::NewLine
$tag = [guid]::NewGuid().ToString('N').Substring(0, 8)

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Stop-FakeProcess {
    param([string]$Path)
    if (-not $Path) { return }
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -eq $Path } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

$portProbe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$portProbe.Start()
$port = $portProbe.LocalEndpoint.Port
$portProbe.Stop()

$stopFile = Join-Path $env:TEMP ('reagy-restart-stop-' + $tag)
$proxyJob = Start-Job -ArgumentList $port, $stopFile -ScriptBlock {
    param($PortNumber, $StopFile)
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $PortNumber)
    $listener.Start()
    try {
        while (-not (Test-Path -LiteralPath $StopFile)) {
            if (-not $listener.Pending()) { Start-Sleep -Milliseconds 80; continue }
            $client = $listener.AcceptTcpClient()
            try { $client.Close() } catch { }
        }
    } finally {
        $listener.Stop()
    }
}

Start-Sleep -Milliseconds 500
$proxyUrl = "http://127.0.0.1:$port"
$fake = Join-Path $env:TEMP ("reagy-restart-$tag.exe")
Copy-Item $env:ComSpec $fake -Force
$outLog = Join-Path $env:TEMP ("reagy-restart-$tag.log")

try {
    $main = Start-Process -FilePath $fake -ArgumentList '/c', 'ping -n 60 127.0.0.1 >nul' -WindowStyle Hidden -PassThru
    Start-Sleep -Seconds 1.5
    $mainId = $main.Id
    $childIds = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$mainId" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessId)
    Assert-True ($childIds.Count -ge 1) "test setup failed: the fake target has no child process (main pid $mainId)"
    Write-Host "setup: main=$mainId children=$($childIds -join ',')"

    # No stdout redirection here: the restarted GUI child inherits the handle and a
    # redirected/piped stream would keep the call open until that child exits.
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-antigravity.ps1') -ProxyUrl $proxyUrl -NoProbe -TargetPath $fake -Restart -RestartTimeoutSec 2
    $launcherExit = $LASTEXITCODE
    Write-Host "launcher exit=$launcherExit"
    Assert-True ($launcherExit -eq 0) "launcher exited with code $launcherExit"

    Start-Sleep -Milliseconds 800
    Assert-True (-not (Get-Process -Id $mainId -ErrorAction SilentlyContinue)) 'old main process is still alive after -Restart'
    $aliveChildren = @($childIds | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
    Assert-True ($aliveChildren.Count -eq 0) "child process(es) survived -Restart: $($aliveChildren -join ',')"

    Write-Host 'PASS: -Restart closes the whole target process tree (main + children)'
} finally {
    Stop-FakeProcess $fake
    Get-Process -Name PING -ErrorAction SilentlyContinue | Where-Object { $_.StartTime -gt (Get-Date).AddMinutes(-3) } | Stop-Process -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $fake -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $outLog -Force -ErrorAction SilentlyContinue
    New-Item -ItemType File -Path $stopFile -Force | Out-Null
    Wait-Job $proxyJob -Timeout 5 | Out-Null
    Remove-Job $proxyJob -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $stopFile -Force -ErrorAction SilentlyContinue
}
