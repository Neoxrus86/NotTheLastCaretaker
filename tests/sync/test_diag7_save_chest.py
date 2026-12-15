"""Synthetic events only. No engine, file or clock access."""
from types import SimpleNamespace
import unittest

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7.save_chest import summarize
finally:
    sys.path.pop(0)

P, Q, A, B, I = 761823145, 472615932, 410259671, 185049601, 246955881


def ev(role, n, op, *values, domain="save", link=None, run="HIDDEN"):
    return SimpleNamespace(role=role, run=run, link=link or (4 if role == "C" else 18),
                           n=n, t=(90_000_000 if role == "H" else 25) + n,
                           domain=domain, op=op, args=values)


def box(role, n, op, *values):
    return ev(role, n, op, *values, domain="chest")


def profile(kind=2, skip=False):
    result = 2 if skip else 1
    return [
        ev("H", 10, "h_check", 1, kind, 1, 53, 1, 3600),
        ev("H", 11, "h_send", 1, P, 1, 653),
        ev("H", 18, "h_reply", 1, P, result, kind, 1, 1444),
        ev("C", 130, "c_wait", P, 653, 1903, 1, 2777),
        ev("C", 137, "c_store", P, 8 if skip else 1, 615, 2777, 1903),
        ev("C", 138, "c_reply", P, result),
    ]


def edit():
    return [
        box("C", 22, "e_begin", Q, A, 3, 1, I, 2, 3),
        box("C", 26, "e_reply", Q, A, 1, 4, 213, 1),
        box("C", 27, "e_done", Q, A, 1, 4, 0, 1, 0),
        box("H", 74, "e_host", Q, A, 1, 0, 4, I, 2, 3),
    ]


def pair():
    return [
        box("H", 10, "t_host", Q, A, B, 1, 0, 15, 6, 2),
        box("C", 11, "t_begin", Q, A, B, I, 2, 13, 8),
        box("C", 14, "t_reply", Q, 1, 170, 89, 904),
        box("C", 15, "t_done", Q, 1, 0),
    ]


