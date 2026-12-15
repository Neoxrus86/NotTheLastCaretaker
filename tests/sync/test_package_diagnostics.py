"""Synthetic checks for a relocatable report with no input material inside."""
from contextlib import redirect_stderr, redirect_stdout
from hashlib import sha256
from io import BytesIO, StringIO
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
try:
    from tools import analyze_diagnostics, analyze_match, package_diagnostics as pkg
finally:
    sys.path.pop(0)

MARK = "NEVER_SHOW_THIS_658"


def fixture(role):
    header = "[2001-02-03 01:46:05.0000000] [Lua] [Coop] "
    rows = ["open start", "event session version 701", "event session transition 1 3",
            "event save h_slot 1 4" if role == "H" else "event save c_reply 9 1",
            "event xp balance 4 8 95 0 8 99 0",
            "window stop span=50 events=4 skipped=0 invalid=0 failed=0"]
    raw = MARK + "\n" + header + "session7 READY both loads verified\n"
    return (raw + "".join(f"{header}diag7 v=1 role={role} run=10112233 link=1 "
                          f"n={i+1} t={10*i} {row}\n" for i, row in enumerate(rows))).encode()


class PortableTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files = {k: (ROOT/k).read_bytes().replace(b"\r\n", b"\n") for k in pkg.SOURCES}
        cls.result = pkg.build(cls.files)

    def test_deterministic_fixed_payload(self):
        self.assertEqual(self.result, pkg.build(dict(reversed(self.files.items()))))
        blob = self.result[pkg.NAME]
        self.assertEqual(self.result[pkg.NAME+".sha256"],
                         (sha256(blob).hexdigest()+"  "+pkg.NAME+"\n").encode())
        expected = {k.removeprefix("tools/"): b for k, b in self.files.items()}
        expected["__main__.py"] = pkg.ENTRY
        with zipfile.ZipFile(BytesIO(blob)) as z:
            self.assertEqual(z.namelist(), sorted(expected))
            for entry in z.infolist():
                self.assertTrue(entry.filename == "LICENSE" or entry.filename.endswith(".py"))
                self.assertEqual(z.read(entry), expected[entry.filename])
                self.assertEqual(entry.date_time, (1980, 1, 1, 0, 0, 0))
                self.assertFalse(entry.extra or entry.comment or entry.compress_type)
        self.assertNotIn(str(ROOT).encode(), blob)

    def test_reject_missing_extras_bad_imports_and_personal_paths(self):
        missing = dict(self.files)
        del missing["tools/diag7/records.py"]
        with self.assertRaises(ValueError):
            pkg.build(missing)
        for key in ("test_data.py", "../x.py", "UE4SS.log", "tools/diag7/trace.pyc", "tools/diag7/new.py"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                pkg.build({**self.files, key: b"pass\n"})
        for value in (b"", b"\0", b"\xff", b"if (\n", b"from . import unlisted_helper",
                      b"import outside_dependency", b"# C:/Users/Example/Documents"):
            with self.subTest(value=value), self.assertRaises((ValueError, SyntaxError)):
                pkg.build({**self.files, "tools/diag7/__init__.py": value})

    def test_git_input_and_regular_source_gate(self):
        with patch.object(pkg, "git") as call:
            for ref in ("--help", "HEAD~", "123abc", "../private"):
                with self.assertRaises(ValueError):
                    pkg.committed(ref)
            call.assert_not_called()
            for mode in (b"120000", b"100755", b"100644"):
                call.side_effect = [b"0"*40, mode+b" blob oid 25\tLICENSE\0"]
                with self.assertRaises(ValueError):
                    pkg.committed("HEAD")

    def test_verify_checks_pin_both_files_and_never_overwrites(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(
                pkg, "committed", return_value=("a"*40, self.files)), redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            root = Path(tmp)/"out"
            args = ["--out", str(root)]
            for tail in (["--verify"], ["--expect", "0"*64]):
                with self.assertRaises(SystemExit) as error:
                    pkg.main(args+tail)
                self.assertEqual(error.exception.code, 2)
                self.assertFalse(root.exists())
            pkg.main(args)
            pkg.main(args+["--verify", "--expect", sha256(self.result[pkg.NAME]).hexdigest().upper()])
            for key, value in self.result.items():
                path = root/key
                path.write_bytes(b"wrong")
                for tail in ([], ["--verify"]):
                    with self.assertRaises(SystemExit):
                        pkg.main(args+tail)
                    self.assertEqual(path.read_bytes(), b"wrong")
                path.write_bytes(value)

    def test_isolated_portable_cli_against_sources(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)/"Проверка без установки"
            folder.mkdir()
            host, guest = "Хост 1.log", "Гость 2.zip"
            (folder/pkg.NAME).write_bytes(self.result[pkg.NAME])
            (folder/host).write_bytes(fixture("H"))
            with zipfile.ZipFile(folder/guest, "w", zipfile.ZIP_DEFLATED) as archive:
                archive.writestr("UE4SS.log", fixture("C"))
            (folder/"analyze_match.py").write_text("raise RuntimeError('local shadow')", encoding="ascii")
            before = {p.name: p.read_bytes() for p in folder.iterdir()}

            def run(*args, no_site=False):
                cmd = [sys.executable, "-I", "-B", "-X", "utf8"]
                if no_site:
                    cmd.append("-S")
                result = subprocess.run([*cmd, pkg.NAME, *args], cwd=folder, capture_output=True,
                                        encoding="utf8", timeout=20)
                self.assertFalse(result.stderr, result.stderr)
                self.assertNotIn(MARK, result.stdout)
                self.assertNotIn(str(folder), result.stdout)
                return result.returncode, result.stdout

            for flags, logs, expected in (
                ([], [host, guest], 0), (["--around", "C#4"], [guest], 0),
                (["--at", "H@01:46:05"], [host], 0),
                (["--minute", "H@01:46", "--domain", "save", "--after", "3"], [host, guest], 0),
                (["--minute", "C@11:59"], [guest], 1), ([], [host, MARK], 2),
                (["--match"], [host, guest], 0), (["--match"], [MARK], 2),
            ):
                legacy = flags == ["--match"]
                app = analyze_match if legacy else analyze_diagnostics
                with self.subTest(flags=flags), redirect_stdout(StringIO()) as source:
                    code = app.main(([] if legacy else flags)+[str(folder/name) for name in logs])
                    self.assertEqual(code, expected)
                    self.assertEqual(run(*flags, *logs), (code, source.getvalue()))
            for flags in ([], ["--match"]):
                code, text = run(*flags, "--help", no_site=True)
                self.assertEqual(code, 0)
                self.assertIn(pkg.NAME, text)
                self.assertNotIn("tools/", text)
            self.assertEqual(run("--minute", "X@11:59", host)[0], 2)
            self.assertEqual({p.name: p.read_bytes() for p in folder.iterdir()}, before)


if __name__ == "__main__":
    unittest.main()
