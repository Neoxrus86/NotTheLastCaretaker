"""Do not attach an earlier request or a replay to a different READY interval."""
import sys
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).parent))
try:
    from test_diag7_build_power import built
    from test_diag7_save_chest import profile, edit, pair
    from test_diag7_rounds import games, Game, finish, run
finally:
    sys.path.pop(0)


CASES = ((built, "по меткам 1"), (profile, "ручные 0, авто 1"),
         (edit, "согласованных правок 1"), (pair, "парных переносов 1"))


def add(game, rows):
    for e in rows:
        if e.role == game.role:
            game.add(f"{e.domain} {e.op} " + " ".join(str(v) for v in e.args))


def reconnect(h, c):
    for g in (h, c):
        g.resume(g is h)
        g.mark(2, 1)


def separated(case):
    h, c = games()
    branch = case()
    add(h, branch)
    reconnect(h, c)
    add(c, branch)
    return finish(h, c)


class OtherPairs(unittest.TestCase):
    def test_different_intervals(self):
        for case, caption in CASES:
            with self.subTest(domain=case.__name__):
                self.assertNotIn(caption, separated(case))

    def test_same_interval_before_or_after(self):
        for case, caption in CASES:
            for place in ("before", "after", "steady", "legacy"):
                with self.subTest(domain=case.__name__, when=place):
                    h, c = (Game("H", False), Game("C", False)) if place == "legacy" else games()
                    if place == "after":
                        reconnect(h, c)
                    for g in (h, c):
                        add(g, case())
                    if place == "before":
                        reconnect(h, c)
                    self.assertIn(caption, finish(h, c))

    def test_open_tail_does_not_supply_confirmation(self):
        for case, caption in CASES:
            with self.subTest(domain=case.__name__):
                h, c = games()
                for g in (h, c):
                    g.cut()
                    add(g, case())
                h.cut()
                self.assertNotIn(caption, run(h, c))
                c.cut()
                self.assertIn(caption, run(h, c))

    def test_legacy_without_ready_markers_and_damaged_markers(self):
        for case, caption in CASES:
            for legacy in (True, False):
                with self.subTest(domain=case.__name__, legacy=legacy):
                    h, c = Game("H", not legacy), Game("C", not legacy)
                    for g in (h, c):
                        g.resume(g is h)
                        if not legacy:
                            g.mark(2, 1) if g is h else g.mark(1, 2)
                        add(g, case())
                    self.assertNotIn(caption, finish(h, c))

    def test_pre_marker_replay_of_prior_build_offer_is_not_an_independent_registration(self):
        for role in ("H", "C"):
            h, c = games()
            a, b = (h, c) if role == "H" else (c, h)
            branch = built(role)
            add(a, [e for e in branch if e.op == "queue"])
            add(b, [e for e in branch if e.op == "offer_rx"])
            reconnect(h, c)
            for g in (h, c):
                add(g, [e for e in branch if e.op != "queue"])
            text = finish(h, c)
            self.assertIn("Принято квитанций", text)
            self.assertNotIn("по меткам 1", text)

    def test_profile_slot_and_delayed_chest_receipt_belong_to_their_own_round(self):
        h, c = games()
        h.add("save h_slot 1 10")
        c.add("chest receipt_only 472615932 1 1 1 20")
        reconnect(h, c)
        for g in (h, c):
            add(g, profile())
            add(g, edit())
        text = finish(h, c)
        self.assertNotIn("ручные 0, авто 1", text)
        self.assertNotIn("согласованных правок 1", text)

    def test_unrelated_receipt_cannot_hide_an_independent_success(self):
        h, c = games()
        c.add("chest receipt_only 99 1 1 1 20")
        c.add("build offer_rx 881 356782 3 1")
        reconnect(h, c)
        for g in (h, c):
            add(g, edit())
            add(g, built())
        text = finish(h, c)
        self.assertIn("по меткам 1", text)
        self.assertIn("согласованных правок 1", text)

    def test_partial_build_replay_same_number_and_reset(self):
        h, c = games()
        add(c, [e for e in built() if e.op == "offer_rx"])
        reconnect(h, c)
        for g in (h, c):
            add(g, built())
        text = finish(h, c)
        self.assertIn("Принято квитанций", text)
        self.assertNotIn("по меткам 1", text)


if __name__ == "__main__":
    unittest.main()
