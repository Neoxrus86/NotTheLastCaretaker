"""Offline Windows regression check for a trusted checkout. Requires Python and Lupa.

python -B -X utf8 tests/sync/test_launcher.py
python -B -X utf8 tests/sync/test_launcher.py --exe PATH --sha256 EXPECTED_SHA256

The second form loads methods from your own trusted build. It is not a sandbox.
The probe does not start the application, contact peers, run the bridge or open saves.
"""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest
import zipfile

from lupa.lua54 import LuaRuntime


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SCRIPTS = Path("ue4ss/Mods/LastCaretakerCoop/Scripts")
LAUNCHER = "NotTheLastCaretaker.exe"


def run(folder, *args):
    env = dict(os.environ, TMP=str(folder), TEMP=str(folder))
    result = subprocess.run(
        args, cwd=folder, env=env, creationflags=subprocess.CREATE_NO_WINDOW,
        capture_output=True, timeout=45, stdin=subprocess.DEVNULL,
    )
    if result.returncode:
        text = (result.stdout + result.stderr).decode("mbcs", "replace")
        raise RuntimeError(f"{Path(args[0]).name} failed ({result.returncode})\n{text}")
    return result.stdout.decode("ascii", "replace").strip()


def network_state(source, session, diag):
    """Use the actual Lua session reader with only a synthetic session available."""
    lua = LuaRuntime(register_eval=False, register_builtins=False)
    return lua.execute(r"""
        local code,after,diag=...
        package.preload.coop_diag=assert(load(diag,"coop_diag.lua","t"))
        local state="37 H 1\nfixture only\n"
        io={open=function(path)
            if path=="coop_session.txt" then
                return {read=function() return state end, close=function() end}
            end
            assert(path=="coop_in_37.log" or path=="coop_out_37.log")
            return {close=function() end}
        end}
        local net=assert(load(code,"network.lua","t"))()
        net.update(0)
        assert(net.bridgeOnline and not net.connected)
        state=after
        net.update(0.6)
        net.update(15)
        return net.bridgeOnline
    """, source, session, diag)


