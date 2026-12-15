"""Windows storage integration test. Real CoopSave.Store and Lua import, fake game codec.

Run with Python, Lupa (Lua 5.4) and Windows PowerShell or PowerShell 7.
No launcher, sockets or game.
"""
import argparse
import ctypes
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from lupa.lua54 import LuaRuntime


ENGINE = "powershell.exe"
ROOT = Path(__file__).resolve().parents[2]
ID = "1" * 17
WIRE = b"GVAS received from the host"
PERSONAL = b"GVAS private world"

# Compile only the file handler. Keep it alive across calls to exercise repeated joins.
STORE = r"""
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Add-Type -TypeDefinition ([IO.File]::ReadAllText('CoopSave.cs'))
$data = [IO.File]::ReadAllBytes('wire.sav')
$hash = [CoopSave]::Hash($data)
while ($name = [Console]::ReadLine()) {
    if ($name -notmatch '^case[0-9]+$') { throw 'Invalid fixture' }
    $homeDir = [IO.Path]::GetFullPath($name)
    $saves = 'saves'
    $game = $homeDir
    if (Test-Path (Join-Path $homeDir 'Мои миры')) {
        $saves = 'Мои миры'
        $game = Join-Path $homeDir 'Игра'
    }
    if (Test-Path (Join-Path $homeDir 'emoji')) {
        $saves = [char]::ConvertFromUtf32(0x1F4C1) + ' saves'
    }
    $dir = Join-Path (Join-Path $homeDir $saves) ('1' * 17)
    $backup = Join-Path $game 'coop_backups'
    $memo = Join-Path $homeDir 'coop_native_slot.txt'
    $pending = Join-Path $homeDir 'coop_import.txt'
    try {
        $slot = [CoopSave]::Store($data, $hash, $dir, $backup, $memo, $pending)
        [Console]::WriteLine("RESULT $slot")
    } catch {
        [Console]::WriteLine('RESULT ' + $_.Exception.GetBaseException().Message)
    }
}
"""

# The fake engine serializes different bytes after SetSlotName. The production
# importer performs all checks, backups are made by C#, and renames are real.
PUBLISH = """
local home,slot,source,pending,wire,native,fail,legacy=...
local Profile=require('guest_profile')
local function path(name) return home..'/'..name..'.sav' end
local gs={}
function gs:DoesSaveGameExist(name) return name==source end
function gs:LoadGameFromSlot(name)
    local f=assert(io.open(path(name),'rb'))
    local data=f:read('*a')
    f:close()
    assert(data==(name==source and wire or native))
    if fail=="read-back" and name==slot then return nil end
    return {IsValid=function() return true end,slot=name==source and 'host' or slot,
            SetSlotName=function(self,s) self.slot=s end,GetSlotName=function(self) return self.slot end}
end
function gs:SaveGameToSlot(data,name)
    assert(data.slot==slot and name:find('/coop_native_',1,true))
    local f=assert(io.open(path(name),'wb'))
    assert(f:write(native))
    assert(f:close())
    return true
end
local input=assert(Profile.incoming(path(source),slot))
local expected
if not legacy then
    expected={transfer=assert(source:match("coop_incoming_(%x+)$")),image=input.save}
    if fail=="different bridge transfer" then expected.transfer=("0"):rep(32) end
    if fail=="received image differs" then expected.image=("0"):rep(32) end
end
local function identify(p,k)
    if fail=="cannot verify native guest image" and p:find("/coop_native_",1,true) then return nil end
    return Profile.incoming(p,k)
end
-- Interrupt exactly after the real rename, before the next Lua statement.
-- No crash handler runs and the test inspects the actual files on disk.
local rename,remove=os.rename,os.remove
os.rename=function(a,b)
    local ok,why=rename(a,b)
    if ok and a==path(slot) and b:find("/coop_rollback_",1,true) and fail=="interrupted before publish" then
        error(fail)
    end
    if ok and b==path(slot) and a:find("/coop_native_",1,true) and fail=="interrupted after publish" then
        error(fail)
    end
    return ok,why
end
os.remove=function(p)
    if p==pending and fail=="pending record could not be removed" then return nil end
    return remove(p)
end
local ok,err,ticket,verified=require('save_import').complete(slot,gs,pending,identify,"C",expected)
os.rename,os.remove=rename,remove
if not ok then return false,err end
assert(ticket and ticket.slot==slot and ticket.save==input.save)
if expected then assert(verified and verified:GetSlotName()==slot) end
local localImage=assert(Profile.incoming(path(slot),slot))
assert(localImage.save~=input.save)
return true,localImage.save
"""


