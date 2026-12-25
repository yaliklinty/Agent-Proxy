function Initialize-DetachedLauncher {
    if ('ReagyNativeLauncher' -as [type]) { return }
    $code = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class ReagyNativeLauncher
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct STARTUPINFO
    {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX;
        public int dwY;
        public int dwXSize;
        public int dwYSize;
        public int dwXCountChars;
        public int dwYCountChars;
        public int dwFillAttribute;
        public int dwFlags;
        public short wShowWindow;
        public short cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput;
        public IntPtr hStdOutput;
        public IntPtr hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_INFORMATION
    {
        public IntPtr hProcess;
        public IntPtr hThread;
        public int dwProcessId;
        public int dwThreadId;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessW(
        string lpApplicationName,
        StringBuilder lpCommandLine,
        IntPtr lpProcessAttributes,
        IntPtr lpThreadAttributes,
        bool bInheritHandles,
        uint dwCreationFlags,
        IntPtr lpEnvironment,
        string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo,
        out PROCESS_INFORMATION lpProcessInformation);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetExitCodeProcess(IntPtr process, out uint code);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    private const uint DETACHED_PROCESS = 0x00000008;
    private const uint CREATE_NEW_PROCESS_GROUP = 0x00000200;
    private const uint CREATE_UNICODE_ENVIRONMENT = 0x00000400;
    private const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;

    public static int StartDetached(string exe, string args, string workDir, string[] envEntries, int waitMs)
    {
        return StartDetached(exe, args, workDir, envEntries, waitMs, exe);
    }

    public static int StartDetached(string exe, string args, string workDir, string[] envEntries, int waitMs, string argv0)
    {
        STARTUPINFO si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        PROCESS_INFORMATION pi;

        string cmdLine = "\"" + argv0 + "\"";
        if (!string.IsNullOrEmpty(args)) { cmdLine += " " + args; }

        IntPtr envPtr = IntPtr.Zero;
        if (envEntries != null && envEntries.Length > 0)
        {
            StringBuilder envSb = new StringBuilder();
            foreach (string entry in envEntries)
            {
                envSb.Append(entry).Append('\0');
            }
            envSb.Append('\0');
            byte[] bytes = Encoding.Unicode.GetBytes(envSb.ToString());
            envPtr = Marshal.AllocHGlobal(bytes.Length);
            Marshal.Copy(bytes, 0, envPtr, bytes.Length);
        }

        try
        {
            uint baseFlags = DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT;
            StringBuilder cmd = new StringBuilder(cmdLine);
            bool ok = CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, baseFlags | CREATE_BREAKAWAY_FROM_JOB, envPtr, workDir, ref si, out pi);
            if (!ok && Marshal.GetLastWin32Error() == 5)
            {
                cmd = new StringBuilder(cmdLine);
                ok = CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, baseFlags, envPtr, workDir, ref si, out pi);
            }
            if (!ok) { throw new Win32Exception(Marshal.GetLastWin32Error()); }

            try
            {
                if (waitMs > 0 && WaitForSingleObject(pi.hProcess, (uint)waitMs) == 0 && argv0 != exe)
                {
                    uint code;
                    if (!GetExitCodeProcess(pi.hProcess, out code)) { throw new Win32Exception(Marshal.GetLastWin32Error()); }
                    if (code != 0) { throw new InvalidOperationException("Target exited during startup with code " + code); }
                }
                return pi.dwProcessId;
            }
            finally
            {
                if (pi.hThread != IntPtr.Zero) { CloseHandle(pi.hThread); }
                if (pi.hProcess != IntPtr.Zero) { CloseHandle(pi.hProcess); }
            }
        }
        finally
        {
            if (envPtr != IntPtr.Zero) { Marshal.FreeHGlobal(envPtr); }
        }
    }
}
'@
    Add-Type -TypeDefinition $code
}

function Build-EnvironmentBlockEntries {
    param([hashtable]$EnvironmentMap)
    $merged = New-Object 'System.Collections.Generic.SortedDictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $procEnv = [Environment]::GetEnvironmentVariables('Process')
    foreach ($key in $procEnv.Keys) {
        $k = [string]$key
        if ($k -ieq 'ELECTRON_RUN_AS_NODE') { continue }
        $merged[$k] = [string]$procEnv[$key]
    }
    foreach ($key in ($EnvironmentMap.Keys | Sort-Object -CaseSensitive)) {
        $merged[[string]$key] = [string]$EnvironmentMap[$key]
    }
    $entries = New-Object System.Collections.Generic.List[string]
    foreach ($kvp in $merged.GetEnumerator()) {
        $entries.Add(('{0}={1}' -f $kvp.Key, $kvp.Value))
    }
    return $entries.ToArray()
}

function Test-ChatGPTPackageAlias {
    param([hashtable]$TargetInfo)
    return ($Target -eq 'ChatGPT' -and
        $TargetInfo.Path -match '\\WindowsApps\\OpenAI\.[^\\]+\\app\\ChatGPT\.exe$' -and
        $TargetInfo.LaunchPath -match '\\WindowsApps\\(?:[^\\]+\\)?chatgpt-desktop\.exe$')
}

