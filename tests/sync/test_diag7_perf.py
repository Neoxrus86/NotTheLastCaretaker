"""Bounded simulated windows. No actual logs, peers, game clock or files."""
from io import BytesIO
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools import analyze_diagnostics as cli
    from tools.diag7 import records, report
finally:
    sys.path.pop(0)


FRAME = dict(fr_span_us=90000, fr_cb_us=2000, fr_timer_us=40000, fr_out_us=48000)
TIMER = dict(tm_span_us=260000, tm_cb_us=40000, tm_wait_us=220000)
PARTS = dict(full_us=40000, extra_us=9000, setup_us=2000, reg_us=1000,
             rx_us=5000, actors_us=8000, swarm_us=6000, tail_us=9000)
SLOW = ("frame 90000 2000 40000 48000 1", "timer 260000 40000 220000",
        "parts 40000 31000 2000 1000 5000 8000 6000 9000")


def values(fields, count=4):
    return [f"{key}={count}/{val*count}/{val}/{val}" for key, val in fields.items()]


def session(fields=(), *, role="H", ops=(), water=(), closed=True, build=701):
    body = ["open start", f"event session version {build}"]
    body.extend("event perf " + op for op in ops)
    for domain, data in (("perf", fields), ("water", water)):
        for offset in range(0, len(data), 6):
            body.append(f"stats {domain} span=30000 " + " ".join(data[offset:offset+6]))
    if closed:
        body.append(f"window stop span=30000 events={len(ops)+1} skipped=0 invalid=0 failed=0")
    payload = "".join(f"[Coop] diag7 v=1 role={role} run=17ff3344 link=1 n={i+1} t={i*100} {row}\n"
                      for i, row in enumerate(body)).encode()
    return records.scan(BytesIO(payload), len(payload), limits=cli.reader)


def summary(*args, **kwargs):
    return report.render([session(*args, **kwargs)])[0]


def windows(*groups, domain="perf"):
    body = ["open start", "event session version 701"]
    for i, fields in enumerate(groups):
        for pos in range(0, len(fields), 6):
            body.append(f"stats {domain} span=30000 " + " ".join(fields[pos:pos+6]))
        reason = "stop" if i == len(groups)-1 else "period"
        body.append(f"window {reason} span=30000 events={int(not i)} skipped=0 invalid=0 failed=0")
    payload = "".join(f"[Coop] diag7 v=1 role=H run=17ff3344 link=1 n={i+1} t={i*100} {row}\n"
                      for i, row in enumerate(body)).encode()
    journal = records.scan(BytesIO(payload), len(payload), limits=cli.reader)
    assert not next(iter(journal.runs.values())).issues
    return report.render([journal])[0]


