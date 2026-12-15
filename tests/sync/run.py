"""Run offline regression tests against this checkout or an unpacked Scripts directory."""
from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
from tempfile import TemporaryDirectory

from lupa.lua54 import LuaRuntime

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DEFAULT = ROOT / "mod/ue4ss/Mods/LastCaretakerCoop/Scripts"


def runtime(folder):
    lua = LuaRuntime(unpack_returned_tuples=True, register_eval=False, register_builtins=False)
    lua.execute("package.path=...; package.cpath=''; os.execute=nil; io.popen=nil; "
                "package.loadlib=nil; python=nil", folder + "/?.lua")
    return lua


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scripts", type=Path, default=DEFAULT)
    parser.add_argument("--suite", help="Run just one Lua test file (filename only)")
    parser.add_argument("--expect", help="Require this build prefix")
    args = parser.parse_args()
    scripts = args.scripts.resolve()
    files = {f.name: f.read_text("utf-8-sig").replace("\r", "")
             for f in sorted(scripts.glob("*.lua"), key=lambda f: f.name.lower())}
    joined = "\n".join(name + body for name, body in files.items())
    digest = hashlib.sha256(joined.encode()).hexdigest().upper()
    print("Scripts:", digest, len(files), "modules", flush=True)
    if args.expect and not digest.startswith(args.expect.upper()):
        raise ValueError("Different build")
    check = runtime("candidate")
    compile_lua = check.eval("function(src, name) assert(load(src, name, 't')) end")
    for name, body in files.items():
        compile_lua(body, "@" + name)
    source = files["world_sync.lua"]
    # Test the in-game adapter itself. Do not maintain a second copy.
    adapter = source[source.index("-- Stage every changed asset"):source.index("function api.world(r)")]
    tasks = sorted(HERE.glob("*.lua"))
    if args.suite:
        tasks = [p for p in tasks if p.name == args.suite]
        if not tasks:
            raise ValueError("Unknown suite")
    home = Path.cwd()
    for path in tasks:
        with TemporaryDirectory(prefix="ntlc-tests-") as work:
            try:
                os.chdir(work)
                Path("candidate").mkdir()
                for name, code in files.items():
                    (Path("candidate") / name).write_bytes(code.encode())
                Path("containers.lua").write_bytes(adapter.encode())
                arg = "." if path.name in ("chest_slots_spec.lua", "legacy_slots_spec.lua") else "candidate"
                lua = runtime("candidate")
                body = path.read_text(encoding="utf8")
                if path.name in ("printer_lift_spec.lua", "deck_finish_spec.lua"):
                    fixture = (HERE / "printer_mount_spec.lua").read_text("utf8")
                    fixture = fixture[:fixture.index("for _,part in ipairs")]
                    movement = source[source.index("function api.move(a, r)"):source.index("function api.modDescribe(a)")]
                    marker = "-- Insert the exact movement adapter here."
                    assert body.count(marker) == 1
                    body = fixture + body.replace(marker, movement)
                    if path.name == "deck_finish_spec.lua":
                        pose = source[source.index("function api.world(r)"):source.index("function api.describe(a)")]
                        marker = "-- Insert the exact pose adapter here."
                        assert body.count(marker) == 1
                        body = body.replace(marker, pose)
                try:
                    lua.execute(body, arg, name="@tests/" + path.name, mode="t")
                finally:
                    # Release Lua's open logs before Windows removes the fixture,
                    # including when an assertion needs its original traceback.
                    del lua
            finally:
                os.chdir(home)
        print("PASS", path.name, flush=True)
    print("ALL PASS", len(tasks), "offline suites", flush=True)


if __name__ == "__main__":
    main()
