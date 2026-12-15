"""Summarize one or two local ST7 logs without echoing their contents."""
import os
import re
import stat
import struct
import sys
import zipfile
from collections import Counter
from datetime import datetime
from pathlib import Path

MIB = 1 << 20
LOG_LIMIT = 128 * MIB
ZIP_LIMIT = 512 * MIB
LINE_LIMIT = 32 * 1024
ROW_LIMIT = 2_000_000
MEMBERS = {"UE4SS.log", "launcher.txt", "coop_in.log", "coop_out.log"}
USAGE = "Запуск — python -B tools/analyze_match.py ЖУРНАЛ [ВТОРОЙ_ЖУРНАЛ]"


class TooLarge(Exception):
    pass


class Unsupported(Exception):
    pass


def read_zip(file, size, *, scanner=None):
    # CollectLogs writes a small, single-volume directory, no comment or ZIP64.
    # Reject an oversized central directory before ZipFile builds its entry list.
    if size < 42:
        raise Unsupported
    file.seek(-42, os.SEEK_END)
    tail = file.read(42)
    magic, disk, start, here, count, length, offset, comment = struct.unpack("<4s4H2IH", tail[20:])
    if (magic != b"PK\x05\x06" or disk or start or comment or tail.startswith(b"PK\x06\x07")
            or not 1 <= here == count <= len(MEMBERS) or offset + length != size - 22):
        raise Unsupported
    if length > 8192:
        raise TooLarge
    with zipfile.ZipFile(file, "r") as archive:
        items = archive.infolist()
        names = {item.orig_filename for item in items}
        if len(items) != count or len(names) != count or not names <= MEMBERS or "UE4SS.log" not in names:
            raise Unsupported
        item = archive.getinfo("UE4SS.log")
        if (item.flag_bits & 1 or item.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                or stat.S_IFMT(item.external_attr >> 16) not in (0, stat.S_IFREG)
                or item.external_attr & 0x410):
            raise Unsupported
        if max(item.file_size, item.compress_size) > LOG_LIMIT:
            raise TooLarge
        if item.compress_type == zipfile.ZIP_STORED and item.file_size != item.compress_size:
            raise Unsupported
        with archive.open(item, "r") as stream:
            return (scanner or scan)(stream, item.file_size)


def stamp(info):
    # A changed file can mix parts of different runs. Discard that result.
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns


def analyze(name, *, scanner=None):
    path = Path(name)
    if str(path).startswith(("//", "\\\\")):
        raise Unsupported
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or getattr(info, "st_file_attributes", 0) & 0x400:
        raise Unsupported
    if info.st_size > ZIP_LIMIT:
        raise TooLarge
    with path.open("rb") as file:
        if stamp(os.fstat(file.fileno())) != stamp(info):
            raise Unsupported
        header = file.read(4)
        file.seek(0)
        if header == b"PK\x03\x04":
            result = read_zip(file, info.st_size, scanner=scanner)
        elif path.suffix.lower() == ".zip":
            raise Unsupported
        else:
            result = (scanner or scan)(file, info.st_size)
        if stamp(os.fstat(file.fileno())) != stamp(info) or stamp(path.lstat()) != stamp(info):
            raise Unsupported
    return result


# Only the fixed categories below reach the report. No paths, names, slot
# numbers, timestamps, error details, actor identifiers or XP values are kept.
HEADER = re.compile(r"\[[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01]) "
                    r"(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]\.[0-9]{7}\] \[Lua\] \[Coop\] ")
TRAVEL = re.compile(r"autoload: loading ([0-9]{17}|<account>)/\1_(?:AutoSave_0|[0-9]): (true|false|nil)")
ACK = re.compile(r"profile6 guest checkpoint (confirmed|skipped)(?: for slot (?:AutoSave_0|[0-9]))?")
# Both ST6 and ST7 print the local side before the world clock readings.
# Peer readback messages also mention a side, but describe the other player.
CLOCK_VALUE = r"-?[0-9]{1,10}\.[0-9]{6}"
CLOCK_OWNER = re.compile(rf"clock ([HC]) running raw={CLOCK_VALUE} offset={CLOCK_VALUE} sky={CLOCK_VALUE}")
LEVEL = r"[0-9]{1,8}\.[0-9]{3}"
ALIGNED = re.compile(rf"water5 guest aligned once delta=({LEVEL})s before=({LEVEL}) after=({LEVEL})")
WIDE = re.compile(r"water7 guest wide step_ms=(?:1[2-9]|[23][0-9]|4[0-5])")
PROBE = re.compile(rf"water5 guest level=({LEVEL}) hostEstimate={LEVEL} difference=-?{LEVEL}s rtt=0\.[0-9]{{3}}s")
END = re.compile(r"session7 (BLOCKED|BAD_SAVE|REUSED|WORLD_CHANGED|PEER_CHANGED) (.+)"
                 r"\. Close both games and bridges, then share the save again\.")
