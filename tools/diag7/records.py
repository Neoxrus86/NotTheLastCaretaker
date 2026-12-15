"""Bounded, read-only parser for v1 of the local UE4SS diagnostic channel."""
from __future__ import annotations

from array import array
from bisect import bisect_left
from collections import Counter
from dataclasses import dataclass, field, replace
from hashlib import sha256
import re

from . import hull_window, stages

# Values are emitted by coop_diag.lua. Reject other text instead of showing
# it to the user. Stable names supplied by the game are never required.
DOMAINS = frozenset("session save chest cargo recycle xp night water boat cable "
                    "build net avatar phone quest perf".split())
LIMIT = 2147483647
MAX_RECORDS = 180_000
MAX_EVENTS = 80_000
MAX_METRICS = 768
MAX_RUNS = 16
MAX_NAMES = 1024
NUM = r"(?:0|[1-9][0-9]{0,9})"
KEY = re.compile(r"[a-z][a-z0-9_]{0,19}")
TIME = r"(?P<time>(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]\.[0-9]{3,7})"
PREFIX = re.compile(
    rf"(?:\[(?:(?P<date>[0-9]{{4}}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])) )?{TIME}\] (?:\[Lua\] )?)?"
    r"\[Coop\] diag7 v=1 role=([HC]) run=([0-7][0-9a-f]{7}) "
    r"link=([1-9][0-9]{0,8}) n=([1-9][0-9]{0,11}) t=(0|[1-9][0-9]{0,11}) (.+)")
SIGNED = re.compile(rf"-?{NUM}")
DECIMAL = re.compile(r"(?:0|[1-9][0-9]{0,15})")
STATS = re.compile(r"stats ([a-z]+) span=([0-9]{1,12}) (.*)")
SKIPPED = re.compile(r"limit ([a-z]+) skipped=([0-9]{1,12})(?: metrics=([0-9]{1,12}))?")
WINDOW = re.compile(r"window (period|change|stop|clock|link) span=([0-9]{1,12}) "
                    r"events=([0-9]{1,4}) skipped=([0-9]{1,12}) invalid=([0-9]{1,12}) failed=([0-9]{1,12})")


class Invalid(ValueError):
    """Bad or incomplete row. No part of the row is exposed in the exception."""


def check(condition):
    if not condition:
        raise Invalid


@dataclass(frozen=True, slots=True)
class Event:
    role: str
    run: str
    link: int
    n: int
    t: int
    domain: str
    op: str
    args: tuple[int, ...]
    time: str | None = None


@dataclass(slots=True)
class Metric:
    count: int = 0
    total: int = 0
    low: int | None = None
    high: int | None = None

    def merge(self, v):
        check(self.count == 0 or (self.low is None) == (v.low is None))
        self.count += v.count
        self.total += v.total
        if v.low is not None:
            self.low = v.low if self.low is None else min(v.low, self.low)
            self.high = v.high if self.high is None else max(v.high, self.high)


def metric_field(token):
    key, sep, raw = token.partition("=")
    check(sep and key != "span" and KEY.fullmatch(key))
    parts = raw.split("/")
    if len(parts) == 1:
        check(DECIMAL.fullmatch(raw) and int(raw) <= 10_000_000 * LIMIT)
        return key, Metric(1, int(raw))
    check(len(parts) == 4)
    n, total, lo, hi = parts
    check(DECIMAL.fullmatch(n) and DECIMAL.fullmatch(total.removeprefix("-"))
          and SIGNED.fullmatch(lo) and SIGNED.fullmatch(hi))
    n, total, lo, hi = map(int, parts)
    check(1 <= n <= 10_000_000 and -LIMIT <= lo <= hi <= LIMIT)
    # Both extrema must have been observed at least once.
    check(lo * (n - 1) + hi <= total <= hi * (n - 1) + lo)
    return key, Metric(n, total, lo, hi)


PERF_SPLITS = {
    "frame": "fr_span_us fr_cb_us fr_timer_us fr_out_us",
    "timer": "tm_span_us tm_cb_us tm_wait_us",
    "parts": "full_us extra_us setup_us reg_us rx_us actors_us swarm_us tail_us",
}


