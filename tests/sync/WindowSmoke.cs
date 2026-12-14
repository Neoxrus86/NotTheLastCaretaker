// Offline, no Show/Activate/Application.Run. Compile with Framework csc and WPF.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Runtime.Serialization;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Markup;

static class WindowSmoke
{
    const BindingFlags Local = BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.DeclaredOnly;
    const string Live = "37 H 1\nfixture only\n";
    static string folder, session, file, exe;
    static Type launcher;
    static object app;
    static bool native;

    [DllImport("kernel32.dll")] static extern bool SetDefaultDllDirectories(uint flags);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    static void Require(bool ok, string what) { if (!ok) throw new Exception(what); }
    static void Set(string name, object value) { launcher.GetField(name, Local).SetValue(app, value); }

    // Require exactly the optimized Framework compiler's direct call to
    // StopBridge. Also verify that OnStartup wires this method to Closing.
    static CancelEventHandler FindHandler()
    {
        var stop = launcher.GetMethod("StopBridge", Local);
        var startup = launcher.GetMethod("OnStartup", Local);
        var close = launcher.GetMethods(Local).Single(m =>
            m.Name.StartsWith("<OnStartup>") && m.ReturnType == typeof(void) &&
            m.GetParameters().Select(p => p.ParameterType).SequenceEqual(
                new Type[] { typeof(object), typeof(CancelEventArgs) }));
        var body = close.GetMethodBody().GetILAsByteArray();
        Require(body.Length == 7 && body[0] == 0x02 && body[1] == 0x28 &&
                BitConverter.ToInt32(body, 2) == stop.MetadataToken && body[6] == 0x2a,
                "unrecognized closing delegate");
        var il = startup.GetMethodBody().GetILAsByteArray();
        bool wired = false;
        for (int i = 0; i + 16 <= il.Length; i++)
        {
            if (il[i] == 0xfe && il[i+1] == 0x06 && BitConverter.ToInt32(il, i+2) == close.MetadataToken &&
                il[i+6] == 0x73 && il[i+11] == 0x6f)
            {
                var add = startup.Module.ResolveMethod(BitConverter.ToInt32(il, i+12));
                wired = add.Name == "add_Closing" && add.DeclaringType == typeof(Window);
            }
        }
        Require(wired, "OnStartup does not wire the expected Window.Closing delegate");
        return (CancelEventHandler)Delegate.CreateDelegate(typeof(CancelEventHandler), app, close);
    }

    static void ConfirmLock()
    {
        try
        {
            using (File.Open(file, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) {}
        }
        catch (IOException e)
        {
            if ((e.HResult & 65535) == 32) return; // ERROR_SHARING_VIOLATION
            throw;
        }
        throw new Exception("owner lock missing");
    }

    // No WPF types are loaded by Main before System32-only DLL search is active.
    [MethodImpl(MethodImplOptions.NoInlining)]
    static void Probe(string mode, string hash)
    {
        var assembly = Assembly.LoadFile(exe);
        launcher = assembly.GetType("NotTheLastCaretaker.Launcher", true);
        // Bypass the Application constructor entirely. No queued OnStartup,
        // discovery timer, settings, known folders, updater, or game process.
        app = FormatterServices.GetUninitializedObject(launcher);
        Set("dir", folder);
        var handler = FindHandler();
        var ui = assembly.GetType("NotTheLastCaretaker.Ui", true);
        var window = (Window)XamlReader.Parse((string)ui.GetField("Xaml").GetRawConstantValue());
        Set("win", window);
        window.ShowActivated = false;
        window.ShowInTaskbar = false;
        window.IsEnabled = false;
        int closing = 0, closed = 0;
        window.Closing += handler;
        window.Closing += (s,e) => { closing++; };
        window.Closed += (s,e) => { closed++; };
        var hwnd = native ? new WindowInteropHelper(window).EnsureHandle() : IntPtr.Zero;
        Require(!window.IsVisible && (!native || (IsWindow(hwnd) && !IsWindowVisible(hwnd))), "hidden window");

        if (mode == "peer")
        {
            ConfirmLock();
            Require(File.ReadAllText(session) == Live, "peer startup");
            window.Close();
            ConfirmLock();
            Require(File.ReadAllText(session) == Live, "secondary close reset owner session");
        }
        else
        {
            Set("role", "H"); Set("online", true);
            using (var peer = new Process())
            {
                using (var lk = File.Open(file, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
                {
                    using (var s = new StreamWriter(File.Open(session, FileMode.CreateNew, FileAccess.Write)))
                        s.Write(Live);
                    var original = File.ReadAllBytes(session);
                    peer.StartInfo = new ProcessStartInfo(Assembly.GetExecutingAssembly().Location,
                        "peer " + hash + (native ? " hwnd" : " objects"))
                        { UseShellExecute = false, CreateNoWindow = true,
                          RedirectStandardOutput = true, RedirectStandardError = true };
                    Require(peer.Start(), "peer failed to start");
                    Require(peer.WaitForExit(15000) && peer.HasExited, "peer timeout");
                    var status = peer.StandardOutput.ReadToEnd().Trim();
                    var error = peer.StandardError.ReadToEnd().Trim();
                    Require(peer.ExitCode == 0 && status.StartsWith("PASS peer"), "peer failed " + error);
                    Console.WriteLine(status);
                    Require(closing == 0 && closed == 0 && (!native || IsWindow(hwnd)), "owner still open");
                    Require(original.SequenceEqual(File.ReadAllBytes(session)), "owner bytes changed");
                }
                // Test the owner close path with an already exited test process.
                // Never assign a running child or a third-party process to bridge.
                Require(peer.HasExited, "child must have exited");
                Set("bridge", peer);
                window.Close();
                Require(File.ReadAllText(session).Replace("\r", "") == Live.Replace(" H 1", " H 0"),
                        "owner close failed to mark offline");
            }
        }
        Require(closing == 1 && closed == 1 && (!native || !IsWindow(hwnd)), "window did not close once");
        Console.WriteLine("PASS " + mode + (native ? " hidden HWND" : " WPF object"));
    }

    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            Require(args.Length == 3 && (args[0] == "owner" || args[0] == "peer") &&
                    (args[2] == "hwnd" || args[2] == "objects"), "arguments");
            Require(SetDefaultDllDirectories(0x800), "system DLL search");
            native = args[2] == "hwnd";
            folder = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "fixture");
            session = Path.Combine(folder, "coop_session.txt");
            file = Path.Combine(folder, "coop_bridge.lock");
            exe = Path.Combine(folder, "Launcher", "NotTheLastCaretaker.exe");
            Require(File.ReadAllText(Path.Combine(folder, "only.test")) == "window-smoke", "marker");
            Require(!File.Exists(Path.Combine(folder, "CoopBridge.ps1")) &&
                    !File.Exists(Path.Combine(folder, "VoyageSteam-Win64-Shipping.exe")), "fixture");
            using (var sha = SHA256.Create())
            using (var stream = File.OpenRead(exe))
            {
                var expected = BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "");
                Require(expected == args[1], "EXE digest");
                Probe(args[0], expected);
            }
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine("FAIL " + ex.GetBaseException().Message);
            return 1;
        }
    }
}
