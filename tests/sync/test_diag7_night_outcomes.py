
"""Aggregates are local to the guest. No world access or log files required."""
from collections import namedtuple
from pathlib import Path
import sys
import unittest


sys.path.insert(0,str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7.enemies import summarize
finally:
    sys.path.pop(0)


Metric=namedtuple("Metric","count total low high",defaults=(None,None))


def stats(**data):
    return {("night",key):value if isinstance(value,Metric) else Metric(1,value) for key,value in data.items()}


class NightOutcomes(unittest.TestCase):
    def report(self,**data):
        lines=summarize((),data)
        self.assertLessEqual(len(lines),7)
        text="\n".join(lines)
        self.assertNotRegex(text,r"[:;]|призрак|ещё жив|наград[аы] выдан")
        return text

    def test_distinct_roles_and_terminal_counts(self):
        text=self.report(H=stats(death=40,d_unknown=40),
            C=stats(death=38,d_end=38,removed=25,lost=8,d_clear=24,d_late=1,d_first=2,
                    d_overlap=5,d_unknown=1,d_no_pair=5,d_far=2))
        for phrase in ("отсутствие подтверждено 24","по истории 1","местная гибель до приёма 2",
                       "местный статус после приёма 5","без подтверждённой пары 5",
                       "неясный исход 1","125 см у C — 2"):
            self.assertIn(phrase,text)
        self.assertNotIn("неясный исход 40",text)
        self.assertNotIn("разные окна",text)

    def test_no_inference_from_old_log(self):
        text=self.report(H=stats(death=150),C=stats(death=120,removed=112,lost=7))
        self.assertIn("112",text)
        self.assertNotIn("исход",text.lower())
        self.assertNotIn("пар",text.lower())
        self.assertEqual(self.report(H=stats(d_end=100,d_unknown=100)),"")

    def test_incomplete_and_different_windows(self):
        for data in (stats(death=6,d_end=6,d_clear=5),stats(death=6,d_first=4),
                     stats(d_end=1,d_overlap=1,d_late=1),stats(d_end=3,d_late=Metric(1,3,3,3))):
            text=self.report(C=data)
            self.assertIn("неполна",text)
            self.assertNotIn("по истории",text)
            self.assertNotIn("местная гибель",text)
            self.assertNotIn("отсутствие подтверждено",text)
        for n in (0,1,3):
            text=self.report(C=stats(death=n,d_end=2,d_late=2))
            self.assertIn("разные окна",text)
            self.assertIn("по истории 2",text)
        self.assertIn("итог в сводках отсутствует",self.report(C=stats(death=1,d_watch=1)))

    def test_attempts_are_not_distinct_deaths(self):
        text=self.report(C=stats(d_stale=3,d_far=2))
        self.assertIn("без свежего положения",text)
        self.assertIn("125 см",text)
        self.assertNotIn("гибел",text.splitlines()[0])
        self.assertNotIn("подтверждено",text)

    def test_no_zeroes_or_unsubstantiated_sum(self):
        text=self.report(C=stats(death=4,d_end=4,d_no_pair=4))
        self.assertIn("без подтверждённой пары 4",text)
        self.assertNotIn("отсутствие подтверждено",text)
        self.assertNotIn("местная гибель",text)
        self.assertNotIn(" 0",text)
        self.assertNotIn("неясный исход",text)


if __name__=="__main__":unittest.main()
