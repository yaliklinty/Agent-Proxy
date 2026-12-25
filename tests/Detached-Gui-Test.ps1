[CmdletBinding()]
param()

# Verifies that GUI targets started through Antigravity-Proxy.exe or
# _cmd-legacy\Antigravity-Proxy.cmd inside an interactive cmd.exe window:
#   1) cannot AttachConsole(-1) to the cmd window (GetConsoleWindow() == 0)
#   2) survive closing the cmd.exe window (WM_CLOSE)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tag = [guid]::NewGuid().ToString('N').Substring(0, 8)

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

$portProbe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$portProbe.Start()
$port = $portProbe.LocalEndpoint.Port
$portProbe.Stop()

$stopFile = Join-Path $env:TEMP ("reagy-detach-stop-$tag")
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

Start-Sleep -Milliseconds 400
$proxyUrl = "http://127.0.0.1:$port"

$guiExe = Join-Path $env:TEMP ("reagy-detach-gui-$tag.exe")
$outFile = Join-Path $env:TEMP ("reagy-detach-out-$tag.txt")
$cmdPid = $null

$guiSource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

public static class DetachProbeGui
{
    [DllImport("kernel32.dll")]
    private static extern bool AttachConsole(int dwProcessId);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetConsoleWindow();

    public static void Main(string[] args)
    {
        bool attached = AttachConsole(-1);
        IntPtr hwnd = GetConsoleWindow();
        Process child = Process.Start(new ProcessStartInfo("cmd.exe", "/c ping -n 15 127.0.0.1 > nul")
        {
            UseShellExecute = false,
            CreateNoWindow = true
        });
        int pid = Process.GetCurrentProcess().Id;
        string outPath = args[args.Length - 1];
        File.WriteAllText(outPath, string.Format("pid={0}|attached={1}|hwnd={2}|child={3}", pid, attached, hwnd.ToInt64(), child.Id));
        Thread.Sleep(15000);
    }
}
'@

try {
    Add-Type -TypeDefinition $guiSource -OutputAssembly $guiExe -OutputType WindowsApplication

    foreach ($mode in @(
        @{ Name = 'Antigravity-Proxy.exe'; Entry = (Join-Path $root 'Antigravity-Proxy.exe') },
        @{ Name = '_cmd-legacy\Antigravity-Proxy.cmd'; Entry = (Join-Path $root '_cmd-legacy\Antigravity-Proxy.cmd') }
    )) {
        Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
        $cmdLine = '"{0}" -ProxyUrl {1} -NoProbe -TargetPath "{2}" "{3}"' -f $mode.Entry, $proxyUrl, $guiExe, $outFile
        $cmdProc = Start-Process -FilePath $env:ComSpec -WindowStyle Hidden -ArgumentList ('/k "' + $cmdLine + '"') -PassThru
        $cmdPid = $cmdProc.Id

        $deadline = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $deadline) {
            if (Test-Path -LiteralPath $outFile) { break }
            Start-Sleep -Milliseconds 150
        }
        Assert-True (Test-Path -LiteralPath $outFile) "$($mode.Name): GUI target did not start and write probe file."
        $info = (Get-Content -LiteralPath $outFile -Raw).Trim()
        Assert-True ($info -match 'attached=False') "$($mode.Name): GUI target attached to parent console! ($info)"
        Assert-True ($info -match 'hwnd=0') "$($mode.Name): GUI target got a console window! ($info)"
        Assert-True ($info -match 'pid=(\d+)') "$($mode.Name): missing pid in probe output ($info)"
        $guiPid = [int]$Matches[1]
        $childPid = 0
        if ($info -match 'child=(\d+)') { $childPid = [int]$Matches[1] }

        Start-Sleep -Milliseconds 1500
        Assert-True (-not $cmdProc.HasExited) "$($mode.Name): cmd /k window exited unexpectedly before CloseMainWindow."
        if ($cmdProc.MainWindowHandle -ne 0) {
            [void]$cmdProc.CloseMainWindow()
        } else {
            Stop-Process -Id $cmdProc.Id -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 1000
        Assert-True ($cmdProc.HasExited) "$($mode.Name): cmd window did not close."
        Assert-True ($null -ne (Get-Process -Id $guiPid -ErrorAction SilentlyContinue)) "$($mode.Name): GUI target died when cmd window was closed!"

        Stop-Process -Id $guiPid -Force -ErrorAction SilentlyContinue
        if ($childPid -gt 0) { Stop-Process -Id $childPid -Force -ErrorAction SilentlyContinue }
        Write-Host "PASS: $($mode.Name) detached GUI survives closing cmd window ($info)"
    }
} finally {
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -eq $guiExe } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($cmdPid) { Stop-Process -Id $cmdPid -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $guiExe, $outFile -Force -ErrorAction SilentlyContinue
    New-Item -ItemType File -Path $stopFile -Force | Out-Null
    Wait-Job $proxyJob -Timeout 5 | Out-Null
    Remove-Job $proxyJob -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $stopFile -Force -ErrorAction SilentlyContinue
}
