"""One bounded, host-local witness from a closed window of accepted pairs."""
from dataclasses import dataclass

from . import rounds


# Observation filters only. They do not define a physical tolerance.
MAX_PHASE_MS = 75
MIN_ROLL_MDEG = 500
START_MS = 35_000


def _pairs(data, span):
    # All five samples come from the same accepted callback. Surface heights
    # are optional and may be missing on some or all pairs.
    fields = ("h_phase_ms", "h_abs_phase_ms", "h_roll_mdeg", "h_pitch_mdeg", "h_z_mm")
    samples = [data.get(("boat", name)) for name in fields]
    signed, phase, roll, _, _ = samples
    # H admits at most one request every 150 ms. Allow 150 ms to take a
    # snapshot and another 450 ms to accept an in-flight response.
    if not signed or not 3 <= signed.count <= min(10_000_000, (span + 600) // 150 + 1):
        return
    n = signed.count
    for m, bound in zip(samples, (1_800_000, 1_800_000, 180_000, 180_000, 60_000_000)):
        low = -bound if m is signed else 0
        if (not m or m.count != n or m.low is None or m.high is None
                or not low <= m.low <= m.high <= bound
                or not m.low*(n-1)+m.high <= m.total <= m.high*(n-1)+m.low):
            return
    # At a negative half millisecond the Lua rounding of the modulus
    # can exceed that of the signed sample by one, never the reverse.
    first, last = sorted((abs(signed.low), abs(signed.high)))
    if (not last <= phase.high <= max(signed.high, -signed.low + 1)
            or phase.low > first + 1
            or phase.total < first + last + abs(signed.total - signed.low - signed.high)):
        return
    if signed.low > 0:
        if (signed.low, signed.high, signed.total) != (phase.low, phase.high, phase.total):
            return
    elif signed.high <= 0 or signed.low == 0:
        if not (first <= phase.low and abs(signed.total) <= phase.total <= abs(signed.total) + n):
            return
    # No assumption that the extrema coincide. At the largest roll, all
    # phases are bounded above. At the smallest phase, all rolls are bounded below.
    if phase.high <= MAX_PHASE_MS and roll.high >= MIN_ROLL_MDEG:
        return roll.high, phase.high, n
    if phase.low <= MAX_PHASE_MS and roll.low >= MIN_ROLL_MDEG:
        return roll.low, phase.low, n


@dataclass(slots=True)
class Witness:
    end: int = 0
    ready: tuple | None = None
    best: tuple | None = None

    def close(self, s, reason, n, t, span):
        if s.role != "H" or s.issues:
            return
        start, self.end = self.end, t
        recent = s.events[-s.pending_events:] if s.pending_events else ()
        for e in recent:
            if e.domain == "session":
                self.ready = (e.link, e.t) if e.op == "ready_pair" else None
        if (reason != "period" or span < 30_000 or t - start != span
                or not self.ready or self.ready[0] != s.link or start - self.ready[1] < START_MS
                or s.pending_limits or ("water", "gaps") in s.pending_metrics
                or any(e.domain == "water" and e.op == "gap" for e in recent)):
            return
        result = _pairs(s.pending_metrics, span)
        if result:
            roll, phase, count = result
            candidate = roll, -phase, count, n, s.link
            if self.best is None or candidate > self.best:
                self.best = candidate

    def describe(self, s, build):
        if (s.role != "H" or not self.best or s.issues or not s.opened
                or s.pending_limits or s.pending_metrics or s.link_pending or s.unreliable):
            return
        roll, negative, count, n, link = self.best
        # Only local READY boundaries are needed. Do not align wall clocks,
        # combine C counters, or assume equal link numbers on different roles.
        markers = rounds._intervals(s, build)
        if not markers or not any(a <= n <= b and k == link for a, b, k in markers.values()):
            return
        angle = f"{roll / 1000:.3f}".replace(".", ",")
        return (f"Окно до H#{n} после первых 35 с READY, пар — {count}. "
                f"Фильтр до 75 мс и от 0,5°. По округлённым замерам хотя бы в одной паре"
                f" сдвиг часов воды по модулю до {-negative} мс"
                f" при разнице крена от {angle}°. Момент сопоставлен приблизительно.")
