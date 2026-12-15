"""Build a reproducible Sync Test 7 update from the Git index or check an existing pair."""
from __future__ import annotations

import argparse
import hashlib
import io
from pathlib import Path
import re
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = "mod/ue4ss/Mods/LastCaretakerCoop/Scripts/"
BRIDGE = "mod/CoopBridge.ps1"
BRIDGE_SHA = "9d520e75fff02041518ef91bcea6abeeba4f1c2fdc8cbbf817a42aa263ea86fc"
DOCS = ("docs/sync/INSTALL-RU.txt", "docs/sync/CODEX-RU.txt")
CHECK = "tools/Check-Coop.ps1"
CHECK_SHA = "bc1d250dc2b6f0914480a3c2a4f836bc63bd4ceb3bc9684611d842b9c7718cf6"
FIXED = ("LICENSE", BRIDGE, CHECK, *DOCS)
REQUIRED = {"main.lua", "world_sync.lua", "guest_profile.lua", "network.lua",
            "save_import.lua", "autoload.lua", "cargo_deck.lua", "experience.lua",
            "night_claim.lua", "night_light.lua", "phone_sync.lua", "phone_journal.lua", "recycler.lua",
            "recycler_timer.lua", "recycler_output.lua", "recycler_intake.lua", "ship_readback.lua",
            "wave_clock.lua", "water_debt.lua", "weather_field.lua",
            "coop_diag.lua", "night_diag.lua", "water_diag.lua", "power_meter.lua"}
REQUIRE = re.compile(rb"""\brequire\s*\(?\s*['"]([a-z0-9_]+)['"]""")
PRIVATE = re.compile(
    r"(?<!\d)(?:\d{1,3}\.){3}\d{1,3}(?!\d)|(?<!\d)\d{17,}(?!\d)"
    r"|(?<![%\w])[a-z]:[\\/]|\\\\[\w.-]+\\|/(?:users|home)/|[\w.+-]+@[\w.-]+\.[a-z]+"
    r"|coop_(?:in|out)_\d+|coop_profile6_[a-f\d]{8,}|password\s*=\s*[\x27\x22]"
    r"|gh[pousr]_\w{10,}|github_pat_\w+|-----BEGIN [A-Z ]*KEY-----", re.I)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def fingerprint(scripts):
    entries = (name + scripts[name].decode("utf-8-sig").replace("\r", "")
               for name in sorted(scripts, key=str.lower))
    return sha("\n".join(entries).encode()).upper()


def check_script_order(scripts):
    """Check the lower-case ASCII names accepted by build, without changing their hash."""
    names = sorted(scripts, key=str.lower)
    # Retain ASCII-lowercase order for existing offline verifiers. The
    # launcher and both bridge engines use OrdinalIgnoreCase (ASCII uppercase).
    for expected, actual in zip(names, sorted(names, key=str.upper)):
        if expected != actual:
            raise ValueError(f"Launcher Lua order differs: {expected} and {actual}")


def git(*args, data=None):
    return subprocess.run(["git", *args], cwd=ROOT, input=data, stdout=subprocess.PIPE,
                          check=True).stdout


def indexed():
    """Read the exact staged blobs. Avoid filters, working-tree line endings and stray files."""
    raw = git("ls-files", "--stage", "-z", "--", *FIXED, SCRIPTS)
    ids = {}
    for row in raw.split(b"\0"):
        if not row:
            continue
        meta, path = row.split(b"\t", 1)
        path = path.decode()
        if path not in FIXED and not re.fullmatch(re.escape(SCRIPTS) + r"[^/]+\.lua", path, re.I):
            continue
        mode, oid, stage = meta.split()
        if mode != b"100644" or stage != b"0" or path in ids:
            raise ValueError("Expected a regular, unambiguous Git blob")
        ids[path] = oid
    if not set(FIXED) <= ids.keys():
        raise ValueError("Stage the bridge, checker, license and both instructions before release")
    stream = io.BytesIO(git("cat-file", "--batch", data=b"".join(v + b"\n" for v in ids.values())))
    files = {}
    for path, oid in ids.items():
        actual, kind, size = stream.readline().split()
        if actual != oid or kind != b"blob" or not 0 < int(size) < 300000:
            raise ValueError("Unexpected Git object")
        files[path] = stream.read(int(size))
        if len(files[path]) != int(size) or stream.read(1) != b"\n":
            raise ValueError("Incomplete Git object")
    return files


