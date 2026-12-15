"""Replay P and @hands against the live Lua callbacks on synthetic UE objects.

Use an external stream, first and last line numbers, and an assumed pose period
in seconds. No game or sockets. Outputs aggregate counters only.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path

from run import DEFAULT, HERE, runtime


def events(stream, first, last):
    prior, pending = None, []
    for index, line in enumerate(stream, 1):
        if index > last:
            break
        if line.startswith("P\t"):
            if index < first:
                prior = line.rstrip("\r\n")
            else:
                yield prior, line.rstrip("\r\n"), pending
                pending = []
        elif index >= first and line.startswith("v\t") and "\t@hands\t" in line:
            pending.append(line.rstrip("\r\n"))
    yield prior, None, pending


def replay(source: Path, first: int, last: int, period: float, fps: int):
    if not (0 < first <= last and .008 <= period <= .25 and 15 <= fps <= 240):
        raise ValueError("Check the line range, pose period (0.008-0.25 s) and frame rate (15-240)")
    # Lua's Windows file APIs can lose characters in the checkout name.
    scripts = Path(os.path.relpath(DEFAULT)).as_posix()
    lua = runtime(scripts)
    fixture = lua.execute((HERE / "avatar_spec.lua").read_text("utf8"), scripts,
                          "fixture", name="avatar_spec", mode="t")
    parse = lua.eval("require('avatar').parsePose")
    scene = fixture()
    summary = dict(first=first, last=last, period=period, fps=fps, poses=0, wire_crossings=0,
                   gait_changes=0, frames=0, walking=0, craft_frames=0, walking_with_craft=0,
                   blending=0, weight_misses=0, hands=0)
    wire = gait = weight = None
    frame = 1
    with source.open("r", encoding="utf8", errors="replace") as stream:
        for n, (prior, pose, commands) in enumerate(events(stream, first, last), 1):
            fields = parse(pose[2:]) if pose else None
            if pose and not fields:
                raise ValueError(f"Invalid pose number {n}")
            if n == 1:
                if not pose:
                    raise ValueError("No poses in this range")
                scene.tick(scene, 10., prior if prior and parse(prior[2:]) else pose)
                scene.draw(scene, 10.)
                scene.peer.Mesh.anim.HasController = False
                scene.peer.Mesh.anim.CraftWeight = 0
            if pose:
                raw = fields[8] > 15
                summary["poses"] += 1
                summary["wire_crossings"] += wire is not None and raw != wire
                wire = raw
            for command in commands:
                fields = command.split("\t")
                if (len(fields) != 5 or fields[2] != "@hands" or fields[3] not in ("run", "end")
                        or not fields[1].isdecimal() or not 1 <= len(fields[1]) <= 9 or int(fields[1]) == 0
                        or not fields[4].isdecimal() or len(fields[4]) > 4 or int(fields[4]) > 1000
                        or (fields[3] == "end" and int(fields[4]) != 0)):
                    raise ValueError(f"Invalid hand command before pose {n}")
                weight = int(fields[4]) / 1000 if fields[3] == "run" else None
                summary["hands"] += 1
            now = 10 + period * n
            scene.tick(scene, now, *commands, *([pose] if pose else []))
            frame = max(frame, round(n * period * fps))
            while frame < round((n + 1) * period * fps):
                scene.draw(scene, max(now, 10 + frame / fps))
                frame += 1
                anim = scene.peer.Mesh.anim
                moving = bool(anim.ShouldMove)
                summary["gait_changes"] += gait is not None and moving != gait
                summary["walking"] += moving
                summary["frames"] += 1
                gait = moving
                if weight is not None:
                    summary["craft_frames"] += 1
                    summary["walking_with_craft"] += moving
                    playback = scene.W.fab4.playing
                    goal = playback.goal if playback else None
                    summary["blending"] += goal is not None and abs(goal - weight) > .001
                    summary["weight_misses"] += goal is None or abs(anim.CraftWeight - goal) > .001
    summary["starts"] = scene.peer.CraftingFX.starts
    summary["stops"] = scene.peer.CraftingFX.stops
    scene.check(scene)
    return summary


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("first", type=int)
    parser.add_argument("last", type=int)
    parser.add_argument("--period", type=float, default=.05)
    parser.add_argument("--fps", type=int, default=60)
    print(json.dumps(replay(**vars(parser.parse_args()))))