function Start-GuiTarget {
    param(
        [hashtable]$TargetInfo,
        [hashtable]$Proxy,
        [hashtable]$EnvironmentMap
    )
    $launchPath = if ($TargetInfo.LaunchPath) { $TargetInfo.LaunchPath } else { $TargetInfo.Path }
    if ([IO.Path]::GetExtension($launchPath) -ine '.exe') {
        throw 'GUI targets must be an .exe. Use a CLI target for scripts and command shims.'
    }
    $useChromiumSwitch = Test-UsesChromiumProxySwitch
    if ($Proxy.Uri.UserInfo -and $useChromiumSwitch) {
        Write-Log 'WARNING: Chromium proxy arguments omit credentials; use an unauthenticated local proxy for GUI targets.'
    }

    $argList = @()
    if ($useChromiumSwitch) { $argList += ("--proxy-server={0}" -f $Proxy.SafeUrl) }
    foreach ($arg in $TargetArgs) { $argList += [string]$arg }
    $argumentString = ($argList | ForEach-Object { Quote-WindowsArgument $_ }) -join ' '
    $workDir = Split-Path -Parent $launchPath

    Initialize-DetachedLauncher
    $envEntries = Build-EnvironmentBlockEntries $EnvironmentMap

    # Resolve via the execution alias, but match the package activation command line.
    if (Test-ChatGPTPackageAlias $TargetInfo) {
        $packageDir = Split-Path -Parent $TargetInfo.Path
        $childId = [ReagyNativeLauncher]::StartDetached($launchPath, $argumentString, $packageDir, $envEntries, 1000, $TargetInfo.Path)
        Write-Log "Requested ChatGPT package launch pid=$childId"
        return
    }

    $tag = [guid]::NewGuid().ToString('N')
    $reqFile = Join-Path $env:TEMP ("reagy-spawn-$tag.req")
    $statusFile = Join-Path $env:TEMP ("reagy-spawn-$tag.res")
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    try {
        $lines = @(
            [Convert]::ToBase64String($utf8NoBom.GetBytes($statusFile)),
            [Convert]::ToBase64String($utf8NoBom.GetBytes($launchPath)),
            [Convert]::ToBase64String($utf8NoBom.GetBytes($workDir)),
            [Convert]::ToBase64String($utf8NoBom.GetBytes($argumentString))
        )
        [IO.File]::WriteAllLines($reqFile, $lines, $utf8NoBom)

        $spawner = Join-Path $PSScriptRoot 'bin\reagy-spawn.exe'
        if (Test-Path -LiteralPath $spawner -PathType Leaf) {
            $null = [ReagyNativeLauncher]::StartDetached($spawner, (Quote-WindowsArgument $reqFile), $PSScriptRoot, $envEntries, 15000)
        } else {
            # Fallback if bin\reagy-spawn.exe is absent: spawn a detached PowerShell
            # trampoline (no console window) so the GUI child cannot AttachConsole(-1)
            # to the caller's terminal.
            $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $helperScript = @'
$ErrorActionPreference = 'Stop'
$lines = [IO.File]::ReadAllLines('__REQ__', [Text.Encoding]::UTF8)
$dec = { param($b) if ($b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) } else { '' } }
$res = & $dec $lines[0]; $exe = & $dec $lines[1]; $wd = & $dec $lines[2]; $argStr = & $dec $lines[3]
$sp = @{ FilePath = $exe; WorkingDirectory = $wd; PassThru = $true }
if ($argStr) { $sp['ArgumentList'] = $argStr }
try {
    $p = Start-Process @sp
    if (-not $p) { [IO.File]::WriteAllText($res, '0|1|1|No process returned'); exit 0 }
    Start-Sleep -Milliseconds 1000
    if ($p.HasExited) { [IO.File]::WriteAllText($res, "$($p.Id)|1|$($p.ExitCode)|") }
    else { [IO.File]::WriteAllText($res, "$($p.Id)|0|0|") }
} catch {
    [IO.File]::WriteAllText($res, "0|1|1|$($_.Exception.Message)")
}
'@
            $helperScript = $helperScript.Replace('__REQ__', $reqFile.Replace("'", "''"))
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($helperScript))
            $null = [ReagyNativeLauncher]::StartDetached($psExe, "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $encoded", $PSScriptRoot, $envEntries, 15000)
        }

        if (-not (Test-Path -LiteralPath $statusFile -PathType Leaf)) {
            throw 'Detached launcher did not report startup status.'
        }
        $parts = ([IO.File]::ReadAllText($statusFile, $utf8NoBom)).Split('|', 4)
        $childPid = [int]$parts[0]
        $exited = ($parts[1] -eq '1')
        $code = [int]$parts[2]
        $errMsg = if ($parts.Length -ge 4) { $parts[3] } else { '' }

        if ($childPid -le 0) {
            if ($errMsg) { throw $errMsg }
            throw 'The operating system did not return a process object.'
        }
        if ($exited) {
            if ($code -ne 0) { throw "Target exited during startup with code $code." }
            Write-Log 'Target exited immediately with code 0; it may have handed off to an existing instance.'
        } else {
            Write-Log "Started $Target pid=$childPid"
        }
    } finally {
        Remove-Item -LiteralPath $reqFile, $statusFile -Force -ErrorAction SilentlyContinue
    }
}
