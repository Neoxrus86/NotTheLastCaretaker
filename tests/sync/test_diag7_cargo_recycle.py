"""Synthetic diagnostic records, no files or game required."""
from types import SimpleNamespace
import unittest

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7 import records, report, vocabulary
    from tools.diag7.cargo_recycle import _SCHEMA, summarize, trace
finally:
    sys.path.pop(0)


ID, HP, CP, MARK, ITEM, MACHINE, TICKET = range(173000001, 173000008)
H = (ID, HP, MARK)
C = (ID, CP, MARK)


def row(role, number, op, *args, domain="cargo", link=None, run="never-print-this", t=None):
    return SimpleNamespace(role=role, run=run, n=number, op=op, domain=domain,
                           link=link if link is not None else (10 if role == "H" else 23),
                           t=t if t is not None else number + (900000 if role == "H" else 0), args=args)


def material(role, number, stage, units=3, machine=MACHINE, pid=None, **kw):
    if pid is None:
        pid = HP if role == "H" else CP
    return row(role, number, "out_receipt", ID, pid, machine, ITEM, units, stage,
               int(stage in (3, 5)), 0, domain="recycle", **kw)


def receipts():
    return [material("H", 123, 1), material("H", 140, 3), material("H", 150, 5),
            material("C", 415, 2, pid=0), material("C", 420, 4)]


def toss():
    return [row("H", 1, "grip", *H, 0, 2), row("H", 2, "claim", *H, 1, 1, ITEM, 1, 1),
            row("H", 3, "release", *H, 0, 1, 0), row("H", 4, "grant", *H, 1, 1, 200),
            row("H", 5, "motion", *H, 1, 2, 0, 0, 4),
            row("C", 22, "claim", *C, 2, 1, ITEM, 1, 1),
            row("C", 23, "motion", *C, 2, 2, 0, 0, 6)]


def intake(mark=MARK):
    fields = ID, HP, MACHINE, mark, TICKET
    return [row("H", 12, "in_candidate", ID, HP, MACHINE, ITEM, 1, domain="recycle"),
            row("H", 13, "in_ticket", *fields, 0, domain="recycle"),
            row("H", 14, "in_buffer", *fields, 1, 7, domain="recycle"),
            row("H", 15, "in_confirm", *fields, domain="recycle")]