def perf_partition(metrics, kind):
    """A complete partition, no evidence, or a damaged group (False)."""
    names = PERF_SPLITS[kind].split()
    values = [metrics.get(("perf", name)) for name in names]
    if not any(values):
        return
    if not all(m and m.count and m.low is not None and 0 <= m.low <= m.high <= 10_000_000
               and m.low*m.count <= m.total <= m.high*m.count for m in values):
        return False
    total, *parts = values
    lo, hi = sum(m.low for m in parts), sum(m.high for m in parts)
    if ((kind != "parts" and not total.low) or sum(m.total for m in parts) != total.total
            or lo > total.low or hi < total.high
            or any(m.count != total.count or lo-m.low+m.high > total.high
                   or hi-m.high+m.low < total.low for m in parts)):
        return False
    return values


def parse_body(e, body):
    if body == "open start" or body == "open resume":
        return "open", body[5:]
    if body.startswith("event "):
        parts = body.split(" ")
        check(3 <= len(parts) <= 11 and parts[1] in DOMAINS and KEY.fullmatch(parts[2]))
        check(all(SIGNED.fullmatch(v) and abs(int(v)) <= LIMIT for v in parts[3:]))
        return "event", Event(*e, parts[1], parts[2], tuple(map(int, parts[3:])))
    if m := STATS.fullmatch(body):
        check(m[1] in DOMAINS)
        fields = [metric_field(k) for k in m[3].split(" ")]
        check(1 <= len(fields) <= 72 and len(dict(fields)) == len(fields))
        return "stats", (m[1], int(m[2]), fields)
    if m := SKIPPED.fullmatch(body):
        check(m[1] in DOMAINS and 0 <= int(m[3] or 0) <= int(m[2]))
        return "limit", (m[1], int(m[2]), int(m[3] or 0))
    if m := WINDOW.fullmatch(body):
        check(int(m[3]) <= 400)
        return "window", (m[1], *map(int, m.groups()[1:]))
    raise Invalid


