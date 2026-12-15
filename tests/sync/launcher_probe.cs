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
            var hash = info.EnvironmentVariables["NTLC_SAVE_SHA256"];
            if (role == "H" && slot != "N") Check(hash != null && hash.Length == 64 &&
                !info.Arguments.Contains(hash), "missing private host selection");
            else Check(hash == null, "wrong image pin");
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
        var live = id + " C 1\n" + expected + "\nST7 " + new string('a', 32) + " " + new string('b', 32) + " 4\nL7 1\n";
        Set("dir", root); Set("role", "C"); Set("playSlot", "4");
        File.WriteAllText(file, live);
        Check(Call("SessionPeer", started) == null, "unconfirmed session files");
        foreach (var sid in new long[] { id, id - 1 })
            foreach (var direction in new string[] { "in", "out" })
                File.WriteAllBytes(Path.Combine(root, "coop_" + direction + "_" + sid + ".log"), new byte[0]);
        Check(Call("SessionPeer", id + 1) == null, "stale session");
        Check((string)Call("SessionPeer", started) == expected, "UTF-8 session name");
        foreach (string bad in new string[] { live.Replace(" C ", " H "), live.Replace(" 1\n", " 0\n"),
                 live.Replace(id.ToString(), (id - 1).ToString()), live + "extra\n", live.TrimEnd(),
                 live.Replace("L7 1\n", ""), live.Replace("L7 1", "L7 0"), live.Replace("L7 1", "L7 9999999999"),
                 live.Replace(expected, new string('x', 21)), live.Replace(expected, new string('x', 300)),
                 live.Replace(" 4\n", " 5\n"), live.Replace(" 4\n", " A\n"), live.Substring(0, live.IndexOf("ST7")),
                 live.Replace(expected, new string('x', 19) + "\ud83d\ude00"), live.Replace(expected, "bad\tname") })
        {
            File.WriteAllText(file, bad);
            Check(Call("SessionPeer", started) == null, "foreign or malformed session name");
        }
        File.WriteAllBytes(file, new byte[] { 0xff });
        try { Check(Call("SessionPeer", started) == null, "malformed UTF-8"); }
        catch (TargetInvocationException ex) { Check(ex.InnerException is System.Text.DecoderFallbackException, "decoder"); }
        Set("online", true);
        var world = Path.Combine(root, "coop_world.txt");
        File.WriteAllText(world, (id - 1) + " C READY\n");
        Call("RefreshWorld");
        Check((string)Get("lastWorld") == "", "old world state leaked");
        File.WriteAllText(world, id + " C READY\n");
        File.SetLastWriteTimeUtc(world, DateTime.UtcNow.AddSeconds(-18));
        Call("RefreshWorld");
        Check((string)Get("lastWorld") == "", "expired READY");
        File.SetLastWriteTimeUtc(world, DateTime.UtcNow.AddMinutes(1));
        Call("RefreshWorld");
        Check((string)Get("lastWorld") == "", "future READY");
        File.SetLastWriteTimeUtc(world, DateTime.UtcNow.AddSeconds(-2));
        Call("RefreshWorld");
        Check((string)Get("lastWorld") == "", "previous connection READY");
        File.WriteAllText(world, id + " C READY\n");
        Call("RefreshWorld");
        Check((string)Get("lastWorld") == "READY", "fresh confirmation");
        Set("readyTime", DateTime.UtcNow.AddSeconds(-13).Ticks);
        File.Delete(world);
        Call("RefreshWorld");
        Check((string)Get("lastWorld") == "PAUSED", "missing heartbeat");
        File.WriteAllText(world, id + " C READY\n");
        Call("RefreshWorld");
        Check((string)Get("lastWorld") == "READY", "renewed confirmation");
        foreach (string v in new string[] { "LOADING", "WAITING", "READY", "PAUSED", "READY", "BAD_SAVE" })
        {
            File.WriteAllText(world, id + " C " + v + "\n");
            Call("RefreshWorld");
            Check((string)Get("lastWorld") == v, "missing world state " + v);
        }
        Check((bool)Get("restartRequired") && !(bool)Get("online"), "bad world still online");
        // Terminal statuses from the same game are still meaningful offline.
        // An ordinary disconnect must not reuse or promote a stale status.
        foreach (string state in new string[] { "LOADING", "WAITING", "READY", "PAUSED",
                                                "BAD_SAVE", "REUSED", "PEER_CHANGED", "WORLD_CHANGED", "BLOCKED" })
        {
            Set("online", false);
            Set("restartRequired", false);
            Set("lastWorld", "");
            Set("receiptTime", DateTime.UtcNow.AddSeconds(-2).Ticks);
            File.WriteAllText(world, id + " C " + state + "\n");
            File.SetLastWriteTimeUtc(world, DateTime.UtcNow.AddSeconds(-10));
            Call("RefreshWorld");
            Check(!(bool)Get("restartRequired") && (string)Get("lastWorld") == "", "older offline file " + state);
            File.SetLastWriteTimeUtc(world, DateTime.UtcNow.AddSeconds(10));
            Call("RefreshWorld");
            Check(!(bool)Get("restartRequired") && (string)Get("lastWorld") == "", "future offline file " + state);
            File.SetLastWriteTimeUtc(world, DateTime.UtcNow.AddMilliseconds(-25));
            Call("RefreshWorld");
            bool terminal = state == "BAD_SAVE" || state == "REUSED" || state == "BLOCKED" ||
                            state == "PEER_CHANGED" || state == "WORLD_CHANGED";
            Check(!(bool)Get("online") && (bool)Get("restartRequired") == terminal &&
                  (string)Get("lastWorld") == (terminal ? state : ""), "offline terminal check " + state);
        }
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
        File.WriteAllText(Path.Combine(dirA, a + "_AutoSave_1.sav"), "GVAS other auto");
        File.WriteAllText(Path.Combine(dirA, a + "_AutoSave_0.sav"), "GVAS auto");
        // A failed import and account metadata must not outrank a genuine save.
        foreach (var name in new[] { "coop_incoming_pending.sav", "Account.sav", a + "_9.sav" })
        {
            var stub = Path.Combine(dirB, name);
            File.WriteAllText(stub, "GVAS ignored");
            File.SetLastWriteTimeUtc(stub, DateTime.UtcNow.AddHours(3));
        }
        Call("LoadProfiles", root);
        Check((string)Get("userDir") == a && ((ComboBox)window.FindName("Saves")).Items.Count == 2, "profile A slots");
        var time = File.GetLastWriteTimeUtc(left);
        File.WriteAllText(left, "GVAS copy"); // same length and timestamp
        File.SetLastWriteTimeUtc(left, time);
        bool changed = false;
        try { Call("PrepareBridge", "H", null, "fixture-only", "2", "Fixture"); }
        catch (TargetInvocationException ex) { changed = ex.InnerException is IOException; }
        Check(changed && (string)Get("role") == "", "image changed after selection");
        File.WriteAllText(left, "GVAS left");
        File.SetLastWriteTimeUtc(left, time);
        Prepare("H", null, "A", "A", "27015 -Save A");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Call("PrepareAutoload");
        Check(File.ReadAllText(Path.Combine(folder, "coop_autoload.txt")).StartsWith("slot=" + a + "/" + a + "_AutoSave_0\ntime="), "autosave target");
        Call("StopBridge");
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
        Call("OnBridgeLine", "[save] ready: wait for ONLINE, then start the game for automatic load of SLOT 2");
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
        Check((bool)Get("restartRequired") && !(bool)Get("online"), "SKIP game was admitted");
        File.Delete(request);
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

    static string ListAction(Window window)
    {
        Call("RefreshPeers");
        var panel = (StackPanel)window.FindName("PeerList");
        var row = (Grid)((Border)panel.Children[0]).Child;
        return row.Children.Count == 2 ? (string)((Button)row.Children[1]).Content : "";
    }

    // Pure packet builders/parsers and hidden WPF controls. No sockets,
    // connection attempts, modal dialogs or calls to discovery startup.
    static void TestDiscovery(Window window)
    {
        string me = (string)Get("nonce"), other = me == "abcdefabcdef" ? "0123456789ab" : "abcdefabcdef";
        const string ip = "127.0.0.1", password = "private-fixture-only";
        var pass = (TextBox)window.FindName("Password");
        var address = (TextBox)window.FindName("JoinAddress");
        var list = (System.Collections.IDictionary)Get("peers");
        pass.Text = password;
        ((TextBox)window.FindName("Name")).Text = "Test \u6f22";
        Set("role", "H");
        var hello = (string)Call("DiscoveryMessage", (object)null);
        var invite = (string)Call("DiscoveryMessage", other);
        var tail = me + "\tTest \u6f22\tH\t" + Get("modVersion") + "\t" + Get("gameBuild") + "\t27015";
        Check(hello == "NTLC7\tHELLO\t" + tail && invite == "NTLC7\tINVITE\t" + tail + "\t" + other,
              "unexpected discovery data");
        var host = hello.Replace(me, other);
        var incoming = invite.Replace(me, other);
        incoming = incoming.Substring(0, incoming.Length - other.Length) + me;
        foreach (var bad in new[] { hello, invite, host + "\t" + password, incoming + "\t" + password,
                host.Replace("27015", "65536"), incoming.Replace("\tH\t", "\tHR\t"),
                "NTLC1\tINVITE\t" + other + "\tVGVzdA==\t27015\tZmFrZQ==\t" + me })
            Check(Call("ReadDiscovery", bad, ip) == null, "foreign or legacy invitation");
        list[other] = Call("ReadDiscovery", host.Replace("\tH\t", "\tI\t"), ip);
        Check(ListAction(window) == "Invite", "new host cannot invite");
        Set("online", true);
        Check((string)Call("MyState") == "HW" && ListAction(window) == "", "transport announced as playing");
        Set("lastWorld", "READY"); Set("readyTime", DateTime.UtcNow.Ticks);
        Check((string)Call("MyState") == "HO", "verified host");
        Set("readyTime", DateTime.UtcNow.AddSeconds(-13).Ticks);
        Check((string)Call("MyState") == "HP", "old confirmation advertised");
        Set("bridgeSession", 1L); Set("online", false);
        Check((string)Call("MyState") == "HP" && ListAction(window) == "", "inviting into a disconnected pair");
        Call("RequireRestart", "fixture");
        Check((string)Call("MyState") == "HR" && Call("DiscoveryMessage", other) == null &&
              !(bool)Call("ReadyToPlay") && ListAction(window) == "", "inviting after restart required");
        Call("StopBridge");
        var peer = Call("ReadDiscovery", incoming, ip);
        list[other] = peer;
        Check(peer != null && ListAction(window) == "Join", "idle launcher cannot join");
        Call("AcceptInvite", peer);
        Check(address.Text == ip && pass.Text == password && (string)Get("role") == "" && Get("bridge") == null,
              "invite changed credentials or started a connection");
        address.Text = "";
        list[other] = Call("ReadDiscovery", host.Replace("\tH\t", "\tHR\t"), ip);
        Call("AcceptInvite", peer);
        Check(ListAction(window) == "" && address.Text == "", "stale invite after remote restart");
        Set("role", "C"); Set("online", true); Set("lastWorld", "PAUSED");
        Check((string)Call("MyState") == "CP", "guest pause");
        Call("RequireRestart", "fixture");
        Check((string)Call("MyState") == "CR" && !((Button)window.FindName("JoinBtn")).IsEnabled &&
              !((TextBox)window.FindName("JoinAddress")).IsEnabled, "guest can retry without stopping");
        Call("StopBridge"); list.Clear();
        foreach (string input in new[] { "NTLC-7F000001", ip, ip + ":29000" })
        {
            object[] args = { input, null, 0 };
            Check((bool)launcher.GetMethod("ParseAddress").Invoke(null, args) && (string)args[1] == ip &&
                  (int)args[2] == (input.Contains(":") ? 29000 : 27015), "manual address or code");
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
        var empty = Path.Combine(folder, "empty mod");
        Directory.CreateDirectory(Path.Combine(empty, "ue4ss", "Mods", "LastCaretakerCoop", "Scripts"));
        Check((string)launcher.GetMethod("ModFingerprint").Invoke(null, new object[] { empty }) == "none", "empty scripts");
        Check(((TextBlock)window.FindName("BannerText")).Text.Contains("MrSkelee/NotTheLastCaretaker"), "attribution");
        Check((string)((Button)window.FindName("BannerBtn")).Content == "Releases", "manual releases");
        Check(((TextBlock)window.FindName("Versions")).Text.Contains("1.1.0-sync7"), "fork build");
        Check((string)launcher.GetMethod("GameName").Invoke(null, new object[] { "210883440" }) == "0.11.0.655540", "tested game size");
        TestPeerName();
        TestDiscovery(window);
        TestStop();
        Prepare("H", null, "3", "3", "27015 -Save 3");
        Call("StopBridge");
        Prepare("C", "127.0.0.1:29000", null, "", "29000 -Ip 127.0.0.1 -Receive y");
        Call("OnBridgeLine", "[save] ready: wait for ONLINE, then start the game for automatic load of SLOT 7");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Check((bool)Get("online") && (string)Get("playSlot") == "7", "guest slot");
        Call("OnBridgeLine", "[OFFLINE] disconnected");
        Check(!(bool)Get("online") && (string)Get("role") == "C", "retry");
        Call("OnBridgeLine", "[ONLINE] connected to peer (fixture)");
        Check((bool)Get("online") && (string)Get("playSlot") == "", "no guest slot inferred from transport alone");
        Call("OnBridgeLine", "[save] resumed: same pair, slot 7");
        Check((string)Get("playSlot") == "7", "same bridge resumed");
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
        var samples = Directory.CreateDirectory(Path.Combine(folder, "archive samples")).FullName;
        string oldPair = new string('1', 18), livePair = new string('2', 18);
        var account = new string('8', 17);
        var original = new System.Collections.Generic.Dictionary<string, string>();
        foreach (string dir in new string[] { "in", "out" })
        {
            var oldFile = Path.Combine(samples, "coop_" + dir + "_" + oldPair + ".log");
            File.WriteAllText(oldFile, "stale " + dir);
            File.SetLastWriteTimeUtc(oldFile, DateTime.UtcNow.AddHours(2));
            string transfer = new string('a', 32), suffix = "\t@7" + new string('1', 16) + "\n";
            string lines = "";
            foreach (char action in "BQA") lines += "b7\t" + action + "\t" + transfer + "\t10-2\t10-3\t1\tprivate" + suffix;
            foreach (char action in "LADVF") lines += "y7\t" + action + "\t" + transfer + "\tH\t10-2\t10-3\tprivate" + suffix;
            lines += "b7\tV\tprivate\ny7\tB\tprivate\nb7\tQA\tprivate\ny7\t\n";
            lines += "R\tprivate\ty7\tH\t10-2\t10-3\t12\t14" + suffix + "R\tprivate\ty7\nR\tordinary" + suffix + "R\ty7" + suffix;
            string file = Path.Combine(samples, "coop_" + dir + "_" + livePair + ".log");
            original[file] = "s7\tB\tH\t" + transfer + "\nP\t" + dir + suffix + lines +
                "m7\tW\t" + transfer + "\titem\tmark" + suffix +
                "i7\tB\t" + transfer + "\tmachine" + suffix +
                "D\tid\tlabel\tstamp\t" + transfer + "\tmark\tsig" + suffix +
                "D\tid\tlabel\tstamp" + suffix +
                "p6\tS\t" + new string('b', 32) + "\t" + new string('c', 32) + "\t123\ttoken" + suffix;
            File.WriteAllText(file, original[file]);
        }
        File.WriteAllText(Path.Combine(samples, "coop_in_" + new string('3', 18) + ".log"), "unpaired");
        File.WriteAllText(Path.Combine(samples, "coop_in_unrelated.log"), "private");
        File.WriteAllText(Path.Combine(samples, "settings.txt"), "private");
        Directory.CreateDirectory(Path.Combine(samples, "ue4ss"));
        File.WriteAllText(Path.Combine(samples, "ue4ss", "UE4SS.log"), "save " + account + "\n");
        launcher.GetMethod("CollectLogs").Invoke(null,
            new object[] { samples, "peer 127.0.0.1 " + account, folder });
        foreach (var item in original) Check(File.ReadAllText(item.Key) == item.Value, "collector changed the live wire");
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