class PerformanceTests(unittest.TestCase):
    def test_independent_partitions_with_different_coverage(self):
        fields = (values(FRAME, 6) + values(TIMER, 2) + values(PARTS, 4)
                  + values({"play_loop_us":40000}, 5) + ["fr_late=6", "split_drop=1"])
        water = values({"span_us":500000, "level_loss_us":10000, "water_loss_us":9000},3)
        text = summary(fields, water=water)
        self.assertIn("интервалов 6, охват 0,54 с",text)
        self.assertIn("вне обоих 48,0",text)
        self.assertIn("ожидание 220,0 мс, включая плановые 40 мс",text)
        self.assertIn("Полных замеров цикла 4 из 5",text)
        self.assertIn("W.tick 31,0",text)
        self.assertIn("противники 6,0",text)
        self.assertIn("остальное 9,0",text)
        self.assertIn("пропусков разбивки 1",text)
        self.assertIn("уровень +30,0 мс, вода +27,0 мс",text)
        self.assertIn("времена не складываются",text)
        self.assertIn("около 1 мс",text)
        self.assertNotIn("причина —",text)

    def test_sparse_windows_and_early_return(self):
        text=summary(values(FRAME,1))
        self.assertIn("мало наблюдений",text)
        self.assertNotIn("Полных замеров цикла",text)
        self.assertNotIn("Отставание от таймера",text)
        text=summary(["split_drop=3"])
        self.assertIn("пропусков разбивки 3",text)
        self.assertNotIn("вне обоих",text)

    def test_torn_window_and_old_log(self):
        self.assertNotIn("вне обоих", summary(values(FRAME),closed=False))
        old=summary(values({"play_gap_ms":40,"play_loop_us":1800}))
        self.assertIn("40.00 / 40.00",old)
        self.assertNotIn("Кадровые вызовы",old)
        self.assertNotIn("Шаг часов",old)
        self.assertNotIn("Кадровые вызовы",summary(values(FRAME),build=702))
        self.assertNotIn("интервал 90,0",report.render([session(ops=SLOW,build=702)],("H",3))[0])

    def test_complementary_fragments_cannot_create_an_interval(self):
        text = windows(values(FRAME)[:2]+values(TIMER),values(FRAME)[2:]+["fr_late=4"])
        self.assertIn("несогласованная разбивка",text)
        self.assertNotIn("вне обоих",text)
        self.assertIn("ожидание 220,0",text)
        text = windows(values(FRAME)[:2],values(FRAME,3)+["fr_late=3"])
        self.assertIn("интервалов 3, охват 0,27 с, от 80 мс — 3",text)
        self.assertIn("несогласованная разбивка",text)

    def test_coverage_and_late_counter_must_match_their_windows(self):
        text = windows(values(PARTS),values({"play_loop_us":40000}))
        self.assertIn("Полных замеров цикла 4.",text)
        self.assertIn("нет сопоставимого числа вызовов",text)
        self.assertNotIn("из 4",text)
        text = windows(values(FRAME), ["fr_late=4"])
        self.assertIn("вне обоих 48,0",text)
        self.assertIn("нет проверенного числа",text)
        self.assertNotIn("от 80 мс — 4",text)
        text = windows(values(PARTS)+values({"play_loop_us":90000}))
        self.assertIn("нет сопоставимого числа вызовов",text)
        text = windows(values(FRAME)+["fr_late=1"])
        self.assertNotIn("от 80 мс — 1",text)

    def test_water_pair_does_not_cross_windows(self):
        a = values({"span_us":500000})
        b = values({"level_loss_us":10000, "water_loss_us":9000})
        text = windows(a, b, domain="water")
        self.assertNotIn("Отставание от таймера",text)
        self.assertIn("с неполными парами",text)
        self.assertNotIn("Шаг часов",text)
        text = windows(a, b, a+b, domain="water")
        self.assertIn("уровень +40,0 мс, вода +36,0 мс",text)

    def test_clock_pair_must_be_complete(self):
        for fields in ({"level_loss_us":10000}, {"span_us":500000,"water_loss_us":8000}):
            text=summary(values(FRAME),water=values(fields))
            self.assertNotIn("Отставание от таймера",text)
            self.assertIn("Кадровые вызовы",text)

    def test_negative_missing_skewed_and_unknown_values(self):
        incomplete=values(FRAME)[:-1]
        for data in (incomplete, incomplete + ["fr_out_us=192000"],
                     incomplete+values({"fr_out_us":48000},3),
                     incomplete+values({"fr_out_us":48001}),
                     incomplete+values({"fr_out_us":-48000}),
                     incomplete+values({"fr_out_us":10000001}),
                     values(FRAME)[:1]+values({"fr_cb_us":2000,"fr_timer_us":48000,"fr_out_us":40001})):
            text=summary(data)
            self.assertIn("несогласованная разбивка",text)
            self.assertNotIn("вне обоих",text)
            self.assertNotIn("10000001",text)

    def test_invalid_extrema_and_independent_groups(self):
        fields=values(TIMER)+["fr_span_us=2/100000/50000/50000","fr_cb_us=2/80000/20000/60000",
                              "fr_timer_us=2/0/0/0","fr_out_us=2/20000/0/20000"]
        text=summary(fields)
        self.assertIn("несогласованная разбивка",text)
        self.assertNotIn("вне обоих",text)
        self.assertIn("ожидание 220,0",text)

    def test_around_validates_examples(self):
        text,found=report.render([session(ops=SLOW)],("H",3))
        self.assertTrue(found)
        self.assertIn("есть примеры без полной статистики",text)
        self.assertIn("perf.frame интервал 90,0",text)
        self.assertIn("perf.timer интервал 260,0",text)
        self.assertIn("perf.parts вызов 40,0",text)
        self.assertIn("H#3",text)
        for bad in ("parts 810044 1 2 3 4 5 6 7", "frame 810044 2 3 4 1",
                    "timer 810044 1 1","timer -1 0 0","timer 810044 0 810044 0",
                    "frame 810044 1 1 810042 0"):
            value=report.render([session(ops=[bad])],("H",3))[0]
            self.assertNotIn("810044",value)
            self.assertNotIn("810,0",value)
            self.assertNotIn("Примеры для --around",value)

    def test_two_roles_never_add_their_intervals(self):
        text,_=report.render([session(values(FRAME,3)),session(values(FRAME,5),role="C")])
        self.assertIn("интервалов 3, охват 0,27 с",text)
        self.assertIn("интервалов 5, охват 0,45 с",text)
        self.assertNotIn("охват 0,72 с",text)


if __name__ == "__main__":
    unittest.main()