MOOR_FINAL = {
    "cable7 mooring final unchanged": "moor_same",
    "cable7 mooring final connected": "moor_join",
    "cable7 mooring final removed": "moor_removed",
}
MOOR_UNVERIFIED = "cable7 mooring final sockets not confirmed"
EXACT = {
    **MOOR_FINAL,
    "world session closed": "closed",
    "cable7 mooring waiting for final sockets": "moor_wait",
    "cable7 length host confirmed original pair": "moor_length",
    "cable7 length request window closed": "moor_closed",
    "session7 LOADING waiting for local menu, map and idle save service": "menu",
    "session7 LOADING checking selected save": "start",
    "session7 WAITING guest waiting in menu for two seconds of advancing host game time": "guest_wait",
    "session7 LOADING live host confirmed, verifying guest import": "import",
    "session7 waiting for readable host game time": "host_wait",
    "session7 host confirmed advancing world clock for guest": "host_clock",
    "session7 WAITING local save verified, waiting for the other game": "local",
    "session7 READY both loads verified": "ready",
    "session7 PAUSED no live reply, waiting for the same game": "no_reply",
    "session7 PAUSED bridge offline, waiting for the same games": "offline",
    "session7 PAUSED bridge reconnected, checking the same games": "recheck",
    "session7 PAUSED waiting for the original bridge before loading": "pause",
    "session7 PAUSED waiting for original bridge before guest import": "guest_pause",
    "session7 PAUSED incomplete bridge proof": "pause",
    "session7 PAUSED checking the peer connection": "pause",
    "session7 PAUSED bridge unavailable during world confirmation": "pause",
    "session7 invalid or oversized outbound record": "record",
    "snapshot: no reply yet": "snapshot",
    "profile6 checkpoint offered": "offer",
    "profile6 saved local checkpoint": "written",
    "profile6 restored verified guest bag": "restored",
    "profile6 no checkpoint for this image, cannot restore guest bag, kept imported contents": "absent",
    "profile6 skipped unstable or conflicting checkpoint": "not_written",
    "xp7 paired": "xp_link",
    "xp7 bilateral unsupported peer": "xp_issue",
    "xp7 skipped out-of-range or busy reward": "xp_skip",
    "phone7 skipped unpaired or busy call": "phone_busy",
    "phone7 counters differ, mirror skipped": "phone_counter",
    "phone7 mirror start unconfirmed": "phone_mirror",
    "phone7 skipped entry after concurrent local action": "phone_action",
    "phone7 early sound offered": "early_offer",
    "phone7 early sound relayed": "early_relay",
    "phone7 released early sound on local change": "early_release",
    "phone7 ended early offer on local change": "early_end",
    "phone7 daily unsupported local state": "daily_unsupported",
    "phone7 daily cancelled reason=expired": "daily_expired",
    "phone7 daily cancelled reason=conflict": "daily_conflict",
    "recycler7 host physical intake verified": "intake_host",
}

# Both removal paths emit the same final notice. The short local ID is
# neither unique nor shared across PCs. Check the envelope and discard it.
GRIP_NOTICES = {
    "simultaneous grip, host wins": "grip_tie",
    "contested intake waiting for release": "intake_contested",
    "recycler removal waiting for release": "intake_guest",
    "recycler removal after release": "intake_removed",
    "recycler removal cancelled": "intake_cancel",
}
GRIP_DETAILS = re.compile(
    r"(?:[0-9]{1,6}|\?) state=(?:blocked|ending|tomb|queued|mapped|deferred|local|verified|scanned|late|unregistered)"
    r" class=(?:[A-Za-z0-9_]{1,80}|\?)")


# Messages with dynamic suffixes are matched only at the start of a Coop record.
PREFIXES = {
    "load_failed": ("autoload: SAVE IMPORT FAILED;", "autoload: error; staying in the main menu:"),
    "slot": ("slot7 warning, imported guest slot unavailable.",),
    "offer_issue": ("profile6 skipped busy save", "profile6 unavailable save path", "profile6 ambiguous save path",
                    "profile6 save image timed out", "profile6 host changed during save", "profile6 save image unavailable"),
    "restore_issue": ("profile6 restore window expired", "profile6 different imported slot", "profile6 invalid checkpoint",
                      "profile6 inventory changed during load", "profile6 imported bag differs,", "profile6 restore failed,"),
    "cargo_delete": ("cargo7 delete unconfirmed ",),
    "cargo_issue": ("cargo7 peer identity mismatch ", "cargo7 reused native ID ", "cargo7 static release not confirmed ",
                    "cargo7 static release not verified ", "cargo7 support mismatch ", "cargo7 N retry stopped ",
                    "cargo5 native creation unconfirmed", "cargo5 new item rejected "),
    "chest": ("chest4 suspended ",),
    "transfer": ("chest pair fault ", "chest4 fault "),
    "inventory": ("inventory4 write refused, restored=false ",),
    "xp_stop": ("xp7 suspended ",),
    "xp_no_ack": ("xp7 no receipt ",),
    "xp_issue": ("xp7 bilateral timeout ", "xp7 bilateral veto ", "xp7 bilateral span ", "xp7 ambiguous history "),
    "xp_detail": ("xp7 ambiguous remainder ", "xp7 ambiguous series ", "xp7 ambiguous components "),
    "build": ("build4 creation unconfirmed,", "build4 no registration confirmation ", "build4 rejected new body,",
              "build4 delete skipped: identity mismatch", "build7 refused saved result ", "build7 refused stale result "),
    "recycler": ("recycler7 unexpected guest output retained locally,", "recycler7 readback expired ",
                 "recycler7 guest menu input is local,", "recycler7 output observer unavailable,"),
    "quest": ("quests unconfirmed ",),
    "cable_stop": ("cable7 stopped: ",),
    "cable": ("cable7 length unconfirmed,", "cable7 length final readback unconfirmed,",
              MOOR_UNVERIFIED, "cable7 socket requires a physical cable", "cable error: "),
    "clock": ("clock guest write failed ", "clock tick failed:", "water5 guest level change not verified,"),
    "record": ("skipped record ",),
    "snapshot": ("snapshot failed: ",),
    "error": ("error: ", "avatar frame error: "),
}
BY_MODULE = {}
for key, variants in PREFIXES.items():
    for prefix in variants:
        BY_MODULE.setdefault(prefix.partition(" ")[0], []).append((prefix, key))
PAUSES = {"no_reply", "offline", "recheck", "pause", "guest_pause"}
HOST = {"local_clock_h", "hull_host", "host_wait", "host_clock", "offer", "offer_issue", "confirmed", "skipped"}
GUEST = {"local_clock_c", "guest_wait", "guest_pause", "import", "slot", "written", "not_written", "restored", "absent", "restore_issue",
         "wave_aligned", "wave_wide"}
