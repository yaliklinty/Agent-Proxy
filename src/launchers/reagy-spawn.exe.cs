using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

internal static class ReagySpawn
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
    private static extern bool GetExitCodeProcess(IntPtr hProcess, out uint lpExitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    private const uint CREATE_NO_WINDOW = 0x08000000;
    private const uint CREATE_NEW_PROCESS_GROUP = 0x00000200;
    private const uint CREATE_UNICODE_ENVIRONMENT = 0x00000400;
    private const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;
    private const uint WAIT_OBJECT_0 = 0x00000000;

    private static string DecodeLine(string b64)
    {
        if (string.IsNullOrEmpty(b64)) { return string.Empty; }
        return Encoding.UTF8.GetString(Convert.FromBase64String(b64));
    }

    private static int Main(string[] args)
    {
        if (args.Length != 1 || !File.Exists(args[0])) { return 2; }

        string[] lines = File.ReadAllLines(args[0], Encoding.UTF8);
        if (lines.Length < 4) { return 2; }

        string statusFile = DecodeLine(lines[0]);
        string targetExe = DecodeLine(lines[1]);
        string workDir = DecodeLine(lines[2]);
        string argumentString = DecodeLine(lines[3]);

        string cmdLine = "\"" + targetExe + "\"";
        if (!string.IsNullOrEmpty(argumentString))
        {
            cmdLine += " " + argumentString;
        }

        STARTUPINFO si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        PROCESS_INFORMATION pi;

        uint baseFlags = CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT;
        StringBuilder cmdBuilder = new StringBuilder(cmdLine);
        bool ok = CreateProcessW(
            targetExe,
            cmdBuilder,
            IntPtr.Zero,
            IntPtr.Zero,
            false,
            baseFlags | CREATE_BREAKAWAY_FROM_JOB,
            IntPtr.Zero,
            workDir,
            ref si,
            out pi);

        if (!ok && Marshal.GetLastWin32Error() == 5)
        {
            cmdBuilder = new StringBuilder(cmdLine);
            ok = CreateProcessW(
                targetExe,
                cmdBuilder,
                IntPtr.Zero,
                IntPtr.Zero,
                false,
                baseFlags,
                IntPtr.Zero,
                workDir,
                ref si,
                out pi);
        }

        if (!ok)
        {
            int err = Marshal.GetLastWin32Error();
            string msg = new Win32Exception(err).Message.Replace('\r', ' ').Replace('\n', ' ');
            File.WriteAllText(statusFile, "0|1|" + err + "|" + msg, new UTF8Encoding(false));
            return 1;
        }

        try
        {
            uint wait = WaitForSingleObject(pi.hProcess, 1000);
            if (wait == WAIT_OBJECT_0)
            {
                uint exitCode;
                if (!GetExitCodeProcess(pi.hProcess, out exitCode)) { exitCode = 0; }
                File.WriteAllText(statusFile, pi.dwProcessId + "|1|" + unchecked((int)exitCode) + "|", new UTF8Encoding(false));
            }
            else
            {
                File.WriteAllText(statusFile, pi.dwProcessId + "|0|0|", new UTF8Encoding(false));
            }
        }
        finally
        {
            if (pi.hThread != IntPtr.Zero) { CloseHandle(pi.hThread); }
            if (pi.hProcess != IntPtr.Zero) { CloseHandle(pi.hProcess); }
        }
        return 0;
    }
}
