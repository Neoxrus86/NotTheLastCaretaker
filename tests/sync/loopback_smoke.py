"""Opt-in Windows integration test using synthetic data and IPv4 loopback only.

Run in a trusted checkout with Python and Lupa installed.
  python -B -X utf8 tests/sync/loopback_smoke.py --loopback-test

Two hidden WPF test processes call the compiled launcher's PrepareBridge,
OnBridgeLine, PrepareAutoload and closing delegate. They route the real output
through a queue instead of the normal dispatcher. No application startup, LAN
discovery, game, Steam, or real saves. The game codec and Playing are fixtures.

The test verifies production arguments before substituting a random loopback
port, a private save root and a test entry point without policy switches.
Windows PowerShell uses a test command assembled from the reviewed selection
code and the embedded C# transport. Optional --pwsh uses -File with the same
loopback copy. Both paths refuse unreviewed bridge source and disable LAN lookup.
"""
from __future__ import annotations
import argparse
import hashlib
import os
from pathlib import Path
import queue
import re
import secrets
import shutil
import socket
import subprocess as sp
import sys
import tempfile
import threading
import time

from lupa.lua54 import LuaRuntime

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT))
from tools.package import BRIDGE_SHA
SCRIPTS = Path("ue4ss/Mods/LastCaretakerCoop/Scripts")
HOST, CLIENT = "1" * 17, "2" * 17
WIRE = b"GVAS" + b"loopback only " * 3000
PRIVATE = b"GVAS unrelated personal fixture"
NATIVE = b"GVAS guest native image"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def fixture_text(d):
    if not __debug__:
        raise RuntimeError("Run this test with assertions enabled")
    src = (ROOT / "mod/CoopBridge.ps1").read_bytes()
    if digest(src) != BRIDGE_SHA:
        raise RuntimeError("Unreviewed bridge source")
    source = src.decode("utf8")
    a, b = source.index('  Write-Host "Your IP'), source.index("  $list = @(")
    source = source[:a] + source[b:]
    a, b = source.index("  static string LocalGame()"), source.index("  static bool SameGame()")
    assert source[a:b].count("Process.GetProcessesByName(GameProcess)") == 1
    source = source[:a] + """
  static string LocalGame() {
    string path = Path.Combine(dir, "playing.fixture");
    return File.Exists(path) ? File.ReadAllText(path) : "";
  }
""" + source[b:]
    for old, new in (
        ("# settings remembered between sessions", r"""
$actual = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash(
  [Text.Encoding]::UTF8.GetBytes($Password))).Replace('-','')
if ($actual -cne $env:FIXTURE_DIGEST) { throw 'Unicode password mismatch' }
"""),
        ("new TcpListener(IPAddress.Any, port)", "new TcpListener(IPAddress.Loopback, port)"),
        ("c.Connect(ip, port)", "c.Connect(IPAddress.Loopback, port)"),
        ("while (!dead) {", """while (!dead) {
          string breakFile = Path.Combine(dir,"break.fixture");
          if (File.Exists(breakFile)) { File.Delete(breakFile); throw new IOException("fixture disconnect"); }
"""),
        ("$Dir = (Resolve-Path -LiteralPath $Dir).Path", r"""
$ErrorActionPreference='Stop'
$Dir = (Resolve-Path -LiteralPath $Dir).Path
if ($Dir -ne $env:FIXTURE_DIR -or -not [IO.File]::Exists((Join-Path $Dir 'only.fixture'))) { throw 'not isolated' }
if ($SaveRoot -ne (Join-Path $Dir 'private\Voyage\Saved\SaveGames')) { throw 'save path outside test' }
if ($Role -eq 'C' -and $Ip -ne '127.0.0.1') { throw 'wrong host' }
"""),
    ):
        if source.count(old) != 1:
            raise RuntimeError("Unexpected bridge fixture source")
        source = source.replace(old, new)
    assert all(x not in source for x in ("IPAddress.Any", "IPAddress.IPv6Any", "Get-NetIPAddress", "GetProcessesByName"))
    assert source.count("new TcpListener(") == source.count("c.Connect(") == 1
    assert source.count("IPAddress.Loopback") == 2
    (d / "CoopBridge.ps1").write_bytes(source.encode())
    split = 'Add-Type -TypeDefinition @"\n'
    head, rest = source.split(split)
    body, tail = rest.split('\n"@\n')
    (d / "Loop.cs").write_bytes(body.encode())
    harness = head + "Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $Dir 'Loop.cs')))\n" + tail
    (d / "inline-fixture.txt").write_bytes(harness.encode())