class CargoRecycleTests(unittest.TestCase):
    def report(self, events):
        lines = summarize(tuple(events))
        self.assertIsInstance(lines, list)
        self.assertLessEqual(len(lines), 10)
        text = "\n".join(lines)
        for secret in ("1730000", "never-print", "/Game/", "private", "0xdeadbeef"):
            self.assertNotIn(secret, text)
        return text

    def test_empty_and_irrelevant(self):
        rows = [row("C", 1, "unknown", *C), row("H", 2, "grip", *H, 0, 2, domain="recycle"),
                row("H", 3, "in_confirm", *H, 2, 3), material("H", 5, 5, machine=0)]
        self.assertEqual(summarize(()), [])
        self.assertEqual(self.report(rows), "")

    def test_malformed_fields_are_ignored(self):
        events = [None, {}, SimpleNamespace(), row("H", 2, "grip", *H),
                  row("H", 4, "grip", 0, HP, MARK, 0, 1),
                  row("H", 5, "grip", *H, True, 1), row("C", 2, "grant", *C, 1, -3, 0),
                  row("H", 6, "grip", *H, 0, 4), row("C", 33, "priority", *C, 0, 999),
                  row("H", 58, "grip", *H, 1, 1, link=-1), row("C", 47, "grip", *C, 1, 1, t=-1)]
        for attr, value in (("role", "C#private"), ("n", -5), ("n", "private"),
                            ("link", False), ("domain", []), ("op", []),
                            ("args", None), ("args", [*H, 0, 1]), ("run", []),
                            ("args", (1, 2, 3, 0, 2**31)), ("args", (1, 2, 3, 0, 2.0))):
            event = row("H", 99, "grip", *H, 0, 1)
            setattr(event, attr, value)
            events.append(event)
        self.assertEqual(self.report(events), "")

    def test_no_cross_role_clock_or_link_order(self):
        events = toss()
        text = self.report(events)
        self.assertEqual(text, self.report(events[5:] + events[:5]))
        self.assertIn("хоста 1", text)
        self.assertIn("после отпускания — 1", text)
        self.assertIn("обоих журналах — 1 из 1", text)
        self.assertIn("быстрых бросков — 1", text)
        self.assertIn("не доказывает", text)

    def test_dedup_and_first_motion_per_phase(self):
        events = toss()
        events.append(row("C", 24, "motion", *C, 2, 2, 1, 2, 3))
        self.assertEqual(self.report(events), self.report([e for e in events for _ in range(2)]))
        self.assertIn("обоих журналах — 1 из 1", self.report(events))

    def test_ambiguous_hands_and_partial_records(self):
        events = toss()
        for alternative in (
            events[:5], events[5:], events[:2] + events[3:5] + events[6:],
            events + [row("C", 24, "motion", ID, CP + 1, MARK, 2, 2, 0, 0, 6)],
            events + [row("C", 23, "motion", ID + 1, CP, MARK, 2, 2, 0, 0, 6)],
            events[:-1] + [row("C", 23, "motion", *C, 2, 2, 0, 0, 6, link=13)],
            events[:5] + [row("C", 22, "claim", *C, 2, 1, ITEM, 2, 1), events[6]],
            events[:5] + [row("C", 22, "claim", ID, CP, MARK + 1, 2, 1, ITEM, 1, 1), events[6]],
        ):
            text = self.report(alternative)
            self.assertNotIn("обоих журналах — 1", text)
            self.assertIn("нет однозначной пары", text)
        self.assertIn("H#2 C#22", self.report(events[:-1]))

    def test_same_type_different_marks(self):
        other = toss()
        for event in other:
            event.n += 30
            event.args = (*event.args[:2], MARK + 1, *event.args[3:])
        text = self.report(toss() + other)
        self.assertIn("хоста 2", text)
        self.assertIn("обоих журналах — 2 из 2", text)

    def test_release_without_receiver_is_not_loss(self):
        text = self.report(toss()[:5])
        self.assertIn("H#2", text)
        self.assertNotIn("потер", text)
        self.assertNotIn("C#", text)

    def test_passive_parent_distance_is_not_a_hand_or_a_weld_disagreement(self):
        def gap(n, phase, distance, ms, role="C", mark=0):
            return row(role, n, "parent_gap", ID, CP, mark, phase, distance, ms)
        far, near, ack = gap(41, 1, 108, 531), gap(44, 2, 9, 500), gap(48, 3, 1, 0)
        report = self.report((far, far, near, ack))
        self.assertIn("ранних расхождений с целью", report)
        self.assertIn("серий близких целей", report)
        self.assertIn("последующих подтверждений крепления", report)
        self.assertNotIn("расхождением на палубе", report)
        for item, cue in ((far, "10.8 см"), (near, "трижды рядом"), (ack, "отправлено подтверждение")):
            text = "\n".join(trace([item, *toss()], ("C", item.n)))
            self.assertIn(cue, text)
            self.assertNotIn("H#", text)
        for args in ((1, 79, 500), (2, 10, 600), (3, 0, 42), (2, 1, 239),
                     (1, 100, 901), (1, 80, 450, "H"), (1, 80, 450, "C", MARK)):
            self.assertEqual(self.report([gap(41, *args)]), "")
        self.assertEqual(self.report([far, gap(41, 1, 400, 550)]), "")

    def test_relative_weld_conflicts_keep_the_worst_measurement_once(self):
        conflict = row("C", 125, "weld_gap", ID, CP, 0, 3, 2, 601, 85, -1)
        smaller = row("H", 90, "weld_gap", *H, 2, 18, 8, 1700, 3)
        s = self.report([smaller, conflict, conflict])
        self.assertIn("C#125", s)
        self.assertIn("расхождения — 2,", s)
        self.assertIn("60.1 см, 8.5°, по высоте -0.1 см", s)
        self.assertIn("замер 2", s)
        self.assertNotIn("H#90", s)
        # Do not turn contradictory or impossible records into distances.
        self.assertEqual(self.report([conflict, row("C", 125, "weld_gap", ID, CP, 0, 3, 2, 602, 85, 0)]), "")
        for fields in [(0, 2, 20, 11, 0), (2, 2, 10, 11, 0), (1, 2, 8, 2, 0),
                       (1, 2, 9, 11, 0), (2, 2, 2, 9, 0), (3, 1, 9, 10, 0),
                       (3, 19, 9, 10, 0), (3, 2, 3601, 35, 0), (3, 2, 3600, 1801, 0),
                       (3, 2, 1050, 10, -951), (3, 2, 21, 10, 22), (3, 2, 9, True, 0)]:
            self.assertEqual(self.report([row("H", 2, "weld_gap", *H, *fields)]), "")

    def test_legacy_disagreement_and_receipt_timeout_are_distinct(self):
        note = row("C", 102, "notice", ID, CP, 0, 49, 5, 1, 0, 0)
        later = row("H", 114, "notice", ID, HP, 0, 47, 5, 1, 0, 0)
        old = self.report([later, note])
        self.assertIn("C#102 — уже существующее крепление", old)
        self.assertIn("H#114 — отправитель", old)
        rec = row("C", 101, "weld_gap", ID, CP, 0, 3, 2, 601, 85, 0)
        current = self.report([later, note, rec])
        self.assertNotIn("C#102", current)
        self.assertIn("C#101", current)
        self.assertIn("H#114", current)
        rec.time = note.time = "16:55:43.412"
        self.assertIn("60.1 см", "\n".join(trace([note, rec], ("C", "16:55:43"))))
        rec.link += 1
        self.assertIn("C#102", self.report([later, note, rec]))
        self.assertNotIn("60.1 см", "\n".join(trace([note, rec], ("C", "16:55:43"))))

    def test_weld_query_does_not_pick_a_later_hand_in_the_same_second(self):
        gap = row("C", 101, "weld_gap", ID, CP, 0, 3, 2, 601, 85, 0)
        note = row("C", 102, "notice", ID, CP, 0, 49, 5, 1, 0, 0)
        other = row("C", 103, "grip", *C, 0, 2)
        second = row("C", 104, "weld_gap", ID, CP, 0, 1, 5, 420, 0, 0)
        for event in (gap, note, other, second):
            event.time = "16:55:43.120"
        for data in ([gap, note, other], [gap, other], [gap, other, second]):
            self.assertIn("Уточните номер", "\n".join(trace(data, ("C", "16:55:43"))))
            exact = "\n".join(trace(data, ("C", 101)))
            self.assertIn("60.1 см", exact)
            self.assertNotIn("C#103", exact)
            self.assertNotIn("при создании", exact)
        marked = row("C", 102, "notice", *C, 49, 5, 1, 0, 0)
        self.assertIn("C#102", self.report([gap, marked]))

    def test_three_relevant_examples_max(self):
        events = [row("H", 1, "notice", *H, 27, 1, 1, ITEM, 1),
                  row("H", 2, "support", *H, 3, 2, 1), row("H", 3, "interrupted", *H),
                  row("H", 4, "deck", *H, 4, 3, 7), row("H", 5, "priority", *H, 223, 1),
                  row("C", 50, "delete", *C, 9, 0), row("C", 61, "map", ID, CP, 5, 0, 0, 1)]
        text = self.report(events)
        self.assertEqual(sum("#" in line for line in text.splitlines()), 3)
        self.assertIn("H#2", text)
        self.assertIn("C#50", text)
        self.assertIn("на палубе — 1", text)
        self.assertIn("приоритете хоста — 1", text)

    def test_deck_count_survives_the_example_limit(self):
        data = [row("H", 1, "support", *H, 3, 1, 2), row("C", 1, "delete", *C, 6, 8000),
                row("C", 3, "out_origin", MACHINE, 1, CP, ITEM, 3, 2, domain="recycle"),
                row("C", 8, "weld_gap", ID, CP, 0, 3, 2, 601, 85, 0),
                row("C", 9, "notice", ID, CP, 0, 49, 5, 1, 0, 0)]
        text = self.report(data)
        self.assertIn("Сверок с расхождением на палубе — 1", text)
        self.assertNotIn("C#8", text)
        self.assertIn("60.1 см", "\n".join(trace(data, ("C", 8))))

    def test_machine_receipts_deduplicate_and_handle_missing_peer(self):
        events = receipts()
        text = self.report(events + [material("H", 153, 5), material("C", 445, 4)])
        self.assertIn("1 (3 ед.)", text)
        self.assertIn("квитанций — 1 из 1", text)
        self.assertEqual(text, self.report(events[3:] + events[:3]))
        sparse = self.report(events[:3])
        self.assertIn("1 (3 ед.)", sparse)
        self.assertIn("квитанций — 0 из 1", sparse)
        self.assertIn("неполная", sparse)

    def test_no_aggregate_over_mixed_or_unassigned_outputs(self):
        events = receipts()
        for change in (material("H", 154, 5, machine=21), material("H", 154, 5, units=50),
                       material("C", 425, 4, units=50), material("C", 426, 4, pid=CP + 1),
                       material("H", 154, 5, link=7), material("H", 154, 5, machine=0)):
            text = self.report(events + [change])
            self.assertIn("0 (0 ед.)", text)
            self.assertIn("квитанций — 0 из 1", text)
        text = self.report(events + [material("C", 425, 4, units=50)])
        self.assertIn("H#123 C#425", text)
        self.assertIn("количество", text)
        self.assertEqual(text, self.report(events[3:] + [material("C", 425, 4, units=50)] + events[:3]))

    def test_different_runs_or_inverted_own_order(self):
        events = receipts()
        for event in events[3:]:
            event.run = "other"
        self.assertIn("квитанций — 0 из 2", self.report(events))
        events = receipts()
        events[1].n, events[2].n = 150, 140
        self.assertIn("квитанций — 0 из 1", self.report(events))

    def test_feed_is_separate_from_output_and_removal(self):
        events = intake() + receipts() + [row("C", 511, "delete", *C, 3, 0),
                                          row("C", 512, "delete", *C, 5, 3000)]
        text = self.report(events)
        self.assertIn("на входе — 1", text)
        self.assertIn("о росте буфера — 1", text)
        self.assertIn("1 (3 ед.)", text)
        self.assertNotIn("7 ед.", text)
        self.assertIn("повторных проверок — 1", text)
        self.assertNotIn("удалён", text)

    def test_negative_receipts_and_feed(self):
        events = intake()
        events[2].link += 1
        events.extend([material("H", 50, 6), row("C", 1, "delete", *C, 6, 8000),
                       row("C", 3, "out_origin", MACHINE, 1, CP, ITEM, 3, 2, domain="recycle")])
        text = self.report(events)
        self.assertIn("о росте буфера — 0", text)
        self.assertIn("местная выдача", text)
        self.assertIn("без подтверждения", text)
        self.assertIn("отмен — 1", text)

    def test_large_replay(self):
        text = self.report(row("C", i, "out_receipt", ID, CP, MACHINE, ITEM, 3, 4, 0, 0,
                               domain="recycle") for i in range(1, 30001))
        self.assertIn("квитанций — 0 из 1", text)

    def test_ambiguous_intake_tickets(self):
        events = intake() + [row("H", 16, "in_ticket", ID + 1, HP, MACHINE, MARK, TICKET, 1,
                                domain="recycle")]
        text = self.report(events)
        self.assertIn("о росте буфера — 0", text)
        self.assertIn("нет однозначной цепочки", text)

    def test_preboot_and_disputed_grip(self):
        events = [row("H", 12, "early", 0, HP, ITEM, 1, 1), row("C", 21, "intake", *C, 2)]
        text = self.report(events)
        self.assertIn("до готовности — 1", text)
        self.assertIn("при спорном захвате — 1", text)

    def test_mid_hand_and_cutoff(self):
        text = self.report([toss()[1], row("H", 3, "grant", *H, 0, 1, 200)])
        self.assertIn("ответов в руке — 1", text)
        self.assertIn("Команда отпускания в журнале не зафиксирована", text)
        self.assertNotIn("потер", text)

    def test_retracted_ticket(self):
        events = intake() + [row("H", 16, "in_lost", ID, HP, MACHINE, MARK, TICKET, 8, 1, 1,
                                 domain="recycle")]
        text = self.report(events)
        self.assertIn("о росте буфера — 0", text)
        self.assertEqual(sum("#" in line for line in text.splitlines()), 1)
        self.assertIn("H#16", text)


