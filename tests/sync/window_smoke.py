"""Two offline STA processes. Only use locally trusted launcher builds.

By default create real, never shown HWNDs. --objects uses WPF objects only.
No discovery, launcher entry point, game, bridge, Steam, or saved games.
"""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory


HERE = Path(__file__).resolve().parent


def run(work, args, timeout=30):
    env = dict(os.environ, TEMP=str(work), TMP=str(work))
    result = subprocess.run(
        args, cwd=work, env=env, capture_output=True, stdin=subprocess.DEVNULL,
        timeout=timeout, creationflags=subprocess.CREATE_NO_WINDOW,
    )
    output = (result.stdout + result.stderr).decode("mbcs", "replace").replace("\r", "").strip()
    if result.returncode:
        raise RuntimeError(output or f"Probe failed, exit {result.returncode}")
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True, type=Path, help="Own trusted build")
    parser.add_argument("--sha256", required=True, help="Pinned SHA-256 for this EXE")
    parser.add_argument("--objects", action="store_true", help="WPF objects without native handles")
    parser.add_argument("--work", type=Path, help="Existing directory for a private temporary subfolder")
    args = parser.parse_args()
    if os.name != "nt":
        parser.error("Windows and .NET Framework required")
    if not re.fullmatch(r"[0-9a-fA-F]{64}", args.sha256):
        parser.error("Pass the full approved SHA-256")
    if not args.exe.is_file() or args.exe.is_symlink() or args.exe.suffix.lower() != ".exe":
        parser.error("Choose a regular build output")
    if args.exe.stat().st_size > 4 * 1024 * 1024:
        parser.error("Unexpected binary size")
    framework = Path(os.environ["SystemRoot"]) / "Microsoft.NET/Framework64/v4.0.30319"
    with TemporaryDirectory(prefix="ntlc-window-", dir=args.work) as temp:
        work = Path(temp).resolve()
        folder = work / "fixture"
        exe = folder / "Launcher" / "NotTheLastCaretaker.exe"
        exe.parent.mkdir(parents=True)
        (folder / "only.test").write_bytes(b"window-smoke")
        shutil.copyfile(args.exe, exe)
        digest = sha256(exe.read_bytes()).hexdigest().upper()
        if digest != args.sha256.upper():
            raise ValueError("Launcher SHA-256 mismatch")
        print("EXE SHA-256", digest, flush=True)
        shutil.copyfile(HERE / "WindowSmoke.cs", work / "WindowSmoke.cs")
        refs = ["System.Xaml.dll", "WPF/PresentationFramework.dll",
                "WPF/PresentationCore.dll", "WPF/WindowsBase.dll"]
        run(work, [framework / "csc.exe", "-nologo", "-target:exe", "-out:Probe.exe",
                   *["-r:" + str(framework / ref) for ref in refs], "WindowSmoke.cs"])
        mode = "objects" if args.objects else "hwnd"
        print(run(work, [work / "Probe.exe", "owner", digest, mode]), flush=True)
        expected = b"37 H 0\nfixture only\n"
        if (folder / "coop_session.txt").read_bytes().replace(b"\r\n", b"\n") != expected:
            raise ValueError("Missing owner shutdown evidence")
        files = {p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.is_file()}
        if files != {"only.test", "Launcher/NotTheLastCaretaker.exe", "coop_session.txt", "coop_bridge.lock"}:
            raise ValueError("Unexpected files in fixture")
        print("PASS session preserved until owner closed. No additional fixture files.")


if __name__ == "__main__":
    main()