def root(folder):
    return folder / "private/Voyage/Saved/SaveGames"


def setup(work, role, binary, label="test"):
    d = work / (role + " [" + label + "]")
    (d / "Launcher").mkdir(parents=True)
    (d / "Launcher/NotTheLastCaretaker.exe").write_bytes(binary)
    (d / "only.fixture").write_text("isolated")
    (d / SCRIPTS).mkdir(parents=True)
    for f in (ROOT / "mod" / SCRIPTS).glob("*.lua"):
        shutil.copyfile(f, d / SCRIPTS / f.name)
    ident = HOST if role == "H" else CLIENT
    s = root(d) / ident
    s.mkdir(parents=True)
    (s / (ident + ("_3.sav" if role=="H" else "_0.sav"))).write_bytes(WIRE if role=="H" else PRIVATE)
    if role == "H":
        (s / (ident + "_AutoSave_0.sav")).write_bytes(WIRE)
    fixture_text(d)
    return d


def run(args, work):
    env = dict(os.environ, TEMP=str(work), TMP=str(work))
    p = sp.run(args, cwd=work, env=env, creationflags=sp.CREATE_NO_WINDOW, capture_output=True, timeout=30)
    if p.returncode:
        raise RuntimeError((p.stdout+p.stderr).decode("mbcs", "replace"))


def compile_all(work):
    windows = Path(os.environ["SystemRoot"])
    compiler = windows / "Microsoft.NET/Framework64/v4.0.30319"
    for name in ("Launcher.cs", "Ui.cs", "icon.ico", "build_launcher.cmd"):
        shutil.copyfile(ROOT / "launcher" / name, work / name)
    run([windows / "System32/cmd.exe", "/d", "/c", "build_launcher.cmd"], work)
    refs = ["System.Xaml.dll", "WPF/PresentationFramework.dll", "WPF/PresentationCore.dll", "WPF/WindowsBase.dll"]
    run([compiler / "csc.exe", "-nologo", "-target:exe", "-out:Probe.exe",
         *["-r:" + str(compiler / r) for r in refs], HERE / "LoopbackProbe.cs"], work)
    return (work / "NotTheLastCaretaker.exe").read_bytes()


class Side:
    def __init__(self, d, mode, port, secret, slot, all_procs, scenario, phase):
        self.dir = d
        self.name = d.name[:1]
        self.mode, self.phase = mode, phase
        self.q = queue.Queue()
        self.log = []
        env = dict(os.environ, TEMP=str(d), TMP=str(d), FIXTURE_ONLY=secret, FIXTURE_DIR=str(d),
                   FIXTURE_DIGEST=digest(secret.encode()).upper(), NTLC_TEST_OPT_IN="yes")
        self.p = sp.Popen(
            [d.parent / "Probe.exe", "--loopback-test", mode, self.name, str(port), slot, scenario],
            cwd=d, stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.STDOUT, creationflags=sp.CREATE_NO_WINDOW, env=env)
        all_procs.append(self)
        threading.Thread(target=self.read, daemon=True).start()
        self.until("PROFILE_REJECTED" if scenario == "race" else "STARTED")

    def read(self):
        for line in self.p.stdout:
            self.q.put(line.decode("ascii", "replace").strip())
        self.q.put("EOF")

    def until(self, key, start=None):
        if start is None:
            start = time.monotonic()
        deadline = start + 28
        while True:
            try:
                row = self.q.get(timeout=max(.1, deadline - time.monotonic()))
            except queue.Empty:
                row = "FAIL worker timeout"
            if row.startswith(("FAIL", "EOF")):
                elapsed = round(time.monotonic() - start, 1)
                raise RuntimeError(f"{self.mode} {self.phase} {self.name} wait={key} observed={elapsed}s {row}")
            self.log.append(row)
            if row.startswith(("ONLINE ", "WARN ", "PROFILE_", "REFUSED", "RESUMED", "CLOSED")):
                print(self.name, row, flush=True)
            if row == key:
                return

    def send(self, cmd):
        self.p.stdin.write((cmd + "\n").encode())
        self.p.stdin.flush()

    def act(self, cmd, expect):
        self.send(cmd)
        self.until(expect)

    def close(self):
        self.act("close", "CLOSED")
        assert self.p.wait(timeout=5) == 0