def preview(folder):
    """A local pre-commit candidate, explicitly labelled and never named as a release."""
    files = {k: (ROOT / k).read_bytes() for k in FIXED}
    for file in folder.iterdir():
        if file.suffix.lower() == ".lua":
            if file.is_symlink() or not file.is_file():
                raise ValueError("Expected a regular Lua file")
            files[SCRIPTS + file.name] = file.read_bytes()
    return files


def sums(files):
    return "".join(sha(b) + "  " + name + "\n" for name, b in sorted(files.items())).encode("ascii")


def build(files, expect=None, trial=False):
    if sha(files[BRIDGE]) != BRIDGE_SHA:
        raise ValueError("Unreviewed bridge")
    if sha(files.get(CHECK, b"")) != CHECK_SHA:
        raise ValueError("Unreviewed checker")
    scripts = {p[len(SCRIPTS):]: b for p, b in files.items() if p.startswith(SCRIPTS)}
    if not REQUIRED <= scripts.keys():
        raise ValueError("Incomplete Lua set")
    for name in scripts:
        if not re.fullmatch(r"[a-z][a-z0-9_]*\.lua", name) or re.search(
                r"(?:^|_)(?:lab|test|probe|fixture|spec|private)(?:_|\.lua$)", name):
            raise ValueError("Unexpected Lua filename")
        for module in REQUIRE.findall(scripts[name]):
            if module.decode() + ".lua" not in scripts:
                raise ValueError("Missing local module required by " + name)
    check_script_order(scripts)
    for path, blob in files.items():
        text = blob.decode("utf-8-sig")
        if (not text.strip() or "\0" in text or "\r" in text.replace("\r\n", "")
                or PRIVATE.search(text)):
            raise ValueError("Binary, invalid line endings or possible private data in " + path)
    version = fingerprint(scripts)
    if expect is not None and expect.upper() not in (version[:8], version):
        raise ValueError("Different script fingerprint")
    name = "NTLC-Sync-Test-7-" + ("PREVIEW-" if trial else "") + version[:8] + ".zip"
    payload = {"Scripts/" + k: b for k, b in scripts.items()}
    payload.update({"LICENSE": files["LICENSE"], "CoopBridge.ps1": files[BRIDGE],
                    "Check-Coop.ps1": files[CHECK]})
    for doc in DOCS:
        text = files[doc].decode("utf-8-sig")
        for key, value in {"archive": name, "count": str(len(scripts)), "code": version[:8],
                           "fingerprint": version, "bridge": BRIDGE_SHA}.items():
            text = text.replace("{{" + key + "}}", value)
        if "{{" in text or name not in text or version not in text or BRIDGE_SHA not in text:
            raise ValueError("Unresolved or missing instruction fields")
        payload[Path(doc).name] = text.encode()
    payload["SHA256SUMS"] = sums(payload)
    return version, zip_bundle(name, payload)


def zip_bundle(name, payload):
    """Return deterministic archive bytes and their checksum for a vetted file set."""
    # Stored entries are identical across Python/zlib versions. No host metadata.
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as archive:
        for path, data in sorted(payload.items()):
            entry = zipfile.ZipInfo(path, (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, data)
    with zipfile.ZipFile(buf) as archive:
        if archive.namelist() != sorted(payload) or any(
                archive.read(k) != data for k, data in payload.items()):
            raise ValueError("ZIP verification failed")
    result = {name: buf.getvalue()}
    result[name + ".sha256"] = sums(result)
    return result


def output(folder, result, verify=False):
    if not verify:
        folder.mkdir(parents=True, exist_ok=True)
    for name, data in result.items():
        target = folder / name
        if target.is_symlink() or ((verify or target.exists()) and (
                not target.is_file() or target.read_bytes() != data)):
            raise ValueError("Missing or different file: " + name)
    if not verify:
        for name, data in result.items():
            target = folder / name
            if not target.exists():
                with target.open("xb") as stream:
                    stream.write(data)
        output(folder, result, verify=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "dist", help="Destination directory")
    parser.add_argument("--expect", help="Expected 8- or 64-digit Lua fingerprint")
    parser.add_argument("--verify", action="store_true", help="Compare both existing outputs without writing")
    parser.add_argument("--scripts", type=Path, help="PREVIEW only: use this folder instead of indexed Lua")
    args = parser.parse_args()
    files = preview(args.scripts) if args.scripts else indexed()
    version, result = build(files, args.expect, trial=args.scripts is not None)
    output(args.out, result, args.verify)
    print("Lua fingerprint:", version)
    print("Verified", next(iter(result)), "SHA256", sha(next(iter(result.values()))))


if __name__ == "__main__":
    main()