@dataclass(slots=True)
class Session:
    role: str
    run: str
    first: int
    last: int = 0
    start: int = 0
    time: int = 0
    link: int = 0
    records: int = 0
    windows: int = 0
    issues: Counter = field(default_factory=Counter)
    skipped: Counter = field(default_factory=Counter)
    lost_metrics: Counter = field(default_factory=Counter)
    events: list[Event] = field(default_factory=list)
    metrics: dict[tuple[str, str], Metric] = field(default_factory=dict)
    names: set = field(default_factory=set)
    positions: list[int] = field(default_factory=list)
    sizes: int = 0
    final: bool = False
    link_pending: bool = False
    opened: bool = False
    segments: int = 0
    unreliable: bool = False
    pending_events: int = 0
    pending_metrics: dict = field(default_factory=dict)
    pending_limits: dict = field(default_factory=dict)
    pending_span: int | None = None
    clock_breaks: list[int] = field(default_factory=list, repr=False)
    suspect: set[int] = field(default_factory=set, repr=False)
    # Scan-only index. At MAX_RECORDS, 180,000 * (8+32) bytes before allocation slack.
    _ordinals: array = field(default_factory=lambda: array("Q"), repr=False)
    _hashes: bytearray = field(default_factory=bytearray, repr=False)
    last_window: int = 0
    perf_partial: set[str] = field(default_factory=set, repr=False)
    stage_windows: Counter = field(default_factory=Counter, repr=False)
    hull: hull_window.Witness = field(default_factory=hull_window.Witness, repr=False)
    _day: str | None = field(default=None, repr=False)
    _clock: str | None = field(default=None, repr=False)

    def flag(self, key, n, value=1):
        if value:
            self.issues[key] += value
            # positions is only the first three examples. Retain every affected
            # sequence number for local evidence, including discarded duplicates.
            if key in ("missing", "order", "malformed", "switch", "link", "invalid", "failed", "incomplete"):
                self.suspect.add(n)
            if len(self.positions) < 3 and n not in self.positions:
                self.positions.append(n)

    def reset(self, damaged=False):
        self.unreliable = damaged
        self.pending_metrics.clear()
        self.pending_limits.clear()
        self.pending_span, self.pending_events = None, 0

    def check_timings(self):
        # Reject individual damaged partitions before combining windows. Two
        # complementary half-windows can otherwise look like one valid split.
        data = self.pending_metrics
        for kind, names in PERF_SPLITS.items():
            samples = perf_partition(data, kind)
            if samples is False:
                self.perf_partial.add(kind)
                for name in names.split():
                    data.pop(("perf", name), None)
                if kind == "frame":
                    data.pop(("perf", "fr_late"), None)
            elif kind == "parts" and samples:
                loops = data.get(("perf", "play_loop_us"))
                full = samples[0]
                if (not loops or loops.low is None or loops.count < full.count
                        or loops.total + full.count < full.total or loops.high + 1 < full.high
                        or loops.low > full.low + 1 or loops.low < 0
                        or loops.count == full.count and (loops.total > full.total + full.count
                            or loops.low + 1 < full.low or loops.high > full.high + 1)):
                    self.perf_partial.add("coverage")
            elif kind == "frame":
                late = data.get(("perf", "fr_late"))
                if (late and (not samples or late.low is not None or not 1 <= late.total <= samples[0].count
                              or samples[0].high < 80000
                              or (late.total == samples[0].count) != (samples[0].low >= 80000))
                        or samples and samples[0].high >= 80000 and not late):
                    self.perf_partial.add("late")
                    data.pop(("perf", "fr_late"), None)
        # These existing clocks are sampled together only on accepted pairs.
        # Keep their original range checks and display in weather._clocks.
        for group in (("span_us", "level_loss_us", "water_loss_us"), ("sim_span_us", "sim_loss_us")):
            samples = [data.get(("water", key)) for key in group]
            if any(samples) and (not all(m and m.low is not None for m in samples)
                                 or len({m.count for m in samples}) != 1):
                self.perf_partial.add("water")
                for key in group:
                    data.pop(("water", key), None)

    def observe(self, link, n, t, clock, b, size, date=None, digest=None):
        if n <= self.last:
            # Never scan the whole run for one collision. Include the original
            # date and sub-millisecond digits in exact replay checks.
            index = bisect_left(self._ordinals, n)
            recorded = index < len(self._ordinals) and self._ordinals[index] == n
            if recorded and self._hashes[32*index:32*index+32] == digest:
                self.flag("replay", n)
                return
            i = bisect_left(self.events, n, key=lambda e: e.n)
            prev = self.events[i] if i < len(self.events) and self.events[i].n == n else None
            if prev is not None:
                self.events[i] = replace(prev, op="", args=())
            elif recorded and n <= self.last_window and self.metrics:
                # A late collision with a non-event may contradict a merged
                # statistic or its closing window. Earlier sums cannot be split.
                self.metrics.clear()
                # Withdraw the stage coverage with its totals. Otherwise a
                # repeated record can leave a denominator and no measurements.
                self.stage_windows[False] += self.stage_windows.pop(True, 0)
                self.flag("withdrawn", n)
            if ((prev is not None and (prev.domain, prev.op) == ("session", "version"))
                    or b.startswith("event session version ")):
                self.flag("version", n)
            self.flag("order", n)
            self.unreliable = True
            return
        if n > self.last + 1:
            self.flag("missing", n, n - self.last - 1)
            self.reset(damaged=True)
        if self.records == 0:
            self.start = t
        if t < self.time or link < self.link or self.final:
            self.flag("order", n)
            self.unreliable = True
            return
        # Mark discontinuities even on a non-event row. Never put dates in the report.
        if clock:
            full = clock.ljust(16, "0")
            if ((self._clock and full < self._clock)
                    or (date and self._day and date != self._day)):
                self.clock_breaks.append(n)
            self._day, self._clock = date or self._day, full
            clock = clock[:12]  # Keep the original millisecond precision on Event.
        self.sizes += size
        self.records += 1
        self.last, self.time = n, t
        if digest is not None:
            check(len(self._ordinals) < MAX_RECORDS and len(digest) == 32)
            self._ordinals.append(n)
            self._hashes.extend(digest)
        kind, data = parse_body((self.role, self.run, link, n, t), b)
        if kind == "open":
            self.segments += 1
            if data == "start":
                check(n == 1 and t == 0 and not self.opened)
                self.opened = True
            else:
                check(link > self.link and (self.link_pending or self.records == 1))
                self.link_pending = False
        elif n == 1 or self.link and (link != self.link or self.link_pending):
            self.unreliable = True
            self.flag("link", n)
            self.link_pending = False
        self.link = link
        if kind == "event":
            check(self.pending_span is None and not self.pending_limits)
            check(len(self.names) < MAX_NAMES or (data.domain, data.op) in self.names)
            self.names.add((data.domain, data.op))
            check(len(self.names) <= MAX_NAMES and self.pending_events < 400)
            self.pending_events += 1
            self.events.append(Event(data.role, data.run, link, n, t, data.domain, data.op, data.args, clock))
        elif kind == "stats":
            group, span, fields = data
            check(self.pending_span in (None, span))
            self.pending_span = span
            for key, value in fields:
                pair = group, key
                check(pair not in self.pending_metrics)
                self.pending_metrics[pair] = value
            check(len(self.pending_metrics) <= MAX_METRICS)
        elif kind == "limit":
            group, skipped, metrics = data
            check(group not in self.pending_limits)
            self.pending_limits[group] = skipped
            if group in ("save", "session") and skipped > metrics:
                self.suspect.add(n)
            self.skipped[group] += skipped
            self.lost_metrics[group] += metrics
        elif kind == "window":
            reason, span, count, skipped, invalid, failed = data
            check(self.pending_span in (None, span))
            self.flag("skipped", n, skipped)
            self.flag("invalid", n, invalid)
            self.flag("failed", n, failed)
            if (self.unreliable or skipped != sum(self.pending_limits.values())
                    or count != self.pending_events):
                # Metrics in a torn block must never leak into the next block.
                self.pending_metrics.clear()
                self.flag("incomplete", n)
            if any(domain in ("perf", "water") for domain, _ in self.pending_metrics):
                self.check_timings()
            detail = stages.check_window(self.pending_metrics,
                                         invalid or failed or reason == "clock" or "perf" in self.pending_limits)
            check(len(self.metrics.keys() | self.pending_metrics.keys()) <= MAX_METRICS)
            for key, v in self.pending_metrics.items():
                existing = self.metrics.get(key)
                check(existing is None or (existing.low is None) == (v.low is None))
            for key, v in self.pending_metrics.items():
                self.metrics.setdefault(key, Metric()).merge(v)
            if detail is not None:
                self.stage_windows[detail] += 1
            self.hull.close(self, reason, n, t, span)
            self.windows += 1
            self.last_window = n
            self.final = reason in {"change", "stop"}
            self.link_pending = reason == "link"
            self.flag("clock", n, int(reason == "clock"))
            self.reset()


