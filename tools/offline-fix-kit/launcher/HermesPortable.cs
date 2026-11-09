// HermesPortable.exe — dependency-free launcher stub for Hermes Desktop Offline.
// Reads config\hermes-portable.ini next to the install root, exports env, spawns app\Hermes.exe.
//
// The launcher is the only place that can guarantee a single Hermes home: a leftover
// HERMES_HOME in the user environment (for example one pointing at a test install)
// makes the desktop resolve a different gateway, and gateway bookkeeping left behind by
// a crashed or foreign-session gateway makes "gateway ensure" fail with the
// "Hermes couldn't start" banner. So before launching we pin the home, scrub stray
// hermes entries from PATH, and clear stale gateway state.
using System;
using System.IO;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;

class HermesPortable
{
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool ProcessIdToSessionId(int pid, out int sessionId);

    // Gateway bookkeeping that survives a crash and poisons discovery. The lock file
    // is held open by a live gateway, so removal is best-effort.
    static void ClearStaleState(string home)
    {
        string[] stale = { "gateway.pid", "gateway.lock", "gateway_state.json",
                          "gateway-starts.log", "active_profile" };
        foreach (var name in stale)
        {
            string path = Path.Combine(home, name);
            if (!File.Exists(path)) continue;
            try
            {
                File.Delete(path);
                Console.WriteLine("  cleared stale " + name);
            }
            catch (IOException)
            {
                Console.WriteLine("  could not clear " + name + " (a gateway still holds it)");
            }
        }
    }

    // Gateways living in a different Windows logon session (session 0, e.g. a boot-time
    // scheduled task) own the control pipe and are refused by this one.
    static int ForeignGatewayCount()
    {
        int own = -1;
        try { ProcessIdToSessionId((int)Process.GetCurrentProcess().Id, out own); } catch { }
        int found = 0;
        foreach (var p in Process.GetProcessesByName("python"))
        {
            try
            {
                int session;
                if (!ProcessIdToSessionId(p.Id, out session)) continue;
                if (session < 0 || session == own) continue;
                found++;
            }
            catch { }
        }
        return found;
    }

    // PATH is searched for bin\hermes.exe by the desktop; a stray install earlier on
    // PATH would hijack the backend.
    static string ScrubPath(string path)
    {
        if (string.IsNullOrEmpty(path)) return "";
        return string.Join(";", path.Split(';')
            .Where(seg => seg.Trim().Length > 0 && !seg.Trim().ToLower().Contains("hermes")));
    }

    static string Root()
    {
        string exe = Environment.GetCommandLineArgs()[0];
        string dir = Path.GetDirectoryName(Path.GetFullPath(exe));
        // launcher sits in <root>\launcher
        return Directory.Exists(Path.Combine(dir, "app")) ? dir : Path.GetDirectoryName(dir);
    }

    static void Main(string[] args)
    {
        string root = Root();
        string iniPath = Path.Combine(root, "config", "hermes-portable.ini");
        var ini = new System.Collections.Generic.Dictionary<string, string>();
        if (File.Exists(iniPath))
        {
            foreach (var raw in File.ReadAllLines(iniPath))
            {
                string line = raw.Trim();
                if (line == "" || line.StartsWith(";") || line.StartsWith("[")) continue;
                int eq = line.IndexOf('=');
                if (eq > 0) ini[line.Substring(0, eq).Trim()] = line.Substring(eq + 1).Trim();
            }
        }
        string Get(string k, string d) => ini.ContainsKey(k) ? ini[k] : d;

        string dataRoot  = Get("data_root", Path.Combine(root, "data"));
        string workRoot  = Get("work_root", Path.Combine(root, "work"));
        string cacheRoot = Get("cache_root", Path.Combine(root, "cache"));
        if (!Directory.Exists(dataRoot)) dataRoot = Path.Combine(root, "data");
        Directory.CreateDirectory(dataRoot);

        string appExe = null;
        foreach (var f in Directory.GetFiles(Path.Combine(root, "app"), "*.exe"))
        { appExe = f; break; }
        if (appExe == null)
        {
            Console.WriteLine("ERROR: no *.exe found under " + Path.Combine(root, "app"));
            Console.WriteLine("Run setup.ps1 first.");
            Environment.Exit(1);
        }

        if (args.Length > 0 && (args[0] == "--setup" || args[0] == "-setup"))
        {
            var ps = new Process();
            ps.StartInfo.FileName = "powershell.exe";
            ps.StartInfo.Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(root, "launcher", "setup.ps1") + "\"";
            ps.StartInfo.UseShellExecute = false;
            ps.Start();
            ps.WaitForExit();
            return;
        }

        var env = new ProcessStartInfo();
        env.FileName = appExe;
        env.WorkingDirectory = workRoot;
        env.UseShellExecute = false;
        env.Environment["HERMES_HOME"] = dataRoot;
        env.Environment["HERMES_RUNTIME_DIR"] = Path.Combine(root, "app", "resources", "agent-payload");
        env.Environment["HERMES_BUNDLED_SKILLS"] = Path.Combine(root, "skills-bundle", "skills");
        env.Environment["HERMES_OPTIONAL_SKILLS"] = Path.Combine(root, "skills-bundle", "optional-skills");
        env.Environment["HERMES_BUNDLED_PLUGINS"] = Path.Combine(root, "skills-bundle", "plugins");
        env.Environment["HERMES_OFFLINE"] = "1";
        env.Environment["PYTHONUTF8"] = "1";
        env.Environment["HERMES_PORTABLE_ROOT"] = root;
        env.Environment["PATH"] = ScrubPath(Environment.GetEnvironmentVariable("PATH"));

        ClearStaleState(dataRoot);

        int foreign = ForeignGatewayCount();
        if (foreign > 0)
        {
            Console.WriteLine("WARNING: " + foreign + " gateway process(es) are running in another Windows logon session.");
            Console.WriteLine("         Run: launcher\\recover-gateway.ps1 -StopForeign");
        }

        Console.WriteLine("Launching Hermes Desktop (offline portable)");
        Console.WriteLine("  HERMES_HOME = " + dataRoot);
        Console.WriteLine("  work dir    = " + workRoot);
        var p = Process.Start(env);
        p.WaitForExit();
        Environment.Exit(p.ExitCode);
    }
}
