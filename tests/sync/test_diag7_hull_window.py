"""One simultaneous bound from a host window, without combining extrema."""
import sys
import unittest
from pathlib import Path
from itertools import product

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7 import hull_window, records, report
finally:
    sys.path.pop(0)


LABEL = "Фильтр до 75 мс и от 0,5°"


def fields(phases=(26, -101, 184), rolls=(1551, 890, 1020)):
    def sample(name, nums):
        return f"h_{name}={len(nums)}/{sum(nums)}/{min(nums)}/{max(nums)}"
    return [sample("phase_ms", phases), sample("abs_phase_ms", list(map(abs, phases))),
            sample("roll_mdeg", rolls), sample("pitch_mdeg", [2]*len(phases)),
            sample("z_mm", [14]*len(phases))]


class Log:
    def __init__(self, role="H"):
        self.j = records.Journal()
        self.link = 1
        self.n = self.t = self.events = 0
        self.role = role
        self.add("open start")
        for event in ("version 701", "claim 1", "transition 0 1", "transition 1 2",
                      "transition 2 3", "ready_pair 1 1 6 7"):
            self.add("event session " + event)

    def add(self, text):
        self.events += int(text.startswith("event "))
        self.n += 1
        self.line = (f"[Coop] diag7 v=1 role={self.role} run=12345670 link={self.link}"
                     f" n={self.n} t={self.t} {text}")
        self.j.record(self.line, len(self.line))

    def close(self, rows=(), reason="period", skip=0, span=30000, offset=0):
        self.t += span + offset
        if rows:
            self.add(f"stats boat span={span} " + " ".join(rows))
        if skip:
            self.add(f"limit boat skipped={skip} metrics={skip}")
        self.add(f"window {reason} span={span} events={self.events} skipped={skip} invalid=0 failed=0")
        self.events = 0
        return self

    def settle(self):
        return self.close().close()

    def reconnect(self):
        self.add("event session transition 3 4")
        self.close(reason="link")
        self.link += 1
        self.add("open resume")
        self.add("event session transition 4 3")
        self.add("event session ready_pair 2 2 6 7")
        return self

    def show(self):
        return report.render([self.j.finish()])[0]