def pass_line(origin, dest, seq):
    text = b"P\tfixture-" + str(seq).encode() + b"\n"
    start = time.monotonic()
    sending = (origin / "coop_session.txt").read_text("utf-8").split()[0]
    receiving = (dest / "coop_session.txt").read_text("utf-8").split()[0]
    with (origin / f"coop_out_{sending}.log").open("ab") as f:
        f.write(text)
    path = dest / f"coop_in_{receiving}.log"
    while time.monotonic() - start < 5:
        if text in path.read_bytes():
            return
        time.sleep(.025)
    raise AssertionError("wire forwarding")


def make_game(folder, client, source_name=None, auto=False):
    """Real Lua load gate and network, fixture codec, clock, and UE objects."""
    def no_attribute(*_):
        raise AttributeError("fixture call only")

    lua = LuaRuntime(unpack_returned_tuples=True, register_eval=False, register_builtins=False,
                     attribute_filter=no_attribute)
    lua.execute("package.path=''; package.cpath=''; os.execute=nil; io.popen=nil; package.loadlib=nil; python=nil")
    for name in ("boxes", "guest_profile", "save_import", "network", "autoload", "coop_diag"):
        lua.execute("local k,s=...; package.preload[k]=assert(load(s,k,'t'))", name,
                    (folder / SCRIPTS / (name + ".lua")).read_text("utf-8-sig"))
    ident = CLIENT if client else HOST
    slot = ident + "/" + ident + ("_1" if client else ("_AutoSave_0" if auto else "_3"))
    # Match this side's child process, without changing the Python environment
    # or looking up the real user's home. Lua getenv uses the local CRT.
    home = str(folder / "private")
    try:
        local_home = home.encode("mbcs", "strict")
        assert local_home.decode("mbcs", "strict") == home
    except UnicodeError:
        raise RuntimeError("Fixture home cannot be represented by the local code page") from None

    # A native Unreal call resolves a Windows path, independent of the
    # narrow CRT used by Lua. Only the synthetic slot and its two temporary
    # names are accessible. Lua's own filesystem calls stay unchanged.
    temporary = None
    if client:
        assert re.fullmatch(CLIENT + r"/coop_incoming_[0-9a-f]{32}", source_name)
        temporary = CLIENT + "/coop_native_" + source_name[-32:]
    else:
        assert source_name is None

    def native(op, name):
        assert isinstance(name, str) and name in (slot, source_name, temporary)
        path = root(folder) / (name + ".sav")
        assert Path.cwd() == folder and path.parent == root(folder) / ident and path.resolve() == path
        if op == "exists":
            return path.is_file()
        if op == "read":
            return path.read_bytes()
        assert op == "store" and client and name == temporary
        with path.open("xb") as f:
            assert f.write(NATIVE) == len(NATIVE)
        return True

    return lua.execute(r"""
    local dir,slot,source,wire,native,guest,codec,home=...
    os.getenv=function(key) if key=="LOCALAPPDATA" then return home end end
    local function text(v)return {ToString=function()return v end}end
    local function yes()return true end
    local gs={IsValid=yes}
    function gs:DoesSaveGameExist(n)
        return codec("exists",n)
    end
    function gs:LoadGameFromSlot(n)
        local b=codec("read",n)
        assert(b==((not guest or n==source) and wire or native))
        return {IsValid=yes,slot=n==source and 'host' or slot,
            SetSlotName=function(self,s)self.slot=s end, GetSlotName=function(self)return text(self.slot)end,
            GetFullSaveGamePath=function(self,s)return text(dir..'/'..s..'.sav')end}
    end
    function gs:SaveGameToSlot(obj,n)
        assert(guest and obj.slot==slot and n:find('/coop_native_',1,true))
        return codec("store",n)
    end
    local selected,loaded,tick=nil,nil,nil
    local gi={IsValid=yes,GetAddress=function()return 1 end,WorldMap=text('fixture'),
        GetCurrentState=function()return text(selected and 'Playing' or 'MainMenu')end,
        TravelToWorldWithSaveGame=function(_,map,sg,n)
            assert(not selected and n==slot and sg:GetSlotName():ToString()==slot)
            selected,loaded=n,sg;return true end}
    local subsystem={IsValid=yes,HasPendingSaveGame=function()return false end,
        GetLastSaveGame=function()return loaded end,GetLastSaveSlotName=function()return text(selected)end}
    local clock,base=0,os.time()
    os.time=function()return base+math.floor(clock)end
    os.clock=function()return clock end
    local w={IsValid=yes,GetAddress=function()return 9 end}
    local lib={IsValid=yes,GetWorldTimeSeconds=function(_,world)assert(w==world);return clock end}
    FindFirstOf=function(k)
        if k=='VoyageGameInstance' then return gi end
        if k=='VoyageGameStateSubsystem' then return subsystem end
    end
    StaticFindObject=function(k)
        if k:find('VoyageMiscBlueprintFunctionLibrary')then return lib end
        if k=='/Script/Engine.Default__KismetSystemLibrary' then
            return {IsValid=yes,GetProjectSavedDirectory=function()return text(assert(dir:match('^(.*)/SaveGames$')))end}
        end
        return gs
    end
    LoopInGameThreadWithDelay=function(_,f)tick=f end
    local importPathError=false
    print=function(line)
        if type(line)=="string" and line:find("missing or ambiguous local file",1,true) then
            importPathError=true
        end
    end
    require('autoload')
    local net=require('network')
    local c={connected=false,tag='fixture',send=function()end,
        setConnected=function(self,v)self.connected=v end,api={log=function()end}}
    local profile
    return function(t)
        if not t then net.leave();return end
        clock=t
        if t%1==0 then tick() end
        if selected then
            net.update(t,w)
            if net.worldId then
                profile=profile or require('guest_profile').new({})
                net.syncStart(c,t)
                net.flush()
            end
        end
        if net.blocked then
            local reason=importPathError and "import-path" or
                net.blocked=="missing selected slot" and "slot" or
                net.blocked=="selected save changed or unreadable" and "verify" or
                net.blocked=="save import failed" and "import" or "other"
            error("fixture world blocked "..(guest and "C" or "H").." phase="..reason)
        end
        if net.connected then
            assert(c.connected and selected==slot and ((profile.ticket~=nil)==guest))
            return true
        end
        return false
    end
    """, root(folder).as_posix(), slot, source_name, WIRE, NATIVE, client, native, local_home)