STATES = {
    "start": "проверка выбранного сохранения", "menu": "ожидание меню",
    "guest_wait": "ожидание хоста", "import": "проверка импорта", "local": "ожидание второй игры",
    "ready": "обе загрузки сверены", "closed": "выгрузка мира", "blocked": "обмен заблокирован",
    "changed": "изменился мир или участник", "pause": "пауза",
    "bad_save": "загрузка отклонена", "reused": "повторный запуск отклонён",
}


# build4 text is also emitted by older releases. Never carry a raw class
# name into the counters, even when reading a log with unknown modules.
MODULE_LINES = {}
for _key, _class in (("panel", "BP_Module_Rotator_Solar_Panel_Level2_New_C"),
                     ("wind", "BP_Module_WindTurbine_Small_C")):
    MODULE_LINES[f"build4 native result {_class}"] = _key + "_result"
    MODULE_LINES[f"build4 registered {_class}"] = _key + "_registered"
    for _frame in ("world mount=", "BP_Boat_Barge_C mount=", "BP_Boat_Barge_C mount=V",
                   "BP_Boat_Barge_C mount=R"):
        MODULE_LINES[f"build4 sent {_class} frame={_frame}"] = _key + "_sent"


def module_lines(counts):
    rows = []
    for key, label in (("panel", "Солнечные панели ур. 2"), ("wind", "Малые ветряки")):
        made, sent, received = (counts[key + suffix] for suffix in ("_result", "_sent", "_registered"))
        if made or sent or received:
            rows.append(f"  {label} — местный результат {made}, отправка {sent}, "
                        f"регистрация от напарника {received}.")
    if rows:
        rows.append("  Это числа строк build4 по файлу. Отправка и регистрация могут не попасть в журнал "
                    "из-за интервала 350 мс. Разница счётчиков не доказывает потерю построек.")
    return rows


def category(message):
    if message in MODULE_LINES:
        return MODULE_LINES[message]
    if message in EXACT:
        return EXACT[message]
    if message.startswith("clock ") and (tick := CLOCK_OWNER.fullmatch(message)):
        return "local_clock_h" if tick[1] == "H" else "local_clock_c"
    # The throttled water5 drift log can describe the very same wide step.
    if message.startswith("water7 guest wide ") and WIDE.fullmatch(message):
        return "wave_wide"
    if message.startswith("water5 guest aligned once ") and (m := ALIGNED.fullmatch(message)):
        delta, before, after = map(float, m.groups())
        # The readback tolerance in wave_clock.lua plus rounding to three decimals.
        if (.075 <= delta <= 300 and before < after <= 1e7
                and abs(after - before - delta) <= min(.035, delta * .25) + .0016):
            return "wave_aligned"
    if message.startswith("cargo7 "):
        reason, _, details = message[7:].partition(" id=")
        if reason in GRIP_NOTICES and GRIP_DETAILS.fullmatch(details):
            return GRIP_NOTICES[reason]
    if message.startswith("recycler7 recycler output verified "):
        if re.fullmatch(r"recycler7 recycler output verified id=(?=[^ ]{1,6} )H?-?[0-9]+ count=[1-9][0-9]{0,3}", message):
            return "intake_output"
    if message.startswith("session7 "):
        end = END.fullmatch(message)
        if not end:
            return None
        if end.groups() in (("WORLD_CHANGED", "local world unloaded"), ("PEER_CHANGED", "peer ended its world")):
            return "closed"
        if end[1] in ("WORLD_CHANGED", "PEER_CHANGED"):
            return "changed"
        return end[1].lower()
    if message.startswith("autoload: loading "):
        travel = TRAVEL.fullmatch(message)
        if travel:
            return "travel" if travel[2] == "true" else "load_failed"
    if message.startswith("profile6 guest checkpoint "):
        ack = ACK.fullmatch(message)
        return ack[1] if ack else None
    if message.startswith("xp7 "):
        if re.fullmatch(r"xp7 boundary local source=[0-9]+ delta=[0-9]+ unshared", message):
            return "xp_boundary"
        if re.fullmatch(r"xp7 boundary matched [0-9]+", message):
            return "xp_matched"
        if re.fullmatch(r"xp7 boundary ambiguous [0-9]+ skip", message):
            return "xp_issue"
        if re.fullmatch(r"xp7 local [0-9]+ source=[0-9]+ delta=[0-9]+ keyed=(?:true|false)", message):
            return "xp_local"
        if re.fullmatch(r"xp7 verified [0-9]+ source=[0-9]+ added=[0-9]+", message):
            return "xp_verified"
        if re.fullmatch(r"xp7 receipt [0-9]+ (?:native|ok)", message):
            return "xp_ack"
        if re.fullmatch(r"xp7 received [0-9]+ source=[0-9]+ delta=[0-9]+ native", message):
            return "xp_native"
        if re.fullmatch(r"xp7 (?:received [0-9]+ source=[0-9]+ delta=[0-9]+|receipt [0-9]+) skip", message):
            return "xp_skip"
    if message.startswith("enemy"):
        if re.fullmatch(r"enemy6 suspended Night id=[0-9]+", message):
            return "night_pause"
        if re.fullmatch(r"enemy7 confirmed Night gap id=[0-9]+ birth=[0-9]+ seconds=[0-9]+\.[0-9]{2} "
                        r"frames=[0-9]+ target=[0-9]+", message):
            return "night_gap"
        claim = re.fullmatch(r"enemy5 unconfirmed (contact|kill) id=[0-9]+ age=[0-9]+\.[0-9]{2}s", message)
        if claim:
            return "enemy_contact" if claim[1] == "contact" else "enemy_kill"
        return None
    if message.startswith("phone7 daily "):
        note = re.fullmatch(r"phone7 daily (paired|answer observed|receipt) index=[0-9]+", message)
        if note:
            return {"paired": "daily_pair", "answer observed": "daily_answer", "receipt": "daily_receipt"}[note[1]]
        entry = re.fullmatch(r"phone7 daily journal index=(?:[0-9]|1[0-9]) playbackDelta=([01])", message)
        if entry:
            return "daily_voice" if entry[1] == "1" else "daily_plain"
        # Multiple readbacks can follow one attempt. Neither is a receipt on the other PC.
        check = re.fullmatch(r"phone7 daily readback index=[0-9]+ matched=(true|false)", message)
        if check:
            return "daily_match" if check[1] == "true" else "daily_mismatch"
        result = re.fullmatch(r"phone7 daily index=[0-9]+ ([a-z -]+) no retry", message)
        if result:
            return {"recorded and stopped": "daily_record", "changed": "daily_changed",
                    "stop withheld": "daily_withheld", "stop uncertain": "daily_stop"}.get(result[1], "daily_uncertain")
        if re.fullmatch(r"phone7 daily unavailable reason=[a-z0-9-]+", message):
            return "daily_unavailable"
        if re.fullmatch(r"phone7 daily cancelled reason=[a-z0-9-]+", message):
            return "daily_cancel"
        return None
    if message.startswith("phone7 "):
        if re.fullmatch(r"phone7 linked barge power=(?:true|false) ring=true counter=[0-9]+ day=-?[0-9]+", message):
            return "phone_ringing"
        if re.fullmatch(r"phone7 native ring event=[0-9]+ counter=[0-9]+ audio=(?:true|false)", message):
            return "phone_local"
        if re.fullmatch(r"phone7 journal readback event=[0-9]+ index=[0-9]+ matched=false", message):
            return "phone_readback"
        if re.fullmatch(r"phone7 skipped journal event=[0-9]+ reason=[a-z-]+", message):
            return "phone_skip"
        # The idle probe also reports "bound". It is not a call.
        failure = re.fullmatch(r"phone7 journal unavailable event=[0-9]+ reason=([a-z-]+)", message)
        if failure:
            return {"bound": "phone_bound", "pending-save": "phone_save",
                    "peer-baseline": "phone_baseline"}.get(failure[1], "phone_unavailable")
    for prefix, label in BY_MODULE.get(message.partition(" ")[0], ()):
        if message.startswith(prefix):
            return label
    return None


