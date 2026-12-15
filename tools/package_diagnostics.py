"""Build or verify the local diagnostic zipapp from one committed analyzer."""
from __future__ import annotations

import argparse
import ast
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import zipfile

if __package__:
    from . import package as mod
else:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import package as mod

NAME = "Диагностика.pyz"
MODULES = """__init__ build_power cargo_recycle enemies hull_window minute progress records
report rounds save_chest stages vocabulary weather""".split()
SOURCES = ("LICENSE", "tools/analyze_diagnostics.py", "tools/analyze_match.py",
           *(f"tools/diag7/{name}.py" for name in MODULES))
ENTRY = '''"""Local ST7 report. Standard Python, no installation or extraction."""
import sys

sys.stdout.reconfigure(errors="replace")
if sys.version_info < (3, 10):
    print("Нужен Python 3.10 или новее.")
    raise SystemExit(2)

args = sys.argv[1:]
command = "python -I -B -X utf8 Диагностика.pyz"
if args[:1] == ["--match"]:
    import analyze_match as app
    args = args[1:]
    app.USAGE = app.USAGE.replace("python -B tools/analyze_match.py", command + " --match")
else:
    import analyze_diagnostics as app
    app.USAGE = app.USAGE.replace("python tools/analyze_diagnostics.py", command)
    app.USAGE = app.USAGE.replace("tools/analyze_match.py", "--match")
raise SystemExit(app.main(args))
'''.encode("utf8")


def git(*args, data=None):
    return subprocess.run(
        ["git", "--no-optional-locks", "--no-replace-objects", *args],
        cwd=mod.ROOT, env={**os.environ, "GIT_NO_LAZY_FETCH": "1"}, input=data,
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout


def committed(ref):
    """Resolve HEAD once. Never walk a checkout or take files from its index."""
    if not re.fullmatch(r"HEAD|[0-9a-fA-F]{7,64}", ref):
        raise ValueError("Expected HEAD or a commit ID")
    commit = git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").strip().decode("ascii")
    rows = git("ls-tree", "-rlz", "--full-tree", commit, "--", *SOURCES)
    blobs = {}
    for row in rows.split(b"\0"):
        if not row:
            continue
        meta, path = row.split(b"\t", 1)
        mode, kind, oid, size = meta.split()
        name = path.decode("ascii")
        if (name not in SOURCES or name in blobs or (mode, kind) != (b"100644", b"blob")
                or not 0 < int(size) < 300000):
            raise ValueError("Expected a unique regular source blob")
        blobs[name] = oid, int(size)
    if set(blobs) != set(SOURCES):
        raise ValueError("Incomplete analyzer in this commit")
    stream = io.BytesIO(git("cat-file", "--batch", data=b"".join(k+b"\n" for k, _ in blobs.values())))
    files = {}
    for name, (oid, size) in blobs.items():
        if stream.readline().split() != [oid, b"blob", str(size).encode()]:
            raise ValueError("Unexpected Git object")
        files[name] = stream.read(size)
        if len(files[name]) != size or stream.read(1) != b"\n":
            raise ValueError("Incomplete Git object")
    return commit, files


def check_source(key, data, names):
    text = data.decode("utf-8-sig")
    if (not text.strip() or "\0" in text or "\r" in text.replace("\r\n", "")
            or mod.PRIVATE.search(text)):
        raise ValueError("Invalid text or possible private data in " + key)
    if not key.endswith(".py"):
        return
    tree = ast.parse(text, key)
    compile(tree, key, "exec", dont_inherit=True)
    # Fail on a new direct dependency until the explicit list has been reviewed.
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            imports = [a.name for a in node.names]
        elif isinstance(node, ast.ImportFrom):
            if node.level > 1:
                raise ValueError("Unsupported relative import in " + key)
            prefix = "diag7." if node.level and key.startswith("diag7/") else ""
            if node.module == "diag7" or not node.module:
                prefix += "diag7." if node.module else ""
                imports = [prefix + a.name for a in node.names]
            else:
                imports = [prefix + node.module]
        else:
            continue
        for name in imports:
            path = name.replace(".", "/")
            if (name.split(".")[0] not in sys.stdlib_module_names
                    and path+".py" not in names and path+"/__init__.py" not in names):
                raise ValueError("Review new dependency in " + key)


def build(files):
    if set(files) != set(SOURCES):
        raise ValueError("Unexpected analyzer files")
    payload = {key.removeprefix("tools/"): data for key, data in files.items()}
    payload["__main__.py"] = ENTRY
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", compression=zipfile.ZIP_STORED) as archive:
        for key, data in sorted(payload.items()):
            check_source(key, data, payload)
            entry = zipfile.ZipInfo(key, (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, data)
    with zipfile.ZipFile(buffer) as archive:
        if archive.namelist() != sorted(payload) or any(archive.read(k) != v for k, v in payload.items()):
            raise ValueError("Archive verification failed")
    blob = buffer.getvalue()
    return {NAME: blob, NAME+".sha256": (mod.sha(blob)+"  "+NAME+"\n").encode("utf8")}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ref", default="HEAD", help="Local commit ID or HEAD")
    parser.add_argument("--out", type=Path, default=mod.ROOT / "dist", help="Destination directory")
    parser.add_argument("--expect", help="Expected full SHA-256 of the zipapp")
    parser.add_argument("--verify", action="store_true", help="Compare both existing outputs without writing")
    args = parser.parse_args(argv)
    try:
        commit, files = committed(args.ref)
        result = build(files)
        digest = mod.sha(result[NAME])
        if args.expect is not None and digest != args.expect.lower():
            raise ValueError("Unexpected ZIP application SHA-256")
        mod.output(args.out, result, args.verify)
    except (OSError, subprocess.CalledProcessError, SyntaxError, UnicodeError, zipfile.BadZipFile):
        parser.error("Check local Git objects, source code and output directory")
    except ValueError as exc:
        parser.error(str(exc))
    print("Verified", NAME, "SHA256", digest, "source", commit)


if __name__ == "__main__":
    main()