@dataclass
class Journal:
    runs: dict[str, Session] = field(default_factory=dict)
    unreadable: int = 0
    role: str | None = None
    n_events: int = 0
    n_rows: int = 0
    current: str | None = None

    def record(self, line, size):
        m = PREFIX.fullmatch(line)
        if not m or m[4] == "00000000":
            self.unreadable += 1
            return
        date, clock, role, run, link, n, t, body = m.groups()
        if self.role is None:
            self.role = role
        elif self.role != role:
            raise Invalid
        if run not in self.runs:
            check(len(self.runs) < MAX_RUNS)
            self.runs[run] = Session(role, run, int(n))
        s = self.runs[run]
        if run != self.current and self.current is not None:
            previous = self.runs[self.current]
            if not previous.final:
                previous.flag("switch", previous.last)
            if s.records:
                s.flag("switch", int(n))
                previous.flag("switch", previous.last)
        self.current = run
        try:
            s.observe(int(link), int(n), int(t), clock, body, size, date, sha256(line.encode()).digest())
        except Invalid:
            s.flag("malformed", int(n))
            s.reset(damaged=True)
        if body.startswith("event "):
            self.n_events += 1
            check(self.n_events <= MAX_EVENTS)

    def finish(self):
        for s in self.runs.values():
            s._day = s._clock = None
            s._ordinals = array("Q")
            s._hashes.clear()
            if s.pending_metrics or s.pending_limits or s.link_pending:
                s.flag("incomplete", s.last)
            if s.records == 0:
                raise Invalid
        return self


def scan(stream, size, *, limits):
    """Bind to the same file size, line and archive constraints as analyze_match."""
    if size > limits.LOG_LIMIT:
        raise limits.TooLarge
    result = Journal()
    rows = used = 0
    while used < size:
        rows += 1
        if rows > limits.ROW_LIMIT:
            raise limits.TooLarge
        line = stream.readline(limits.LINE_LIMIT + 1)
        if not line:
            raise limits.Unsupported
        used += len(line)
        if len(line) > limits.LINE_LIMIT:
            # Other mods can emit very long rows. They are not evidence of
            # damage to this channel when their prefix is unrelated.
            if b"[Coop] diag7" in line:
                result.unreadable += 1
            while line and not line.endswith(b"\n") and used < size:
                line = stream.readline(limits.LINE_LIMIT + 1)
                used += len(line)
            continue
        if b"[Coop] diag7" not in line:
            continue
        result.n_rows += 1
        if result.n_rows > MAX_RECORDS:
            raise limits.TooLarge
        if len(line) > 600 or not line.endswith(b"\n"):
            result.unreadable += 1
            continue
        if rows == 1:
            line = line.removeprefix(b"\xef\xbb\xbf")
        try:
            text = line[:-1].removesuffix(b"\r").decode("ascii")
        except UnicodeError:
            result.unreadable += 1
            continue
        result.record(text, len(line))
    return result.finish()
