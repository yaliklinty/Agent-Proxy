using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;

internal static class ProxyEntry
{
    internal static int Run(string scriptName, string[] args)
    {
        string dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        string script = Path.Combine(dir, scriptName);
        if (!File.Exists(script)) script = Path.Combine(dir, "runtime", scriptName);
        if (!File.Exists(script))
        {
            Console.Error.WriteLine("Missing launcher script: " + script);
            if (!Console.IsInputRedirected && !Console.IsOutputRedirected) { Pause(); }
            return 2;
        }

        StringBuilder argLine = new StringBuilder();
        argLine.Append("-NoProfile -ExecutionPolicy Bypass -File \"").Append(script).Append("\"");
        foreach (string a in args)
        {
            argLine.Append(' ').Append(Quote(a));
        }

        string powershell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        ProcessStartInfo psi = new ProcessStartInfo(powershell, argLine.ToString());
        // Preserve caller's current working directory for CLI targets; GUI targets
        // set their own WorkingDirectory inside launch-proxy.ps1.
        psi.UseShellExecute = false;

        using (Process p = Process.Start(psi))
        {
            p.WaitForExit();
            int code = p.ExitCode;
            if (code != 0 && !Console.IsInputRedirected && !Console.IsOutputRedirected)
            {
                Pause();
            }
            return code;
        }
    }

    private static string Quote(string s)
    {
        if (s == null) { return "\"\""; }
        if (s.Length == 0) { return "\"\""; }
        if (s.IndexOfAny(new char[] { ' ', '\t', '"', '\n', '\v' }) < 0) { return s; }

        StringBuilder sb = new StringBuilder("\"");
        int backslashes = 0;
        foreach (char c in s)
        {
            if (c == '\\') { backslashes++; continue; }
            if (c == '"')
            {
                sb.Append('\\', backslashes * 2 + 1);
                sb.Append('"');
                backslashes = 0;
                continue;
            }
            if (backslashes > 0) { sb.Append('\\', backslashes); backslashes = 0; }
            sb.Append(c);
        }
        if (backslashes > 0) { sb.Append('\\', backslashes * 2); }
        sb.Append('"');
        return sb.ToString();
    }

    private static void Pause()
    {
        Console.Error.WriteLine();
        Console.Error.WriteLine("Press any key to continue . . .");
        try { Console.ReadKey(true); } catch { }
    }
}
