"""Bounded exit diagnostics. No bridge Run, sockets, game or live profiles."""
import gc
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

from lupa.lua54 import LuaRuntime

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "mod/ue4ss/Mods/LastCaretakerCoop/Scripts"
SID = str(time.time_ns() // 100 + 621355968000000000)
OWNER = "1" * 17
WIRE = b"GVAS received world"
TOKEN = "def0123456789abc" * 2

# Use the real network module for claims, challenges and the first stamped
# payload. Only the clock, gameplay objects and local file relay are fixtures.
PEER = r"""
local source,role,slot,diag=...
package.preload.coop_diag=assert(load(diag,"coop_diag.lua","t"))
local raw=io.open
io.open=function(path,mode) return raw(role.."/"..path,mode) end
print=function() end
local now=0
os.clock=function()return now end
os.time=function()return math.floor(1800000000+now) end
math.randomseed(role=="H" and 3 or 9)
local function yes() return true end
local function text(s) return function() return {ToString=function()return s end} end end
local last={IsValid=yes,GetSlotName=text(slot)}
local gs={IsValid=yes,GetLastSaveGame=function()return last end,GetLastSaveSlotName=text(slot),
          HasPendingSaveGame=function()return false end}
FindFirstOf=function(k)
    return k=="VoyageGameStateSubsystem" and gs or {IsValid=yes,GetCurrentState=text("Playing")}
end
StaticFindObject=function()
    return {IsValid=yes,GetWorldTimeSeconds=function()return now end}
end
local m=assert(load(source))()
local s=assert(m.prepare(slot))
local world={GetAddress=function()return 7 end}
local c={connected=false,tag=role}
function c:setConnected(v,token)
    self.connected=v
    if v then m.send("Q\t"..role.."\t"..token) end
end
function c:send(...) m.send(table.concat({...},"\t")) end
if role=="H" then assert(m.arm()) end
return function(t)
    now=t
    if role=="C" and not s.armed then
        if not m.waitForHost(s) then return false end
        assert(m.hostCurrent(s,false))
        s.admitted=true
        assert(m.arm())
    end
    m.update(now,world)
    if t>=14 then m.syncStart(c,now) end
    m.flush()
    assert(not m.blocked,m.blocked)
    return m.connected
end
"""


def write_play_logs(folder):
    """Generate the exact journal prefix in a private directory."""
    old = Path.cwd()
    try:
        os.chdir(folder)
        Path("wire.sav").write_bytes(WIRE)
        image = LuaRuntime().execute("""
            local src,slot,diag=...
            package.preload.coop_diag=assert(load(diag,"coop_diag.lua","t"))
            package.preload["boxes"]=function()return {} end
            return assert(assert(load(src))().incoming("wire.sav",slot)).save
        """, (SCRIPTS / "guest_profile.lua").read_bytes(), f"{OWNER}/{OWNER}_0",
            (SCRIPTS / "coop_diag.lua").read_bytes())
        clocks = {}
        logs = {}
        for role, code, label in [("H", "A", "AutoSave_0"), ("C", "0", "0")]:
            p = Path(role)
            p.mkdir()
            (p / "coop_session.txt").write_bytes(
                f"{SID} {role} 1\nfixture\nST7 {TOKEN} {image} {code}\nL7 1\n".encode("ascii"))
            for stream in ("out", "in"):
                (p / f"coop_{stream}_{SID}.log").touch()
            logs[role] = p / f"coop_out_{SID}.log"
            clocks[role] = LuaRuntime().execute(
                PEER, (SCRIPTS / "network.lua").read_bytes(), role, f"{OWNER}/{OWNER}_{label}",
                (SCRIPTS / "coop_diag.lua").read_bytes())
        cursor = dict(H=0, C=0)
        for step in range(1, 55):
            ready = []
            for role, other in [("H", "C"), ("C", "H")]:
                ready.append(clocks[role](step / 2))
                raw = logs[role].read_bytes()
                with (Path(other) / f"coop_in_{SID}.log").open("ab") as inbox:
                    inbox.write(raw[cursor[role]:])
                cursor[role] = len(raw)
            if all(ready):
                break
        assert all(ready)
        for role, path in logs.items():
            assert (path.parent / "coop_world.txt").read_bytes() == f"{SID} {role} READY\n".encode()
            raw = path.read_bytes()
            assert b"\t@7" in raw and len(raw) < 16384
            Path(role + ".events").write_bytes(raw)
        clocks.clear()
        gc.collect()
    finally:
        os.chdir(old)


TEST = r"""
public static class ExitProbe {
  const string Owner = "11111111111111111", Token = "def0123456789abcdef0123456789abc", Sid = "FIXTURE_SID";
  static string root;
  static int count;
  static void Need(bool ok, string name) { if (!ok) throw new Exception("case failed " + name); }
  static void Put(string path, string text) { File.WriteAllText(path, text, Encoding.ASCII); }
  static string State(string dir) {
    var s = new StringBuilder();
    var files = Directory.GetFiles(dir, "*", SearchOption.AllDirectories);
    Array.Sort(files, StringComparer.Ordinal);
    foreach (var p in files) s.Append(p).Append(File.GetLastWriteTimeUtc(p).Ticks).Append(CoopSave.Hash(File.ReadAllBytes(p)));
    return s.ToString();
  }
  static void Case(string name, string role, string slot, bool expected, bool process) {
    string row = (++count).ToString(), home = Path.Combine(root, row, "Миры"), dir = Path.Combine(root, row, "Игра");
    string owner = name == "badOwner" ? "xyz" : Owner;
    var profile = Path.Combine(home, @"Voyage\Saved\SaveGames", owner);
    Directory.CreateDirectory(profile); Directory.CreateDirectory(dir);
    Environment.SetEnvironmentVariable("LOCALAPPDATA", name=="otherRoot" ? dir : home);
    var wire = File.ReadAllBytes(Path.Combine(root,"wire.sav"));
    var native = Encoding.ASCII.GetBytes("GVAS rewritten guest");
    var original = role == "H" ? wire : native;
    string baseName = owner+"_"+(slot=="A" ? "AutoSave_0" : slot);
    string target = owner+"/"+baseName, path = Path.Combine(profile,baseName+".sav");
    string copy = Path.Combine(profile,baseName+" (2).sav");
    string request = Path.Combine(dir,"coop_autoload.txt");
    string logPath = Path.Combine(dir,"coop_out_"+Sid+".log");
    string receipt = Path.Combine(dir,"coop_native_receipt.txt");
    if (role=="H") File.WriteAllBytes(path,wire);
    if (name=="oldCopy") File.WriteAllBytes(copy,original);
    if (name=="hugeHost") using (var stream = File.OpenWrite(path)) stream.SetLength(4194305);
    string host = name=="badHost" ? copy : role=="H" ? path : "";
    int sent = name=="hugeHost" ? 4194305 : name=="wrongLength" ? wire.Length+1 : wire.Length;
    var note = SaveExitNote.Capture(dir,profile,host,role,Sid,Token,CoopSave.Image(wire),slot,CoopSave.Hash(wire),sent);
    if (note==null) {
      Need(name=="oldCopy" || name=="badHost" || name=="badOwner" || name=="otherRoot" ||
           name=="hugeHost" || name=="guestAuto" || name=="wrongLength", name+" capture");
      return;
    }
    long now = (long)(DateTime.UtcNow - new DateTime(1970,1,1)).TotalSeconds;
    Put(request, "slot="+(name=="badRequest" ? "2"+target.Substring(1) : target)+"\ntime="+(name=="oldRequest" ? now-999 : now)+"\n");
    string exe = Environment.GetEnvironmentVariable("ST7_TEST_PYTHON");
    Process child = null;
    TextWriter output = Console.Out;
    var fileOutput = new StringWriter();
    TextWriter capture = TextWriter.Synchronized(fileOutput);
    try {
      if (process) {
        Console.SetOut(capture);
        var start = new ProcessStartInfo(exe, "-I -S -B -c \"import sys;print('started',flush=True);sys.stdin.readline()\"");
        start.UseShellExecute=false; start.RedirectStandardInput=true; start.RedirectStandardOutput=true; start.CreateNoWindow=true;
        start.WindowStyle=ProcessWindowStyle.Hidden; start.WorkingDirectory=dir;
        child = Process.Start(start);
        Need(child.StandardOutput.ReadLine()=="started",name+" child initialization");
        long born = child.StartTime.ToUniversalTime().Ticks;
        string id = child.Id+"/"+(name=="wrongPidTime" ? born-1 : born);
        note.Attach(id, name=="wrongBinary" ? Path.Combine(dir,"other.exe") : exe);
        GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect();
      } else if (!note.Bind(DateTime.UtcNow.Ticks)) {
        Need(name=="badRequest" || name=="oldRequest", name+" bind");
        return;
      }
      var events = File.ReadAllText(Path.Combine(root,role+".events"));
      if (name=="wrongRole") events=events.Replace("s7\tB\tH","s7\tB\tC");
      if (name=="wrongGate") events=events.Replace("s7\tH\t","s7\tG\t");
      if (name=="wrongImage") events=events.Replace(CoopSave.Image(wire),new string('a',32));
      if (name=="wrongTransfer") events=events.Replace(Token,new string('f',32));
      if (name=="wrongStamp") events=events.Replace("\t@7","\t@6");
      if (name=="noReady") events=events.Substring(0,events.IndexOf("Q\t",StringComparison.Ordinal));
      if (name=="noEnd") events=events.TrimEnd('\n');
      if (name=="pastLimit") {
        string line = events.Split('\n')[1] + "\n";
        while (events.Length<20000) events=events.Insert(57,line);
      }
      Put(logPath,events);
      Put(Path.Combine(dir,"coop_world.txt"),Sid+" "+role+" PAUSED\n");
      if (role=="C") {
        File.WriteAllBytes(path,native);
        Put(Path.Combine(dir,"coop_native_slot.txt"),name=="wrongMemo" ? target+"1" : target);
        if (name!="noReceipt") Put(receipt,(name=="wrongReceipt" ? "2"+target.Substring(1):target)+"\n"+CoopSave.Image(native)+"\n");
        if (name=="staleReceipt") File.SetLastWriteTimeUtc(receipt,DateTime.UtcNow.AddHours(-1));
        if (name=="futureReceipt") File.SetLastWriteTimeUtc(receipt,DateTime.UtcNow.AddHours(1));
        if (name=="trailingReceipt") File.AppendAllText(receipt,"x");
        if (name=="pending") Put(Path.Combine(dir,"coop_import.txt"),"pending");
        if (name=="rollback") File.WriteAllBytes(Path.Combine(profile,"coop_rollback_"+Token+".sav"),native);
      }
      if (name=="missing" || name=="noReceipt" || name=="staleReceipt" || name=="wrongMemo" ||
          name=="futureReceipt" || name=="trailingReceipt" ||
          name=="wrongReceipt" || name=="rollback" || name=="pending" || name=="hostGone") File.Delete(path);
      else {
        var bytes = (byte[])original.Clone(); bytes[bytes.Length-1]^=1;
        if (name!="same") File.WriteAllBytes(path,bytes);
        if (name!="overwrite" && name!="oldCopy" && name!="rotate")
          File.WriteAllBytes(copy, name=="differentCopy" ? bytes : name=="guestWire" ? wire : original);
        if (name=="rotate") File.WriteAllBytes(Path.Combine(profile,Owner+"_AutoSave_1.sav"),original);
        if (name=="hugeCopy") using (var file = File.OpenWrite(copy)) file.SetLength(4194305);
        if (name=="hugeCurrent") using (var file = File.OpenWrite(path)) file.SetLength(4194305);
        if (name=="invalidCurrent") Put(path,"not a save");
      }
      var before = State(Path.Combine(root,row));
      string answer;
      if (process) {
        lock(capture) Need(fileOutput.ToString()=="",name+" premature output");
        child.StandardInput.Close();
        Need(child.WaitForExit(5000) && child.ExitCode==0,name+" child exit");
        for (int i=0; i<(expected?150:40); i++) {
          lock(capture) if (fileOutput.ToString()!="") break;
          Thread.Sleep(25);
        }
        lock(capture) answer = fileOutput.ToString().Trim();
      } else {
        using (var locked = name=="locked" ? File.Open(copy,FileMode.Open,FileAccess.Read,FileShare.None) : null)
          answer = note.Inspect(DateTime.UtcNow.Ticks) ?? "";
        Need(note.Inspect(DateTime.UtcNow.Ticks)==null,name+" repeated");
      }
      Need(before==State(Path.Combine(root,row)),name+" modified files");
      string positive = name=="missing" ?
          "[save-check] The imported guest slot was missing at game exit. Check local saves before playing again." :
          "[save-check] The launch slot differs at game exit. A new (2) copy matches its initial fingerprint. Check both saves.";
      Need(answer==(expected?positive:""),name+" "+role);
    } finally {
      if (child!=null) { try { child.StandardInput.Close(); child.WaitForExit(5000); } finally { child.Dispose(); } }
      Console.SetOut(output); capture.Dispose();
    }
  }
  public static int Run(string work) {
    root=work;
    Case("conflict","H","A",true,true);
    Case("missing","C","0",true,true);
    Case("conflict","C","0",true,true);
    Case("overwrite","H","A",false,true);
    Case("wrongPidTime","H","A",false,true);
    Case("wrongBinary","C","0",false,true);
    Case("noReady","C","0",false,true);
    Case("manual","H","8",true,false);
    foreach (string name in new [] {"oldCopy","badHost","badOwner","otherRoot","badRequest","oldRequest","hugeHost",
          "hugeCopy","hugeCurrent","invalidCurrent","wrongRole","wrongGate","wrongLength","wrongImage","wrongTransfer","wrongStamp","noEnd","pastLimit",
          "same","rotate","hostGone","differentCopy","locked"})
      Case(name,"H","A",false,false);
    foreach (string name in new [] {"pending","rollback","wrongMemo","noReceipt","staleReceipt","wrongReceipt",
          "guestWire","same","overwrite","oldCopy","futureReceipt","trailingReceipt","hugeCopy"})
      Case(name,"C","0",false,false);
    Case("guestAuto","C","A",false,false);
    return count;
  }
}
"""

# Use the actual expandable here-string and compile its content in the same
# assembly as the test adapter. No PowerShell startup or bridge entry point.
CHECK = r"""
$ErrorActionPreference='Stop'
$src=[IO.File]::ReadAllText($env:ST7_TEST_BRIDGE)
$ast=[System.Management.Automation.Language.Parser]::ParseInput($src,[ref]$null,[ref]$null)
$cmd=$ast.Find({param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq "Add-Type"},$true)
if (!$cmd) {throw 'Missing embedded source'}
$code=& ([scriptblock]::Create($cmd.CommandElements[2].Extent.Text))
Add-Type -TypeDefinition ($code+"`n"+[IO.File]::ReadAllText('Probe.cs'))
$n=[ExitProbe]::Run([IO.Directory]::GetCurrentDirectory())
[Console]::WriteLine("PASS $n")
"""


@unittest.skipUnless(os.name == "nt", "Windows process and file semantics")
class SaveExitTests(unittest.TestCase):
    def run_engine(self, engine):
        if not shutil.which(engine):
            self.skipTest(f"Missing {engine}")
        with tempfile.TemporaryDirectory(prefix="st7exit-") as tmp:
            folder = Path(tmp)
            write_play_logs(folder)
            (folder / "Probe.cs").write_text(TEST.replace("FIXTURE_SID", SID), encoding="utf-8")
            env = os.environ.copy()
            for name in ("COOP_PASSWORD", "NTLC_SAVE_PROFILE", "NTLC_SAVE_SHA256"):
                env.pop(name, None)
            env.update(TMP=tmp, TEMP=tmp, TMPDIR=tmp, LOCALAPPDATA=tmp,
                       ST7_TEST_BRIDGE=str(ROOT / "mod/CoopBridge.ps1"),
                       ST7_TEST_PYTHON=sys.executable, POWERSHELL_TELEMETRY_OPTOUT="1")
            result = subprocess.run([engine, "-NoProfile", "-NonInteractive", "-Command", CHECK],
                                    capture_output=True, cwd=tmp, env=env, timeout=70,
                                    creationflags=subprocess.CREATE_NO_WINDOW)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(result.stdout.strip(), b"PASS 45")

    def test_windows_powershell(self):
        self.run_engine("powershell.exe")

    def test_powershell_core(self):
        self.run_engine("pwsh.exe")


if __name__ == "__main__":
    unittest.main()
