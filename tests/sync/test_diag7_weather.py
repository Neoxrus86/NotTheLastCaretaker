"""Unit tests for the numeric v1 clock, hull and weather report."""
import re
import unittest
from dataclasses import replace

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7.records import Event, Journal, Metric
    from tools.diag7.weather import summarize
finally:
    sys.path.pop(0)


def event(role, n, op, *args):
    domain = "boat" if op == "hull" else "water"
    return Event(role, "123abcd0", 3, n, 5000, domain, op, args, "11:22:33.123")


def journal(role, messages):
    result = Journal()
    for n, body in enumerate(("open start", *messages), 1):
        line = f"[Coop] diag7 v=1 role={role} run=123abcd0 link=1 n={n} t=0 {body}"
        result.record(line, len(line))
    session = result.finish().runs["123abcd0"]
    assert not session.issues
    return session


def hull_data():
    return {
        ("boat", "h_phase_ms"): Metric(2, 0, -400, 400),
        ("boat", "h_abs_phase_ms"): Metric(2, 800, 400, 400),
        ("boat", "h_roll_mdeg"): Metric(2, 1600, 100, 1500),
        ("boat", "h_tilt"): Metric(1, 1),
        ("boat", "h_opposite"): Metric(1, 1),
        ("boat", "h_wave_mm"): Metric(5, 125, 20, 30),
    }