class HullWindow(unittest.TestCase):
    def test_bounds_hold_with_both_signs_and_rounding(self):
        # Integer half milliseconds cover the asymmetry of floor(x + 0.5).
        def stats(nums):
            return records.Metric(len(nums), sum(nums), min(nums), max(nums))
        data = {("boat", key): stats((0, 0, 0)) for key in ("h_pitch_mdeg", "h_z_mm")}
        for raw in product((-151, -150, -149, -1, 0, 149, 150, 151), repeat=3):
            phase = tuple((abs(x)+1)//2 for x in raw)
            data["boat", "h_phase_ms"] = stats(tuple((x+1)//2 for x in raw))
            data["boat", "h_abs_phase_ms"] = stats(phase)
            for rolls in product((499, 500, 990), repeat=3):
                data["boat", "h_roll_mdeg"] = stats(rolls)
                result = hull_window._pairs(data, 30000)
                expected = ((max(phase) <= 75 and max(rolls) >= 500)
                            or (min(phase) <= 75 and min(rolls) >= 500))
                self.assertEqual(bool(result), expected)
                if result:
                    floor, ceiling, _ = result
                    self.assertTrue(any(r >= floor and p <= ceiling for r, p in zip(rolls, phase)))

    def test_minimum_roll_bounds_the_pair_with_minimum_phase(self):
        h = Log().settle().close(fields())
        text = h.show()
        self.assertIn(f"до H#{h.n}", text)
        self.assertIn("до 26 мс при разнице крена от 0,890°", text)
        self.assertIn("приблизительно", text)
        self.assertEqual(text.count(LABEL), 1)
        self.assertNotIn("до 26 мс при разнице крена от 1,551°", text)

    def test_maximum_phase_bounds_the_pair_with_maximum_roll(self):
        h = Log().settle().close(fields((1, -75, 10), (500, 17, 410)))
        self.assertIn("до 75 мс при разнице крена от 0,500°", h.show())

    def test_disjoint_extrema_cannot_prove_a_pair(self):
        for samples in (fields((1, 76, 93), (499, 990, 850)),
                        fields((76, 76, 117)), fields(rolls=(499, 400, 344)),
                        fields((0, 3), (1000, 890))):
            self.assertNotIn(LABEL, Log().settle().close(samples).show())

    def test_separate_windows_must_not_make_a_pair(self):
        h = Log().settle().close(fields((1, 3, 5), (11, 12, 13))).close(fields((100, 105, 107)))
        self.assertNotIn(LABEL, h.show())
        h = Log().settle().close(fields()[:2]).close(fields()[2:])
        self.assertNotIn(LABEL, h.show())

    def test_guest_or_early_and_resumed_windows_do_not_count(self):
        self.assertNotIn(LABEL, Log("C").settle().close(fields()).show())
        self.assertNotIn(LABEL, Log().close(fields()).close(fields()).show())
        self.assertNotIn(LABEL, Log().settle().reconnect().close(fields()).close(fields()).show())
        h = Log().settle().reconnect().settle().close(fields())
        self.assertIn(LABEL, h.show())

    def test_skip_paused_and_artificially_filtered_input(self):
        h = Log().settle()
        h.add("event session transition 3 4")
        self.assertNotIn(LABEL, h.close(fields()).show())
        h = Log().settle()
        h.n += 1
        self.assertNotIn(LABEL, h.close(fields()).show())
        h = Log().settle().close(fields())
        h.n += 1
        h.add("event water gap 24")
        self.assertNotIn(LABEL, h.show())

    def test_guard_at_35_seconds_and_unrelated_guest_clock(self):
        self.assertNotIn(LABEL, Log().close(span=34999).close(fields()).show())
        h = Log().close(span=35000).close(fields())
        c = Log("C").close(span=123000).close(fields((1, 2, 3), (510, 600, 2400)))
        text = report.render([c.j.finish(), h.j.finish()])[0]
        self.assertEqual(text.count(LABEL), 1)
        self.assertIn("до 26 мс при разнице крена от 0,890°", text)

    def test_rate_limit_window_count(self):
        self.assertNotIn(LABEL, Log().settle().close(fields((26,)*206, (1000,)*206)).show())

    def test_skips_clock_changes_gaps_and_unclosed_rows(self):
        for kw in (dict(reason="stop"), dict(reason="clock"), dict(offset=1),
                   dict(span=29999), dict(skip=1)):
            self.assertNotIn(LABEL, Log().settle().close(fields(), **kw).show())
        h = Log().settle()
        h.add("event water gap 24")
        self.assertNotIn(LABEL, h.close(fields()).show())
        h = Log().settle()
        h.add("stats boat span=30000 " + " ".join(fields()))
        self.assertNotIn(LABEL, h.show())
        h = Log().settle().close(fields())
        h.j.record(h.line.replace("period", "stop"), len(h.line))
        self.assertNotIn(LABEL, h.show())
        h = Log().settle().close(fields())
        h.j.unreadable += 1
        self.assertNotIn(LABEL, h.show())

    def test_inconsistent_counts_ranges_and_missing_stats(self):
        for i, replacement in ((0, "h_phase_ms=3/600/200/200"),
                               (1, "h_abs_phase_ms=3/150/40/70"),
                               (2, "h_roll_mdeg=2/1800/890/910"),
                               (2, "h_roll_mdeg=3/182500/500/181000"),
                               (3, "h_pitch_mdeg=0"), (4, None)):
            rows = fields()
            rows[i] = replacement
            self.assertNotIn(LABEL, Log().settle().close(list(filter(None, rows))).show())

    def test_only_one_host_window_no_unrelated_heights(self):
        h = Log().settle().close(fields() + ["h_wave_mm=2/6060/55/6005"]).close(fields())
        text = h.show()
        self.assertEqual(text.count(LABEL), 1)
        line = next(row for row in text.splitlines() if LABEL in row)
        self.assertNotRegex(line, r"6005|6060|волны|высот|причин|противополож|[;:]")


if __name__ == "__main__":
    unittest.main()
