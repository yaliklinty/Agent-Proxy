using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
using System.Reflection;

[assembly: AssemblyVersion("1.1.0.0")]
internal static class ManagerEntry {
    [STAThread]
    static int Main() {
        try {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            string script = Path.Combine(root, "manager.ps1");
            if (!File.Exists(script)) script = Path.Combine(root, "runtime", "manager.ps1");
            if (!File.Exists(script)) throw new FileNotFoundException("Missing manager.ps1. Extract the complete package.");
            var info = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                "-NoProfile -STA -ExecutionPolicy Bypass -File \"" + script + "\"");
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.WorkingDirectory = root;
            using (var p = Process.Start(info)) {
                p.WaitForExit();
                if (p.ExitCode != 0) throw new Exception("Manager startup failed. Run manager.ps1 in Windows PowerShell for details.");
            }
            return 0;
        } catch (Exception e) {
            MessageBox.Show(e.Message, "Agent-Proxy", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