class WeatherTest(unittest.TestCase):
    def report(self, events=(), metrics=None):
        lines = summarize(tuple(events), {} if metrics is None else metrics)
        self.assertIsInstance(lines, list)
        self.assertLessEqual(len(lines), 9)
        self.assertTrue(all(line and "\n" not in line for line in lines))
        text = "\n".join(lines)
        self.assertNotRegex(text, r"[:;]|123abcd0|private|/tmp")
        self.assertLessEqual(len(re.findall(r"[HC]#[0-9]+", text)), 3)
        return text

    def test_signed_totals_and_coverage_from_parser(self):
        # These two windows cover different durations. Events are evidence,
        # but their values are already included in the metric totals.
        a = journal("H", [
            "event water loss 6000 180 175 8 1500",
            "stats water span=30000 span_us=8/6000000/750000/750000 "
            "level_loss_us=8/180000/0/180000 water_loss_us=8/175000/0/175000",
            "window period span=30000 events=1 skipped=0 invalid=0 failed=0",
            "stats water span=30000 span_us=1/1000000/1000000/1000000 "
            "level_loss_us=1/-20000/-20000/-20000 water_loss_us=1/-25000/-25000/-25000 "
            "sim_span_us=1/500000/500000/500000 sim_loss_us=1/-1300/-1300/-1300 gaps=1",
            "window stop span=30000 events=0 skipped=0 invalid=0 failed=0",
        ])
        text = self.report(a.events, {"H": a.metrics})
        for key in ("7,0 с", "+160,0 мс", "+150,0 мс", "-1,3 мс", "0,5 с", "H#2", "прерывались"):
            self.assertIn(key, text)
        self.assertNotIn("+340,0", text)

    def test_accept_only_host_pairs_without_double_counting(self):
        rows = [event("H", 10, "hull", 8, 50, 50, 3800, 2, 1, 32, 400)]
        metrics = {"H": hull_data(), "C": hull_data()}
        text = self.report(rows, metrics)
        for part in ("0,0 мс", "400,0 мс", "0,800°", "1,500°", "1 из 1", "2,5 см", "5 из 8"):
            self.assertIn(part, text)
        self.assertNotIn("H#10", text)
        self.assertNotIn("3,800°", text)

    def test_measured_zeros_differ_from_absent_values(self):
        a = hull_data()
        del a["boat", "h_wave_mm"]
        del a["boat", "h_tilt"]
        del a["boat", "h_opposite"]
        text = self.report(metrics={"H": a})
        self.assertIn("Нет сопоставимых", text)
        self.assertNotIn("Разный знак", text)
        a["boat", "h_wave_mm"] = Metric(8, 0, 0, 0)
        self.assertIn("0,0 см по 8 из 8", self.report(metrics={"H": a}))

    def test_only_issued_and_rtt_no_acceptance(self):
        guest = {("boat", "h_issued"): Metric(1, 100), ("boat", "h_rtt"): Metric(1, 22)}
        text = self.report([event("C", 2, "hull", 4, 30, 30, 20, 0, 0, 4, 0)], {"C": guest})
        self.assertIn("Нет данных о принятых", text)
        self.assertIn("22", text)
        self.assertNotIn("°", text)
        self.assertIn("погоды нет", text)

    def test_guest_estimate_is_not_added_to_echo(self):
        data = {
            "H": {("water", "phase_ms"): Metric(1, -200, -200, -200),
                  ("water", "rtt_ms"): Metric(1, 90, 90, 90)},
            "C": {("water", "phase_ms"): Metric(2, 1700, 840, 860),
                  ("water", "rtt_ms"): Metric(2, 600, 300, 300)},
        }
        text = self.report(metrics=data)
        self.assertIn("+850,0 мс", text)
        self.assertNotIn("-200,0 мс", text)
        self.assertIn("сетевая оценка", text)
        self.assertIn("-200,0 мс", self.report(metrics={"H": data["H"]}))

    def test_only_valid_guest_late_replies_at_startup(self):
        guest = journal("C", [
            "stats water span=30000 q_late_ms=2/1030/380/650",
            "window stop span=30000 events=0 skipped=0 invalid=0 failed=0",
        ])
        text = self.report(metrics={"C": guest.metrics, "H": guest.metrics})
        self.assertEqual(text.count("Запоздалых ответов"), 1)
        self.assertIn("при запуске у C — 2.", text)
        self.assertNotIn("сетевая оценка", text)
        self.assertNotIn("Запоздалых", self.report(metrics={"H": guest.metrics}))
        for value in (Metric(1, 3), Metric(0, 0, 400, 400), Metric(1, 379, 379, 379),
                      Metric(1, 651, 651, 651), Metric(2, 800, 380, 650)):
            data = {("water", "q_late_ms"): value}
            self.assertNotIn("Запоздалых", self.report(metrics={"C": data}))

    def test_window_only_identified_and_limited(self):
        rows = [
            event("H", 2, "hull", 1, 20, 40, 3800, 0, 0, 0, -1),
            event("H", 3, "hull", 6, -20, 40, 310, 5, 0, 0, -1),
            event("H", 5, "loss", 6000, 160, 161, 8, 1550),
            event("H", 8, "loss", 6000, 310, 303, 8, 1550),
            event("C", 7, "loss", 6000, 210, 208, 8, 1550),
        ]
        text = self.report(rows, {"H": {}, "C": {}})
        self.assertEqual(set(re.findall(r"[HC]#\d+", text)), {"H#3", "H#8", "C#7"})
        self.assertIn("Только окно", text)
        self.assertIn("-20,0 мс", text)
        self.assertIn("Нет сопоставимых", text)
        self.assertNotIn("максимум", text)

    def test_incomplete_metrics_and_untrusted_fields(self):
        a = hull_data()
        a["boat", "h_abs_phase_ms"].count = 1
        a["boat", "h_opposite"].total = 3
        a["boat", "h_wave_mm"] = Metric(9, 900, 100, 100)
        a["water", "span_us"] = Metric(2, 600000, 300000, 300000)
        a["water", "water_loss_us"] = Metric(1, 190000, 190000, 190000)
        a["water", "level_loss_us"] = Metric(1, 190000, 190000, 190000)
        rows = [event("H", 3, "private"), event("H", 5, "hull", 2, 3),
                event("H", 6, "loss", 5000, 1500, 2, 3, 4),
                event("H", 7, "hull", 2, 400, 1, 999, 4, 5, 12, -1)]
        text = self.report(rows, {"H": a})
        self.assertNotIn("190,0", text)
        self.assertNotIn("Разный знак", text)
        self.assertIn("Нет согласованной", text)
        self.assertIn("Нет сопоставимых", text)
        self.assertNotIn("#", self.report(rows))

    def test_missing_roll_is_not_zero_roll(self):
        a = hull_data()
        del a["boat", "h_roll_mdeg"]
        text = self.report(metrics={"H": a})
        self.assertIn("400,0 мс", text)
        self.assertIn("для сравнения крена нет", text)
        self.assertNotIn("0,000°", text)

    def test_full_report_maximum_with_ack_and_native_readback(self):
        common = {
            ("water", "span_us"): Metric(8, 6000000, 750000, 750000),
            ("water", "level_loss_us"): Metric(8, 210000, 0, 210000),
            ("water", "water_loss_us"): Metric(8, 208000, 0, 208000),
            ("water", "sim_span_us"): Metric(1, 300000, 300000, 300000),
            ("water", "sim_loss_us"): Metric(1, -1000, -1000, -1000),
        }
        guest = {
            ("water", "q_late_ms"): Metric(1, 490, 490, 490),
            ("water", "wx_temp_milli"): Metric(2, 1250, 0, 1250),
            ("water", "wx_rain_milli"): Metric(2, 200, 0, 200),
            ("water", "wx_speed_milli"): Metric(2, 11000, 2500, 8500),
            ("water", "wx_dir_mdeg"): Metric(1, 500, 500, 500),
            ("water", "wx_tagged"): Metric(2, 1, 0, 1),
        }
        rows = []
        for role in "HC":
            rows.extend([
                event(role, 7, "loss", 6000, 210, 208, 8, 1550),
                event(role, 8, "wx_ack", 11, 220000, 10000, 810000, 90000, 4200, 500, 0),
            ])
        rows.append(event("C", 9, "wx_native", 1, 1, 340, 1250, -200, 500, 2500, 340))
        text = self.report(rows, {"H": common | hull_data(), "C": common | guest})
        self.assertEqual(len(text.splitlines()), 9)
        self.assertIn("при запуске у C — 1.", text)
        for part in ("0,625", "0,100", "5,500 км/ч", "0,50°", "1 из 2", "ответа о погоде у C — 1, у H — 1"):
            self.assertIn(part, text)
        self.assertNotIn("погоды нет", text)

    def test_link_numbers_are_local_and_weather_serials_restart(self):
        h = event("H", 7, "wx_ack", 11, 221235, 10000, 810000, 90000, 4200, 500, 0)
        c = replace(h, role="C", n=5)
        for other in (c, replace(c, link=4), replace(c, run="12000002"),
                      replace(c, args=(12, *c.args[1:])), replace(c, args=(11, 221234, *c.args[2:]))):
            text = self.report([h, other], {"H": {}, "C": {}})
            self.assertIn("ответа о погоде у C — 1, у H — 1", text)
            self.assertNotRegex(text, "поля ответа|совпад|из 1 пар")
        text = self.report([h, c, replace(c, link=4, n=6)])
        self.assertIn("ответа о погоде у C — 2, у H — 1", text)
        self.assertNotIn("погоды нет", text)
        text = self.report([h, replace(c, args=c.args[:-1])])
        self.assertIn("ответа о погоде у H — 1", text)
        self.assertNotIn("у C —", text)

    def test_weather_partial_and_sparse(self):
        row = event("C", 11, "wx_native", 4, 0, 370, -1250, 200, 360001, -8500, 370)
        text = self.report([row], {"C": {}})
        self.assertIn("в одной пробе", text)
        self.assertIn("1,250", text)
        self.assertIn("8,500 км/ч", text)
        self.assertNotIn("направления", text)
        self.assertNotIn("погоды нет", text)
        for args in ((4, 0, 751, 1, 1, 1, 1, 20), (0, 1, 600, 1, 1, 1, -20, 100),
                     (4, 1, 100, 1, 1, -470000, 1, 90), (4, 1, 5, 1, 1, 1, 1, 6)):
            self.assertIn("погоды нет", self.report([replace(row, args=args)]))
        text = self.report(metrics={"C": {("water", "wx_missing"): Metric(1, 2),
                                          ("water", "wx_stale"): Metric(1, 3)}})
        self.assertIn("без свежей цели — 3", text)
        self.assertNotIn("0,000 км/ч", text)
        text = self.report(metrics={"H": {("water", "wx_no_target"): Metric(1, 8),
                                          ("water", "wx_ack_gap"): Metric(1, 4)}})
        self.assertIn("без полной цели хоста — 8", text)
        self.assertIn("без полного ответа у H — 4", text)
        self.assertNotIn("без свежей цели", text)
        self.assertNotIn("погоды нет", text)

    def test_weather_host_only_and_unknown_names(self):
        target = event("H", 8, "wx_target", 1, 1, -80000, 2500, 3597500, 140000, 8200, 3000)
        text = self.report([target], {"H": {("water", "wx_peer"): Metric(4, 3, 0, 1)}})
        for part in ("3 из 4", "Цель для точки гостя", "-8,00", "0,250", "14,00 км/ч"):
            self.assertIn(part, text)
        self.assertNotIn("погоды нет", text)
        self.assertNotIn("поля ответа", text)
        bad = replace(target, role="C")
        self.assertIn("погоды нет", self.report([bad, replace(target, op="private")]))
        self.assertIn("погоды нет", self.report([replace(target, args=(1, 1, "/tmp", *target.args[3:]))]))


if __name__ == "__main__":
    unittest.main()