# The host reports short aggregates, not a continuous roll trace.
# Accept only the complete format generated by ship_readback.lua.
HULL_FIELDS = (
    r"hull7 pairs=(?P<n>[1-9][0-9]?) phaseMAE=(?P<phase>[0-9]{1,4}\.[0-9]{3})s "
    r"guestMinusHost=(?P<bias>-?[0-9]{1,4}\.[0-9]{3})s "
    r"(?:waveMAE=missing wavePeak=missing|waveMAE=(?P<mean>[0-9]{1,7}\.[0-9]{2})cm "
    r"wavePeak=(?P<peak>[0-9]{1,7}\.[0-9]{2})cm) "
    r"zMAE=(?P<z>[0-9]{1,7}\.[0-9]{2})cm pitchMAE=(?P<pitch>[0-9]{1,3}\.[0-9]{3})deg "
    r"rollMAE=(?P<roll>[0-9]{1,3}\.[0-9]{3})deg opposite=(?P<opp>[0-9]{1,2})/(?P<tilt>[0-9]{1,2}) "
    r"(?:gridPairs=(?P<grid>[1-9][0-9]?) amountRawMAE=(?P<amount>[0-9]{1,9}\.[0-9]{3}) "
    r"capacityRawMAE=(?P<capacity>[0-9]{1,9}\.[0-9]{3}) )?"
)
PRIOR_HULL = re.compile(HULL_FIELDS)
HULL = re.compile(
    HULL_FIELDS + r"waveSamples=(?P<wave>[0-9]{1,3})/(?P<total>[1-9][0-9]{0,2})"
)


LOCAL_WATER = re.compile(
    r"hull7 localClock elapsed=(\d{1,2}\.\d{3})s waterStep=(\d{1,2}\.\d{3})s "
    r"shortfall=(\d{1,2}\.\d{3})s paused=(true|false|-) dilation=(-|\d{1,3}\.\d{3})",
    re.ASCII,
)


def local_water_sample(message):
    """Instrumented local time gaps are independent of the paired hull intervals."""
    m = LOCAL_WATER.fullmatch(message)
    if not m:
        return None
    elapsed, advance, shortfall = (int(x.replace(".", "")) for x in m.groups()[:3])
    if (not 250 <= elapsed <= 60000 or not 180 <= shortfall <= elapsed
            or abs(elapsed - advance - shortfall) > 1
            or (m[5] != "-" and float(m[5]) > 100)):
        return None
    return shortfall, m[4]


def hull_sample(message, *, prior=False):
    # Early ST7 summaries ended after the tilt or the optional battery.
    # Validate their common fields without inventing coverage for the waves.
    m = PRIOR_HULL.fullmatch(message + " ") if prior else HULL.fullmatch(message)
    if not m:
        return None
    pairs, opposite, tilted = int(m["n"]), int(m["opp"]), int(m["tilt"])
    phase, roll = float(m["phase"]), float(m["roll"])
    if not prior:
        samples = int(m["wave"])
        if (int(m["total"]) != 4 * pairs or samples > 4 * pairs
                or bool(samples) != bool(m["mean"])):
            return None
    if (not opposite <= tilted <= pairs or int(m["grid"] or 0) > pairs
            or m["mean"] and not float(m["mean"]) <= float(m["peak"]) <= 6_000_000
            or phase > 1800 or abs(float(m["bias"])) > phase + .001
            or float(m["z"]) > 6_000_000 or float(m["pitch"]) > 180 or roll > 180):
        return None
    # Rounded means are printed in thousandths of native storage units.
    # The whole-boat meter can be absent even with good roll observations.
    grid = None
    if m["grid"]:
        amount, capacity = (int(m[k].replace(".", "")) for k in ("amount", "capacity"))
        if max(amount, capacity) > 100_000_000_000:
            return None
        grid = int(m["grid"]), amount, capacity
    return pairs, opposite, tilted, grid, phase, roll, float(m["bias"])


