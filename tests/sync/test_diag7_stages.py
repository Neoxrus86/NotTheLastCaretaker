"""Local integer-only summaries of complete child timing groups."""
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


ACTORS = dict(a_build_us=1000, a_cargo_us=2000, a_poll_us=0, a_device_us=0,
              a_sockets_us=4000, a_links_us=0, a_machines_us=0)
TAIL = dict(t_extras_us=1000, t_chests_us=3000, t_profile_us=0, t_boxes_us=5000,
            t_ship_us=1000, t_gear_us=0, t_finish_us=0)
COARSE = dict(full_us=18000, extra_us=1000, setup_us=0, reg_us=0, rx_us=0,
              actors_us=7000, swarm_us=0, tail_us=10000, play_loop_us=18000)


def field(k, x, n=4):
    return f"{k}={n}/{x*n}/{x}/{x}"


def group(values, n=4):
    return [field(k,v,n) for k,v in values.items()]


def journal(*windows, role="H", build=701, closed=True, limited=False, failed=0):
    body=["open start",f"event session version {build}"]
    for i,data in enumerate(windows):
        for j in range(0,len(data),5):
            body.append("stats perf span=30000 "+" ".join(data[j:j+5]))
        if limited:
            body.append("limit perf skipped=1 metrics=1")
        if i+1==len(windows) and not closed:
            break
        reason="stop" if i+1==len(windows) else "period"
        body.append(f"window {reason} span=30000 events={int(i==0)} skipped={int(limited)} invalid=0 failed={failed}")
    payload="".join(f"[Coop] diag7 v=1 role={role} run=1166aadd link=1 n={i+1} t={i*500} {s}\n"
                    for i,s in enumerate(body)).encode()
    return records.scan(BytesIO(payload),len(payload),limits=cli.reader)


def render(*windows, **kw):
    return report.render([journal(*windows,**kw)])[0]


class Stages(unittest.TestCase):
    def test_late_conflict_withdraws_stage_coverage_with_totals(self):
        body = ["open start", "event session version 701"]
        data = group(COARSE | ACTORS | TAIL)
        body += ["stats perf span=30000 " + " ".join(data[j:j+5])
                 for j in range(0, len(data), 5)]
        body.append("window period span=30000 events=1 skipped=0 invalid=0 failed=0")
        rows = [f"[Coop] diag7 v=1 role=H run=1166aadd link=1 n={i+1} t={i*500} {s}\n"
                for i, s in enumerate(body)]
        for repeated, intact in ((rows[2], True), (rows[2].replace("72000", "72001"), False),
                                 (rows[-1].replace("period", "stop"), False)):
            with self.subTest(intact=intact, marker=repeated.split()[8]):
                payload = "".join(rows + [repeated]).encode()
                source = records.scan(BytesIO(payload), len(payload), limits=cli.reader)
                session, = source.runs.values()
                text = report.render([source])[0]
                self.assertEqual(session.stage_windows[True], int(intact))
                self.assertEqual("Объекты (окон" in text, intact)
                self.assertEqual("Пригодных окон нет" in text, not intact)

    def test_role_local_leading_means_and_independent_peak(self):
        host=group(COARSE|ACTORS|TAIL)
        guest=group(COARSE|ACTORS|TAIL|dict(a_build_us=5000,a_sockets_us=0),6)
        text=report.render([journal(host),journal(guest,role="C")])[0]
        self.assertIn("H · Объекты (окон 1, циклов 4)",text)
        self.assertIn("C · Объекты (окон 1, циклов 6)",text)
        self.assertIn("опрос разъёмов 4,00",text)
        self.assertIn("стройка 5,00",text)
        self.assertEqual(text.count("прочие контейнеры 5,00"),4)
        self.assertNotIn("1166aadd",text)

    def test_old_unknown_and_open_tail(self):
        self.assertNotIn("Объекты (окон",render(group(COARSE)))
        self.assertNotIn("Подробная разбивка",render(group(COARSE)))
        self.assertNotIn("Объекты (окон",render(group(COARSE|ACTORS|TAIL),build=702))
        self.assertNotIn("Объекты (окон",render(group(COARSE|ACTORS|TAIL),closed=False))

    def test_partial_windows_never_complete_each_other(self):
        text=render(group(COARSE|ACTORS),group(COARSE|TAIL))
        self.assertIn("Пригодных окон нет",text)
        self.assertIn("Полных замеров цикла 8 из 8",text)
        self.assertNotIn("опрос разъёмов",text)
        text=render(group(COARSE|ACTORS),group(COARSE|ACTORS|TAIL),group(COARSE))
        self.assertIn("окон 1, циклов 4, исключено 1",text)
        self.assertIn("Полных замеров цикла 12 из 12",text)

    def test_damage_limits_missing_parent_or_bad_shape(self):
        complete=group(COARSE|ACTORS|TAIL)
        for items in (complete[:-1],complete[:-1]+["t_finish_us=0"],
                      complete[:-1]+[field("t_finish_us",0,3)],
                      complete[:-1]+[field("t_finish_us",2000)],
                      group(COARSE|ACTORS|TAIL|dict(t_boxes_us=-5000)),
                      group(ACTORS|TAIL),complete+["split_drop=1"]):
            self.assertIn("Пригодных окон нет",render(items))
        for options in ({"limited":True},{"failed":1}):
            self.assertIn("Пригодных окон нет",render(complete,**options))

    def test_valid_averages_do_not_rescue_impossible_extrema(self):
        f=group(COARSE|ACTORS|TAIL)
        f[f.index(field("a_sockets_us",4000))]="a_sockets_us=4/16000/0/8000"
        self.assertIn("Пригодных окон нет",render(f))

    def test_incomplete_loop_does_not_bias_next_valid_window(self):
        f=group(COARSE|ACTORS|TAIL)
        broken=f.copy()
        broken[broken.index(field("play_loop_us",18000))]=field("play_loop_us",18000,5)
        text=render(broken,f)
        self.assertIn("окон 1, циклов 4, исключено 1",text)
        self.assertIn("прочие контейнеры 5,00",text)

    def test_zero_cost_or_one_observation(self):
        data=group(dict.fromkeys(COARSE|ACTORS|TAIL,0),1)
        text=render(data)
        self.assertIn("мало наблюдений",text)
        self.assertIn("Все замеры равны нулю",text)
        self.assertNotIn("Пик этапа",text)


if __name__=="__main__":
    unittest.main()
