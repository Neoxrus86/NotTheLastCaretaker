"""Scope cross-role cargo evidence to the same verified network round.

Call after report.paired, never as an alternative to its loss and version checks.
Neither a shared hint, a READY change nor a local link counter suffices alone.
"""
from bisect import bisect_right

MAX_PAIRS = 128
_EDGES = {0: (1, 4), 1: (2, 4), 2: (1, 3, 4), 3: (4,), 4: (1, 2, 3)}


def _intervals(s, build):
    # [start, stop) in this role's record order. A trailing unclosed window
    # can invalidate a key by reusing it, but cannot supply a positive match.
    markers = {}
    stage = 0
    version = claimed = ended = False
    pending = previous = current = None
    for e in s.events:
        if e.domain != "session":
            continue
        a = e.args
        if e.op == "version" and a == (build,) and not version and stage in (0, 1, 4):
            version = True
        elif e.op == "claim" and a in ((0,), (1,)) and version and not claimed and stage in (0, 1, 4):
            claimed = True
        elif e.op in ("transition", "ended"):
            if current:
                current[1] = min(current[1], e.n)
                current = None
            if pending or stage >= 5:
                return
            if e.op == "ended":
                if a or ended:
                    return
                ended = True
                continue
            if len(a) != 2 or a[0] != stage or not (
                    5 <= a[1] <= 9 or not ended and a[1] in _EDGES[stage]):
                return
            # The menu can enter LOADING/PAUSED before prepare. Guest preflight
            # then visits WAITING and LOADING again before the actual world.
            if (not claimed and a[1] not in (1, 4)) or (previous and a[1] in (1, 2)):
                return
            stage = a[1]
            if stage == 3:
                pending = e
        elif e.op == "ready_pair" and pending and e.link == pending.link:
            if (len(a) != 4 or len(markers) >= MAX_PAIRS or not all(0 < v < 10**9 for v in a[:2])
                    or min(a[2:]) <= 0 or a[2] == a[3]):
                return
            own = int(s.role == "C")
            if previous and (a[2:] != previous.args[2:] or a[:2] == previous.args[:2]
                             or any(a[i] < previous.args[i] for i in (0, 1))
                             or e.link != previous.link and a[own] == previous.args[own]):
                return
            pending, previous = None, e
            current = [e.n + 1, s.last_window, e.link]
            markers[a] = current
        else:
            return
    if not pending or pending.n > s.last_window:
        return markers


class Evidence:
    def __init__(self, h, c):
        self.spans = {}
        common = {key for key in h.keys() & c.keys()
                  if all(m[key][0] <= m[key][1] for m in (h, c))}
        self.count = len(common)
        self._markers = {k[:2]: (h[k][0] - 1, c[k][0] - 1) for k in common}
        self.last = self._markers[max(common)[:2]] if common else None
        for role, markers in (("H", h), ("C", c)):
            self.spans[role] = [(start, stop, link, key[:2]) for key, (start, stop, link)
                                in markers.items() if key in common]

    def key(self, e):
        rows = self.spans[e.role]
        i = bisect_right(rows, (e.n + 1,)) - 1
        if i >= 0:
            _, stop, link, rounds = rows[i]
            if e.n < stop and e.link == link:
                return rounds

    def markers(self, e):
        """Public row numbers for this particular shared interval."""
        return self._markers.get(self.key(e))

    def same(self, group):
        key = self.key(group[0])
        return key and all(self.key(e) == key for e in group)


def inspect(sessions, build):
    """Return (requires a proof, matching intervals or None). Preserve E6 single-link logs."""
    guarded = any(s.segments > 1 for s in sessions)
    for s in sessions:
        ready = 0
        for e in s.events:
            if e.domain != "session":
                continue
            if e.op == "transition":
                ready += int(e.args[-1:] == (3,))
                guarded |= len(e.args) != 2 or 4 in e.args or ready > 1
            elif e.op not in ("version", "claim", "ended"):
                guarded = True
    if not guarded or len(sessions) != 2 or {s.role for s in sessions} != {"H", "C"}:
        return guarded, None
    if (sessions[0].run != sessions[1].run or any(
            not s.opened or s.issues or s.pending_limits or s.pending_metrics or s.link_pending for s in sessions)):
        return True, None
    h, c = (_intervals(s, build) for s in sorted(sessions, key=lambda s: s.role != "H"))
    if not h or not c:
        return True, None
    keys = sorted(h.keys() | c.keys())
    # Crossing counters or different joint hints cannot describe one pair.
    if any(k[2:] != keys[0][2:] for k in keys) or any(y[1] < x[1] for x, y in zip(keys, keys[1:])):
        return True, None
    result = Evidence(h, c)
    return True, result if result.count else None