def import_pair(host, client, staged, auto):
    previous = Path.cwd()
    games = {}
    try:
        for d in (host, client):
            os.chdir(d)
            games[d] = make_game(d, d == client, staged if d == client else None, auto)
        for frame in range(72):
            ready = []
            for d, tick in games.items():
                os.chdir(d)
                ready.append(tick(frame * 0.5))
            if all(ready):
                return
            time.sleep(.075)
        raise AssertionError("world verification timeout")
    finally:
        try:
            for d, tick in games.items():
                os.chdir(d)
                tick(None)
        finally:
            # A traceback keeps this frame alive during TemporaryDirectory
            # cleanup. Release Lupa runtimes (including their open wire files)
            # even if one of the two simulated loads failed before READY.
            games.clear()
            tick = None
            os.chdir(previous)


def stage(host, client, again, auto=False):
    """Check raw staging, autoload, native mock publication and the next receipt."""
    h, c = host.dir, client.dir
    marker = c / "coop_autoload.txt"
    before = marker.read_bytes()
    slot = CLIENT + "/" + CLIENT + "_1"
    assert before.startswith(("slot=" + slot + "\ntime=").encode())
    pending = c / "coop_import.txt"
    record = dict(row.split("=", 1) for row in pending.read_text("utf8").splitlines())
    assert record["slot"] == slot and record["root"] == root(c).as_posix()
    transfer = record["transfer"]
    assert re.fullmatch("[0-9a-f]{32}", transfer)
    assert record["source"] == CLIENT + "/coop_incoming_" + transfer
    staged = root(c) / (record["source"] + ".sav")
    dest = root(c) / (slot + ".sav")
    assert staged.read_bytes() == WIRE and dest.exists() == again
    if again:
        backup = c / "coop_backups" / (transfer + "_slot1.sav")
        assert record["backup"] == backup.as_posix() and backup.read_bytes() == NATIVE
    else:
        assert not record["backup"]
    host.act("prepare", "PREPARED")
    client.act("prepare", "PREPARED")
    assert marker.read_bytes() == before
    import_pair(h, c, record["source"], auto)
    assert dest.read_bytes() == NATIVE and not staged.exists()
    assert not marker.exists() and not pending.exists()
    receipt = (c / "coop_native_receipt.txt").read_bytes()
    assert re.fullmatch(slot.encode() + rb"\n[0-9a-f]{32}\n", receipt)
    assert (root(c) / CLIENT / (CLIENT + "_0.sav")).read_bytes() == PRIVATE
    assert (root(h) / HOST / (HOST + "_3.sav")).read_bytes() == WIRE
    assert (root(h) / HOST / (HOST + "_AutoSave_0.sav")).read_bytes() == WIRE
    print("PASS stage, mock codec, profile ticket, receipt and intact originals",
          "reused" if again else "first", flush=True)