class TraceTests(unittest.TestCase):
    def trail(self, events, focus=("H", 2)):
        lines = trace(tuple(events), focus)
        self.assertIsInstance(lines, list)
        self.assertLessEqual(len(lines), 5)
        text = "\n".join(lines)
        for raw in ("1730000", "never-print", "private", "/Game/", "0xdeadbeef", "потерян"):
            self.assertNotIn(raw, text)
        return text

    def test_deck_comparison_is_not_a_held_action(self):
        initial = row("C", 20, "weld_gap", ID, CP, 0, 1, 2, 9, 10, -9)
        s = self.trail([initial] + toss(), ("C", 20))
        self.assertIn("вне допуска положение (0.9 см", s)
        self.assertIn("без метки руки", s)
        self.assertNotIn("H#", s)
        for kind in (1, 2, 3):
            held = row("C", 26, "weld_gap", *C, kind, 2, 9, 10, -9)
            t = self.trail(toss() + [held], ("C", 26))
            self.assertIn("после отпускания", t)
            self.assertIn("1.0°", t)
            self.assertIn("H#2", t)

    def test_vocabulary(self):
        for group in ("cargo", "recycle", "cable"):
            self.assertEqual(set(_SCHEMA[group]), vocabulary.OPERATIONS[group])

    def test_summary_map_buffer_and_retries(self):
        events = [row("C", 7, "map", ID, CP, 2, ITEM, 1, 1),
                  row("H", 8, "map", ID, HP, 1, ITEM, 1, 1),
                  row("H", 9, "mapped", ID, HP, 1),
                  row("H", 10, "mapped", ID, HP, 2),
                  row("H", 11, "resample", *H),
                  row("C", 12, "buffer", *C, 1, 96),
                  row("C", 13, "buffer", *C, 2, 95),
                  row("C", 14, "rekey", *C, CP, MARK + 15),
                  row("H", 15, "endplay", *H, 0, 3, ITEM, 1, 0)]
        text = "\n".join(summarize(events))
        for part in ("публикаций — 1", "созданных копий — 1", "ответов на публикацию — 1",
                     "запросов свежей позы — 1", "с ожиданием движения — 1",
                     "смен привязки — 1", "отметок выбытия — 1"):
            self.assertIn(part, text)
        self.assertNotIn("1730000", text)

    def test_cable_length_window_is_neutral_and_host_only(self):
        closed = row("H", 7, "length_closed", HP, 1, domain="cable")
        same = row("C", 8, "length", 10, CP, 1, 14, 20, 11, 20, 14, domain="cable")
        text = "\n".join(summarize([closed, closed]))
        self.assertIn("закончил ждать запрос на коррекцию длины (1)", text)
        self.assertIn("восстановления длины — 0", text)
        self.assertNotIn("Гость измерил", text)
        self.assertNotIn("не удалось", text)
        self.assertNotIn(str(HP), text)
        text = "\n".join(summarize([closed, same]))
        self.assertIn("Гость измерил прежнюю длину без коррекции (1)", text)
        self.assertNotIn("не удалось", text)
        for role, args in (("C", (CP, 1)), ("H", (0, 1)), ("H", (HP, 0)), ("H", (HP, 1000000000)),
                           ("H", (HP,)), ("H", (HP, 1, 2))):
            bad = row(role, 2, "length_closed", *args, domain="cable")
            self.assertEqual(summarize([bad]), [])
            self.assertEqual(report.description(bad), "неизвестное событие")
        for role, code in (("H", 7), ("C", 9)):
            fail = row(role, 9, "length_fail", code, HP, 1, domain="cable")
            self.assertIn("не удалось", "\n".join(summarize([closed, fail])))

    def test_cable_uses_readback_not_offer(self):
        events = [row("C", 10, "length", 7, CP, 3, 23, 20, 21, 20, 21, domain="cable"),
                  row("H", 20, "pair", 2, HP, 12, 13, 20, 10, 0, 0, domain="cable"),
                  row("H", 21, "finish", 2, HP, CP, 0, 1, 0, 0, domain="cable")]
        text = "\n".join(summarize(events))
        self.assertIn("длины — 0", text)
        self.assertIn("снятия — 0", text)
        events.extend([row("C", 11, "length", 8, CP, 3, 23, 20, 21, 20, 21, domain="cable"),
                       row("H", 22, "finish", 7, HP, CP, 0, 1, 0, 0, domain="cable"),
                       row("H", 23, "length_fail", 4, 0, 0, domain="cable"),
                       row("C", 12, "pair", 18, CP, 1, 1, 0, 0, 0, 0, domain="cable")])
        text = "\n".join(summarize(events))
        for token in ("длины — 1", "снятия — 1", "H#23", "C#12"):
            self.assertIn(token, text)
        self.assertEqual(self.trail(events), "")

    def test_ignored_fields_and_zero_id_refusal(self):
        bad = [row("H", 2, "motion", *H, 2, 2, 3, 1, 8), row("C", 2, "buffer", *C, 2, 97),
               row("C", 3, "resample", *C), row("H", 4, "mapped", ID, HP, 10),
               row("H", 5, "map", ID, 0, 1, ITEM, 2, 1),
               row("H", 6, "length", 8, CP, 3, 23, 20, 21, 20, 21, domain="cable"),
               row("C", 7, "finish", 8, HP, CP, 0, 1, 0, 0, domain="cable"),
               row("H", 8, "out_birth", MACHINE, 1, HP, ITEM, 2, 2, 1, domain="recycle")]
        self.assertEqual(summarize(bad), [])
        self.assertEqual(self.trail(bad), "")
        denied = [row("H", 9, "notice", 0, 0, 0, 5, 11, 1, 0, 0),
                  row("C", 9, "i7_refusal", 1, 0, 0, domain="recycle")]
        text = self.trail(denied, ("H", 9))
        self.assertIn("H#9 нет постоянного номера", text)
        self.assertNotIn("C#", text)
        self.assertIn("C#9 команда отклонена", self.trail(denied, ("C", 9)))
        self.assertIn("C#9", "\n".join(summarize(denied)))

    def test_crossed_times_partial_and_zero(self):
        events = toss()
        for e in events:
            e.time = "23:59:59.999" if e.role == "H" else "09:10:12.765"
        text = self.trail(events, ("H", "00:00:00"))
        self.assertIn("H#3 отпускание до ответа", text)
        self.assertIn("C#23 распознан быстрый бросок", text)
        self.assertEqual(text, self.trail(events[5:] + events[:5]))
        self.assertEqual(self.trail(events, ("H", "00:00:15")), "")
        self.assertEqual(self.trail(events, ("H", 31)), "")
        self.assertEqual(self.trail(events, ("H", "private")), "")
        self.assertEqual(self.trail([], ("H", 5)), "")
        text = self.trail(events[:3])
        self.assertIn("H#3", text)
        self.assertIn("нет подтверждения заявки", text)
        self.assertNotIn("C#", text)

    def test_same_item_type_two_hands_and_same_second(self):
        first, second = toss(), toss()
        for e in second:
            e.n += 20
            e.args = (*(x + 100 for x in e.args[:3]), *e.args[3:])
        for e in first + second:
            e.time = "12:34:56.999"
        both = first + second
        self.assertIn("уточните", self.trail(both, ("H", "12:34:56")).lower())
        text = self.trail(both, ("H", 22))
        self.assertIn("C#43", text)
        self.assertIn("H#22", text)
        self.assertNotIn("C#23", text)
        self.assertNotIn("H#2 ", text)
        self.assertIn("--around", self.trail([first[0], second[0]], ("H", 11)))

    def test_no_peer_on_conflict_or_reconnect(self):
        events = toss()
        for others in (
            [row("C", 24, "motion", ID, CP + 1, MARK, 2, 2, 0, 0, 2)],
            [row("C", 24, "claim", ID, CP, MARK, 2, 1, ITEM, 2, 1)],
            [row("C", 24, "motion", *C, 2, 2, 0, 0, 2, link=24)],
            [row("C", 24, "notice", *C, 27, 1, 1, ITEM, 1)],
            [row("H", 10, "transition", 2, 3, domain="session", link=11)],
        ):
            text = self.trail(events + others)
            self.assertNotIn("C#", text)
        for e in events[5:]:
            e.run = "other"
        self.assertNotIn("C#", self.trail(events))

    def test_map_chain_and_replay_do_not_count_new_hands(self):
        events = toss()
        for e in events:
            e.n += 10
        events = [row("H", 1, "map", ID, HP, 1, ITEM, 1, 1), row("H", 2, "mapped", ID, HP, 2)] + events
        trail = self.trail(events)
        self.assertIn("H#2 публикация подтверждена", trail)
        self.assertIn("C#32", trail)
        self.assertEqual(trail, self.trail([x for e in events for x in (e, e)]))
        self.assertNotIn("C#", self.trail(events + [row("H", 40, "claim", ID, HP, MARK + 1, 1, 1, ITEM, 1, 1)]))

    def test_contested_feed_does_not_claim_any_output(self):
        events = toss()[:2] + [row("H", 3, "grant", *H, 0, 1, 55),
                              row("H", 4, "motion", *H, 1, 1, 0, 1, 0)] + intake()
        events.extend([row("H", 16, "intake", *H, 1), row("H", 17, "delete", ID, HP, 0, 1, 0),
                       row("C", 20, "claim", *C, 2, 1, ITEM, 1, 1),
                       row("C", 21, "intake", *C, 2), row("C", 22, "delete", *C, 3, 0),
                       row("C", 23, "release", *C, 2, 0, 0), row("C", 24, "delete", *C, 5, 3000)])
        text = self.trail(events + receipts(), ("C", 24))
        for mark in ("C#24 повторная проверка", "H#12 проверка входа", "H#15 вход подтверждён", "C#21"):
            self.assertIn(mark, text)
        for mark in ("H#17", "H#150", "C#420", "зачислено", "удалён"):
            self.assertNotIn(mark, text)
        text = self.trail(intake(), ("H", 12))
        self.assertIn("H#15", text)
        self.assertNotIn("C#", text)

    @staticmethod
    def dispute():
        guest_mark = MARK + 75
        h = ID, HP, MACHINE, MARK, TICKET
        return [
            row("H", 1, "grip", *H, 0, 2),
            row("H", 2, "claim", *H, 1, 1, ITEM, 1, 1),
            row("H", 3, "priority", ID, HP, guest_mark, MARK, 1),
            row("H", 4, "grant", *H, 0, 1, 40),
            row("H", 5, "motion", *H, 1, 1, 1, 1, 0),
            row("H", 6, "in_candidate", ID, HP, MACHINE, ITEM, 1, domain="recycle"),
            row("H", 7, "in_ticket", *h, 1, domain="recycle"),
            row("H", 8, "endplay", *H, 0, 3, ITEM, 1, 1),
            row("H", 9, "in_buffer", *h, 1, 3, domain="recycle"),
            row("H", 10, "in_confirm", *h, domain="recycle"),
            row("H", 11, "intake", *H, 1),
            row("H", 12, "delete", ID, HP, 0, 1, 0, t=900011),
            row("C", 20, "grip", ID, CP, guest_mark, 0, 2),
            row("C", 21, "claim", ID, CP, guest_mark, 1, 1, ITEM, 1, 1),
            row("C", 22, "priority", *C, guest_mark, 4),
            row("C", 23, "claim", *C, 2, 1, ITEM, 1, 1),
            row("C", 24, "intake", *C, 2),
            row("C", 25, "delete", *C, 3, 0),
            row("C", 26, "release", *C, 2, 0, 0),
            row("C", 27, "delete", *C, 5, 1500, t=1525),
            row("C", 28, "delete", ID, CP, 0, 7, 0, t=1525),
            row("C", 29, "endplay", ID, CP, 0, 0, 1, ITEM, 0, 0, t=1525),
        ]

    def test_unmarked_results_are_separate_from_marked_turn(self):
        rows = self.dispute()
        summary = "\n".join(summarize(rows))
        self.assertIn("приоритете хоста — 2", summary)
        self.assertIn("одну пару захватов", summary)
        for focus in (("H", 9), ("C", 27)):
            text = self.trail(rows, focus)
            self.assertEqual(text, self.trail(rows[12:] + rows[:12], focus))
            self.assertEqual(text, self.trail([e for e in rows for _ in range(2)], focus))
            marked, note = text.split("Отдельно, без метки захвата")
            for token in ("H#12", "C#28", "C#29"):
                self.assertNotIn(token, marked)
                self.assertIn(token, note)
            self.assertNotIn("→", note)
            self.assertIn("при наличии предмета", note)
            self.assertNotIn("зачислено", text)
        for focus in (("H", 12), ("C", 28), ("C", 29)):
            self.assertNotIn("Отдельно", self.trail(rows, focus))

    def test_no_unmarked_result_when_identity_or_local_context_changes(self):
        for n, index, value in ((3, 2, MARK), (21, 5, ITEM + 9), (22, 3, MARK + 1),
                                (12, 1, HP + 9), (25, 3, 4), (27, 3, 6), (28, 3, 8),
                                (29, 3, 1), (29, 4, 3), (29, 5, ITEM + 9)):
            rows = self.dispute()
            e = next(r for r in rows if r.n == n)
            e.args = (*e.args[:index], value, *e.args[index+1:])
            self.assertNotIn("Отдельно", self.trail(rows, ("H", 9)))
            if n in (3, 21, 22):
                self.assertNotIn("одну пару захватов", "\n".join(summarize(rows)))
        for n, field, value in ((12, "n", 13), (12, "t", 900012), (28, "link", 99),
                                (29, "n", 31), (29, "t", 1550), (29, "run", "different")):
            rows = self.dispute()
            setattr(next(r for r in rows if r.n == n), field, value)
            self.assertNotIn("Отдельно", self.trail(rows, ("H", 9)))

    def test_no_unmarked_result_for_missing_or_duplicate_witness(self):
        rows = self.dispute()
        for n in (1, 2, 3, 4, 7, 8, 10, 11, 12, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29):
            partial = [e for e in rows if e.n != n]
            self.assertNotIn("Отдельно", self.trail(partial, ("H", 9)))
        for other in (row("H", 40, "delete", ID, HP, 0, 1, 0),
                      row("C", 40, "transition", 2, 3, domain="session", link=24),
                      row("C", 41, "claim", ID + 10, CP, MARK + 30, 2, 1, ITEM, 1, 1),
                      row("H", 42, "grip", ID + 10, HP + 1, MARK + 75, 0, 2),
                      row("C", 43, "notice", *C, 58, 1, 1, ITEM, 1)):
            self.assertNotIn("Отдельно", self.trail(rows + [other], ("H", 9)))

    def test_receipt_uses_unique_machine_and_complete_pair(self):
        events = receipts()
        text = self.trail(events, ("H", 140))
        self.assertIn("C#420", text)
        self.assertIn("не указывает конкретный вход", text)
        for others in ([material("C", 423, 4, machine=16)], [material("C", 425, 4, link=11)]):
            self.assertNotIn("C#", self.trail(events + others, ("H", 140)))
        self.assertNotIn("C#", self.trail(events[:4], ("H", 140)))

    def test_cli_passes_peer_only_for_compatible_journals(self):
        def journal(role, rows, run="70cc2b19", version=701):
            j = records.Journal()
            content = ["open start", f"event session version {version}"]
            content += ["event cargo " + e.op + " " + " ".join(map(str, e.args)) for e in rows]
            content += [f"window stop span=100 events={len(rows)+1} skipped=0 invalid=0 failed=0"]
            for n, body in enumerate(content, 1):
                line = (f"[01:12:23.012] [Coop] diag7 v=1 role={role} run={run} link=1 "
                        f"n={n} t={10*(n-1)} {body}")
                j.record(line, len(line))
            return j.finish()
        events = toss()
        h, c = journal("H", events[:5]), journal("C", events[5:])
        self.assertTrue(report.paired([h, c]))
        for selector in (("--at", "H@01:12:23"), ("--around", "H#3")):
            result, ok = report.render([h, c], report.selector(*selector))
            self.assertTrue(ok)
            self.assertIn("C#4 распознан быстрый бросок", result)
            self.assertNotIn("1730000", result)
        text, _ = report.render([h, journal("C", events[5:], run="71cc2b19")], ("H", 3))
        self.assertIn("H#3 захват", text)
        self.assertNotIn("C#4 распознан", text)
        text, _ = report.render([journal("H", events[:5], version=1234)], ("H", 3))
        self.assertNotIn("H#3 захват", text)


if __name__ == "__main__":
    unittest.main()