class HullWindows:
    """Store bounded counters for one file. Timestamps never enter the report."""

    def __init__(self, counts):
        self.counts = counts
        self.ready = self.latest = None
        self.sparse_blocked = False
        self.cut()

    def cut(self):
        self.previous = None
        self.roll_run = self.phase_run = 0
        self.sparse_anchor = False
        self.sparse_high = set()

    def sparse(self, gap, pairs, phase, roll):
        # Count whole summaries, never extrapolate across their gaps.
        c = self.counts
        c["sparse_windows"] += 1
        c["sparse_pairs"] += pairs
        c["sparse_late"] += gap > 15
        for key, high in (("sparse_phase", phase >= .5), ("sparse_roll", roll >= 1)):
            if high:
                c[key] += 1
                c[key + "_pairs"] += pairs
                c[key + "_groups"] += key not in self.sparse_high
                self.sparse_high.add(key)
            else:
                self.sparse_high.discard(key)

    def observe(self, line, message, event):
        if message.startswith("hull7 localClock "):
            clock = local_water_sample(message)
            if clock:
                shortfall, paused = clock
                self.counts["local_clock_peak"] = max(self.counts["local_clock_peak"], shortfall)
                self.counts["local_clock_paused"] += paused == "true"
                self.counts["local_clock"] += 1
                return
        if event != "ready" and not message.startswith("hull7 pairs="):
            if event in ("start", "menu", "host_clock"):
                self.sparse_blocked = False
            elif event in GUEST or message == "world session closed":
                self.sparse_blocked = True
            if self.sparse_blocked or message == "hull7" or message.startswith("hull7 "):
                self.sparse_anchor = False
                self.sparse_high.clear()
            if message.startswith("session7 ") or event in ("travel", "import", "local", "load_failed", "closed"):
                self.ready = None
                self.cut()
            return
        try:
            now = datetime.fromisoformat(line[1:27])
        except ValueError:
            self.cut()
            self.ready = None
            return
        if event == "ready":
            self.cut()
            self.ready = now
            return
        sample = hull_sample(message)
        if sample is None:
            if hull_sample(message, prior=True) is not None:
                self.counts["partial"] += 1
                self.cut()
                return
            return False  # Malformed sample breaks all pending matches in scan().
        counts = self.counts
        counts["recognized"] += 1
        counts["version"] += 1
        counts["hull_host"] += 1
        pairs, opposite, tilted, grid, phase, roll, bias = sample
        previous = self.previous
        self.previous = now
        # A copied block may include READY itself. Keep the latest eligible
        # timestamp in this file across cuts, without comparing two files.
        prior_ok = self.sparse_anchor and previous == self.latest
        self.sparse_anchor = self.ready is not None and not self.sparse_blocked
        if self.sparse_anchor and (self.latest is None or now > self.latest):
            self.latest = now
        # After READY the first report may contain a single pair. The next
        # can still include the initial one-time alignment. Require a prior
        # report on the same link and normal cadence for each counted window.
        warm = (self.ready is not None and previous is not None
                and (now - self.ready).total_seconds() >= 20 and (previous - self.ready).total_seconds() >= 9)
        gap = (now - previous).total_seconds() if warm else 0
        regular = pairs >= 5 and 9 <= gap <= 15
        fresh = prior_ok and self.sparse_anchor and 9 <= gap <= 30
        # Absolute differences can be large even when the signed mean
        # cancels. Keep the two kinds of coverage separate.
        if fresh and phase >= .5 and abs(bias) >= .5:
            group = "hull" if regular else "sparse"
            counts[group + ("_ahead" if bias > 0 else "_behind")] += 1
        # All interval metrics, including battery readings, use the same
        # host-only time boundary. A replay must not enlarge any denominator.
        if not fresh or not regular:
            self.roll_run = self.phase_run = 0
            if fresh:
                self.sparse(gap, pairs, phase, roll)
            else:
                self.sparse_high.clear()
            return
        self.sparse_high.clear()
        counts["hull_windows"] += 1
        if grid and grid[0] >= 5:
            meters, amount, capacity = grid
            counts["grid_windows"] += 1
            counts["grid_pairs"] += meters
            counts["grid_amount"] += meters * amount
            counts["grid_capacity"] += meters * capacity
            counts["grid_peak"] = max(counts["grid_peak"], amount)
        counts["hull_opposite"] += opposite
        counts["hull_tilted"] += tilted
        self.roll_run = self.roll_run + 1 if roll >= 1 else 0
        self.phase_run = self.phase_run + 1 if phase >= .5 else 0
        for feature, run in (("roll", self.roll_run), ("phase", self.phase_run)):
            if run:
                counts["hull_" + feature] += 1
                peak = "hull_" + feature + "_peak"
                counts[peak] = max(counts[peak], run)


def hull_report(counts):
    windows = counts["hull_windows"]
    if not windows:
        return "  Корпус — недостаточно данных для сравнения. Нужны регулярные замеры хоста после подключения."

    def series(key):
        n, peak = counts["hull_" + key], counts["hull_" + key + "_peak"]
        return f"{n} из {windows}" + (f", до {peak} подряд" if peak >= 2 else "")

    tilted = counts["hull_tilted"]
    signs = (f"наклон в разные стороны в {counts['hull_opposite']} из {tilted} замеров с креном обеих копий от 0,5°"
             if tilted else "недостаточно замеров с креном обеих копий от 0,5° для сравнения направления")
    return ("  Корпус — интервалы примерно по 10 с. Средняя разница крена от 1° — "
            + series("roll") + ". Средняя разница времени волн от 0,5 с — "
            + series("phase") + ".\n  Направление крена — " + signs + ".")


