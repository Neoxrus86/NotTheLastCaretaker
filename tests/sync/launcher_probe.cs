// Windows .NET Framework, STA. No Main/OnStartup/BindUi on the launcher, no
// network, saves or bridge. The only child is another copy of this test.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;

static class LauncherProbe
{
    const BindingFlags Local = BindingFlags.Instance | BindingFlags.NonPublic;
    const BindingFlags Static = BindingFlags.Static | BindingFlags.NonPublic;
    static Type launcher;
    static object app;
    static string folder;

    static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }
    static void Set(string name, object val) { launcher.GetField(name, Local).SetValue(app, val); }
    static object Get(string name) { return launcher.GetField(name, Local).GetValue(app); }
    static object Call(string name, params object[] args) { return launcher.GetMethod(name, Local).Invoke(app, args); }

    static void Prepare(string role, string ip, string slot, string expectedSlot, string expectedArgs)
    {
        var info = (ProcessStartInfo)Call("PrepareBridge", role, ip, "fixture-only", slot, "Two Words");
        var suffix = " -File \"" + Path.Combine(folder, "CoopBridge.ps1") + "\" -Role " + role;
        Check(info.FileName == "powershell.exe" && !info.UseShellExecute && info.CreateNoWindow, "command");
        Check(info.WorkingDirectory == folder && info.RedirectStandardOutput && info.RedirectStandardError, "stdio");
        Check(info.Arguments.EndsWith(suffix + " -Name \"Two Words\" -Strict -Port " + expectedArgs), "arguments");
        Check(info.EnvironmentVariables["COOP_PASSWORD"] == "fixture-only" && !info.Arguments.Contains("fixture-only"), "password");
        var profile = (string)Get("userDir");
        if (profile != "")
        {
            Check(info.EnvironmentVariables["NTLC_SAVE_PROFILE"] == (role == "H" && slot == "N" ? null : profile), "profile pin");
            Check(!info.Arguments.Contains(profile), "private profile in arguments");
        }
        Check((string)Get("playSlot") == expectedSlot && (string)Get("role") == role && !(bool)Get("online"), "role/slot");
    }

    static void Blocked(string request, string reason)
    {
        var before = File.ReadAllText(request);
        try { Call("PrepareAutoload"); }
        catch (TargetInvocationException ex)
        {
            Check(ex.InnerException is IOException && File.ReadAllText(request) == before, reason);
            return;
        }
        throw new Exception("expected refusal: " + reason);
    }

    static void TestPeerName()
    {
        var root = Directory.CreateDirectory(Path.Combine(folder, "peer fixture")).FullName;
        var file = Path.Combine(root, "coop_session.txt");
        long id = DateTime.UtcNow.Ticks - TimeSpan.TicksPerSecond;
        long started = id - 1;
        var expected = "Guest \u6f22";
        var live = id + " C 1\n" + expected + "\n";
        Set("dir", root); Set("role", "C");
        File.WriteAllText(file, live);
        Check(Call("SessionPeer", started) == null, "unconfirmed session files");
        foreach (var sid in new long[] { id, id - 1 })
            foreach (var direction in new string[] { "in", "out" })
                File.WriteAllBytes(Path.Combine(root, "coop_" + direction + "_" + sid + ".log"), new byte[0]);
        Check(Call("SessionPeer", id + 1) == null, "stale session");
        Check((string)Call("SessionPeer", started) == expected, "UTF-8 session name");
        foreach (string bad in new string[] { live.Replace(" C ", " H "), live.Replace(" 1\n", " 0\n"),
                 live.Replace(id.ToString(), (id - 1).ToString()), live + "extra\n", live.TrimEnd(),
                 live.Replace(expected, new string('x', 21)), live.Replace(expected, new string('x', 300)),
                 live.Replace(expected, new string('x', 19) + "\ud83d\ude00"), live.Replace(expected, "bad\tname") })
        {
            File.WriteAllText(file, bad);
            Check(Call("SessionPeer", started) == null, "foreign or malformed session name");
        }
        File.WriteAllBytes(file, new byte[] { 0xff });
        try { Check(Call("SessionPeer", started) == null, "malformed UTF-8"); }
        catch (TargetInvocationException ex) { Check(ex.InnerException is System.Text.DecoderFallbackException, "decoder"); }
        Call("StopBridge");
        Check((long)Get("bridgeSession") == 0, "peer session not reset");
        Set("dir", folder);
    }

    static void TestProfiles(Window window)
    {
        var a = new string('1', 17); var b = new string('2', 17);
        var root = Path.Combine(folder, "synthetic profiles");
        var dirA = Directory.CreateDirectory(Path.Combine(root, a)).FullName;
        var dirB = Directory.CreateDirectory(Path.Combine(root, b)).FullName;
        var left = Path.Combine(dirA, a + "_2.sav"); var right = Path.Combine(dirB, b + "_2.sav");
        File.WriteAllText(left, "GVAS left"); File.WriteAllText(right, "GVAS right");
        File.SetLastWriteTimeUtc(right, DateTime.UtcNow.AddHours(-1));
        // A copied file named for B under A must not appear as a slot of A.
        File.WriteAllText(Path.Combine(dirA, b + "_3.sav"), "GVAS foreign");
        Call("LoadProfiles", root);
        Check((string)Get("userDir") == a && ((ComboBox)window.FindName("Saves")).Items.Count == 2, "profile A slots");
        Prepare("H", null, "2", "2", "27015 -Save 2");
        File.SetLastWriteTimeUtc(right, DateTime.UtcNow.AddHours(1));
        Call("LoadProfiles", root);
        Check((string)Get("userDir") == a, "refresh switched active host");
        Call("OnBridgeLine", "unrelated text load SLOT 3");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Call("PrepareAutoload");
        var request = Path.Combine(folder, "coop_autoload.txt");
        var pending = Path.Combine(folder, "coop_import.txt");
        Check(File.ReadAllText(request).StartsWith("slot=" + a + "/" + a + "_2\ntime="), "host target");
        Call("StopBridge");
        Prepare("H", null, "N", "", "27015 -Save N");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Blocked(request, "old host request on NOSAVE");
        Call("StopBridge");
        Call("LoadProfiles", root);
        Check((string)Get("userDir") == b, "refresh after stop");
        Prepare("C", "127.0.0.1", null, "", "27015 -Ip 127.0.0.1 -Receive y");
        Call("OnBridgeLine", "[save] ready: start the game and load SLOT 2");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        File.WriteAllText(pending, "version=1\nslot=" + b + "/" + b + "_2\n");
        Blocked(request, "wrong guest profile, same slot digit");
        var now = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds;
        var prefix = "slot=" + b + "/" + b + "_2\ntime=";
        var valid = prefix + (now - 20) + "\n";
        File.WriteAllText(request, valid);
        Call("PrepareAutoload");
        Check(File.ReadAllText(request) == valid, "launcher rewrote the bridge request");
        File.WriteAllText(request, prefix + (now - 720) + "\n");
        Blocked(request, "expired guest marker");
        File.WriteAllText(request, valid);
        Call("OnBridgeLine", "[OFFLINE]");
        Call("OnBridgeLine", "[save] skipped: game already open");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Blocked(request, "SKIP after reconnect");
        File.Delete(request);
        Call("PrepareAutoload");
        Check(!File.Exists(request), "SKIP created a request");
        Call("StopBridge");
        Call("LoadProfiles", Path.Combine(root, "missing"));
        Check((string)Get("userDir") == "", "refresh left stale profile");
    }

    static void TestStop()
    {
        var session = Path.Combine(folder, "coop_session.txt");
        var file = Path.Combine(folder, "coop_bridge.lock");
        const string live = "37 H 1\nfixture only\n";
        File.WriteAllText(session, live);
        var child = new ProcessStartInfo(Assembly.GetExecutingAssembly().Location, "--done")
            { UseShellExecute = false, CreateNoWindow = true };
        using (var exited = Process.Start(child))
        {
            Check(exited.WaitForExit(3000) && exited.ExitCode == 0, "test child");
            Call("StopBridge");
            Check(File.ReadAllText(session) == live, "closing an unused window");
            using (File.Open(file, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
            {
                Set("bridge", exited); Set("role", "C"); Set("playSlot", "2"); Set("startedGame", true);
                Call("StopBridge");
                Check(File.ReadAllText(session) == live, "competing bridge holds lock");
                Check((string)Get("playSlot") == "" && !(bool)Get("startedGame"), "stale slot");
                File.Copy(session, Path.Combine(folder, "duplicate.txt"));
            }
            Set("bridge", exited);
            Call("StopBridge");
            Check(File.ReadAllText(session).Replace("\r", "") == live.Replace(" H 1", " H 0"), "owner exit");
        }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    static void TestWindow(Assembly assembly, string expected)
    {
        launcher = assembly.GetType("NotTheLastCaretaker.Launcher", true);
        Check(launcher.GetMethod("CheckUpdate", Local) == null && launcher.GetMethod("Update", Local) == null, "updater");
        var url = launcher.GetField("Releases", Static).GetRawConstantValue();
        Check((string)url == "https://github.com/Neoxrus86/NotTheLastCaretaker/releases", "release URL");
        app = Activator.CreateInstance(launcher);
        var ui = assembly.GetType("NotTheLastCaretaker.Ui", true);
        var window = (Window)XamlReader.Parse((string)ui.GetField("Xaml").GetRawConstantValue());
        Set("win", window);
        Set("dir", folder);
        ((CheckBox)window.FindName("AutoStart")).IsChecked = false;
        Call("ReadVersions");
        Check(((TextBlock)window.FindName("Versions")).Text.Contains(expected), "visible fingerprint");
        Check(((TextBlock)window.FindName("BannerText")).Text.Contains("MrSkelee/NotTheLastCaretaker"), "attribution");
        Check((string)((Button)window.FindName("BannerBtn")).Content == "Releases", "manual releases");
        Check(((TextBlock)window.FindName("Versions")).Text.Contains("1.0.1-sync6"), "fork build");
        Check((string)launcher.GetMethod("GameName").Invoke(null, new object[] { "210883440" }) == "0.11.0.655540", "tested game size");
        TestPeerName();
        TestStop();
        Prepare("H", null, "3", "3", "27015 -Save 3");
        Call("StopBridge");
        Prepare("C", "127.0.0.1:29000", null, "", "29000 -Ip 127.0.0.1 -Receive y");
        Call("OnBridgeLine", "[save] ready: start the game and load SLOT 7");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Check((bool)Get("online") && (string)Get("playSlot") == "7", "guest slot");
        Call("OnBridgeLine", "[OFFLINE] disconnected");
        Check(!(bool)Get("online") && (string)Get("role") == "C", "retry");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Check((bool)Get("online") && (string)Get("playSlot") == "", "rejoin without a new transfer");
        Call("OnBridgeLine", "DIFFERENT MOD VERSIONS");
        Check((string)Get("playSlot") == "" && (string)Get("role") == "" && !(bool)Get("online"), "guest reset");
        Prepare("H", null, "N", "", "27015 -Save N");
        Call("StopBridge");
        Prepare("C", "127.0.0.1", null, "", "27015 -Ip 127.0.0.1 -Receive y");
        Call("StopBridge");
        Prepare("H", null, "0", "0", "27015 -Save 0");
        Check(!File.Exists(Path.Combine(folder, "coop_autoload.txt")), "unintended autoload");
        Call("StopBridge");
        TestProfiles(window);
        window.Close();
        Console.WriteLine("PASS WPF, manual releases, session ownership, roles, reconnect, hash " + expected);
    }

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length == 1 && args[0] == "--done") return 0;
        try
        {
            folder = Path.Combine(Environment.CurrentDirectory, "Win64");
            Check(args.Length == 1 && File.Exists(Path.Combine(folder, "synthetic.test")), "fixture");
            var exe = Path.Combine(folder, "Launcher", "NotTheLastCaretaker.exe");
            var a = Assembly.LoadFile(exe);
            Check(a.EntryPoint.IsDefined(typeof(STAThreadAttribute), false), "STA");
            var entry = a.GetType("NotTheLastCaretaker.Program", true);
            var dwm = Path.Combine(Environment.SystemDirectory, "dwmapi.dll");
            Check((IntPtr)entry.GetMethod("LoadLibraryW", Static).Invoke(null, new object[] { dwm }) != IntPtr.Zero, "system DWM");
            Check((bool)entry.GetMethod("SetDefaultDllDirectories", Static).Invoke(null, new object[] { 0x800u }), "system DLLs");
            TestWindow(a, args[0]);
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex.GetBaseException().Message);
            return 1;
        }
    }
}