@unittest.skipUnless(os.name == "nt", "Windows .NET Framework and PowerShell required")
class LauncherTest(unittest.TestCase):
    executable = None
    expected = None

    def test_profile_guard(self):
        # Exercise the exact profile picker and host slot picker, excluding all
        # address discovery, user settings, socket and bridge start code.
        bridge = (ROOT / "mod/CoopBridge.ps1").read_text("utf-8-sig")
        start = bridge.index("function Get-CoopWorldFile")
        select = bridge[start:bridge.index("if ($Role -eq 'H') {", start)]
        pick = bridge[bridge.index("  $list = @(if ($userDir)"):bridge.index("\n} else {\n  if (-not $userDir)")]
        self.assertNotIn("Get-Net", select + pick)
        command = r"""
$ErrorActionPreference = "Stop"
$a = "1" * 17
$b = "2" * 17
function Test-Slot($root, $profile, $role, $expected) {
    $SaveRoot = Join-Path ([Environment]::CurrentDirectory) $root
    $Save = "2"
    $env:NTLC_SAVE_PROFILE = $profile
    $outcome = "unexpected"
    try {
""" + select + "\nif ($role -eq 'H') {\n" + pick + r"""
        if ($sendPath -eq (Join-Path $SaveRoot ($b + "/" + $b + "_2.sav")).Replace("/", "\")) { $outcome = "host" }
    } elseif ($saveDir -eq (Join-Path $SaveRoot $b)) { $outcome = "client" }
    } catch {
        if ($_.Exception.Message.StartsWith("Save profile changed")) { $outcome = "changed" }
        elseif ($_.Exception.Message.StartsWith("No host save found")) { $outcome = "foreign" }
        else { throw }
    }
    if ($outcome -ne $expected) { throw "Expected $expected, got $outcome" }
}
Test-Slot profiles $a H changed
Test-Slot profiles $a C changed
Test-Slot profiles $b H host
Test-Slot profiles $b C client
Test-Slot empty $a C changed
Test-Slot foreign $b H foreign
Test-Slot stale $b H host
Test-Slot profiles "" H host
Test-Slot profiles "" C client
Write-Output "PASS profile guards"
"""
        with TemporaryDirectory(prefix="ntlc [save] tests ") as tmp:
            home = Path(tmp)
            a, b = "1" * 17, "2" * 17
            (home / "empty").mkdir()
            for group, profile, key, stamp in (("profiles", a, a, 100), ("profiles", b, b, 200),
                                                ("foreign", b, a, 300)):
                folder = home / group / profile
                folder.mkdir(parents=True)
                path = folder / (key + "_2.sav")
                path.write_bytes(b"GVAS fixture")
                os.utime(path, (stamp, stamp))
            shutil.copytree(home / "profiles", home / "stale")
            first = home / "stale" / a
            (first / "Account.sav").write_bytes(b"account only")
            (first / "coop_incoming_test.sav").write_bytes(b"unfinished")
            (first / (b+"_4.sav")).write_bytes(b"GVAS foreign")
            ps = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
            output = run(home, ps, "-NoProfile", "-NonInteractive", "-Command", command)
            self.assertIn("PASS profile guards", output)

    def test_offline(self):
        system = Path(os.environ["SystemRoot"])
        framework = system / "Microsoft.NET/Framework64/v4.0.30319"
        windows = system / "System32"
        source = (ROOT / "launcher/Launcher.cs").read_text("utf-8-sig")
        for api in ("CheckUpdate(", "WebClient", "DownloadFile(", "ExtractToFile(",
                    "api.github.com", "Update now", "File.Delete(", "/issues/new", "Attach this zip"):
            self.assertNotIn(api, source)
        for guard in ('"Releases", () => Open(Releases)', "if (bridge == me) OnBridgeLine",
                      "if (bridge == me) Log", "if (bridge == me) { StopBridge();",
                      "PrepareAutoload();\n                Process.Start(",
                      "SetDefaultDllDirectories(0x00000800)"):
            self.assertIn(guard, source)

        with TemporaryDirectory(prefix="ntlc [launcher] ") as temp:
            home = Path(temp)
            win = home / "Win64"
            dest = win / "Launcher"
            dest.mkdir(parents=True)
            (win / "synthetic.test").write_bytes(b"offline")
            (win / "NotTheLastCaretaker.version").write_bytes(b"stale upstream tag")
            if self.executable is None:
                for name in ("build_launcher.cmd", "Launcher.cs", "Ui.cs", "icon.ico"):
                    shutil.copyfile(ROOT / "launcher" / name, dest / name)
                run(dest, windows / "cmd.exe", "/d", "/c", "build_launcher.cmd")
            else:
                shutil.copyfile(self.executable, dest / LAUNCHER)
            binary = (dest / LAUNCHER).read_bytes()
            digest = sha256(binary).hexdigest()
            if self.executable is not None:
                self.assertEqual(digest, self.expected.lower(), "untrusted executable")
            print("EXE SHA-256", digest, flush=True)

            scripts = win / SCRIPTS
            scripts.mkdir(parents=True)
            rows = []
            for path in sorted((ROOT / "mod" / SCRIPTS).glob("*.lua"), key=lambda p: p.name.lower()):
                shutil.copyfile(path, scripts / path.name)
                rows.append(path.name + path.read_text("utf-8-sig").replace("\r", ""))
            fingerprint = sha256("\n".join(rows).encode()).hexdigest()[:8].upper()
            bridge = (ROOT / "mod/CoopBridge.ps1").read_text("utf-8-sig")
            self.assertIn('Path.Combine(dir, "coop_bridge.lock"), FileMode.OpenOrCreate, '
                          'FileAccess.ReadWrite, FileShare.None', bridge)
            start = bridge.index("function Get-ModVersion {")
            end = bridge.index("\n$modVersion = Get-ModVersion", start)
            # Windows PowerShell may start Get-Location outside a bracketed
            # working directory. The launcher supplies an absolute script path.
            directory = next(s for s in bridge.splitlines() if s.startswith("$Dir = (Resolve-Path "))
            command = "$ErrorActionPreference='Stop'\n$Dir=[Environment]::CurrentDirectory\n" + directory + "\n"
            code = run(win, windows / "WindowsPowerShell/v1.0/powershell.exe",
                       "-NoProfile", "-NonInteractive", "-Command",
                       command + bridge[start:end] + "\nGet-ModVersion")
            self.assertEqual(code, fingerprint, "PowerShell/Lua fingerprint")

            refs = ["System.Xaml.dll", "WPF/PresentationFramework.dll",
                    "WPF/PresentationCore.dll", "WPF/WindowsBase.dll"]
            shutil.copyfile(HERE / "launcher_probe.cs", home / "launcher_probe.cs")
            run(home, framework / "csc.exe", "-nologo", "-target:exe", "-out:probe.exe",
                *["-r:" + str(framework / ref) for ref in refs], "launcher_probe.cs")
            print(run(home, home / "probe.exe", fingerprint), flush=True)
            archive, = win.glob("NotTheLastCaretaker_logs_*.zip")
            with zipfile.ZipFile(archive) as z:
                self.assertEqual(set(z.namelist()), {"launcher.txt", "UE4SS.log", "coop_in.log", "coop_out.log"})
                for direction in ("in", "out"):
                    labels = "".join(f"b7\t{op}\t<session>\n" for op in "BQA")
                    labels += "".join(f"y7\t{op}\t<session>\n" for op in "LADVF")
                    labels += "b7\t?\t<session>\ny7\t?\t<session>\n" * 2
                    labels += "R\ty7\t<session>\n" * 2 + "R\tordinary\nR\ty7\n"
                    expected = (f"s7\tB\t<session>\nP\t{direction}\n{labels}"
                                "m7\tW\t<session>\titem\tmark\n"
                                "i7\tB\t<session>\tmachine\n"
                                "D\tid\tlabel\tstamp\t<session>\tmark\tsig\n"
                                "D\tid\tlabel\tstamp\n"
                                f"p6\tS\t{'b'*32}\t{'c'*32}\t123\ttoken\n")
                    self.assertEqual(z.read(f"coop_{direction}.log"), expected.encode("utf-8"))
                self.assertIn(b"x.x.x.x", z.read("launcher.txt"))
                for name in ("launcher.txt", "UE4SS.log"):
                    self.assertIn(b"<account>", z.read(name))
                    self.assertNotIn(b"8"*17, z.read(name))
            lua = (scripts / "network.lua").read_text("utf-8-sig")
            diag = (scripts / "coop_diag.lua").read_text("utf-8-sig")
            self.assertTrue(network_state(lua, (win / "duplicate.txt").read_text("ascii"), diag))
            self.assertFalse(network_state(lua, (win / "coop_session.txt").read_text("ascii"), diag))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, help="Own trusted build, checked before loading")
    parser.add_argument("--sha256", help="Expected SHA-256 for --exe")
    options, rest = parser.parse_known_args()
    if (options.exe is None) != (options.sha256 is None):
        parser.error("--exe and --sha256 must be used together")
    LauncherTest.executable, LauncherTest.expected = options.exe, options.sha256
    unittest.main(argv=[__file__, *rest])