def sparse_report(counts):
    parts = [f"  Вне строгой выборки корпуса — поздних сводок {counts['sparse_windows']}, "
             f"пар {counts['sparse_pairs']}"]
    if counts["sparse_late"]:
        parts[0] += f", промежутков свыше 15 с — {counts['sparse_late']}"
    for key, label in (("sparse_phase", "Разница времени волн от 0,5 с"), ("sparse_roll", "Разница крена от 1°")):
        if counts[key]:
            parts.append(f"{label} — сводок {counts[key]}, пар {counts[key + '_pairs']}, групп {counts[key + '_groups']}")
    return ". ".join(parts) + "."


def grid_report(counts):
    pairs = counts["grid_pairs"]
    if not pairs:
        return "  Бортовая сеть — мало парных замеров запаса и ёмкости."

    def units(value, n=1):
        # Rounded, bounded aggregates only. Zero can mean below precision.
        if value < 10 * n:
            return "меньше 0,01"
        if value >= 1_000_000 * n:
            return "от 1000"
        hundredths = (value + 5 * n) // (10 * n)
        return f"{hundredths // 100},{hundredths % 100:02}"

    return (f"  Бортовая сеть — пар замеров {pairs}, интервалов {counts['grid_windows']} из {counts['hull_windows']}. "
            f"Средняя абсолютная разница запаса — {units(counts['grid_amount'], pairs)}, "
            f"ёмкости — {units(counts['grid_capacity'], pairs)}. "
            f"Наибольшая средняя разница запаса за интервал — {units(counts['grid_peak'])}. "
            "Это внутренние единицы игры. Мощность в кВт по ним определить нельзя.")


def scan(stream, size):
    if size > LOG_LIMIT:
        raise TooLarge
    counts = Counter()
    hull = HullWindows(counts)
    last = None
    confirmed = paused = waiting_snapshot = False
    probe_level = moor_offers = None
    pending_offer = moor_guest = False

    def partial():
        nonlocal confirmed, paused, waiting_snapshot, probe_level, moor_offers
        nonlocal pending_offer, moor_guest
        pending_offer = moor_guest = False
        moor_offers = None
        confirmed = paused = waiting_snapshot = False
        probe_level = None
        counts["partial"] += 1
        hull.cut()

    used = rows = 0
    while used < size:
        rows += 1
        if rows > ROW_LIMIT:
            raise TooLarge
        raw = stream.readline(LINE_LIMIT + 1)
        if not raw:
            raise Unsupported
        used += len(raw)
        if len(raw) > LINE_LIMIT:
            partial()
            while raw and not raw.endswith(b"\n") and used < size:
                raw = stream.readline(LINE_LIMIT + 1)
                used += len(raw)
            continue
        if not raw.endswith(b"\n"):
            partial()
            continue
        if b"[Coop]" not in raw:
            continue
        try:
            line = raw.decode("utf-8-sig" if rows == 1 else "utf-8").rstrip("\r\n")
        except UnicodeError:
            partial()
            continue
        match = HEADER.match(line)
        if not match or "\x00" in line:
            partial()
            continue
        message = line[match.end():]
        event = category(message)
        if hull.observe(line, message, event) is False:
            partial()
            continue
        # Only one request can be outstanding on the host. Logs omit the
        # receipt key, so describe gaps without certifying the save itself.
        if event == "offer":
            pending_offer = True
        elif event in ("confirmed", "skipped"):
            if pending_offer:
                counts["visible_replies"] += 1
            pending_offer = False
        elif (event in GUEST or message.startswith(("session7 ", "profile6 "))
              or event in ("travel", "import", "local", "load_failed", "closed")):
            pending_offer = False
        # These messages contain no cable ID. Describe event order only.
        # A final result may be emitted for direct reeling with no hand event.
        if event == "moor_wait":
            moor_offers, moor_guest = 0, False
        elif message in MOOR_FINAL or message == MOOR_UNVERIFIED:
            if message == MOOR_UNVERIFIED:
                counts["moor_unverified"] += 1
            if moor_offers is not None:
                counts["moor_followed"] += 1
                counts["moor_offers"] += moor_offers
            moor_offers = None
        elif moor_offers is not None and event in GUEST:
            # Both peers can handle a cable. A guest-only line becomes a
            # conflict only if this interval also contains a host offer.
            moor_guest = True
            if moor_offers:
                moor_offers = None
        elif event == "offer" and moor_offers is not None:
            moor_offers = None if moor_guest else moor_offers + 1
        elif (message.startswith(("session7 ", "cable7 mooring"))
              or event in ("travel", "import", "local", "load_failed", "cable_stop", "closed")):
            moor_offers = None
        if message.startswith("session7 ") or event in ("travel", "import", "local", "load_failed", "closed"):
            waiting_snapshot = False
            probe_level = None
        if waiting_snapshot and message == "snapshot: peer responded":
            counts["resume_snapshot"] += 1
            waiting_snapshot = False
        if event in ("wave_aligned", "wave_wide"):
            probe_level, counts["wave_follow"] = -1, 0
            if event == "wave_wide":
                counts["wide_ms"] += int(message.rpartition("=")[2])
        elif event == "clock":
            probe_level = None
        elif probe_level is not None and (m := PROBE.fullmatch(message)) and float(m[1]) > probe_level:
            counts["wave_follow"] += 1
            probe_level = float(m[1]) if counts["wave_follow"] < 2 else None
        if not event:
            if message.startswith("session7 "):
                confirmed = paused = False
                counts["unknown"] += 1
            elif message.startswith(("water7 guest wide ", "water5 guest aligned once ")):
                probe_level = None
                counts["unknown"] += 1
            continue
        counts["recognized"] += 1
        counts[event] += 1
        if event == "confirmed" and " for slot " in message:
            counts["ack_auto" if message.endswith("AutoSave_0") else "ack_manual"] += 1
        if message.startswith(("session7 ", "slot7 ", "cargo7 ", "xp7 ", "build7 ", "phone7 ", "recycler7 ",
                               "cable7 ", "enemy7 ", "water7 ")):
            counts["version"] += 1
        if event in ("start", "menu", "travel", "guest_wait", "import", "local"):
            if counts["ready"]:
                counts["multiple"] = 1
            confirmed = paused = False
        if event in ("closed", "changed", "blocked", "bad_save", "reused", "load_failed"):
            confirmed = paused = False
        if event in PAUSES:
            paused = True
            counts["pauses"] += 1
            last = "pause"
        elif event in STATES:
            last = event
        if event == "ready":
            if confirmed and paused:
                counts["resumed"] += 1
                waiting_snapshot = True
            confirmed, paused = True, False
    if used != size or stream.read(1) or not counts["recognized"]:
        raise Unsupported
    return counts, last


