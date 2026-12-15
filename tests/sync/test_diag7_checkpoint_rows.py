"""Profile acknowledgements by shared READY interval. Synthetic records only."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).parent))
try:
    from test_diag7_rounds import Game, games, run, finish
finally:
    sys.path.pop(0)


def checkpoint(h, c, attempt=1, slot=8, store=1, remote=None, repeat=False):
    tag = 18441050 + attempt
    remote = 18441050 + remote if remote else tag
    kind = 2 if slot == 10 else 1
    result = 1 if store in (1, 2) else 2
    if slot is not None:
        h.add(f"save h_slot {attempt} {slot}")
    h.add(f"save h_check {attempt} {kind} 1 53 1 3600")
    h.add(f"save h_send {attempt} {tag} 1 653")
    if repeat:
        h.add(f"save h_send {attempt} {tag} 2 2153")
    h.add(f"save h_reply {attempt} {tag} {result} {kind} {1+int(repeat)} 3000")
    c.add(f"save c_wait {remote} 653 1903 1 2777")
    c.add(f"save c_store {remote} {store} 615 2777 1903")
    c.add(f"save c_reply {remote} {result}")
    if repeat:
        c.add(f"save c_repeat {remote} 2153")


def resume(h, c):
    h.resume(True)
    c.resume()
    return h.mark(2, 1), c.mark(2, 1)


def entries(text):
    return [row for row in text.splitlines() if row.startswith("READY H#")]


class Checkpoints(unittest.TestCase):
    def test_same_number_twice_is_two_different_profile_checks(self):
        h, c = games()
        checkpoint(h, c)
        a, b = resume(h, c)
        checkpoint(h, c, 2)
        text = finish(h, c)
        first, last = entries(text)
        self.assertIn("ручные 2, авто 0", text)
        self.assertEqual(entries(run(c, h)), [first, last])
        self.assertIn("READY H#7 и C#7", first)
        self.assertIn("H#8 слот № 8", first)
        self.assertIn("C#9 профиль гостя записан и перечитан", first)
        self.assertIn("ответ C#10", first)
        self.assertIn("подтверждение H#11", first)
        self.assertIn(f"READY H#{a} и C#{b}", last)
        self.assertIn(f"H#{a+1} слот № 8", last)
        self.assertIn(f"ответ C#{b+3}", last)
        self.assertIn(f"подтверждение H#{a+4}", last)

    def test_other_slot_and_existing_profile_and_repeat(self):
        h, c = games()
        checkpoint(h, c, slot=0)
        resume(h, c)
        checkpoint(h, c, 2, 10, 2, repeat=True)
        one, two = entries(finish(h, c))
        self.assertIn("слот № 0", one)
        self.assertIn("слот AutoSave_0", two)
        self.assertIn("совпал с уже сохранённым", two)
        self.assertIn("повтор C#", two)
        self.assertNotIn("записан и перечитан", two)

    def test_cannot_borrow_a_missing_slot_or_turn_a_skip_into_a_success(self):
        h, c = games()
        checkpoint(h, c, slot=None)
        checkpoint(h, c, 2, 2, 8)
        checkpoint(h, c, 3, 9)
        text = finish(h, c)
        self.assertIn("ручные 2, авто 0", text)
        self.assertIn("С пропуском 1", text)
        line, = entries(text)
        self.assertIn("слот № 9", line)

    def test_crossed_guest_requests_and_missing_markers_are_never_confirmed(self):
        for mode in ("cross", "missing", "duplicate", "reverse"):
            h, c = games()
            checkpoint(h, c, remote=2 if mode == "cross" else 1)
            h.resume(True)
            c.resume()
            h.mark(2, 1)
            if mode != "missing":
                c.mark(2, 1)
            if mode == "duplicate":
                c.mark(2, 1)
            if mode == "reverse":
                c.data[6] = c.data[6].replace(b"ready_pair 1 1", b"ready_pair 3 1")
            checkpoint(h, c, 2, remote=1 if mode == "cross" else 2)
            text = finish(h, c)
            self.assertIn("ручные 0, авто 0", text)
            self.assertEqual(entries(text), [])

    def test_valid_number_cannot_replace_a_contradicted_slot(self):
        h, c = games()
        h.add("save h_slot 1 44")
        checkpoint(h, c)
        text = finish(h, c)
        self.assertIn("противоречивы", text)
        self.assertNotIn("ручные 1", text)
        self.assertEqual(entries(text), [])

    def test_unclosed_tail_keeps_only_earlier_positive_observations(self):
        h, c = games()
        checkpoint(h, c, slot=3)
        h.cut()
        c.cut()
        resume(h, c)
        checkpoint(h, c, 2, 7)
        c.cut()
        line, = entries(run(h, c))
        self.assertIn("слот № 3", line)
        self.assertNotIn("слот № 7", line)
        self.assertEqual(len(entries(finish(h, c))), 2)

    def test_no_joint_location_from_legacy_or_single_side_or_minute(self):
        for markers in (False, True):
            h, c = Game("H", markers), Game("C", markers)
            checkpoint(h, c)
            text = finish(h, c)
            self.assertEqual(len(entries(text)), int(markers))
            self.assertNotIn("READY H#", run(h, c, flags=("--minute", "H@01:52")))
            self.assertNotIn("READY H#", run(h))

    def test_first_and_last_two_are_bounded_and_omissions_are_visible(self):
        h, c = games()
        for k in range(1, 7):
            checkpoint(h, c, k, k)
        first, fifth, sixth = entries(finish(h, c))
        self.assertIn("слот № 1", first)
        self.assertIn("в списке — 3", first)
        self.assertIn("слот № 5", fifth)
        self.assertIn("слот № 6", sixth)

if __name__ == "__main__":
    unittest.main()
