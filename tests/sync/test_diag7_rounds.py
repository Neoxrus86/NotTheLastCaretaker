"""Synthetic diagnostics only. A common round authorizes checking a pair, never infers it."""
import sys
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).parent))
try:
    from test_diag7_cross import Journal, run, pair
finally:
    sys.path.pop(0)


JOINT = "18441051 18441062"
PAIRED = "обоих журналах — 1 из 1"
OUTPUT = "Полных пар квитанций — 1 из 1"


class Game(Journal):
    def __init__(self, role, marker=True):
        super().__init__(role)
        self.ms = 1
        self.add("session claim 0")
        self.add("session transition 0 1")
        self.add("session transition 1 2")
        self.add("session transition 2 3")
        if marker:
            self.mark()

    def add(self, op):
        self.ms += 1
        return self.event(op, self.ms)

    def mark(self, h=1, c=1, hint=JOINT):
        return self.add(f"session ready_pair {h} {c} {hint}")

    def cut(self, reason="period", skipped=0):
        self.ms += 1
        self.close(self.ms, reason, skipped)

    def resume(self, link=False, ready=True):
        if link:
            self.cut("link")
        self.add("session transition 3 4")
        if ready:
            self.add("session transition 4 3")

    def transfer(self, turn=1, receipt=81):
        side = 1 if self.role == "H" else 2
        item = f"11 {20 + side} {turn} {side}"
        n = self.add(f"cargo claim {item} 1 31 1 1")
        self.add(f"cargo motion {item} 2 0 0 4")
        for phase in ((1, 3, 5) if side == 1 else (2, 4)):
            self.add(f"recycle out_receipt {receipt} {41+side} 51 61 3 {phase} {int(phase in (3, 5))} 0")
        return n


def games():
    return Game("H"), Game("C")


def finish(h, c, flags=()):
    for j in (h, c):
        j.cut("stop")
    return run(h, c, flags=flags)