class SaveChestTests(unittest.TestCase):
    def report(self, rows):
        lines = summarize(tuple(rows))
        self.assertIsInstance(lines, list)
        self.assertLessEqual(len(lines), 9)
        text = "\n".join(lines)
        for hidden in ("HIDDEN", "NEVER", str(P), str(Q), str(A), str(B), str(I), "900000"):
            self.assertNotIn(hidden, text)
        self.assertLessEqual(text.count("#"), 3)
        return text

    def test_no_relevant_input(self):
        self.assertEqual(summarize(()), [])
        self.assertEqual(self.report([ev("C", 1, "unrelated"), box("H", 11, "h_reply", P),
                                      ev("H", 2, "h_base", 2)]), "")

    def test_manual_auto_and_skip(self):
        for kind, expected in ((1, "ручные 1, авто 0"), (2, "ручные 0, авто 1")):
            rows = profile(kind)
            text = self.report(rows)
            self.assertIn(expected, text)
            self.assertIn("1444 мс", text)
            self.assertIn("615 мс", text)
            self.assertNotIn("#", text)
            self.assertEqual(self.report(rows[3:]+rows[:3]), text)
        self.assertIn("С пропуском 1", self.report(profile(skip=True)))

    def test_retransmit_and_cached_reply_count_once(self):
        rows = profile()
        rows[2].args = (1, P, 1, 2, 3, 3800)
        rows.insert(2, ev("H", 12, "h_send", 1, P, 2, 2153))
        rows.append(ev("C", 155, "c_repeat", P, 2153))
        self.assertIn("авто 1", self.report(rows))
        self.assertNotIn("авто 1", self.report(rows + [rows[2]]))

    def test_guest_auto_does_not_close_a_profile(self):
        rows = [ev("C", 10, "c_auto", 0, 0), ev("C", 11, "c_auto", 1, 1),
                ev("C", 14, "c_auto", 1, 2)]
        text = self.report(rows)
        self.assertIn("смен отметки 2, исходных наблюдений 1", text)
        self.assertNotIn("профиля", text)
        self.assertNotIn("авто 1", self.report(profile()[:3] + rows))
        self.assertNotIn("исходных наблюдений 1", self.report([ev("C", 5, "c_auto", 0, 1)]))
        self.assertIn("смен отметки 2", self.report(rows+rows))

    def test_gaps_on_expiry_cancel_preflight(self):
        rows = profile()[:2] + [ev("H", 15, "h_expired", 1, P, 32, 50012),
                                ev("H", 18, "h_check", 2, 3, 2, 2, 0, 0),
                                ev("H", 19, "h_check", 3, 1, 1, 1, 1, 2500),
                                ev("H", 20, "h_check", 3, 1, 8, 756, 1, 3300)]
        text = self.report(rows)
        self.assertIn("истечений срока 1", text)
        self.assertIn("без видимого запроса 1, отдельно ротаций 1", text)
        self.assertIn("H#20", text)
        self.assertNotIn("авто 1", self.report(profile()+[ev("C", 155, "cut", 1, 0, 0, 0, P)]))

    def test_edit_and_pair(self):
        self.assertIn("правок 1, парных переносов 0", self.report(edit()))
        self.assertIn("правок 0, парных переносов 1", self.report(pair()))
        self.assertIn("213 мс", self.report(edit()))
        self.assertIn("904 мс", self.report(pair()))

    def test_denied_and_rolled_back(self):
        rows = edit()
        rows[1].args = Q, A, 2, 3, 630, 0
        rows[2].args = Q, A, 2, 3, 1, 1, 1
        rows[3].args = Q, A, 2, 5, 3, 0, -1, -1
        self.assertIn("отказов 1", self.report(rows))
        self.assertNotIn("правок 1", self.report(rows))
        rows = pair()
        rows[0].args = Q, A, B, 2, 2, -1, -1, 2
        rows[2].args = Q, 2, 3, 5, 700
        rows[3].args = Q, 2, 1
        self.assertIn("отказов 1", self.report(rows))

    def test_incomplete_or_one_sided_and_duplicates(self):
        for source, positive in ((profile, "авто 1"), (pair, "переносов 1"), (edit, "правок 1")):
            rows = source()
            for role in "HC":
                text = self.report(e for e in rows if e.role == role)
                self.assertNotIn(positive, text)
                self.assertIn("спорных 1", text)
            for index, e in enumerate(rows):
                self.assertNotIn(positive, self.report(rows[:index]+rows[index+1:]))
                self.assertNotIn(positive, self.report(rows+[e]))

    def test_bad_arity_and_fields(self):
        for source, positive in ((profile, "авто 1"), (pair, "переносов 1"), (edit, "правок 1")):
            for i, e in enumerate(source()):
                for malformed in ((), None, list(e.args), e.args[:-1], (*e.args, 0)):
                    rows = source()
                    rows[i].args = malformed
                    self.assertNotIn(positive, self.report(rows))
                for j in range(len(e.args)):
                    for invalid in (True, "NEVER", 2**31, -2):
                        rows = source()
                        rows[i].args = e.args[:j]+(invalid,)+e.args[j+1:]
                        self.assertNotIn(positive, self.report(rows))

    def test_mismatch_guard(self):
        for source, positive, changes in (
            (profile, "авто 1", [(2,0,2),(2,3,1),(3,2,2200),(3,3,0),(4,1,5),(5,0,Q),(5,1,2)]),
            (edit, "правок 1", [(0,1,B),(0,2,4),(1,2,2),(1,3,8),(2,5,0),(3,3,1),(3,5,B),(3,7,4)]),
            (pair, "переносов 1", [(0,1,B),(0,2,I),(0,5,17),(1,5,12),(2,1,2),(3,2,1)])):
            for i,j,value in changes:
                rows = source()
                args = rows[i].args
                rows[i].args = args[:j]+(value,)+args[j+1:]
                self.assertNotIn(positive, self.report(rows))
        self.assertNotIn("правок 1", self.report(edit()+pair()))

    def test_reversed_local_order_mixed_roles_links_and_runs(self):
        for field, value in (("link", 40), ("run","NEVER"),("role","X"),("n",22),("t",-2)):
            rows = edit()
            setattr(rows[1], field, value)
            self.assertNotIn("правок 1", self.report(rows))
        rows = profile()
        rows[4].n = 8
        self.assertNotIn("авто 1", self.report(rows))

    def test_superseded_profile_without_explicit_cut(self):
        for index, event in ((2, ev("H", 12, "h_base", 2)),
                             (2, ev("H", 12, "h_check", 2, 1, 1, 10, 1, 2000)),
                             (4, ev("C", 134, "c_wait", Q, 9, 1259, 1, 1444))):
            rows = profile()
            rows.insert(index, event)
            self.assertNotIn("авто 1", self.report(rows))

    def test_extra_corrupt_and_missing_inputs(self):
        rows = edit()
        self.assertNotIn("правок 1", self.report(rows+[box("C", 27, "e_reply", Q)]))
        self.assertIn("правок 1", self.report(rows+[box("C", 28, "e_reply", P)]))
        self.assertEqual("", self.report([None, SimpleNamespace(op="NEVER")]))
        self.assertNotIn("правок 1", self.report(rows+[SimpleNamespace(domain="chest", op="e_reply")]))

    def test_negative_host_message_alone_is_observable(self):
        text = self.report([box("H", 1, "e_host", Q, A, 2, 4, 3, 0, -1, -1),
                            box("H", 2, "t_host", P, A, B, 3, 6, 3, 4, 1)])
        self.assertIn("отказов H 1, непроверенных записей H 1", text)
        self.assertIn("цепочек отказов 0, неполных или спорных 2", text)

    def test_alerts_do_not_close_chains(self):
        rows = edit()+[box("C", 40, "blocked", A, Q, 24, 5),box("C", 41, "undo_failed",Q,A,1,0),
                       box("C", 42, "receipt_only", Q, 1, 2, 4, 14001)]
        text = self.report(rows)
        self.assertIn("приостановок 1", text)
        self.assertIn("возвратов 1", text)
        self.assertNotIn("правок 1", text)
        self.assertIn("C#40", text)
        self.report(rows+profile()+[ev("C",160,"c_auto",1,1),ev("C",161,"cut",1,0,0,0,P),
                                    ev("C",162,"c_auto","NEVER")])


if __name__ == "__main__":
    unittest.main()