def exercise(work, mode, binary, wide):
    area = work / mode
    area.mkdir()
    shutil.copyfile(work / "Probe.exe", area / "Probe.exe")
    h, c = setup(area, "H", binary), setup(area, "C", binary)
    race = setup(area, "H", binary, "changed")
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    secret = "Проверка Ω " + secrets.token_hex(14)
    procs = []
    phase = "0-profile"

    def mark(label):
        nonlocal phase
        phase = label
        for p in procs:
            p.phase = phase
        print("STEP", mode, phase, flush=True)

    def open_side(d, slot="3"):
        return Side(d, mode, port, secret, slot, procs, "wide" if wide else "regular", phase)

    def online(host, client):
        # Both workers already exist. Start both waits before blocking on the
        # first one, so a guest exit is not hidden by a host timeout.
        start = time.monotonic()
        host.send("up")
        client.send("up")
        failures = []
        for side in (host, client):
            try:
                side.until("UP", start)
            except RuntimeError as error:
                failures.append(str(error))
        if failures:
            raise RuntimeError(" | ".join(failures))

    try:
        mark("0-profile")
        changed = Side(race, mode, port, secret, "3", procs, "race", phase)
        assert changed.p.wait(timeout=5) == 0

        # First transfer, real loopback traffic and guest close.
        mark("1-transfer")
        host, client = open_side(h), open_side(c)
        online(host, client)
        assert client.log.index("READY") < next(i for i, row in enumerate(client.log) if row.startswith("ONLINE "))
        stage(host, client, False)
        pass_line(h, c, 1)
        pass_line(c, h, 2)

        # A broken stream can resume only the same pair with no new import.
        mark("2-resume")
        receipts = {d: (d / "coop_session.txt").read_bytes() for d in (h, c)}
        for d in (h, c):
            (d / "playing.fixture").write_bytes(b"one")
        (c / "break.fixture").write_bytes(b"once")
        host.send("down")
        client.send("down")
        host.until("DOWN")
        client.until("DOWN")
        online(host, client)
        assert all("RESUMED" in x.log for x in (host, client)) and client.log.count("READY") == 1
        assert all(data.endswith(b"L7 1\n") for data in receipts.values())
        assert all((d / "coop_session.txt").read_bytes() == receipts[d][:-2]+b"2\n" for d in (h, c))
        assert all(not (c / f).exists() for f in ("coop_autoload.txt", "coop_import.txt", "coop_backups"))
        pass_line(h, c, 3)
        pass_line(c, h, 4)
        print("PASS same-pair reconnect and two-way traffic", flush=True)
        client.close()
        host.act("down", "DOWN")

        # A restarted guest bridge must not attach to a previously loaded game.
        mark("3-stale-game")
        client = open_side(c)
        host.send("refuse")
        client.send("refuse")
        host.until("REFUSED")
        client.until("REFUSED")
        assert "READY" not in client.log
        for d in (h, c):
            assert not (d / "coop_import.txt").exists() and not (d / "coop_autoload.txt").exists()
        client.close()
        host.close()
        for d in (h, c):
            (d / "playing.fixture").unlink()
        print("PASS stale games refused, no incoming save", flush=True)

        # Two clean pairs verify AutoSave_0 and manual reuse of the issued slot.
        for i, code in enumerate(("A", "3"), 4):
            mark(f"{i}-reuse-{code}")
            host, client = open_side(h, code), open_side(c)
            online(host, client)
            stage(host, client, True, auto=code == "A")
            pass_line(h, c, i * 2)
            pass_line(c, h, i * 2 + 1)
            host.close()
            client.act("down", "DOWN")
            client.close()
        events = [row for p in procs for row in p.log if row.startswith("ONLINE ")]
        assert len(events) == 8 and all("nickUI=ok nickDisk=ok" in row for row in events), "nickname mismatch"
        print("PASS", mode, "eight Unicode comparisons, regular close and session state", flush=True)
    finally:
        for p in procs:
            if p.p.poll() is None:
                p.p.stdin.close()
                try:
                    p.p.wait(timeout=8)
                except sp.TimeoutExpired:
                    p.p.kill()
                    p.p.wait(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--loopback-test", action="store_true", help="Enable synthetic localhost-only connections")
    parser.add_argument("--wide", action="store_true", help="Include a character beyond common console code pages")
    parser.add_argument("--pwsh", type=Path, help="Also check the local trusted PowerShell 7 executable")
    parser.add_argument("--work", type=Path, help="Existing local parent for temporary files")
    args = parser.parse_args()
    if not args.loopback_test or os.name != "nt" or not __debug__:
        parser.error("Windows, Python assertions and explicit --loopback-test required")
    for path in (args.pwsh, args.work):
        if path and path.drive.startswith("\\\\"):
            parser.error("Use local test paths")
    modes = ["ps5"]
    if args.pwsh:
        if not args.pwsh.is_file() or args.pwsh.name.lower() != "pwsh.exe":
            parser.error("Expected the location of a trusted pwsh.exe")
        os.environ["TEST_PS7"] = str(args.pwsh.resolve())
        modes.append("ps7")
    with tempfile.TemporaryDirectory(dir=args.work, prefix="run-") as t:
        work = Path(t).resolve()
        binary = compile_all(work)
        print("Local EXE SHA256", digest(binary), flush=True)
        for mode in modes:
            exercise(work, mode, binary, args.wide)
