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
    for old, new in (
        ("# settings remembered between sessions", r"""
$actual = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash(
  [Text.Encoding]::UTF8.GetBytes($Password))).Replace('-','')
if ($actual -cne $env:FIXTURE_DIGEST) { throw 'Unicode password mismatch' }
"""),
        ("new TcpListener(IPAddress.Any, port)", "new TcpListener(IPAddress.Loopback, port)"),
        ("c.Connect(ip, port)", "c.Connect(IPAddress.Loopback, port)"),
        ("Process.GetProcessesByName(GameProcess).Length > 0", 'File.Exists(Path.Combine(dir, "playing.fixture"))'),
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
            if row.startswith(("ONLINE ", "WARN ", "PROFILE_", "SKIPPED", "CLOSED")):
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
    with next(origin.glob("coop_out_*.log")).open("ab") as f:
        f.write(text)
    path = next(dest.glob("coop_in_*.log"))
    while time.monotonic() - start < 5:
        if text in path.read_bytes():
            return
        time.sleep(.025)
    raise AssertionError("wire forwarding")


def import_save(folder, client, source_name=None):
    old = Path.cwd()
    try:
        os.chdir(folder)
        lua = LuaRuntime(unpack_returned_tuples=True, register_eval=False, register_builtins=False)
        lua.execute("package.path=''; package.cpath=''; os.execute=nil; io.popen=nil; package.loadlib=nil; python=nil")
        for name in ("boxes", "guest_profile", "save_import", "autoload"):
            lua.execute("local k,s=...; package.preload[k]=assert(load(s,k,'t'))", name,
                        (folder / SCRIPTS / (name + ".lua")).read_text("utf-8-sig"))
        ident = CLIENT if client else HOST
        slot = ident + "/" + ident + ("_1" if client else "_3")
        result = lua.execute(r"""
        local dir,slot,source,wire,native,guest=...
        local function file(n)return dir..'/'..n..'.sav' end
        local gs={}
        function gs:DoesSaveGameExist(n) return n==source or n==slot end
        function gs:LoadGameFromSlot(n)
            local f=assert(io.open(file(n),'rb'));local b=f:read('*a');f:close()
            assert(b==((not guest or n==source) and wire or native))
            return {IsValid=function()return true end,slot=n==source and 'host' or slot,
                SetSlotName=function(self,s)self.slot=s end,GetSlotName=function(self)return self.slot end}
        end
        function gs:SaveGameToSlot(obj,n)
            assert(guest and obj.slot==slot and n:find('/coop_native_',1,true))
            local f=assert(io.open(file(n),'wb'));assert(f:write(native));assert(f:close());return true
        end
        local selected,tick=false,nil
        local instance={IsValid=function()return true end,WorldMap={ToString=function()return 'fixture'end},
            GetCurrentState=function()return {ToString=function()return 'MainMenu'end}end,
            TravelToWorldWithSaveGame=function(self,map,sg,n)selected=n;return true end}
        local now=os.time();os.time=function()return now end
        FindFirstOf=function()return instance end
        StaticFindObject=function()return gs end
        LoopInGameThreadWithDelay=function(_,f)tick=f end
        print=function()end
        require('autoload')
        tick();now=now+4;tick()
        local p=require('guest_profile').new({})
        return selected==slot and ((p.ticket~=nil)==guest)
        """,root(folder).as_posix(),slot,source_name,WIRE,NATIVE,client)
        assert result
    finally:
        os.chdir(old)


def stage(host, client, again):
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
    import_save(h, False)
    import_save(c, True, record["source"])
    assert dest.read_bytes() == NATIVE and not staged.exists()
    assert not marker.exists() and not pending.exists()
    receipt = (c / "coop_native_receipt.txt").read_bytes()
    assert re.fullmatch(slot.encode() + rb"\n[0-9a-f]{32}\n", receipt)
    assert (root(c) / CLIENT / (CLIENT + "_0.sav")).read_bytes() == PRIVATE
    assert (root(h) / HOST / (HOST + "_3.sav")).read_bytes() == WIRE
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
        pass_line(h, c, 1)
        pass_line(c, h, 2)
        stage(host, client, False)
        client.close()
        host.act("down", "DOWN")

        # A running guest skips the transfer but remains connected.
        mark("2-skip")
        (c / "playing.fixture").write_bytes(b"yes")
        client = open_side(c)
        online(host, client)
        assert all("SKIPPED" in x.log for x in (host, client)) and "READY" not in client.log
        assert all(not (c / f).exists() for f in ("coop_autoload.txt", "coop_import.txt", "coop_backups"))
        client.act("prepare", "PREPARED")
        pass_line(h, c, 3)
        pass_line(c, h, 4)
        print("PASS SKIP and two-way traffic", flush=True)
        host.close()
        client.act("down", "DOWN")

        # Let the same guest process reconnect to a host with no transfer.
        mark("3-nosave")
        (c / "playing.fixture").unlink()
        host = open_side(h, "N")
        online(host, client)
        host.act("prepare", "PREPARED")
        client.act("prepare", "PREPARED")
        assert all(not (d / f).exists() for d in (c, h) for f in ("coop_autoload.txt", "coop_import.txt"))
        assert "READY" not in client.log
        print("PASS NOSAVE after reconnect", flush=True)
        host.close()
        client.act("down", "DOWN")

        # Reconnect again with a transfer, this time requiring the backup.
        mark("4-reuse")
        host = open_side(h)
        online(host, client)
        stage(host, client, True)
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
