"""Offline checks for tools/package.py. Uses private temporary output only."""
import hashlib
import io
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from tools import package as pkg


class PackageTests(unittest.TestCase):
    def setUp(self):
        self.files = {key: (pkg.ROOT / key).read_bytes() for key in pkg.FIXED}
        self.files.update({pkg.SCRIPTS + key: b"return true\n" for key in pkg.REQUIRED})

    def test_fingerprint_matches_normalized_lua(self):
        files = {"z.lua": b"\xef\xbb\xbfreturn 1\r\n", "a.lua": b"return 2\n"}
        content = b"a.luareturn 2\n\nz.luareturn 1\n"
        self.assertEqual(pkg.fingerprint(files), hashlib.sha256(content).hexdigest().upper())

    def test_cross_runtime_order(self):
        files = {pkg.SCRIPTS + key: b"return true\n" for key in ("fab_visual.lua", "fabricator_inputs.lua")}
        with self.assertRaisesRegex(ValueError, "Launcher Lua order"):
            pkg.build({**self.files, **files})
        # Sorted identically in the launcher and in the ST7 bridge, even if
        # the current PowerShell locale places _ before numbers.
        files = {pkg.SCRIPTS + key: b"return true\n" for key in ("slot0.lua", "slot_x.lua")}
        pkg.build({**self.files, **files})
        for name in ("Main.lua", "main.LUA", "m\u0430in.lua", "a-b.lua"):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "Unexpected Lua filename"):
                pkg.build({**self.files, pkg.SCRIPTS + name: b"return true\n"})
        files = {pkg.SCRIPTS + k: b"return true\n" for k in ("fab_inputs.lua", "fab_visual.lua")}
        pkg.build({**self.files, **files})

    @unittest.skipUnless(os.name == "nt", "Launcher and bridge run on Windows PowerShell")
    def test_windows_fingerprints(self):
        # Run only the two hash functions. No launcher, Lua execution, sockets or game files.
        launcher = (pkg.ROOT / "launcher/Launcher.cs").read_text("utf-8-sig")
        bridge = self.files[pkg.BRIDGE].decode("utf-8-sig").replace("\r", "")
        self.assertEqual(pkg.sha(self.files[pkg.BRIDGE]), pkg.BRIDGE_SHA)
        start = launcher.index("        public static string ModFingerprint(string d)")
        method = launcher[start:launcher.index("\n        }", start) + len("\n        }")]
        function = re.search(r"^function Get-ModVersion \{.*?^\}", bridge, re.M | re.S).group()
        names = [p.name for p in (pkg.ROOT / pkg.SCRIPTS).glob("*.lua")]
        self.assertTrue(pkg.REQUIRED.issubset(names))
        cases = {"current": names, "launcher": ["fab_visual.lua", "fabricator_inputs.lua"],
                 "bridge": ["slot0.lua", "slot_x.lua"], "fixed": ["fab_visual.lua", "fab_inputs.lua"]}
        command = """$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
public static class Fingerprint {
""" + method + """
}
'@
""" + function + """
foreach ($case in Get-ChildItem -Directory) {
    $Dir = $case.FullName
    $l = [Fingerprint]::ModFingerprint($Dir)
    $b = Get-ModVersion
    Write-Output "$($case.Name) $l $b"
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            hashes = {}
            for label, filenames in cases.items():
                folder = root / label / "ue4ss/Mods/LastCaretakerCoop/Scripts"
                folder.mkdir(parents=True)
                scripts = {}
                for i, name in enumerate(filenames):
                    data = (b"\xef\xbb\xbf" if i % 2 else b"") + f"-- \u03c0 {i}\r\nreturn true\n".encode()
                    (folder / name).write_bytes(data)
                    scripts[name] = data
                hashes[label] = pkg.fingerprint(scripts)[:8]
            for exe in ("powershell.exe", "pwsh.exe"):
                if exe != "powershell.exe" and not shutil.which(exe):
                    continue
                result = subprocess.run([exe, "-NoProfile", "-NonInteractive", "-Command", command],
                                        cwd=root, capture_output=True, timeout=30, check=True)
                rows = {label: (launch, bridge) for label, launch, bridge in
                        (row.split() for row in result.stdout.decode("ascii").splitlines())}
                self.assertEqual(set(rows), set(cases))
                for label, (launch, bridge) in rows.items():
                    with self.subTest(label=label, engine=exe):
                        self.assertEqual(launch, bridge)
                        self.assertEqual(launch == hashes[label], label != "launcher")

    def test_staged_blobs_only(self):
        # A fixture index models uncommitted additions. No changes to the actual index.
        raw, batch = b"", b""
        for i, (key, blob) in enumerate(self.files.items()):
            oid = ("%040x" % (i + 1)).encode()
            raw += b"100644 " + oid + b" 0\t" + key.encode() + b"\0"
            batch += oid + b" blob %d\n" % len(blob) + blob + b"\n"
        for extra in ("subdir/extra.lua", "unrelated.txt"):
            raw += b"100644 unused 0\t" + (pkg.SCRIPTS + extra).encode() + b"\0"
        with patch.object(pkg, "git", side_effect=[raw, batch]):
            self.assertEqual(pkg.indexed(), self.files)
        for invalid in (raw.replace(b"100644", b"120000", 1), raw.replace(b" 0\t", b" 1\t", 1)):
            with patch.object(pkg, "git", return_value=invalid), self.assertRaises(ValueError):
                pkg.indexed()

    def test_archive_contents_and_hashes(self):
        version, result = pkg.build(self.files)
        self.assertEqual(pkg.build(dict(reversed(list(self.files.items()))), version), (version, result))
        self.assertEqual(pkg.build(self.files, version[:8].lower()), (version, result))
        name = "NTLC-Sync-Test-7-" + version[:8] + ".zip"
        self.assertEqual(set(result), {name, name + ".sha256"})
        digest = hashlib.sha256(result[name]).hexdigest()
        self.assertEqual(result[name + ".sha256"], (digest + "  " + name + "\n").encode())
        with zipfile.ZipFile(io.BytesIO(result[name])) as archive:
            expected = {"Scripts/" + k for k in pkg.REQUIRED}
            expected.update({"LICENSE", "INSTALL-RU.txt", "CODEX-RU.txt", "CoopBridge.ps1", "Check-Coop.ps1"})
            self.assertEqual(archive.namelist(), sorted(expected | {"SHA256SUMS"}))
            rows = archive.read("SHA256SUMS").decode("ascii").splitlines()
            self.assertEqual(rows, [hashlib.sha256(archive.read(k)).hexdigest() + "  " + k
                                    for k in sorted(expected)])
            self.assertEqual(archive.read("CoopBridge.ps1"), self.files[pkg.BRIDGE])
            self.assertEqual(archive.read("Check-Coop.ps1"), self.files[pkg.CHECK])
            for item in archive.infolist():
                self.assertEqual(item.date_time, (1980, 1, 1, 0, 0, 0))
                self.assertEqual(item.external_attr >> 16, 0o100644)
            for key in pkg.DOCS:
                text = archive.read(Path(key).name).decode()
                for value in (version, name, pkg.BRIDGE_SHA, "profile6 guest checkpoint confirmed"):
                    self.assertIn(value, text)
                self.assertNotIn("{{", text)

    def test_bad_input(self):
        with self.assertRaises(ValueError):
            pkg.build(self.files, "bad")
        with self.assertRaises(ValueError):
            pkg.build({**self.files, pkg.BRIDGE: b"changed"})
        with self.assertRaisesRegex(ValueError, "checker"):
            pkg.build({**self.files, pkg.CHECK: b"changed"})
        with self.assertRaisesRegex(ValueError, "checker"):
            pkg.build({k: v for k, v in self.files.items() if k != pkg.CHECK})
        with self.assertRaises(ValueError):
            pkg.build({k: v for k, v in self.files.items() if not k.endswith("main.lua")})
        for path in ("../escape.lua", "lab.lua", "old_probe.lua", "Main.lua", "private.lua"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                pkg.build({**self.files, pkg.SCRIPTS + path: b"return false\n"})
        for body in (b"\0", b"error\r", b"require('missing')", b"local id=" + b"1"*17,
                     b"-- " + b".".join([b"10"]*4), b"-- coop_" + b"in_123"):
            with self.subTest(body=body), self.assertRaises(ValueError):
                pkg.build({**self.files, pkg.SCRIPTS + "bad.lua": body})

    def test_preview_and_non_destructive_verification(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            for key in pkg.REQUIRED:
                (folder / key).write_bytes(self.files[pkg.SCRIPTS + key])
            (folder / "ignored.log").write_bytes(b"outside")
            _, result = pkg.build(pkg.preview(folder), trial=True)
            self.assertTrue(all("PREVIEW" in name for name in result))
            out = folder / "out"
            pkg.output(out, result)
            pkg.output(out, result, verify=True)
            for name, data in result.items():
                with self.subTest(name=name):
                    path = out / name
                    path.write_bytes(b"changed")
                    for verify in (False, True):
                        with self.assertRaises(ValueError):
                            pkg.output(out, result, verify=verify)
                    self.assertEqual(path.read_bytes(), b"changed")
                    path.write_bytes(data)


if __name__ == "__main__":
    unittest.main()
