// Private worker for loopback_smoke.py. Only generated data under the
// temporary working directory. The application entry point is never called.
using System;
using System.IO;
using System.Text;
using System.Reflection;
using System.Runtime.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Windows.Interop;
using System.Linq;
using System.Threading;
using System.Diagnostics;
using System.Collections.Concurrent;
using System.ComponentModel;

class Probe
{
    const BindingFlags Local = BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.DeclaredOnly;
    static readonly ConcurrentQueue<string> lines = new ConcurrentQueue<string>();
    static object app;
    static Type launcher;
    static Window window;
    static Process child;
    static string dir, mode, port, role, nick, slot;
    static int online;
    static bool up, race, wide;
    static bool refusing, refused;
    static string closing = "";
    // Only test-owned labels and numeric codes may reach stdout. Never print
    // the launch command, session file, bridge text or a raw exception message.
    sealed class ProbeFailure : Exception
    {
        public ProbeFailure(string label) : base(label) { }
    }
    static string last = "starting", fault = "none";
    static int retries;
    static void Check(bool ok,string why) { if (!ok) throw new ProbeFailure(why); }
    static void Set(string name, object val) { launcher.GetField(name,Local).SetValue(app,val); }
    static object Get(string name) { return launcher.GetField(name,Local).GetValue(app); }
    static object Call(string method, params object[] args) { return launcher.GetMethod(method,Local).Invoke(app,args); }
    static string PathHere(string file) { return Path.Combine(dir,file); }
    static string Nick(string r)
    {
        string name = r=="C" ? "\u0413\u043e\u0441\u0442\u044c C" : "\u0425\u043e\u0441\u0442 H";
        return wide ? name+" \u6f22" : name;
    }
    static string Peer() { return Nick(role=="H" ? "C" : "H"); }

    static void Setup()
    {
        var assembly=Assembly.LoadFile(PathHere(@"Launcher\NotTheLastCaretaker.exe"));
        launcher=assembly.GetType("NotTheLastCaretaker.Launcher",true);
        app=FormatterServices.GetUninitializedObject(launcher);
        var ui=assembly.GetType("NotTheLastCaretaker.Ui",true);
        window=(Window)XamlReader.Parse((string)ui.GetField("Xaml").GetRawConstantValue());
        window.ShowInTaskbar=false; window.ShowActivated=false; window.IsEnabled=false;
        Set("win",window); Set("dir",dir); Set("role",""); Set("playSlot",""); Set("userDir","");
        ((CheckBox)window.FindName("AutoStart")).IsChecked=false;
        var close=launcher.GetMethods(Local).Single(m=>m.Name.StartsWith("<OnStartup>") &&
            m.GetParameters().Select(p=>p.ParameterType).SequenceEqual(new Type[]{typeof(object),typeof(CancelEventArgs)}));
        window.Closing+=(CancelEventHandler)Delegate.CreateDelegate(typeof(CancelEventHandler),app,close);
        Check(new WindowInteropHelper(window).EnsureHandle()!=IntPtr.Zero && !window.IsVisible,"visible");
        var home=PathHere("private");
        var root=Path.Combine(home,"Voyage","Saved","SaveGames");
        Call("LoadProfiles",root);
        string id=new string(role=="H"?'1':'2',17);
        Check((string)Get("userDir")==id,"profile");
        if (race)
        {
            // Change the newest synthetic account after LoadProfiles.
            var other=new string('4',17);
            var otherDir=Directory.CreateDirectory(Path.Combine(root,other)).FullName;
            var save=Path.Combine(otherDir,other+"_3.sav");
            File.WriteAllText(save,"GVAS alternate fixture");
            File.SetLastWriteTimeUtc(save,DateTime.UtcNow.AddHours(1));
        }
        nick=Nick(role);
        ((TextBox)window.FindName("Name")).Text=nick;
        var pass=Environment.GetEnvironmentVariable("FIXTURE_ONLY");
        Check(!string.IsNullOrEmpty(pass) && pass.Length>=20,"password");
        var psi=(ProcessStartInfo)Call("PrepareBridge",role,role=="H"?null:"127.0.0.1:"+port,pass,slot,Call("CleanName"));
        var suffix=" -Role "+role+" -Name \""+nick+"\" -Strict -Port "+
            (role=="H"?"27015 -Save "+slot:port+" -Ip 127.0.0.1 -Receive y");
        var prefix=" -File \""+PathHere("CoopBridge.ps1")+"\"";
        Check(psi.FileName=="powershell.exe" && psi.Arguments.EndsWith(prefix+suffix),"production arguments");
        Check(psi.WorkingDirectory==dir && psi.CreateNoWindow && !psi.UseShellExecute &&
              psi.RedirectStandardOutput && psi.RedirectStandardError,"process flags");
        Check(!psi.Arguments.Contains(pass) && !psi.Arguments.Contains(id),"private data in arguments");
        Check(psi.EnvironmentVariables["NTLC_SAVE_PROFILE"]==((role=="H" && slot=="N")?null:id),"profile binding");
        // Test-only command. No policy switches. Preserve production named
        // parameters, environment password, stdout/stderr and working directory.
        psi.EnvironmentVariables.Remove("FIXTURE_ONLY");
        psi.EnvironmentVariables["LOCALAPPDATA"]=home;
        psi.EnvironmentVariables["TMP"]=psi.EnvironmentVariables["TEMP"]=dir;
        suffix=suffix.Replace("-Port 27015 ", "-Port "+port+" ");
        if(mode=="ps7")
        {
            psi.FileName=Environment.GetEnvironmentVariable("TEST_PS7");
            psi.Arguments="-NoProfile -NonInteractive -File \""+PathHere("CoopBridge.ps1")+"\""+suffix;
        }
        else
        {
            psi.FileName=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
            var command="& {\n"+File.ReadAllText(PathHere("inline-fixture.txt"))+"\n}"+
                suffix+" -Dir $env:FIXTURE_DIR";
            psi.Arguments="-NoProfile -NonInteractive -Command \""+command.Replace("\"","\\\"")+"\"";
        }
        Check(!psi.Arguments.Contains("ExecutionPolicy") && !psi.Arguments.Contains(pass),"policy or password");
        child=new Process{StartInfo=psi};
        Set("bridge",child);
        child.OutputDataReceived+=(s,e)=>{ if(e.Data!=null) lines.Enqueue(e.Data); };
        child.ErrorDataReceived+=(s,e)=>{ if(e.Data!=null) lines.Enqueue("! "+e.Data); };
        child.Start();
        assembly.GetType("NotTheLastCaretaker.Job",true).GetMethod("Add").Invoke(null,new object[]{child});
        child.BeginOutputReadLine(); child.BeginErrorReadLine();
    }

