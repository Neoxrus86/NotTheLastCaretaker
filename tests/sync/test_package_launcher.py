"""Offline packaging checks. Synthetic header bytes are never loaded as code."""
import contextlib
import hashlib
import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from tools import package_launcher as pkg


def digest(data):
    return hashlib.sha256(data).hexdigest()


def fixture():
    # Only the fields used to detect an accidental upstream/console binary.
    data = bytearray(256)
    data[:2] = b"MZ"
    data[60:64] = (128).to_bytes(4, "little")
    data[128:132] = b"PE\0\0"
    data[220] = 2
    data.extend(b"BSJB\0PrepareBridge\0HostDigest\0")
    data.extend("1.1.0-sync7".encode("utf-16-le"))
    data.extend(pkg.RELEASES.encode("utf-16-le"))
    return bytes(data)


class LauncherPackageTests(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory(prefix="ntlc launcher test ")
        self.addCleanup(home.cleanup)
        self.root = Path(home.name)
        self.exe = self.root / "Launcher" / "NotTheLastCaretaker.exe"
        self.exe.parent.mkdir()
        self.data = fixture()
        self.exe.write_bytes(self.data)
        self.sha = digest(self.data)
        self.out = self.root / "out"
        self.files = {k: (pkg.mod.ROOT / k).read_bytes() for k in pkg.mod.FIXED}
        scripts = {name: b"return true\n" for name in pkg.mod.REQUIRED}
        self.files.update({pkg.mod.SCRIPTS + k: v for k, v in scripts.items()})
        self.code = pkg.mod.fingerprint(scripts)
        self.args = ["--exe", str(self.exe), "--sha256", self.sha,
                     "--expect", self.code[:8], "--out", str(self.out)]

    def test_exact_payload_and_repetition(self):
        (self.exe.parent / "settings.txt").write_bytes(b"must never leave this folder")
        a = pkg.build(self.files, self.exe, self.sha.upper(), self.code.lower())
        b = pkg.build(dict(reversed(list(self.files.items()))), self.exe, self.sha, self.code[:8])
        self.assertEqual(a, b)
        name = f"NTLC-Sync-Test-7-Launcher-{self.code[:8]}-{self.sha[:8].upper()}.zip"
        self.assertEqual(set(a), {name, name + ".sha256"})
        self.assertEqual(a[name + ".sha256"], (digest(a[name]) + "  " + name + "\n").encode())
        with zipfile.ZipFile(io.BytesIO(a[name])) as archive:
            required = {"LICENSE", "Launcher/NotTheLastCaretaker.exe", "INSTALL-LAUNCHER-RU.txt"}
            self.assertEqual(archive.namelist(), sorted(required | {"SHA256SUMS"}))
            self.assertEqual(archive.read(pkg.EXE), self.data)
            self.assertEqual(archive.read("LICENSE"), self.files["LICENSE"])
            expected = "".join(digest(archive.read(k)) + "  " + k + "\n" for k in sorted(required))
            self.assertEqual(archive.read("SHA256SUMS"), expected.encode("ascii"))
            for row in archive.infolist():
                self.assertEqual(row.date_time, (1980, 1, 1, 0, 0, 0))
                self.assertEqual(row.external_attr >> 16, 0o100644)
                self.assertEqual(row.compress_type, zipfile.ZIP_STORED)
                self.assertFalse(row.extra or row.comment)
            guide = archive.read(pkg.GUIDE).decode("utf-8")
            for field in (name, self.code[:8], self.sha, "Voyage/Binaries/Win64/" + pkg.EXE):
                self.assertIn(field, guide)
            self.assertNotIn(str(self.root), guide)
            self.assertNotIn("/issues", guide)

    def test_expected_exe_and_mod_are_required(self):
        for i in (0, 2, 4):
            with self.subTest(missing=self.args[i]), self.assertRaises(SystemExit), \
                    contextlib.redirect_stderr(io.StringIO()):
                pkg.main(self.args[:i] + self.args[i + 2:])
        for wrong in (self.sha[:8], "0" * 64, "x" * 64, self.sha + "\n"):
            with self.subTest(sha=wrong), self.assertRaises(ValueError):
                pkg.build(self.files, self.exe, wrong, self.code)
        for wrong in ("", "0" * 8, "g" * 8, self.code[:9], self.code[:8] + "0" * 56):
            with self.subTest(code=wrong), self.assertRaises(ValueError):
                pkg.build(self.files, self.exe, self.sha, wrong)
        with self.assertRaisesRegex(ValueError, "bridge"):
            pkg.build({**self.files, pkg.mod.BRIDGE: b"other"}, self.exe, self.sha, self.code)

    def test_wrong_exe_even_with_its_own_digest(self):
        for data in (b"MZ", self.data[1:], self.data + b"CheckUpdate\0",
                     self.data.replace(b"PE\0\0", b"bad!"), self.data[:220] + b"\x03" + self.data[221:],
                     self.data.replace(b"PrepareBridge", b"other"), self.data.replace(b"HostDigest", b"old"),
                     self.data.replace("1.1.0-sync7".encode("utf-16-le"), b"old"), self.data[:-2]):
            self.exe.write_bytes(data)
            with self.subTest(bytes=len(data)), self.assertRaises(ValueError):
                pkg.build(self.files, self.exe, digest(data), self.code)
        self.exe.write_bytes(self.data + b"changed")
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            pkg.build(self.files, self.exe, self.sha, self.code)

    def test_share_keeps_exact_standalone_files(self):
        ordinary = pkg.mod.build(self.files, self.code)[1]
        addon = pkg.build(self.files, self.exe, self.sha, self.code)
        combined = pkg.build(self.files, self.exe, self.sha, self.code, share=True)
        self.assertEqual(combined, pkg.build(dict(reversed(list(self.files.items()))),
                                             self.exe, self.sha.upper(), self.code[:8], share=True))
        name = f"NTLC-Sync-Test-7-For-Two-{self.code[:8]}-{self.sha[:8].upper()}.zip"
        self.assertEqual(set(combined), {name, name + ".sha256"})
        self.assertEqual(combined[name + ".sha256"], pkg.mod.sums({name: combined[name]}))
        guides = {"START-RU.txt", "INSTALL-RU.txt", "CODEX-RU.txt", pkg.GUIDE}
        with zipfile.ZipFile(io.BytesIO(combined[name])) as share:
            self.assertIsNone(share.testzip())
            self.assertEqual(share.namelist(), sorted(set(ordinary) | set(addon) | guides))
            start = share.read("START-RU.txt").decode("utf-8")
            self.assertIn(self.code[:8], start)
            for key, value in {**ordinary, **addon}.items():
                self.assertEqual(share.read(key), value)
                if key.endswith(".zip"):
                    self.assertIn(key, start)
                    self.assertIn(digest(value), start)
                    with zipfile.ZipFile(io.BytesIO(value)) as inner:
                        for doc in guides.intersection(inner.namelist()):
                            self.assertEqual(share.read(doc), inner.read(doc))

    def test_share_ignores_output_neighbors_and_verifies(self):
        self.out.mkdir()
        companion = self.out / "unrelated.log"
        companion.write_bytes(b"leave this file alone")
        args = self.args + ["--share"]
        with patch.object(pkg.mod, "indexed", return_value=self.files), \
                contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaises(ValueError):
                pkg.main(args + ["--verify"])
            pkg.main(args)
            pkg.main(args + ["--verify"])
            archive, = self.out.glob("*.zip")
            self.assertEqual(len(list(self.out.iterdir())), 3)
            with zipfile.ZipFile(archive) as content:
                self.assertNotIn(companion.name, content.namelist())
            archive.write_bytes(b"changed")
            for extra in ([], ["--verify"]):
                with self.assertRaises(ValueError):
                    pkg.main(args + extra)
            self.assertEqual(companion.read_bytes(), b"leave this file alone")
            self.assertEqual(archive.read_bytes(), b"changed")

    def test_share_rejects_extra_files_and_inconsistent_checksum(self):
        update = pkg.mod.build(self.files, self.code)[1]
        addon = pkg.build(self.files, self.exe, self.sha, self.code)
        bad = dict(update)
        bad[next(k for k in bad if k.endswith(".sha256"))] = b"unknown"
        for changed in (bad, {**update, "unrelated.txt": b"unknown"}):
            with self.assertRaises(ValueError):
                pkg.share_bundle(changed, addon, self.code[:8], self.sha[:8])

    def test_verify_and_no_overwrites(self):
        with patch.object(pkg.mod, "indexed", return_value=self.files), \
                contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaises(ValueError):
                pkg.main(self.args + ["--verify"])
            self.assertFalse(self.out.exists())
            self.out.mkdir()
            main = self.out / ("NTLC-Sync-Test-7-" + self.code[:8] + ".zip")
            main.write_bytes(b"other release")
            pkg.main(self.args)
            pkg.main(self.args + ["--verify"])
            files = set(self.out.iterdir()) - {main}
            self.assertEqual(len(files), 2)
            for file in files:
                original = file.read_bytes()
                file.write_bytes(b"changed")
                for mode in ([], ["--verify"]):
                    with self.assertRaises(ValueError):
                        pkg.main(self.args + mode)
                    self.assertEqual(file.read_bytes(), b"changed")
                file.write_bytes(original)
            self.assertEqual(main.read_bytes(), b"other release")


if __name__ == "__main__":
    unittest.main()