SAVES = {
    "offer": "запросы от хоста", "confirmed": "ответы гостя с подтверждением",
    "ack_manual": "из них для ручных сохранений", "ack_auto": "из них для автосохранений", "written": "местные записи",
    "restored": "восстановления", "absent": "нет точки для этого сохранения",
    "skipped": "гость пропустил запись", "not_written": "местная запись пропущена",
    "offer_issue": "проблемы при проверке сохранения хоста", "restore_issue": "восстановление не подтверждено",
}
LINK = {
    "pauses": "паузы", "offline": "мост вне связи", "no_reply": "нет живого ответа",
    "recheck": "проверки после переподключения", "resumed": "повторные подтверждения после паузы",
    "resume_snapshot": "из них с ответом на запрос снимка",
    "closed": "выгрузка мира", "snapshot": "проблемы с получением снимка",
}
XP = {
    "xp_link": "установление связи", "xp_local": "местные события", "xp_verified": "подтверждённые начисления",
    "xp_native": "уже учтено игрой", "xp_ack": "получены квитанции", "xp_no_ack": "нет квитанции",
    "xp_skip": "пропуски", "xp_issue": "расхождение или задержка сверки",
    "xp_detail": "разбор дополнительных наград", "xp_stop": "обмен приостановлен",
    "xp_boundary": "оставлено локально при подключении", "xp_matched": "совпадения при подключении",
}
EARLY = {
    "early_offer": "предложена передача сигнала", "early_relay": "игра приняла сигнал",
    "early_release": "сопровождение завершено при местном изменении",
    "early_end": "предложение снято при местном изменении",
}
DAILY = {
    "daily_pair": "звонки сопоставлены", "daily_answer": "замечено действие ответа",
    "daily_record": "местная игра подтвердила запись и остановила звонок",
    "daily_match": "успешные повторные проверки", "daily_mismatch": "повторная проверка выявила несовпадение",
    "daily_voice": "локальная запись с ростом счётчика", "daily_plain": "локальная запись без роста счётчика",
    "daily_receipt": "получено подтверждение напарника", "daily_expired": "срок ожидания истёк",
    "daily_changed": "состояние изменилось до записи", "daily_uncertain": "результат записи не подтверждён",
    "daily_withheld": "команда остановки не отправлена", "daily_stop": "остановка не подтверждена",
    "daily_unavailable": "сверка недоступна", "daily_unsupported": "местное состояние не поддерживается",
    "daily_conflict": "сверка отменена из-за несовпадения данных",
    "daily_cancel": "сверка отменена",
}
CARGO = {
    "grip_tie": "одновременный захват с приоритетом хоста",
    "intake_host": "хост отметил приём измельчителем",
    "intake_contested": "ожидание отпускания после спора",
    "intake_guest": "ожидание отпускания при захвате гостя",
    "intake_removed": "местная отметка снятия после отпускания",
    "intake_cancel": "снятие отменено",
    "intake_output": "сверка предмета на выходе",
}
PHONE = {
    "phone_busy": "повтор звонка пропущен при проверке готовности",
    "phone_counter": "счётчики звонков различаются, повтор пропущен",
    "phone_mirror": "начало повторного звонка не подтверждено",
    "phone_bound": "сверка журнала недоступна из-за состояния привязки телефона",
    "phone_save": "сверка журнала недоступна при сохранении",
    "phone_baseline": "исходные данные журналов различаются",
    "phone_unavailable": "журнал недоступен при звонке",
    "phone_action": "запись пропущена из-за местного действия",
    "phone_skip": "запись журнала пропущена",
    "phone_readback": "связанная со звонком запись не подтверждена",
}
ALERTS = {
    "bad_save": "загрузка отклонена", "load_failed": "ошибка импорта или загрузки",
    "blocked": "блокировка обмена", "reused": "повторное использование подключения",
    "changed": "изменение мира или участника", "slot": "импортированный слот недоступен",
    "cargo_delete": "удаление груза не подтверждено", "cargo_issue": "расхождение по грузу",
    "chest": "обмен с ящиком приостановлен", "transfer": "ошибка переноса вещей",
    "inventory": "возврат инвентаря не подтверждён", "build": "проверка постройки не пройдена",
    "recycler": "требуется проверка измельчителя", "cable": "проблема со сверкой троса или кабеля",
    "cable_stop": "управление тросом остановлено",
    "enemy_contact": "контакт не подтверждён сверкой противников",
    "enemy_kill": "гибель противника не подтверждена",
    "quest": "задание не подтверждено", "clock": "ошибка синхронизации времени или воды",
    "record": "запись обмена пропущена", "error": "ошибка мода",
}