    static void TestProfileChange()
    {
        Check(child.WaitForExit(15000),"profile rejection timeout");
        child.WaitForExit(); // wait for redirected output to drain
        Check(child.ExitCode!=0,"new profile accepted");
        bool diagnostic=false;
        foreach (string row in lines)
        {
            if(row.Contains("Save profile changed or missing"))
            {
                diagnostic=true;
                Call("Log",row);
            }
            Check(!row.StartsWith("[ONLINE]") && !row.StartsWith("Waiting for your friend"),"unexpected server start");
        }
        Check(diagnostic && ((TextBox)window.FindName("LogBox")).Text.Contains("Save profile changed"),
              "missing bridge diagnostic");
        Check(!File.Exists(PathHere("coop_session.txt")) && !File.Exists(PathHere("coop_bridge.lock")),
              "unexpected bridge artifacts");
        window.Close();
        Console.WriteLine("PROFILE_REJECTED");
    }
    static void Drain()
    {
        string row;
        while(lines.TryDequeue(out row))
        {
            if(row.Contains("Save profile changed")) fault="profile-changed";
            else if(row.Contains("is already in use")) fault="port-busy";
            else if(row.Contains("already running")) fault="bridge-busy";
            else if(row.Contains("Add-Type")) fault="add-type";
            else if(row.Contains("PathTooLong")) fault="path-long";
            else if(row.Contains("Wrong password")) fault="password";
            else if(row.Contains("save not stored")) fault="store";
            else if(row.Contains("could not receive")) fault="receive";
            else if(row.Contains("save not sent")) fault="send";
            else if(row.Contains("DIFFERENT MOD")) fault="fingerprint";
            if(row.StartsWith("! ")) { if(fault=="none") fault="stderr"; continue; }
            if(row.StartsWith("Waiting for your friend")) last="listening";
            if(row.StartsWith("Connecting to ")) last="connecting";
            if(row.StartsWith("[save] ready:")) { last="ready"; Console.WriteLine("READY"); }
            if(row.StartsWith("[save] resumed:")) Console.WriteLine("RESUMED");
            if(row.StartsWith("[network]")) { last="network"; retries++; }
            if(row.StartsWith("[network] restart required:")) refusing=true;
            Call("OnBridgeLine", row);
            if(row.StartsWith("[ONLINE]"))
            {
                up=true; online++; last="online";
                Check((bool)Get("online"),"launcher did not see online");
                var peer=(string)Get("peerName");
                var disk=File.ReadAllLines(PathHere("coop_session.txt"));
                Check(disk.Length==4 && disk[3]=="L7 "+online && disk[0].EndsWith(" "+role+" 1"),"online file");
                Check(System.Text.RegularExpressions.Regex.IsMatch(disk[2],
                    @"\AST7 [a-f0-9]{32} [a-f0-9]{32} [0-9A]\z") &&
                    disk[2].EndsWith(" "+(string)Get("playSlot")),"transfer receipt");
                Check(disk[1]==Peer(),"native peer encoding");
                Console.WriteLine("ONLINE nickUI="+(peer==Peer()?"ok":"different")+" nickDisk=ok seq="+online+" slot="+(string)Get("playSlot"));
            }
            if(row.StartsWith("[OFFLINE]"))
            {
                if(refusing) refused=true;
                if(up) Console.WriteLine("OFFLINE");
                up=false;
                Check(!(bool)Get("online") && (role=="H" || (string)Get("playSlot")==""),"stale slot");
            }
        }
        if(child.HasExited) throw new ProbeFailure("bridge exit "+child.ExitCode);
    }
    static void WaitFor(bool expected)
    {
        var timer=Stopwatch.StartNew();
        while(up!=expected)
        {
            Drain();
            Check(timer.ElapsedMilliseconds<17000,expected ? "online timeout" : "offline timeout");
            Thread.Sleep(20);
        }
        Console.WriteLine(expected?"UP":"DOWN");
    }
    static void WaitForRefusal()
    {
        var timer=Stopwatch.StartNew();
        // The bridge prints the refusal before publishing the terminal status.
        // An OFFLINE from an earlier disconnect does not complete this refusal.
        while(!refused || !(bool)Get("restartRequired"))
        {
            Drain();
            Check(timer.ElapsedMilliseconds<17000,"refusal timeout");
            Thread.Sleep(20);
        }
        Check(!up && !(bool)Get("online"),"continued after incompatible load");
        Console.WriteLine("REFUSED");
    }
    static void CheckClosedFiles()
    {
        // The child has already exited. A short-lived reader can still block
        // an exclusive open. Never retry bad contents or other I/O errors.
        var timer=Stopwatch.StartNew();
        string busy=null;
        for(int i=0;;i++)
        {
            try
            {
                closing="lock";
                using(File.Open(PathHere("coop_bridge.lock"),FileMode.Open,FileAccess.ReadWrite,FileShare.None))
                {
                    closing="session";
                    var disk=File.ReadAllLines(PathHere("coop_session.txt"));
                    Check(disk.Length>0 && disk[0].EndsWith(" "+role+" 0"),"not offline");
                    if(refused)
                        Check(role=="H" ? disk.Length==5 && disk[3]=="L7 "+online && disk[4]=="END7"
                                        : disk.Length==2 && online==0, "wrong refusal status");
                }
                if(busy!=null) Console.WriteLine("WARN close check recovered="+busy);
                return;
            }
            catch(IOException ex)
            {
                uint code=unchecked((uint)ex.HResult);
                if(code!=0x80070020 && code!=0x80070021) throw;
                if(i>=20 || timer.ElapsedMilliseconds>=400) throw new ProbeFailure("sharing timeout");
                busy=closing;
                Thread.Sleep(20);
            }
        }
    }
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            Check(args.Length==6 && args[0]=="--loopback-test" && Environment.GetEnvironmentVariable("NTLC_TEST_OPT_IN")=="yes","opt in");
            dir=Environment.CurrentDirectory; mode=args[1]; role=args[2]; port=args[3]; slot=args[4];
            race=args[5]=="race"; wide=args[5]=="wide";
            Check((mode=="ps5" || mode=="ps7") && (role=="C" || role=="H") &&
                  (slot=="3" || slot=="A") && int.Parse(port).ToString()==port, "arguments");
            Check(File.Exists(PathHere("only.fixture")) && !File.Exists(PathHere("VoyageSteam-Win64-Shipping.exe")),"folder");
            Setup();
            if (race) { TestProfileChange(); return 0; }
            Console.WriteLine("STARTED");
            string cmd;
            while((cmd=Console.ReadLine())!=null)
            {
                if(cmd=="up") WaitFor(true);
                else if(cmd=="refuse") WaitForRefusal();
                else if(cmd=="down") WaitFor(false);
                else if(cmd=="prepare") { Drain(); Call("PrepareAutoload"); Console.WriteLine("PREPARED"); }
                else if(cmd=="close")
                {
                    closing="window";
                    window.Close();
                    Check(child.HasExited,"child live");
                    CheckClosedFiles();
                    Console.WriteLine("CLOSED");
                    return 0;
                }
            }
            return 1;
        }
        catch(Exception ex)
        {
            var cause=ex.GetBaseException();
            var why=cause is ProbeFailure ? cause.Message : cause.GetType().Name;
            Console.WriteLine("FAIL "+why+" last="+last+" retries="+retries+" fault="+fault+
                              (closing=="" ? "" : " close="+closing));
            return 1;
        }
        finally { if(child!=null) { try { if(!child.HasExited) Call("StopBridge"); } catch(Exception){} } }
    }
}
