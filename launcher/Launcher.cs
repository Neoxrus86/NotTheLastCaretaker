// Not the Last Caretaker - launcher. MIT license.
// One window for everything: host or join, friends found on the local network or VPN, version checks,
// the save sent to the friend, the game started and the save loaded by itself. Manual releases for Sync Test.
// Built with the C# compiler that ships with Windows (.NET Framework 4.x): see build_launcher.cmd.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using Ellipse = System.Windows.Shapes.Ellipse;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Threading;

[assembly: AssemblyTitle("Not the Last Caretaker")]
[assembly: AssemblyProduct("Not the Last Caretaker")]
[assembly: AssemblyVersion("1.1.0.7")]
[assembly: AssemblyFileVersion("1.1.0.7")]

namespace NotTheLastCaretaker
{
    // the bridge dies with the launcher, even if the launcher is killed or crashes
    static class Job
    {
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
        struct Basic { public long A, B; public uint LimitFlags; public UIntPtr C, D; public uint E; public UIntPtr F; public uint G, H; }
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
        struct Io { public ulong A, B, C, D, E, F; }
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
        struct Extended { public Basic B; public Io I; public UIntPtr P1, P2, P3, P4; }
        [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        static extern IntPtr CreateJobObject(IntPtr a, string name);
        [System.Runtime.InteropServices.DllImport("kernel32.dll")]
        static extern bool SetInformationJobObject(IntPtr job, int cls, ref Extended info, int size);
        [System.Runtime.InteropServices.DllImport("kernel32.dll")]
        static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        static IntPtr handle;

        public static void Add(Process p)
        {
            try
            {
                if (handle == IntPtr.Zero)
                {
                    handle = CreateJobObject(IntPtr.Zero, null);
                    var info = new Extended();
                    info.B.LimitFlags = 0x2000; // kill on job close
                    SetInformationJobObject(handle, 9, ref info, System.Runtime.InteropServices.Marshal.SizeOf(typeof(Extended)));
                }
                AssignProcessToJobObject(handle, p.Handle);
            }
            catch (Exception) { }
        }
    }

    public class Peer
    {
        public string Name, Ip, State, Mod, Game, Nonce;
        public bool Invitation;
        public int Port;
        public DateTime Seen;
    }

    // The launcher lives next to the game, where UE4SS puts its own dwmapi.dll. Windows would load that one
    // (the program's folder comes first) and UE4SS would start inside the launcher. So the real system DLLs
    // are loaded by full path before any window code runs, and the program's folder is taken out of the search.
    static class Program
    {
        [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
        static extern IntPtr LoadLibraryW(string path);
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetDefaultDllDirectories(uint flags);

        [STAThread]
        static void Main()
        {
            var sys = Environment.SystemDirectory;
            foreach (var n in new[] { "dwmapi.dll", "uxtheme.dll", "version.dll", "winmm.dll", "dxgi.dll", "d3d9.dll", "d3d11.dll", "xinput1_3.dll", "xinput1_4.dll", "dinput8.dll" })
                LoadLibraryW(System.IO.Path.Combine(sys, n));
            try { SetDefaultDllDirectories(0x00000800); } catch (EntryPointNotFoundException) { } // system32 only
            Launcher.Start();
        }
    }

    public class Launcher : Application
    {
        const string Site = "https://github.com/Neoxrus86/NotTheLastCaretaker";
        const string Releases = Site + "/releases";
        const string GameExe = "VoyageSteam-Win64-Shipping.exe";
        const string LauncherVersion = "1.1.0-sync7";
        const int TcpPort = 27015, UdpPort = 27016;
        const long ReadyExpiry = 12 * TimeSpan.TicksPerSecond;

        string dir, modVersion = "none", gameBuild = "0", userDir = "";
        readonly string nonce = Guid.NewGuid().ToString("N").Substring(0, 12);
        Window win;
        Process bridge;
        string role = "";            // "" idle, "H" hosting, "C" joining
        bool online, startedGame;
        string playSlot = "";        // slot to load in the game for this session
        string peerName = "";
        long bridgeSession;
        long receiptTime, readyTime;
        string lastWorld = "";
        bool restartRequired;
        readonly Dictionary<string, Peer> peers = new Dictionary<string, Peer>();
        UdpClient udp;
        readonly object peerLock = new object();

        [System.Runtime.InteropServices.DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        public static void Start()
        {
            var app = new Launcher();
            app.DispatcherUnhandledException += (s, e) => { MessageBox.Show(e.Exception.Message, "Not the Last Caretaker"); e.Handled = true; };
            app.Run();
        }

        T F<T>(string name) where T : class { return win.FindName(name) as T; }

        protected override void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);
            // the launcher sits in <game>\Voyage\Binaries\Win64\Launcher: next to the game UE4SS would start inside it
            dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
            if (!File.Exists(Path.Combine(dir, GameExe)) && File.Exists(Path.Combine(Path.GetDirectoryName(dir), GameExe))) dir = Path.GetDirectoryName(dir);
            win = (Window)XamlReader.Parse(Ui.Xaml);
            win.Closing += (s, a) => { StopBridge(); };
            win.SourceInitialized += (s, a) => { try { int on = 1; DwmSetWindowAttribute(new System.Windows.Interop.WindowInteropHelper(win).Handle, 20, ref on, 4); } catch (Exception) { } };
            BindUi();
            MainWindow = win;
            win.Show();
            if (!File.Exists(Path.Combine(dir, GameExe)) || !File.Exists(Path.Combine(dir, "CoopBridge.ps1")))
            {
                Banner("Check your installation. Keep the launcher in Win64\\Launcher and CoopBridge.ps1 in Win64 beside the game. See Troubleshooting below.", null, null);
                F<Button>("HostBtn").IsEnabled = false; F<Button>("JoinBtn").IsEnabled = false;
                return;
            }
            ReadVersions();
            LoadSaves();
            StartDiscovery();
            var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            t.Tick += (s, a) => { RefreshWorld(); Announce(); RefreshPeers(); };
            t.Start();
        }

        // ---------------------------------------------------------------- versions
        void ReadVersions()
        {
            modVersion = ModFingerprint(dir);
            var exe = new FileInfo(Path.Combine(dir, GameExe));
            gameBuild = exe.Exists ? exe.Length.ToString() : "0";
            Banner("Sync Test fork of MrSkelee/NotTheLastCaretaker. Install the same version on both PCs.",
                "Releases", () => Open(Releases));
            F<TextBlock>("Versions").Text = string.Format("Mod {0}   \u00b7   Game {1}   \u00b7   Launcher {2}",
                modVersion, GameName(gameBuild), LauncherVersion);
        }

        public static string GameName(string build)
        {
            if (build == "210883440") return "0.11.0.655540";
            if (build == "198655048") return "0.8.5.651027";
            if (build == "189165352") return "0.8.0.612251";
            return build == "0" ? "not found" : "build " + build;
        }

        // the same fingerprint the bridge sends: only the Lua files count
        public static string ModFingerprint(string d)
        {
            foreach (var m in new[] { "LastCaretakerCoop", "MultiplayerSync" })
                foreach (var b in new[] { "ue4ss\\Mods", "Mods" })
                {
                    var p = Path.Combine(d, b, m, "Scripts");
                    if (!Directory.Exists(p)) continue;
                    var files = Directory.GetFiles(p, "*.lua").Select(f => new FileInfo(f))
                        .OrderBy(f => f.Name, StringComparer.OrdinalIgnoreCase).ToArray();
                    if (files.Length == 0) return "none";
                    var parts = files.Select(f => f.Name + File.ReadAllText(f.FullName).Replace("\r", ""));
                    using (var h = SHA256.Create())
                    {
                        var hash = h.ComputeHash(new UTF8Encoding(false).GetBytes(string.Join("\n", parts)));
                        return BitConverter.ToString(hash, 0, 4).Replace("-", "");
                    }
                }
            return "none";
        }