def report(number, counts, last):
    def found(events):
        return any(counts[event] for event in events)

    def items(labels):
        return ", ".join(f"{label} ({counts[key]})" for key, label in labels.items() if counts[key])

    host, guest = found(HOST), found(GUEST)
    role = ("признаки обеих ролей" if host and guest else "признаки хоста" if host
            else "признаки гостя" if guest else "роль не определена")
    lines = [f"Журнал {number} — {role}."]
    if not counts["version"]:
        lines.append("  Признаки версии ST7 не найдены. Распознаны отдельные совместимые сообщения.")
    if counts["multiple"] or counts["travel"] > 1 or counts["start"] > 1 or (host and guest):
        lines.append("  Возможны разные запуски. Показана сумма сообщений по файлу.")
    milestones = []
    if found(("menu", "start", "guest_wait", "import", "travel")):
        milestones.append("подготовка запуска")
    if counts["travel"]:
        milestones.append("запрос перехода принят")
    if counts["local"]:
        milestones.append("локальная загрузка сверена")
    if counts["ready"]:
        milestones.append(f"подтверждения обеих загрузок ({counts['ready']})")
    if milestones:
        lines.append("  Мир — " + ", ".join(milestones) + ".")
    if not counts["ready"]:
        lines.append("  Сообщение о сверке обеих загрузок не найдено.")
    if last:
        lines.append("  Последняя отметка сессии — " + STATES[last] + ".")
    lines.append("  Связь — " + (items(LINK) or "отметки о паузе или разрыве не найдены") + ".")
    lines.append("  Контрольные точки рюкзака гостя — " + (items(SAVES) or "нет отметок") + ".")
    unanswered = counts["offer"] - counts["visible_replies"]
    unpaired = counts["confirmed"] + counts["skipped"] - counts["visible_replies"]
    if unanswered or unpaired:
        gaps = []
        if unanswered:
            gaps.append(f"запросов без видимого ответа ({unanswered})")
        if unpaired:
            gaps.append(f"ответов без видимого запроса ({unpaired})")
        lines.append("  Пробелы в журнале контрольных точек — " + ", ".join(gaps) + ".")
    mooring = items({
        "moor_wait": "ожидание", "moor_same": "прежние крепления",
        "moor_join": "новое соединение", "moor_removed": "снятие",
        "moor_unverified": "крепления не подтверждены",
        "moor_length": "длина исходной пары подтверждена хостом",
        "moor_closed": "хост закончил ждать запрос на коррекцию длины",
        "moor_offers": "предложений записать профиль от начала ожидания до итога",
    })
    if mooring:
        missing = counts["moor_wait"] - counts["moor_followed"]
        if missing:
            mooring += f", ожиданий без итоговой отметки ({missing})"
        lines.append("  Швартовка — " + mooring + ".")
    if counts["local_clock"]:
        lines.append(f"  Замедление местных часов воды — записей {counts['local_clock']}, "
                     f"из них с отметкой паузы {counts['local_clock_paused']}. "
                     f"Наибольшее отставание за один замер {counts['local_clock_peak']} мс.")
    lines.extend(module_lines(counts))
    lines.append(hull_report(counts))
    if counts["sparse_windows"]:
        lines.append(sparse_report(counts))
    for key, label in (("hull", "строгих интервалов"), ("sparse", "разреженных сводок")):
        ahead, behind = counts[key + "_ahead"], counts[key + "_behind"]
        if ahead or behind:
            lines.append(f"  Среднее смещение времени волн от 0,5 с — {label} с опережением гостя {ahead}, "
                         f"с отставанием {behind}.")
    if counts["wave_aligned"] or counts["wave_wide"]:
        parts = []
        if counts["wave_aligned"]:
            parts.append(f"первичное выравнивание подтверждено ({counts['wave_aligned']})")
        if counts["wave_wide"]:
            parts.append(f"шаги при повышенной задержке ({counts['wave_wide']}), суммарно {counts['wide_ms']} мс")
        note = " Для оценки пока мало последующих замеров." if counts["wave_follow"] < 2 else ""
        lines.append("  Время волн у гостя — " + ", ".join(parts) + "." + note)
    if counts["hull_windows"]:
        lines.append(grid_report(counts))
    if counts["night_pause"]:
        lines.append(f"  Ночь — приостановки сопровождения ({counts['night_pause']}). Гибель по ним не установлена.")
    if counts["night_gap"]:
        lines.append(f"  Ночь — подтверждённая проблема со сверкой противников ({counts['night_gap']}). "
                     "Хост продолжал видеть цель после исчезновения копии у гостя.")
    if found(PHONE):
        context = {"phone_ringing": "при первой проверке телефон уже звонил", "phone_local": "местный звонок"}
        lines.append("  Телефон — " + items({**context, **PHONE}) + ".")
    for title, labels in (("Ранний звонок", EARLY), ("Ежедневный звонок", DAILY),
                          ("Груз (независимые отметки)", CARGO), ("Опыт", XP), ("Требуют внимания", ALERTS)):
        details = items(labels)
        if details:
            lines.append(f"  {title} — {details}.")
    if counts["cargo_delete"] or counts["intake_cancel"]:
        lines.append("  До повторного подбора проверьте предмет у хоста и содержимое обоих рюкзаков.")
    if counts["partial"] or counts["unknown"]:
        lines.append("  Есть неполные, слишком длинные или незнакомые сообщения. Отчёт может быть неполным.")
    return "\n".join(lines)


def main(args):
    if args in (["-h"], ["--help"]):
        print(USAGE)
        return 0
    if len(args) not in (1, 2):
        print(USAGE)
        return 2
    failed = False
    for number, name in enumerate(args, 1):
        try:
            text = report(number, *analyze(name))
        except TooLarge:
            text = f"Журнал {number} — превышен лимит размера или числа строк."
            failed = True
        except Unsupported:
            text = f"Журнал {number} — неподдерживаемый формат или нет знакомых сообщений."
            failed = True
        except Exception:
            # Decoder, ZIP and filesystem exceptions can contain the original path.
            text = f"Журнал {number} — чтение не удалось. Проверьте целостность и доступность файла."
            failed = True
        print(text)
    if len(args) == 2:
        print("Журналы независимы. Часовые пояса могут различаться. Время и слоты не доказывают общую сессию.")
    if not failed or len(args) == 2:
        print("Счётчики сообщений и замеров не подтверждают исход игры и сохранность файлов.")
    return 2 if failed else 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    raise SystemExit(main(sys.argv[1:]))