@unittest.skipUnless(os.name == "nt", "The production importer needs Windows paths and rename semantics")
class GuestSlotTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="ntlc-slot-")
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name).resolve()
        mod = ROOT / "mod"
        text = (mod / "CoopBridge.ps1").read_text("utf-8-sig")
        marker = 'Add-Type -TypeDefinition @"\n'
        start = text.index(marker) + len(marker)
        source = text[start:text.index("public static class CoopBridge", start)]
        (cls.root / "CoopSave.cs").write_text(source, encoding="utf-8")
        (cls.root / "wire.sav").write_bytes(WIRE)
        cls.bridge = subprocess.Popen(
            [ENGINE, "-NoProfile", "-NonInteractive", "-Command", STORE], creationflags=subprocess.CREATE_NO_WINDOW,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, errors="replace",
            cwd=cls.root, env=dict(os.environ, TMP=str(cls.root), TEMP=str(cls.root)))
        cls.addClassCleanup(cls.close_bridge)
        cls.lua = LuaRuntime(unpack_returned_tuples=True, register_eval=False, register_builtins=False)
        cls.lua.execute("package.path=''; package.cpath=''; os.execute=nil; io.popen=nil; "
                        "package.loadlib=nil; python=nil")
        for name in ("boxes", "coop_diag", "guest_profile", "save_import"):
            file = mod / "ue4ss/Mods/LastCaretakerCoop/Scripts" / (name + ".lua")
            cls.lua.execute("local k,s=...; package.preload[k]=assert(load(s,k,'t'))",
                            name, file.read_text("utf-8-sig"))

    @classmethod
    def close_bridge(cls):
        try:
            cls.bridge.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            cls.bridge.kill()
            cls.bridge.communicate()
            raise
        if cls.bridge.returncode:
            raise RuntimeError("Storage fixture failed")

    def setUp(self):
        self.base = self.root / ("case%d" % len(list(self.root.glob("case*"))))
        self.saves = self.base / "saves"
        (self.saves / ID).mkdir(parents=True)
        self.pending = self.base / "coop_import.txt"
        self.memo = self.base / "coop_native_slot.txt"
        self.receipt = self.base / "coop_native_receipt.txt"

    def slot(self, digit):
        return f"{ID}/{ID}_{digit}"

    def file(self, digit):
        return self.saves / (self.slot(digit) + ".sav")

    def store(self):
        self.bridge.stdin.write(self.base.name + "\n")
        self.bridge.stdin.flush()
        for line in self.bridge.stdout:
            if line.startswith("RESULT "):
                return line[7:].strip()
        self.fail("Storage fixture exited without reporting a slot")

    def stage(self, digit):
        previous = self.file(digit).read_bytes() if self.file(digit).exists() else None
        self.assertEqual(self.store(), str(digit))
        r = dict(row.split("=", 1) for row in self.pending.read_text("utf8").splitlines())
        self.assertEqual(r["receipt"], "1")
        self.assertEqual(r["slot"], self.slot(digit))
        self.assertEqual(self.memo.read_text(), r["slot"])
        self.assertEqual(Path(r["root"]).resolve(), self.saves)
        self.assertRegex(r["transfer"], r"^[0-9a-f]{32}$")
        self.assertEqual(r["source"], ID + "/coop_incoming_" + r["transfer"])
        self.source = self.saves / (r["source"] + ".sav")
        self.assertEqual(self.source.read_bytes(), WIRE)
        if previous is None:
            self.assertFalse(self.file(digit).exists())
            self.assertEqual(r["backup"], "")
        else:
            self.assertEqual(self.file(digit).read_bytes(), previous)
            backup = Path(r["backup"]).resolve()
            self.assertEqual(backup.parent, getattr(self, "game", self.base) / "coop_backups")
            self.assertEqual(backup.read_bytes(), previous)
        self.record = r

    def publish(self, data=b"GVAS local image", error=None, legacy=False, default=False):
        if legacy:
            # The legacy record predates both receipt and path alternatives.
            # Emulate a path readable by the local Lua C runtime even if the
            # system temporary directory has a non-ASCII name.
            rows = self.pending.read_text("utf-8").splitlines()
            legacy_rows = [v for v in rows if not v.startswith(("receipt=", "rootansi=", "backupansi="))]
            self.pending.write_bytes(("\n".join(legacy_rows) + "\n").encode("mbcs", "strict"))
        old = self.receipt.read_bytes() if self.receipt.exists() else None
        r = self.record
        pending = None if default else self.pending.as_posix().encode("mbcs", "strict")
        # Only the mock native codec receives this local path. The actual
        # importer still has to resolve its own path from the bridge record.
        ok, value = self.lua.execute(PUBLISH, r["root"].encode("mbcs"), r["slot"], r["source"],
                                     pending, WIRE, data, error, legacy)
        if error:
            self.assertFalse(ok)
            self.assertIn(error, value)
            self.assertTrue(self.pending.exists() and self.source.exists())
        else:
            self.assertTrue(ok, value)
            self.assertFalse(self.pending.exists() or self.source.exists())
            self.assertEqual((self.saves / (r["slot"] + ".sav")).read_bytes(), data)
            self.assertRegex(value, r"^[a-f0-9]{32}$")
            if not legacy:
                self.assertEqual(self.receipt.read_bytes(), f"{r['slot']}\n{value}\n".encode("ascii"))
                return
        proof = self.receipt.read_bytes() if self.receipt.exists() else None
        self.assertTrue(proof == old, "Receipt changed for a legacy or rejected import")

    def test_default_import_path(self):
        self.stage(0)
        previous = Path.cwd()
        try:
            os.chdir(self.base)
            self.publish(default=True)
        finally:
            os.chdir(previous)
        self.stage(0)

    def test_upgrade_and_personal_overwrite(self):
        self.file(0).write_bytes(PERSONAL)
        self.file(4).write_bytes(PERSONAL)
        self.memo.write_text(self.slot(4))
        self.stage(1)
        self.publish()
        self.stage(1)
        self.publish(b"GVAS new image")
        self.file(1).write_bytes(b"GVAS new imagE")
        self.stage(2)
        self.publish()
        self.assertEqual(self.file(1).read_bytes(), b"GVAS new imagE")
        for n in (0, 4):
            self.assertEqual(self.file(n).read_bytes(), PERSONAL)

    def test_unicode_path_unrepresentable_without_loss(self):
        (self.base / "emoji").touch()
        self.saves = self.base / "\U0001f4c1 saves"
        (self.saves / ID).mkdir(parents=True)
        self.stage(0)
        self.assertNotIn("rootansi", self.record)

    def test_cyrillic_import_and_slot_reuse(self):
        codepage = ctypes.windll.kernel32.GetACP()
        if codepage not in (1251, 65001):
            self.skipTest("Cyrillic paths require CP1251 or UTF-8 for the native file fixture")
        self.saves = self.base / "Мои миры"
        self.game = self.base / "Игра"
        (self.saves / ID).mkdir(parents=True)
        self.file(4).write_bytes(PERSONAL)
        self.stage(0)
        if codepage == 1251:
            self.assertEqual(self.record["rootansi"], self.record["root"].encode("cp1251").hex())
        else:
            self.assertNotIn("rootansi", self.record)
        self.publish()
        self.stage(0)
        if codepage == 1251:
            self.assertEqual(self.record["backupansi"], self.record["backup"].encode("cp1251").hex())
        else:
            self.assertNotIn("backupansi", self.record)
        self.publish(b"GVAS second transfer")
        self.stage(0)
        self.file(0).write_bytes(PERSONAL)
        self.publish(error="target slot changed")
        for n in (0, 4):
            self.assertEqual(self.file(n).read_bytes(), PERSONAL)

    def test_binary_word_and_chunk_boundaries(self):
        self.stage(0)
        for size in [4, 8, 32767, *range(32768, 32776), 131073]:
            with self.subTest(size=size):
                self.publish(b"GVAS" + (bytes(range(256)) * (size // 256 + 1))[:size - 4])
                self.stage(0)

    def test_bad_receipts(self):
        self.stage(0)
        self.publish()
        proof = self.receipt.read_bytes()
        wrong = self.slot(1).encode() + proof[len(self.slot(0)):]
        for bad in (proof.upper(), proof[:-1], proof + b"\n", proof.replace(b"\n", b"\r\n"),
                    b"\xef\xbb\xbf" + proof, proof.decode().encode("utf-16"), wrong,
                    proof.replace(ID.encode(), b"2" * 17)):
            with self.subTest(size=len(bad)):
                self.memo.write_text(self.slot(0))
                self.receipt.write_bytes(bad)
                self.stage(1)

    def test_legacy_import_does_not_issue_receipt(self):
        self.stage(0)
        self.publish(legacy=True)
        self.stage(1)

    def test_free_slot_became_occupied(self):
        self.stage(0)
        self.file(0).write_bytes(PERSONAL)
        self.publish(error="target slot appeared")
        self.assertEqual(self.file(0).read_bytes(), PERSONAL)

    def test_owned_slot_changed_after_backup(self):
        self.stage(0)
        self.publish()
        self.stage(0)
        self.file(0).write_bytes(PERSONAL)
        self.publish(error="target slot changed")
        self.assertEqual(self.file(0).read_bytes(), PERSONAL)

    def test_unverified_source_or_native_does_not_replace_slot(self):
        self.stage(0)
        self.publish()
        self.stage(0)
        for failure in ("different bridge transfer", "received image differs", "cannot verify native guest image"):
            with self.subTest(failure=failure):
                self.publish(b"GVAS replacement", error=failure)
                self.assertEqual(self.file(0).read_bytes(), b"GVAS local image")
                self.assertEqual(Path(self.record["backup"]).read_bytes(), b"GVAS local image")

    def check_interruption(self, failure, published):
        old, new = b"GVAS old guest", b"GVAS replacement"
        self.stage(0)
        self.publish(old)
        self.stage(0)
        self.publish(new, error=failure)
        rollback = self.saves / ID / f"coop_rollback_{self.record['transfer']}.sav"
        self.assertEqual(rollback.read_bytes(), old)
        self.assertEqual(Path(self.record["backup"]).read_bytes(), old)
        self.assertEqual(self.source.read_bytes(), WIRE)
        if published:
            self.assertEqual(self.file(0).read_bytes(), new)
        else:
            self.assertFalse(self.file(0).exists())
            temp = self.saves / ID / f"coop_native_{self.record['transfer']}.sav"
            self.assertEqual(temp.read_bytes(), new)
        self.publish(new, error="previous import attempt needs inspection")
        self.assertEqual(rollback.read_bytes(), old)

        before = self.pending.read_bytes()
        before_files = {f.name: f.read_bytes() for f in rollback.parent.iterdir() if f.is_file()}
        self.assertIn("previous import interrupted", self.store())
        self.assertEqual(self.pending.read_bytes(), before)
        self.assertEqual(before_files, {f.name: f.read_bytes() for f in rollback.parent.iterdir() if f.is_file()})

    def test_retry_before_native_publication(self):
        self.stage(0)
        token = self.record["transfer"]
        self.stage(0)
        self.assertNotEqual(self.record["transfer"], token)
        self.publish()

    def test_interrupt_before_publish(self):
        self.check_interruption("interrupted before publish", False)

    def test_interrupt_after_publish(self):
        self.check_interruption("interrupted after publish", True)

    def test_interrupt_before_commit(self):
        self.check_interruption("pending record could not be removed", True)

    def test_read_back_rolls_back(self):
        self.stage(0)
        self.publish()
        self.stage(0)
        self.publish(b"GVAS unreadable", error="read-back")
        self.assertEqual(self.file(0).read_bytes(), b"GVAS local image")
        self.stage(0)

    def test_initial_read_back_failure(self):
        self.stage(0)
        self.publish(b"GVAS unreadable", error="read-back")
        self.assertFalse(self.file(0).exists())
        self.assertFalse(self.receipt.exists())

    def test_all_ten_slots(self):
        for n in range(8):
            self.file(n).write_bytes(PERSONAL)
        for n in (8, 9):
            self.stage(n)
            self.publish()
            self.stage(n)
            self.publish()
            self.file(n).write_bytes(PERSONAL)
        self.assertIn("all 10 save slots are in use", self.store())
        self.assertFalse(self.pending.exists())
        self.assertFalse(list((self.saves / ID).glob("coop_incoming_*.sav")))
        for n in range(10):
            self.assertEqual(self.file(n).read_bytes(), PERSONAL)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--engine", choices=("powershell.exe", "pwsh.exe"), default=ENGINE)
    args, test_args = parser.parse_known_args()
    ENGINE = args.engine
    unittest.main(argv=[sys.argv[0], *test_args])