        // ---------------------------------------------------------------- saves
        class SaveItem
        {
            public string Slot, Label, PathName, Digest;
            public override string ToString() { return Label; }
        }

        static string FileDigest(string path)
        {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return null;
            using (var f = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var h = SHA256.Create())
            {
                if (f.Length < 4 || f.Length > 64 * 1024 * 1024) return null;
                return BitConverter.ToString(h.ComputeHash(f)).Replace("-", "");
            }
        }

        // Hash the exact images used to populate the selector. A cloud update or a
        // replacement with the same length and write time must force a refresh.
        string HostDigest(string slot)
        {
            var item = F<ComboBox>("Saves").Items.OfType<SaveItem>().SingleOrDefault(x => x.Slot == slot);
            if (item == null || String.IsNullOrEmpty(item.Digest) || FileDigest(item.PathName) != item.Digest)
                throw new IOException("Selected save changed. Refresh saves and confirm the world.");
            return item.Digest;
        }

        void LoadSaves()
        {
            LoadProfiles(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Voyage", "Saved", "SaveGames"));
        }

        void LoadProfiles(string root)
        {
            if (role != "") return; // Keep the profile selected for the current bridge.
            var cb = F<ComboBox>("Saves");
            cb.Items.Clear();
            userDir = "";
            DirectoryInfo best = null; DateTime bestT = DateTime.MinValue;
            FileInfo[] worlds = new FileInfo[0];
            bool ambiguous = false;
            if (Directory.Exists(root))
                foreach (var d in new DirectoryInfo(root).GetDirectories())
                {
                    if (!Regex.IsMatch(d.Name, "^[0-9]{17}$") || (d.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    var fs = d.GetFiles("*.sav").Where(f => (f.Attributes & FileAttributes.ReparsePoint) == 0 &&
                        Regex.IsMatch(f.Name, "^" + d.Name + @"_([0-9]|AutoSave_0)\.sav$"))
                        .OrderByDescending(f => f.LastWriteTimeUtc).ThenBy(f => f.Name, StringComparer.Ordinal).ToArray();
                    var t = fs.Length > 0 ? fs[0].LastWriteTimeUtc : DateTime.MinValue;
                    if (best == null || t > bestT) { best = d; bestT = t; worlds = fs; ambiguous = false; }
                    else if (t == bestT) ambiguous = true;
                }
            if (ambiguous || best == null)
            {
                cb.Items.Add(new SaveItem { Slot = "N", Label = ambiguous ?
                    "Multiple accounts: save with the intended account and refresh" : "No saves yet: start the game once" });
                cb.SelectedIndex = 0; return;
            }
            userDir = best.Name;
            foreach (var f in worlds)
            {
                string digest = null;
                try { digest = FileDigest(f.FullName); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                if (String.IsNullOrEmpty(digest))
                {
                    cb.Items.Add(new SaveItem { Slot = "N", Label = "Unreadable save. Check files and refresh saves." });
                    continue;
                }
                var slot = f.Name.EndsWith("_AutoSave_0.sav", StringComparison.Ordinal) ? "A" : f.Name.Split('_')[1].Substring(0, 1);
                var label = slot == "A" ? "Autosave" : "Slot " + slot;
                cb.Items.Add(new SaveItem { Slot = slot, PathName = f.FullName, Digest = digest, Label = string.Format("{0}   \u00b7   {1:dd MMM, HH:mm}   \u00b7   {2:0.0} MB", label, f.LastWriteTime, f.Length / 1048576.0) });
            }
            if (cb.Items.Count == 0) cb.Items.Add(new SaveItem { Slot = "N", Label = "Save a world before hosting" });
            cb.SelectedIndex = 0;
        }

        // ---------------------------------------------------------------- settings
        Dictionary<string, string> ReadSettings(string file)
        {
            var d = new Dictionary<string, string>();
            var p = Path.Combine(dir, file);
            if (File.Exists(p))
                foreach (var l in File.ReadAllLines(p, Encoding.UTF8))
                {
                    var i = l.IndexOf('=');
                    if (i > 0) d[l.Substring(0, i)] = l.Substring(i + 1);
                }
            return d;
        }

        void SaveSettings()
        {
            try
            {
                File.WriteAllLines(Path.Combine(dir, "coop_launcher.txt"), new[] {
                    "password=" + F<TextBox>("Password").Text,
                    "autostart=" + (F<CheckBox>("AutoStart").IsChecked == true ? "1" : "0"),
                    "lastjoin=" + F<TextBox>("JoinAddress").Text }, Encoding.UTF8);
            }
            catch (IOException) { }
        }

        // ---------------------------------------------------------------- UI
        void BindUi()
        {
            var bridgeCfg = ReadSettings("coop_settings.txt");
            var cfg = ReadSettings("coop_launcher.txt");
            F<TextBox>("Name").Text = bridgeCfg.ContainsKey("name") ? bridgeCfg["name"] : Environment.UserName;
            F<TextBox>("Password").Text = cfg.ContainsKey("password") ? cfg["password"] : RandomCode();
            F<CheckBox>("AutoStart").IsChecked = !cfg.ContainsKey("autostart") || cfg["autostart"] == "1";
            if (cfg.ContainsKey("lastjoin")) F<TextBox>("JoinAddress").Text = cfg["lastjoin"];
            F<Button>("HostBtn").Click += (s, e) => Host();
            F<Button>("JoinBtn").Click += (s, e) => JoinTyped();
            F<Button>("StopBtn").Click += (s, e) => { StopBridge(); SetState("Stopped. Host or join again whenever you want.", false); };
            F<Button>("PlayBtn").Click += (s, e) => StartGame();
            F<Button>("CopyCode").Click += (s, e) => { try { Clipboard.SetText(F<TextBlock>("InviteCode").Text); F<Button>("CopyCode").Content = "Copied"; } catch (Exception) { } };
            F<Button>("RefreshSaves").Click += (s, e) => LoadSaves();
            F<Hyperlink>("LogsLink").Click += (s, e) => SaveLogs();
            F<Hyperlink>("DiagLink").Click += (s, e) => SaveDiagnostics(true);
            F<Hyperlink>("BugLink").Click += (s, e) => Open(Site + "/blob/codex/sync-test-7/docs/sync/README.md");
            F<Hyperlink>("SiteLink").Click += (s, e) => Open(Site);
            F<Hyperlink>("FolderLink").Click += (s, e) => Open(dir);
            F<TextBox>("JoinAddress").KeyDown += (s, e) => { if (e.Key == Key.Enter) JoinTyped(); };
            F<TextBlock>("InviteCode").Text = InviteCode();
            F<TextBlock>("Addresses").Text = string.Join("   ", LocalAddresses().Select(a => a.Item1.ToString()));
            SetState("Choose: host a game, or join a friend.", false);
        }

        static string RandomCode()
        {
            const string abc = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
            var b = new byte[6]; using (var r = RandomNumberGenerator.Create()) r.GetBytes(b);
            return new string(b.Select(x => abc[x % abc.Length]).ToArray());
        }

        static void Open(string target) { try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); } catch (Exception) { } }

        void Banner(string text, string button, Action act)
        {
            F<Border>("BannerBox").Visibility = Visibility.Visible;
            F<TextBlock>("BannerText").Text = text;
            var b = F<Button>("BannerBtn");
            if (button == null) { b.Visibility = Visibility.Collapsed; return; }
            b.Visibility = Visibility.Visible; b.Content = button;
            b.Click += (s, e) => act();
        }

        void SetState(string text, bool good)
        {
            F<TextBlock>("StateText").Text = text;
            F<Ellipse>("StateDot").Fill = new SolidColorBrush(good ? Color.FromRgb(0x5c, 0xd6, 0x7a) : role != "" ? Color.FromRgb(0xff, 0x9d, 0x1e) : Color.FromRgb(0x6b, 0x6f, 0x76));
            bool busy = role != "" || restartRequired;
            F<Button>("HostBtn").IsEnabled = !busy; F<Button>("JoinBtn").IsEnabled = !busy;
            F<TextBox>("JoinAddress").IsEnabled = !busy;
            F<ComboBox>("Saves").IsEnabled = !busy;
            F<Button>("RefreshSaves").IsEnabled = !busy;
            F<Button>("StopBtn").Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
            F<Button>("PlayBtn").IsEnabled = !restartRequired && (role == "" || (online && !startedGame));
            if (udp != null) RefreshPeers();
        }

        void Log(string line)
        {
            var box = F<TextBox>("LogBox");
            box.AppendText(line + "\n");
            if (box.LineCount > 400) box.Text = string.Join("\n", box.Text.Split('\n').Skip(200));
            box.ScrollToEnd();
        }

        // ---------------------------------------------------------------- bridge
        string CleanName() { var n = Regex.Replace(F<TextBox>("Name").Text, "[^\\p{L}\\p{N} _.\\-]", "").Trim(); return n == "" ? "Player" : (n.Length > 20 ? n.Substring(0, 20) : n); }

        bool ReadyToPlay()
        {
            if (role != "" || restartRequired) return false;
            if (F<TextBox>("Password").Text.Trim().Length < 3) { MessageBox.Show(win, "Choose a password of at least 3 characters. Your friend uses the same one.", "Not the Last Caretaker"); return false; }
            if (Process.GetProcessesByName(Path.GetFileNameWithoutExtension(GameExe)).Length > 0)
            {
                MessageBox.Show(win, "Close the game before connecting. Both players must load the same shared save.", "Not the Last Caretaker");
                return false;
            }
            return true;
        }

        void Host()
        {
            if (!ReadyToPlay()) return;
            var item = F<ComboBox>("Saves").SelectedItem as SaveItem;
            string slot = item == null ? "N" : item.Slot;
            if (!Regex.IsMatch(slot, "^[0-9A]$")) { SetState("Save a world first, then refresh saves.", false); return; }
            RunBridge("H", null, F<TextBox>("Password").Text.Trim(), slot);
        }

        void JoinTyped()
        {
            if (role != "" || restartRequired || !F<Button>("JoinBtn").IsEnabled) return;
            var t = F<TextBox>("JoinAddress").Text.Trim();
            string ip; int port;
            if (!ParseAddress(t, out ip, out port)) { MessageBox.Show(win, "Type the host's address (for example 25.12.34.56) or the invite code they gave you.", "Not the Last Caretaker"); return; }
            Join(ip, port, F<TextBox>("Password").Text.Trim());
        }

        void Join(string ip, int port, string password)
        {
            if (!ReadyToPlay()) return;
            RunBridge("C", ip + (port != TcpPort ? ":" + port : ""), password, null);
        }

        ProcessStartInfo PrepareBridge(string r, string ip, string password, string slot, string nick)
        {
            int port = TcpPort;
            if (ip != null && ip.Contains(":")) { port = int.Parse(ip.Split(':')[1]); ip = ip.Split(':')[0]; }
            var args = new StringBuilder("-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(dir, "CoopBridge.ps1") + "\" -Role " + r);
            args.Append(" -Name \"" + nick + "\" -Strict -Port " + port);
            if (r == "H") args.Append(" -Save " + slot); else args.Append(" -Ip " + ip + " -Receive y");
            var psi = new ProcessStartInfo("powershell.exe", args.ToString())
            {
                UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = dir,
                RedirectStandardOutput = true, RedirectStandardError = true
            };
            psi.EnvironmentVariables["COOP_PASSWORD"] = password;
            // Local only. The bridge must resolve the same profile before it can send or store a save.
            psi.EnvironmentVariables.Remove("NTLC_SAVE_PROFILE");
            if (r == "C" || slot != "N") psi.EnvironmentVariables["NTLC_SAVE_PROFILE"] = userDir;
            psi.EnvironmentVariables.Remove("NTLC_SAVE_SHA256");
            if (r == "H" && slot != "N" && !String.IsNullOrEmpty(userDir))
                psi.EnvironmentVariables["NTLC_SAVE_SHA256"] = HostDigest(slot);
            playSlot = r == "H" && slot != "N" ? slot : "";
            role = r; online = false; startedGame = false; peerName = "";
            lastWorld = ""; restartRequired = false;
            return psi;
        }

        void RunBridge(string r, string ip, string password, string slot)
        {
            StopBridge();
            if ((r == "C" || slot != "N") && userDir == "")
            {
                SetState("No local save profile. Start the game once, then refresh saves.", false);
                return;
            }
            SaveSettings();
            ProcessStartInfo psi;
            try { psi = PrepareBridge(r, ip, password, slot, CleanName()); }
            catch (IOException) { SetState("Selected save changed or unavailable. Refresh saves.", false); return; }
            catch (UnauthorizedAccessException) { SetState("Cannot read the selected save. Check access and refresh.", false); return; }
            F<TextBox>("LogBox").Clear();
            bridge = new Process { StartInfo = psi, EnableRaisingEvents = true };
            var me = bridge;
            bridge.OutputDataReceived += (s, e) => { if (e.Data != null) win.Dispatcher.BeginInvoke(new Action(() => { if (bridge == me) OnBridgeLine(e.Data); })); };
            bridge.ErrorDataReceived += (s, e) => { if (!string.IsNullOrWhiteSpace(e.Data)) win.Dispatcher.BeginInvoke(new Action(() => { if (bridge == me) Log("! " + e.Data); })); };
            bridge.Exited += (s, e) => win.Dispatcher.BeginInvoke(new Action(() => { if (bridge == me) { StopBridge(); SetState("The connection window closed. Look at the log below.", false); } }));
            bridge.Start();
            Job.Add(bridge);
            bridge.BeginOutputReadLine(); bridge.BeginErrorReadLine();
            SetState(r == "H" ? "Waiting for your friend..." : "Connecting to " + ip + "...", false);
        }

        // Redirected console output may lose letters. Use only the current
        // bridge's short UTF-8 status record, never a partial or truncated name.
        string SessionPeer(long started)
        {
            var path = Path.Combine(dir, "coop_session.txt");
            if (!File.Exists(path) || (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return null;
            byte[] bytes;
            using (var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                long length = stream.Length;
                if (length < 1 || length > 176) return null;
                bytes = new byte[(int)length];
                if (stream.Read(bytes, 0, bytes.Length) != bytes.Length) return null;
            }
            var match = Regex.Match(new UTF8Encoding(false, true).GetString(bytes),
                @"\A([1-9][0-9]{17,18}) ([HC]) 1\n([\p{L}\p{N} _.-]{1,20})\nST7 [a-f0-9]{32} [a-f0-9]{32} ([0-9A])\nL7 [1-9][0-9]{0,8}\n\z");
            if (!match.Success || match.Groups[2].Value != role || match.Groups[4].Value != playSlot ||
                (playSlot == "A" && role != "H")) return null;
            string id = match.Groups[1].Value;
            long sid;
            if (!long.TryParse(id, out sid) || sid < started || sid > DateTime.UtcNow.Ticks ||
                (bridgeSession != 0 && bridgeSession != sid) ||
                !File.Exists(Path.Combine(dir, "coop_in_" + id + ".log")) ||
                !File.Exists(Path.Combine(dir, "coop_out_" + id + ".log"))) return null;
            bridgeSession = sid;
            receiptTime = File.GetLastWriteTimeUtc(path).Ticks;
            return match.Groups[3].Value;
        }

        void RequireRestart(string reason)
        {
            if (!restartRequired) Log("! " + reason + " Both players must close the game, stop the bridge and share the save again.");
            restartRequired = true;
            online = false;
            SetState("Session ended. Close both games and reconnect.", false);
        }

        void RefreshWorld()
        {
            if (restartRequired || bridgeSession == 0) return;
            long now = DateTime.UtcNow.Ticks;
            // A frozen game may leave a perfectly valid READY file behind.
            if (online && lastWorld == "READY" && (now < readyTime || now - readyTime > ReadyExpiry))
            {
                lastWorld = "PAUSED";
                Log("[world] PAUSED (no recent confirmation)");
                SetState("World sync paused. Waiting for both games...", false);
            }
            try
            {
                var f = new FileInfo(Path.Combine(dir, "coop_world.txt"));
                if (!f.Exists || f.Length > 64 || (f.Attributes & FileAttributes.ReparsePoint) != 0) return;
                var result = Regex.Match(File.ReadAllText(f.FullName), @"\A" + bridgeSession + " " + role +
                    @" (LOADING|WAITING|READY|PAUSED|BLOCKED|BAD_SAVE|REUSED|WORLD_CHANGED|PEER_CHANGED)\n\z");
                if (!result.Success) return;
                // A final peer stop may already be in the local inbox when
                // OFFLINE arrives. Never promote a stale READY while offline.
                if (!online)
                {
                    string state = result.Groups[1].Value;
                    if (state != "BLOCKED" && state != "BAD_SAVE" && state != "REUSED" &&
                        state != "WORLD_CHANGED" && state != "PEER_CHANGED") return;
                    long ended = f.LastWriteTimeUtc.Ticks;
                    if (ended < receiptTime || ended > now) return;
                }
                if (result.Groups[1].Value == "READY")
                {
                    long written = f.LastWriteTimeUtc.Ticks;
                    if (written < receiptTime || written > now || now - written > ReadyExpiry) return;
                    readyTime = written;
                }
                if (result.Groups[1].Value == lastWorld) return;
                lastWorld = result.Groups[1].Value;
                Log("[world] " + lastWorld);
                if (lastWorld == "READY") SetState("Playing with " + peerName + ". Shared world verified.", true);
                else if (lastWorld == "LOADING") SetState("Loading the shared save...", false);
                else if (lastWorld == "WAITING") SetState("Waiting for both worlds to load...", false);
                else if (lastWorld == "PAUSED") SetState("World sync paused. Waiting for your friend...", false);
                else RequireRestart("World check failed (" + lastWorld + ").");
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        void OnBridgeLine(string l)
        {
            Log(l);
            Match m;
            if (l.StartsWith("[ONLINE]"))
            {
                if (restartRequired) return;
                online = true;
                lastWorld = "";
                readyTime = 0;
                m = Regex.Match(l, "connected to (.*) \\(");
                peerName = m.Success ? m.Groups[1].Value : "your friend";
                try
                {
                    if (bridge != null)
                    {
                        var confirmed = bridge.HasExited ? null : SessionPeer(bridge.StartTime.ToUniversalTime().Ticks);
                        if (confirmed == null) { RequireRestart("Missing or incorrect transfer receipt."); return; }
                        peerName = confirmed;
                    }
                }
                catch (Exception) { RequireRestart("Cannot verify the bridge receipt."); return; }
                SetState("Connected to " + peerName + ". Waiting for shared world...", false);
                if (F<CheckBox>("AutoStart").IsChecked == true && !startedGame) StartGame();
            }
            else if (l.StartsWith("[OFFLINE]"))
            {
                online = false;
                readyTime = 0;
                if (role == "C") playSlot = "";
                if (restartRequired) return;
                SetState(role == "H" ? "Waiting for your friend..." : "Connection lost: trying again...", false);
            }
            else if (l.StartsWith("[network] restart required:") || l.StartsWith("[save] skipped:")) RequireRestart("This pair cannot resume.");
            else if (role == "C" && (m = Regex.Match(l, @"^\[save\] resumed: same pair, slot ([0-9])$")).Success) playSlot = m.Groups[1].Value;
            else if (role == "C" && (m = Regex.Match(l, @"^\[save\] ready: wait for ONLINE, then start the game for automatic load of SLOT ([0-9])$")).Success) playSlot = m.Groups[1].Value;
            else if (l.Contains("DIFFERENT MOD VERSIONS")) Fatal("Different mod versions. Install the same Sync Test package on both PCs.");
            else if (l.Contains("DIFFERENT GAME VERSIONS")) Fatal("Different game versions: update the game on both PCs.");
            else if (l.Contains("Wrong password")) Fatal("Wrong password: use the same one on both PCs.");
            else if (l.Contains("same role")) Fatal("You both chose the same thing: one hosts, the other joins.");
        }

        // the guest stops trying again; the host keeps waiting, another friend may come
        void Fatal(string text)
        {
            if (role == "C") StopBridge();
            SetState(text, false);
        }

        void StopBridge()
        {
            var b = bridge; bridge = null; role = ""; online = false;
            playSlot = ""; startedGame = false; peerName = ""; bridgeSession = receiptTime = readyTime = 0;
            lastWorld = ""; restartRequired = false;
            if (b == null) return;
            try { if (!b.HasExited) b.Kill(); if (!b.WaitForExit(3000)) return; }
            catch (Exception) { return; }
            // A competing bridge may hold the folder or take it while our
            // process exits. Never write its session flag, even briefly.
            try
            {
                using (File.Open(Path.Combine(dir, "coop_bridge.lock"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                {
                    var p = Path.Combine(dir, "coop_session.txt");
                    if (!File.Exists(p)) return;
                    var lines = File.ReadAllLines(p);
                    if (lines.Length > 0 && lines[0].EndsWith(" 1")) { lines[0] = lines[0].Substring(0, lines[0].Length - 1) + "0"; File.WriteAllLines(p, lines); }
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        // ---------------------------------------------------------------- game
        void PrepareAutoload()
        {
            var request = Path.Combine(dir, "coop_autoload.txt");
            var pending = Path.Combine(dir, "coop_import.txt");
            if (playSlot == "")
            {
                if (role != "" || restartRequired) throw new IOException("A fresh shared save is required. Reconnect first.");
                if (File.Exists(request)) throw new IOException("An earlier autoload is pending. Reconnect with the intended save first.");
                return;
            }
            if (!online || restartRequired || (role != "H" && role != "C") ||
                !Regex.IsMatch(userDir, "^[0-9]{17}$") || !Regex.IsMatch(playSlot, role == "H" ? "^[0-9A]$" : "^[0-9]$"))
                throw new IOException("No active save selection. Reconnect first.");
            var prefix = "slot=" + userDir + "/" + userDir + "_" + (playSlot == "A" ? "AutoSave_0" : playSlot) + "\ntime=";
            var now = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds;
            if (role == "C")
            {
                // Only the bridge knows the guest target. Never reconstruct or refresh its request.
                var text = File.Exists(request) ? File.ReadAllText(request) : "";
                long stamp;
                if (!File.Exists(pending) || !text.StartsWith(prefix, StringComparison.Ordinal) ||
                    !long.TryParse(text.Substring(prefix.Length), out stamp) || text != prefix + stamp + "\n" ||
                    stamp > now || stamp < now - 600)
                    throw new IOException("Guest import missing, changed or expired. Reconnect with the intended save.");
            }
            else
            {
                if (role != "H" || File.Exists(pending)) throw new IOException("Resolve the pending guest import before hosting.");
                File.WriteAllText(request, prefix + now + "\n");
            }
            Log("The game will load slot " + playSlot + " by itself.");
        }

        void StartGame()
        {
            if (role != "" && (restartRequired || startedGame)) { Log("Stop and reconnect before starting a new game."); return; }
            if (Process.GetProcessesByName(Path.GetFileNameWithoutExtension(GameExe)).Length > 0) { Log("The game is already open."); startedGame = true; return; }
            SaveDiagnostics(false);
            try
            {
                PrepareAutoload();
                Process.Start(new ProcessStartInfo(Path.Combine(dir, GameExe)) { WorkingDirectory = dir, UseShellExecute = true });
                startedGame = true;
                if (role != "") F<Button>("PlayBtn").IsEnabled = false;
                Log("Game started.");
            }
            catch (Exception ex) { Log("! Could not start the game: " + ex.Message); }
        }

        // ---------------------------------------------------------------- friends on the network
        static List<Tuple<IPAddress, IPAddress>> LocalAddresses()
        {
            var r = new List<Tuple<IPAddress, IPAddress>>();
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up || ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                foreach (var a in ni.GetIPProperties().UnicastAddresses)
                {
                    if (a.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var s = a.Address.ToString();
                    if (s.StartsWith("169.254.") || s.StartsWith("127.")) continue;
                    var mask = a.IPv4Mask ?? IPAddress.Parse("255.255.255.0");
                    var ip = a.Address.GetAddressBytes(); var mk = mask.GetAddressBytes(); var bc = new byte[4];
                    for (int i = 0; i < 4; i++) bc[i] = (byte)(ip[i] | ~mk[i]);
                    r.Add(Tuple.Create(a.Address, new IPAddress(bc)));
                }
            }
            return r;
        }

        // VPN addresses first: those are the ones a friend outside the house can reach
        string InviteCode()
        {
            var all = LocalAddresses().Select(a => a.Item1.ToString()).ToList();
            var pick = all.FirstOrDefault(a => a.StartsWith("25.") || a.StartsWith("26.") || a.StartsWith("100.")) ?? all.FirstOrDefault();
            if (pick == null) return "no network";
            var b = IPAddress.Parse(pick).GetAddressBytes();
            return "NTLC-" + string.Concat(b.Select(x => x.ToString("X2")));
        }

        public static bool ParseAddress(string t, out string ip, out int port)
        {
            ip = null; port = TcpPort;
            t = t.Trim();
            var m = Regex.Match(t, "^NTLC-([0-9A-Fa-f]{8})$");
            if (m.Success)
            {
                var h = m.Groups[1].Value;
                ip = string.Join(".", Enumerable.Range(0, 4).Select(i => Convert.ToInt32(h.Substring(i * 2, 2), 16).ToString()));
                return true;
            }
            m = Regex.Match(t, @"^([0-9]{1,3}(?:\.[0-9]{1,3}){3})(?::([0-9]{1,5}))?$");
            IPAddress a;
            if (!m.Success || !IPAddress.TryParse(m.Groups[1].Value, out a)) return false;
            if (m.Groups[2].Success) port = int.Parse(m.Groups[2].Value);
            if (port < 1 || port > 65535) return false;
            ip = a.ToString();
            return true;
        }

        void StartDiscovery()
        {
            try
            {
                udp = new UdpClient();
                udp.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
                udp.Client.Bind(new IPEndPoint(IPAddress.Any, UdpPort));
                udp.EnableBroadcast = true;
                var th = new Thread(Listen) { IsBackground = true };
                th.Start();
            }
            catch (SocketException ex)
            {
                if (udp != null) udp.Close();
                udp = null;
                Log("Friends on the network are not available. Join by address or code. " + ex.Message);
            }
        }

        // Only an unpaired host accepts a new guest. A broken connection
        // belongs to the original pair until both sides stop their bridges.
        string MyState()
        {
            if (role == "") return "I";
            if (restartRequired) return role + "R";
            if (!online) return bridgeSession == 0 ? role : role + "P";
            if (lastWorld == "PAUSED") return role + "P";
            if (lastWorld != "READY") return role + "W";
            long age = DateTime.UtcNow.Ticks - readyTime;
            return role + (age >= 0 && age <= ReadyExpiry ? "O" : "P");
        }

        static string StateLabel(string state)
        {
            if (state == "I") return "in the launcher";
            if (state == "H") return "host, waiting for a guest";
            if (state == "C") return "guest, connecting";
            string who = state[0] == 'H' ? "host, " : "guest, ";
            if (state[1] == 'O') return who + "playing";
            if (state[1] == 'W') return who + "waiting for both worlds";
            if (state[1] == 'P') return who + "sync paused";
            return who + "restart required";
        }

        // NTLC7 discovery is independent of the TCP bridge and NTLC- address
        // codes. Older INVITE packets carried a password. Never parse them.
        string DiscoveryMessage(string recipient)
        {
            string state = MyState();
            if (recipient != null && (state != "H" || !Regex.IsMatch(recipient, @"\A[0-9a-f]{12}\z"))) return null;
            string msg = string.Join("\t", "NTLC7", recipient == null ? "HELLO" : "INVITE",
                nonce, CleanName(), state, modVersion, gameBuild, TcpPort.ToString());
            return recipient == null ? msg : msg + "\t" + recipient;
        }

        Peer ReadDiscovery(string message, string from)
        {
            var f = message.Split('\t');
            if (f.Length < 8 || f[0] != "NTLC7" || f[2] == nonce || !Regex.IsMatch(f[2], @"\A[0-9a-f]{12}\z")) return null;
            bool invite = f[1] == "INVITE";
            if (invite ? f.Length != 9 || f[8] != nonce || f[4] != "H" : f.Length != 8 || f[1] != "HELLO") return null;
            if (!Regex.IsMatch(f[3], @"\A[\p{L}\p{N} _.-]{1,20}\z") || !Regex.IsMatch(f[4], @"\A(?:I|[HC][WOPR]?)\z")
                || !Regex.IsMatch(f[5], @"\A(?:none|[0-9A-F]{8})\z") || !Regex.IsMatch(f[6], @"\A[0-9]{1,19}\z")) return null;
            int port;
            if (!int.TryParse(f[7], out port) || port < 1 || port > 65535) return null;
            return new Peer { Nonce = f[2], Name = f[3], State = f[4], Mod = f[5], Game = f[6],
                Ip = from, Port = port, Seen = DateTime.UtcNow, Invitation = invite };
        }

        void Announce()
        {
            if (udp == null) return;
            var data = Encoding.UTF8.GetBytes(DiscoveryMessage(null));
            var targets = LocalAddresses().Select(a => a.Item2).Concat(new[] { IPAddress.Broadcast }).Distinct();
            foreach (var t in targets) { try { udp.Send(data, data.Length, new IPEndPoint(t, UdpPort)); } catch (Exception) { } }
        }

        void Listen()
        {
            var any = new IPEndPoint(IPAddress.Any, 0);
            while (true)
            {
                byte[] d;
                try { d = udp.Receive(ref any); } catch (Exception) { return; }
                if (d.Length > 600) continue;
                var p = ReadDiscovery(Encoding.UTF8.GetString(d), any.Address.ToString());
                if (p == null) continue;
                lock (peerLock) peers[p.Nonce] = p;
                if (p.Invitation) win.Dispatcher.BeginInvoke(new Action(() => OnInvite(p)));
            }
        }

        bool Available(Peer p, string state)
        {
            if (restartRequired || p.State != state || Problem(p) != null) return false;
            Peer current;
            lock (peerLock)
                return peers.TryGetValue(p.Nonce, out current) && current.State == state && current.Ip == p.Ip
                    && current.Port == p.Port && current.Name == p.Name && Problem(current) == null
                    && (DateTime.UtcNow - current.Seen).TotalSeconds <= 7;
        }

        bool asking;
        void OnInvite(Peer p)
        {
            if (role != "" || asking || !Available(p, "H")) return;
            asking = true;
            try
            {
                Log("Invite from " + p.Name + " (" + p.Ip + ").");
                win.Activate();
                var r = MessageBox.Show(win, p.Name + " (" + p.Ip + ") invites you to play. Fill in the address?\n\n"
                    + "Check the address with your friend. Enter the password you agreed privately, then click Join.",
                    "Not the Last Caretaker", MessageBoxButton.YesNo);
                if (r == MessageBoxResult.Yes) AcceptInvite(p);
            }
            finally { asking = false; }
        }

        void AcceptInvite(Peer p)
        {
            if (!p.Invitation || role != "" || !Available(p, "H")) return;
            F<TextBox>("JoinAddress").Text = p.Ip + (p.Port == TcpPort ? "" : ":" + p.Port);
            F<TextBox>("Password").Focus();
            F<TextBox>("Password").SelectAll();
        }

        void Invite(Peer p)
        {
            if (udp == null || !Available(p, "I")) return;
            var msg = DiscoveryMessage(p.Nonce);
            if (msg == null) return;
            var data = Encoding.UTF8.GetBytes(msg);
            try
            {
                udp.Send(data, data.Length, new IPEndPoint(IPAddress.Parse(p.Ip), UdpPort));
                Log("Invite sent to " + p.Name + ". Share the password privately.");
            }
            catch (SocketException) { Log("! Invite not sent."); }
        }

        string Problem(Peer p)
        {
            if (p.Mod != modVersion) return "different mod version";
            if (p.Game != gameBuild && p.Game != "0" && gameBuild != "0") return "different game version (" + GameName(p.Game) + ")";
            return null;
        }

        void RefreshPeers()
        {
            List<Peer> list;
            lock (peerLock)
            {
                foreach (var k in peers.Where(x => (DateTime.UtcNow - x.Value.Seen).TotalSeconds > 7).Select(x => x.Key).ToList()) peers.Remove(k);
                list = peers.Values.OrderBy(p => p.Name).ToList();
            }
            var panel = F<StackPanel>("PeerList");
            panel.Children.Clear();
            F<TextBlock>("NoPeers").Visibility = list.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            foreach (var p in list)
            {
                var problem = Problem(p);
                string what = StateLabel(p.State);
                var row = new Grid { Margin = new Thickness(0, 0, 0, 8) };
                row.ColumnDefinitions.Add(new ColumnDefinition());
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var texts = new StackPanel();
                texts.Children.Add(new TextBlock { Text = p.Name, FontSize = 16, FontWeight = FontWeights.SemiBold, Foreground = (Brush)win.FindResource("Ink") });
                texts.Children.Add(new TextBlock
                {
                    Text = p.Ip + "   \u00b7   " + what + (problem != null ? "   \u00b7   " + problem : ""),
                    TextWrapping = TextWrapping.Wrap,
                    Foreground = (Brush)win.FindResource(problem != null ? "Warn" : "Muted"), FontSize = 13, Margin = new Thickness(0, 2, 0, 0)
                });
                row.Children.Add(texts);
                Button b = null;
                if (!restartRequired && p.State == "H" && role == "") { b = new Button { Content = "Join" }; var pp = p; b.Click += (s, e) => TryJoinPeer(pp); }
                else if (MyState() == "H" && p.State == "I") { b = new Button { Content = "Invite" }; var pp = p; b.Click += (s, e) => Invite(pp); }
                if (b != null)
                {
                    b.Style = (Style)win.FindResource("Small");
                    b.IsEnabled = problem == null;
                    if (problem != null) b.ToolTip = "Both players need the same mod and game version";
                    Grid.SetColumn(b, 1);
                    row.Children.Add(b);
                }
                var card = new Border { Style = (Style)win.FindResource("Row"), Child = row };
                panel.Children.Add(card);
            }
        }

        void TryJoinPeer(Peer p)
        {
            if (role != "" || !Available(p, "H")) return;
            F<TextBox>("JoinAddress").Text = p.Ip + (p.Port == TcpPort ? "" : ":" + p.Port);
            Join(p.Ip, p.Port, F<TextBox>("Password").Text.Trim());
        }

        // Save only the bounded diagnostic tail before UE4SS opens the next log.
        // This is independent of Save local logs and never reads a wire, save or settings file.
        static class Diagnostics
        {
            const int Tail = 32 * 1024 * 1024, Limit = 4 * 1024 * 1024, Slots = 3;
            const int Block = 256 * 1024, MaxLine = 512, ScanMs = 1200, TotalMs = 2000;
            const string Group = @"(?:session|save|chest|cargo|recycle|xp|night|water|boat|cable|build|net|avatar|phone|quest|perf)";
            const string Key = @"[a-z][a-z0-9_]{0,19}";
            const string Clock = @"(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]\.[0-9]{3}";
            const string Body = @"(?:open (?:start|resume)|event " + Group + " " + Key + @"(?: -?[0-9]{1,10}){0,8}" +
                @"|stats " + Group + @" span=[0-9]{1,12}(?: " + Key + @"=(?:[0-9]{1,16}|[0-9]{1,8}/-?[0-9]{1,16}/-?[0-9]{1,10}/-?[0-9]{1,10})){1,72}" +
                @"|limit " + Group + @" skipped=[0-9]{1,12}(?: metrics=[0-9]{1,12})?|window (?:change|link|clock|period|stop)" +
                @" span=[0-9]{1,12} events=[0-9]{1,12} skipped=[0-9]{1,12} invalid=[0-9]{1,12} failed=[0-9]{1,12})";
            const string Data = @"\[Coop\] diag7 v=1 role=(?<role>[HC]) run=(?<run>[0-7][0-9a-f]{7})" +
                @" link=[1-9][0-9]{0,8} n=(?<number>[1-9][0-9]{0,11}) t=[0-9]{1,12} " + Body;
            static readonly Regex Raw = new Regex(@"\A\[[0-9]{4}-[0-9]{2}-[0-9]{2} (?<time>" + Clock +
                @")[0-9]{0,4}\] \[Lua\] (?<data>" + Data + @")\z", RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
            static readonly Regex Saved = new Regex(@"\A\[" + Clock + @"\] " + Data + @"\z", RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
            // Same privacy rule as [0-9]{17}, also for a long digit sequence inside a valid key.
            static bool LongNumber(string raw)
            {
                int digits = 0;
                foreach (char c in raw)
                    if (c < '0' || c > '9') digits = 0;
                    else if (++digits == 17) return true;
                return false;
            }

            // Carry only the start of a split line, including space for a BOM, CR and an overflow byte.
            // A negative carry skips an incomplete final line, even across multiple blocks.
            static IEnumerable<string> Lines(FileStream f, Stopwatch timer)
            {
                const int extra = MaxLine + 5;
                var data = new byte[Block + extra];
                int carry = -1;
                long pos = f.Length, floor = Math.Max(0, pos - Tail);
                while (pos > floor && timer.ElapsedMilliseconds < ScanMs)
                {
                    int size = (int)Math.Min(pos - floor, Block);
                    pos -= size;
                    f.Position = pos;
                    for (int i = 0, n; i < size; i += n)
                    {
                        n = f.Read(data, i, size - i);
                        if (n == 0) throw new EndOfStreamException();
                    }
                    if (carry > 0 && size < Block) Buffer.BlockCopy(data, Block, data, size, carry);
                    int end = size + carry;
                    if (carry < 0)
                    {
                        while (end >= 0 && data[end] != 10) end--;
                        if (end < 0) continue;
                    }
                    carry = 0;
                    for (int start; end > 0; end = start)
                    {
                        start = end - 1;
                        while (start >= 0 && data[start] != 10) start--;
                        if (start < 0 && pos > 0)
                        {
                            carry = Math.Min(end, extra);
                            Buffer.BlockCopy(data, 0, data, Block, carry);
                            break;
                        }
                        int p = start + 1, last = data[end-1] == 13 ? end-1 : end;
                        if (p == 0 && last >= 3 && data[0] == 239 && data[1] == 187 && data[2] == 191) p += 3;
                        if (last - p < 80 || last - p > MaxLine || data[p] != '[') continue;
                        // With three to seven fractional digits, "[Coop]" starts at byte 32..36.
                        int tag = Array.IndexOf(data, (byte)'[', p + 32, 5);
                        if (tag < 0 || data[tag+1] != 'C' || data[tag+7] != 'd') continue;
                        yield return Encoding.ASCII.GetString(data, p, last - p);
                    }
                }
            }

            static ArraySegment<byte> LastRun(string game, out string role, Stopwatch timer)
            {
                role = null;
                var folder = new DirectoryInfo(Path.Combine(game, "ue4ss"));
                if (!folder.Exists || (folder.Attributes & FileAttributes.ReparsePoint) != 0) return default(ArraySegment<byte>);
                var file = new FileInfo(Path.Combine(folder.FullName, "UE4SS.log"));
                if (!file.Exists || (file.Attributes & FileAttributes.ReparsePoint) != 0) return default(ArraySegment<byte>);
                var bytes = new byte[16 * 1024];
                string run = null;
                long number = long.MaxValue;
                int total = 0;
                using (var f = File.Open(file.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                foreach (var raw in Lines(f, timer))
                {
                    if (timer.ElapsedMilliseconds >= ScanMs) break;
                    var m = Raw.Match(raw);
                    if (!m.Success || LongNumber(raw)) continue;
                    string who = m.Groups["role"].Value, id = m.Groups["run"].Value;
                    long seq = long.Parse(m.Groups["number"].Value, System.Globalization.CultureInfo.InvariantCulture);
                    if (run != null && (who != role || id != run || seq >= number)) break;
                    string clean = "[" + m.Groups["time"].Value + "] " + m.Groups["data"].Value + "\n";
                    if (total + clean.Length > Limit) break;
                    // Prepend ASCII rows directly. No list of strings or full UTF-16 snapshot.
                    if (total + clean.Length > bytes.Length)
                    {
                        var larger = new byte[bytes.Length * 2];
                        Buffer.BlockCopy(bytes, bytes.Length-total, larger, larger.Length-total, total);
                        bytes = larger;
                    }
                    total += clean.Length;
                    Encoding.ASCII.GetBytes(clean, 0, clean.Length, bytes, bytes.Length-total);
                    role = who; run = id; number = seq;
                    if (raw.EndsWith(" open start", StringComparison.Ordinal)) break;
                }
                return new ArraySegment<byte>(bytes, bytes.Length-total, total);
            }

            static bool Same(FileInfo file, ArraySegment<byte> text, Stopwatch timer)
            {
                using (var input = file.OpenRead())
                {
                    var block = new byte[32768];
                    if (input.Length != text.Count) return false;
                    for (int pos = 0, size; pos < text.Count; pos += size)
                    {
                        if (timer.ElapsedMilliseconds >= TotalMs) return false;
                        size = input.Read(block, 0, Math.Min(block.Length, text.Count-pos));
                        if (size == 0) return false;
                        for (int i = 0; i < size; i++)
                            if (block[i] != text.Array[text.Offset + pos + i]) return false;
                    }
                    return true;
                }
            }

            static bool OurSlot(FileInfo file, string role, Stopwatch timer)
            {
                try
                {
                    using (var input = file.Open(FileMode.Open, FileAccess.Read, FileShare.None))
                    using (var reader = new StreamReader(input))
                    {
                        if (input.Length == 0 || input.Length > Limit) return false;
                        // Validate old snapshots to EOF before rotation, with bounded lines even in a damaged slot.
                        var row = new char[MaxLine+1];
                        bool found = false;
                        int used = 0;
                        for (int c; (c = reader.Read()) >= 0; )
                        {
                            if (c != '\n')
                            {
                                if (used == row.Length) return false;
                                row[used++] = (char)c;
                                continue;
                            }
                            if (used > 0 && row[used-1] == '\r') used--;
                            if (used > MaxLine || timer.ElapsedMilliseconds >= TotalMs ||
                                Saved.Match(new string(row, 0, used)).Groups["role"].Value != role) return false;
                            used = 0;
                            found = true;
                        }
                        return found && used == 0;
                    }
                }
                catch (IOException) { return false; }
                catch (UnauthorizedAccessException) { return false; }
            }

            public static string Capture(string game, string dest)
            {
                string role;
                var timer = Stopwatch.StartNew();
                var text = LastRun(game, out role, timer);
                if (text.Count == 0) return null;
                var folder = Directory.CreateDirectory(dest);
                if ((folder.Attributes & FileAttributes.ReparsePoint) != 0) throw new IOException();
                var slots = new List<FileInfo>();
                for (int i = 1; i <= Slots; i++)
                {
                    var file = new FileInfo(Path.Combine(folder.FullName, "diag7-" + role + "-" + i + ".log"));
                    if (File.Exists(file.FullName + ".pending") || Directory.Exists(file.FullName)) continue;
                    if (file.Exists)
                    {
                        if ((file.Attributes & (FileAttributes.ReparsePoint | FileAttributes.ReadOnly)) != 0 || file.Length > Limit) continue;
                        try { if (file.Length == text.Count && Same(file, text, timer)) return file.FullName; }
                        catch (IOException) { continue; }
                        catch (UnauthorizedAccessException) { continue; }
                    }
                    slots.Add(file);
                }
                // Only replace our own snapshots. A damaged or interrupted slot is left untouched.
                string temp = null;
                foreach (var slot in slots.OrderBy(f => f.Exists).ThenBy(f => f.LastWriteTimeUtc))
                {
                    if (timer.ElapsedMilliseconds >= TotalMs) break;
                    if (slot.Exists && !OurSlot(slot, role, timer)) continue;
                    if (temp == null)
                    {
                        temp = slot.FullName + ".pending";
                        using (var f = File.Open(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                        {
                            f.Write(text.Array, text.Offset, text.Count);
                            f.Flush(true);
                        }
                    }
                    try
                    {
                        if (slot.Exists) File.Replace(temp, slot.FullName, null);
                        else File.Move(temp, slot.FullName);
                        return slot.FullName;
                    }
                    catch (IOException) { if (!File.Exists(temp)) throw; }
                }
                // A competing reader can lock a slot between checking and replacing it.
                // Keep the fully written pending snapshot instead of removing any older file.
                if (temp != null) return temp;
                throw new IOException();
            }
        }

        void SaveDiagnostics(bool show)
        {
            try
            {
                var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (string.IsNullOrEmpty(local)) throw new IOException();
                var folder = Path.Combine(local, "NTLC-Diag7");
                var path = Diagnostics.Capture(dir, folder);
                if (!show) return;
                if (path != null)
                {
                    try { Process.Start("explorer.exe", "/select,\"" + path + "\""); }
                    catch (Exception) { Open(folder); }
                }
                else if (Directory.Exists(folder) && (File.GetAttributes(folder) & FileAttributes.ReparsePoint) == 0) Open(folder);
                MessageBox.Show(win, (path == null ? "No complete co-op diagnostics in the latest log tail." :
                    "Saved " + Path.GetFileName(path) + " in Local AppData\\NTLC-Diag7.") +
                    "\n\nKeep these files private. To keep a particular run, copy the file elsewhere. The launcher keeps the last three snapshots per role.",
                    "Not the Last Caretaker");
            }
            catch (Exception)
            {
                if (show) MessageBox.Show(win, "Could not save the diagnostics. Use Save local logs before starting the game again. Keep the ZIP private.", "Not the Last Caretaker");
                else Log("Co-op diagnostics could not be saved.");
            }
        }

        // ---------------------------------------------------------------- local logs
        void SaveLogs()
        {
            SaveDiagnostics(false);
            try
            {
                var info = string.Format("Mod Sync Test ({0})\r\nGame {1}\r\nLauncher {2}\r\nWindows {3}\r\n", modVersion, GameName(gameBuild), LauncherVersion, Environment.OSVersion.VersionString);
                var zip = CollectLogs(dir, info + "\r\n--- launcher\r\n" + F<TextBox>("LogBox").Text, Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory));
                Process.Start("explorer.exe", "/select,\"" + zip + "\"");
                MessageBox.Show(win, "Local log archive on your desktop\n" + Path.GetFileName(zip) + "\n\nKeep this file private. It may contain player names, save IDs, file paths and connection data. Share only a description and your mod code.", "Not the Last Caretaker");
            }
            catch (Exception ex) { MessageBox.Show(win, "Could not collect the logs: " + ex.Message, "Not the Last Caretaker"); }
        }

        // the game log, the messages of the last session and the launcher's own log; never the settings (they hold the password)
        public static string CollectLogs(string gameDir, string launcherLog, string outDir)
        {
            var zip = Path.Combine(outDir, "NotTheLastCaretaker_logs_" + DateTime.Now.ToString("yyyyMMdd_HHmmss") + ".zip");
            var ip = new Regex("\\b\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}\\b");
            using (var z = ZipFile.Open(zip, ZipArchiveMode.Create))
            {
                Action<string, string> add = (name, text) =>
                {
                    var e = z.CreateEntry(name);
                    using (var w = new StreamWriter(e.Open(), new UTF8Encoding(false))) w.Write(text);
                };
                var account = new Regex(@"(?<!\d)\d{17}(?!\d)");
                var userPath = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                Func<string, string> scrub = line =>
                {
                    string local = string.IsNullOrEmpty(userPath) ? line :
                        line.Replace(userPath, "%USERPROFILE%").Replace(userPath.Replace('\\','/'), "%USERPROFILE%");
                    return account.Replace(ip.Replace(local, "x.x.x.x"), "<account>");
                };
                // A long night can produce hundreds of MB of telemetry. Stream
                // one line at a time, and leave the network files untouched.
                Action<string, string, bool> include = (name, path, wire) =>
                {
                    if (!File.Exists(path) || (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return;
                    using (var input = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var reader = new StreamReader(input))
                    using (var w = new StreamWriter(z.CreateEntry(name).Open(), new UTF8Encoding(false)))
                    {
                        w.NewLine = "\n";
                        string line;
                        while ((line = reader.ReadLine()) != null)
                        {
                            if (!wire) { w.WriteLine(scrub(line)); continue; }
                            if (line.StartsWith("s7\t", StringComparison.Ordinal) ||
                                line.StartsWith("b7\t", StringComparison.Ordinal) ||
                                line.StartsWith("y7\t", StringComparison.Ordinal))
                            {
                                // Berth and recovery messages also carry the world and both handshake tokens.
                                string allowed = line[0] == 's' ? "BGHRX" : line[0] == 'b' ? "BQA" : "LADVF";
                                string op = line.Length >= 5 && line[4] == '\t' && allowed.IndexOf(line[3]) >= 0
                                    ? line[3].ToString() : "?";
                                w.WriteLine(line.Substring(0, 2) + "\t" + op + "\t<session>");
                                continue;
                            }
                            // Only the tagged removal carries two y7 tokens. Keep ordinary R records intact.
                            if (line.StartsWith("R\t", StringComparison.Ordinal))
                            {
                                int tag = line.IndexOf('\t', 2);
                                if (tag >= 0 && (line.IndexOf("\ty7\t", 2, StringComparison.Ordinal) == tag ||
                                    (line.Length == tag + 3 && line.EndsWith("\ty7", StringComparison.Ordinal))))
                                {
                                    w.WriteLine("R\ty7\t<session>");
                                    continue;
                                }
                            }
                            int pos = line.LastIndexOf("\t@7", StringComparison.Ordinal);
                            if (pos >= 0 && line.Length - pos <= 19) line = line.Substring(0, pos);
                            // Cargo, recycler and extended removal records also
                            // carry the transfer ID. Keep p6 image fingerprints.
                            int key = line.StartsWith("m7\t", StringComparison.Ordinal) ||
                                line.StartsWith("i7\t", StringComparison.Ordinal) ? 2 :
                                line.StartsWith("D\t", StringComparison.Ordinal) ? 4 : -1;
                            if (key >= 0)
                            {
                                string[] fields = line.Split('\t');
                                if (fields.Length > key)
                                {
                                    fields[key] = "<session>";
                                    line = string.Join("\t", fields);
                                }
                            }
                            w.WriteLine(line);
                        }
                    }
                };
                add("launcher.txt", scrub(launcherLog ?? ""));
                include("UE4SS.log", Path.Combine(gameDir, "ue4ss", "UE4SS.log"), false);
                // Never mix the inbound traffic of one run with another run.
                var paired = new DirectoryInfo(gameDir).GetFiles("coop_in_*.log")
                    .Select(f => Regex.Match(f.Name, @"\Acoop_in_([1-9][0-9]{17,18})\.log\z"))
                    .Where(m => m.Success).Select(m => m.Groups[1].Value)
                    .OrderByDescending(x => x.Length).ThenByDescending(x => x, StringComparer.Ordinal);
                foreach (string id in paired)
                {
                    var incoming = new FileInfo(Path.Combine(gameDir, "coop_in_" + id + ".log"));
                    var outgoing = new FileInfo(Path.Combine(gameDir, "coop_out_" + id + ".log"));
                    if (!incoming.Exists || !outgoing.Exists ||
                        ((incoming.Attributes | outgoing.Attributes) & FileAttributes.ReparsePoint) != 0 ||
                        (incoming.Length == 0 && outgoing.Length == 0)) continue;
                    include("coop_in.log", incoming.FullName, true);
                    include("coop_out.log", outgoing.FullName, true);
                    break;
                }
            }
            return zip;
        }

        // Keep the public version helpers for existing callers and launcher/tests.ps1.
        public static int[] VersionParts(string tag)
        {
            var m = Regex.Matches(tag ?? "", "\\d+");
            return m.Cast<Match>().Take(3).Select(x => int.Parse(x.Value)).Concat(new[] { 0, 0, 0 }).Take(3).ToArray();
        }

        public static bool Newer(string remote, string local)
        {
            if (string.IsNullOrEmpty(local)) return !string.IsNullOrEmpty(remote);
            var a = VersionParts(remote); var b = VersionParts(local);
            for (int i = 0; i < 3; i++) if (a[i] != b[i]) return a[i] > b[i];
            return false;
        }
    }
}