class Rounds(unittest.TestCase):
    def denied(self, text):
        self.assertNotIn(PAIRED, text)
        self.assertNotIn(OUTPUT, text)

    def confirmed(self, text):
        self.assertIn(PAIRED, text)
        self.assertIn(OUTPUT, text)

    def test_first_interval_and_legacy(self):
        h, c = games()
        for j in (h, c):
            j.transfer()
        self.confirmed(finish(h, c))
        self.confirmed(run(*pair(False)))
        self.denied(run(*pair(True)))
        h, c = Game("H", False), Game("C", False)
        for j in (h, c):
            j.resume()
            j.transfer()
        self.denied(finish(h, c))

    def test_rounds_on_one_or_both_links_and_reverse_file_order(self):
        for hlink, clink in ((True, False), (False, True), (True, True), (False, False)):
            h, c = games()
            for j, link in ((h, hlink), (c, clink)):
                j.resume(link)
                j.mark(2 if hlink else 1, 2 if clink or not hlink else 1)
                j.transfer()
            text = finish(c, h, ("--around", f"H#{len(h.data)-4}"))
            self.confirmed(text)
            self.assertIn("Совпавших отрезков READY", text)
            self.assertNotIn("только выбранная сторона", text)
            self.assertNotIn("без расшифровки", run(h, c, flags=("--minute", "H@01:52")))
            self.assertNotIn("C#", run(h, c, flags=("--minute", "H@01:52")))

    def test_disjoint_and_common_intervals(self):
        h, c = games()
        for j in (h, c):
            j.transfer()
        h.resume(True)
        h.mark(2, 1)
        h.transfer(2, 82)
        for j in (h, c):
            j.resume(j is c)
            j.mark(2, 2)
            j.transfer(3, 83)
        text = finish(h, c)
        self.assertIn("обоих журналах — 2 из 3", text)
        self.assertIn("Полных пар квитанций — 2 из 3", text)
        self.assertIn("окнами — 2", text)

    def test_different_intervals_never_match_by_time_or_numbers(self):
        h, c = games()
        h.transfer()
        for j in (h, c):
            j.resume(j is h)
            j.mark(2, 1)
        c.transfer()
        text = finish(h, c, ("--around", "H#8"))
        self.denied(text)
        self.assertIn("только выбранная сторона", text)
        self.assertIn("Подтверждений от хоста — 1 (3 ед.)", text)
        self.assertIn("Полная пара квитанций не установлена", run(h, c, flags=("--around", "H#10")))

    def test_pre_marker_repetition_taints_the_complete_key(self):
        for stage in ("early", "cleanup", "pending"):
            h, c = games()
            if stage == "early":
                h.transfer()
            for j in (h, c):
                j.resume(j is c)
                if j is h and stage == "cleanup":
                    h.transfer()
                j.mark(1, 2)
                n = j.transfer()
                j.cut()
            if stage == "pending":
                h.resume()
                h.mark(1, 3)
                h.transfer()
            text = run(h, c, flags=("--around", f"C#{n}"))
            self.denied(text)
            self.assertIn("только выбранная сторона", text)

    def test_indirect_reuse_of_hand_or_output(self):
        for old in ("cargo grip 11 21 1 0 2", "cargo priority 11 21 2 1 1",
                    "cargo rekey 17 21 2 11 1", "recycle in_ticket 11 21 42 1 61 0"):
            h, c = games()
            h.add(old)
            c.add("recycle out_wait 81 42 51 1")
            for j in (h, c):
                j.resume()
                j.mark(1, 2)
                j.transfer()
            self.denied(finish(h, c))

    def test_ambiguous_or_incomplete_witnesses(self):
        for bad in (None, "2 1 18441051", "2 1 0 2", "2 1 7 7", "2 1 3 4", "1 1 "+JOINT,
                    "1 2 "+JOINT, "0 1 "+JOINT, "1000000000 1 "+JOINT, "2 1 "+JOINT+" 1"):
            h, c = games()
            for j in (h, c):
                j.resume(j is h)
                if j is c:
                    j.mark(2, 1)
                elif bad:
                    j.add("session ready_pair "+bad)
                j.transfer()
            self.denied(finish(h, c))
        for mode in ("first_header", "order", "duplicate", "wrong_state", "wrong_link", "unknown"):
            h, c = games()
            if mode == "first_header":
                h.data[2] = h.data[2].replace(b"claim 0", b"claim 7")
            if mode == "order":
                h.mark(2, 1)
            for j in (h, c):
                j.resume(j is h, not (j is c and mode == "wrong_state"))
                j.mark(1, 2) if mode == "wrong_link" else j.mark(2, 1)
                j.transfer()
            if mode == "duplicate":
                c.mark(2, 1)
            if mode == "unknown":
                c.add("session unexpected 9")
            self.denied(finish(h, c))

    def test_decreasing_and_crossing_counters_or_changed_hints(self):
        for case in ("reverse", "crossing", "drift"):
            h, c = games()
            for j in (h, c):
                j.resume()
                j.mark(1, 2) if case == "crossing" and j is c else j.mark(2, 1)
                j.resume()
                j.mark(1 if case == "reverse" else 2, 2, "33 44" if case == "drift" else JOINT)
                j.transfer()
            self.denied(finish(h, c))
        h, c = games()
        c.data[6] = c.data[6].replace(JOINT.encode(), b"99 98")
        for j in (h, c):
            j.transfer()
        self.denied(finish(h, c))

    def test_unclosed_suffix_does_not_supply_evidence_or_cancel_an_intact_prefix(self):
        h, c = games()
        for j in (h, c):
            j.transfer()
        h.cut()
        self.denied(run(h, c))
        c.cut()
        for j in (h, c):
            j.resume()
            j.mark(2, 1)
            j.transfer(2, 82)
        text = run(h, c)
        self.assertIn("обоих журналах — 1 из 2", text)
        self.assertIn("Полных пар квитанций — 1 из 2", text)
        self.assertIn("конец запуска не записан", text)
        h.cut()
        self.assertIn("обоих журналах — 1 из 2", run(h, c))
        c.cut()
        self.assertIn("обоих журналах — 2 из 2", run(h, c))

    def test_damage_does_not_reenable_a_disabled_join(self):
        for issue in ("loss", "replay", "malformed", "extra", "limit", "old", "unsupported"):
            h, c = games()
            for j in (h, c):
                j.transfer()
            if issue == "limit":
                c.append("limit session skipped=1 metrics=0", c.ms)
            h.cut("stop")
            c.cut("stop", int(issue == "limit"))
            if issue == "loss":
                c.data.pop(5)
            if issue == "replay":
                c.data.insert(6, c.data[6])
            if issue == "malformed":
                c.data[6] = b"[Coop] diag7 truncated\n"
            if issue == "extra":
                c.data[6] = c.data[6].replace(b"ready_pair", b"unknown")
            if issue == "old":
                c.data[6] = c.data[6].replace(b"session ready_pair", b"xp future")
            if issue == "unsupported":
                c.data[1] = c.data[1].replace(b"701", b"702")
            self.denied(run(h, c))

    def test_crossed_local_hand_is_not_merged_in_minute_or_around(self):
        h, c = games()
        start = h.add("cargo claim 11 21 1 1 1 31 1 1")
        h.resume()
        h.mark(1, 2)
        end = h.add("cargo motion 11 21 1 1 2 0 0 4")
        text = finish(h, c, ("--around", f"H#{end}"))
        self.assertIn("Другие записи не присоединены", text)
        text = run(h, c, flags=("--minute", "H@01:52"))
        self.assertIn(f"H#{start} ", text)
        self.assertIn(f"H#{end} ", text)

    def test_menu_before_claim_then_guest_waits_twice(self):
        h, c = Journal(), Journal("C")
        for j in (h, c):
            # D.bind can run at preflight before prepare emits the version.
            j.data.pop()
            j.count = 0
            ops = ["session transition 0 4", "session transition 4 1",
                   "session version 701", "session claim 0", "session transition 1 2"]
            if j is c:
                ops.extend(("session transition 2 1", "session transition 1 2"))
            ops.extend(("session transition 2 3", "session ready_pair 1 1 " + JOINT))
            for n, op in enumerate(ops, 1):
                j.event(op, n)
            j.close(200)
        text = run(h, c)
        self.assertIn("окнами — 1", text)
        self.assertIn("H#8 и C#10", text)

    def test_ticket_and_confirmation_separated_by_same_link_pause(self):
        h, c = games()
        h.add("recycle in_ticket 11 21 42 1 61 0")
        for j in (h, c):
            j.resume()
            j.mark(1, 2)
        h.add("recycle in_buffer 11 21 42 1 61 1 7")
        h.add("recycle in_confirm 11 21 42 1 61")
        text = finish(h, c)
        self.assertNotIn("из них с записью о росте буфера — 1", text)
        self.assertIn("нет однозначной цепочки приёма", text)

    def test_closed_marker_never_proves_an_unclosed_action(self):
        h, c = games()
        for j in (h, c):
            j.cut()
            j.transfer()
        text = run(h, c)
        self.assertIn("окнами — 1", text)
        self.denied(text)

    def test_bounded_number_of_intervals(self):
        h, c = games()
        for j in (h, c):
            for i in range(2, 130):
                j.resume()
                j.mark(i, 1)
                if i % 8 == 0:
                    j.cut()
            j.transfer()
        self.denied(finish(h, c))


if __name__ == "__main__":
    unittest.main()
