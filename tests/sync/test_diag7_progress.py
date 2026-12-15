"""Автономные тесты сводки. Только синтетические записи diag7."""

from types import SimpleNamespace
import unittest


import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7.progress import summarize
finally:
    sys.path.pop(0)


def event(n, name, *args, role="H", t=0, link=1):
    domain, op = name.split(".")
    return SimpleNamespace(role=role, run="f00dd00d", link=link, n=n, t=t, domain=domain, op=op, args=args)


def report(*events):
    return "\n".join(summarize(events))


def boundary_rows(role="H", split=False):
    who = 1 if role == "H" else 2
    rows = [(0, "boundary", 1, 5, 1)]
    if split:
        rows.extend([
            (1700, "incoming", 9, 1, 3, 2, 0, 4, 2), (1800, "paired", who, 2, 4, 0),
            (3050, "incoming", 8, 1, 2, 2, 0, 4, 2),
            (8250, "attempt", 9, 1, 3, 0, 0, 0), (8250, "applied", 9, 1, 3, 0),
            (9600, "attempt", 8, 1, 2, 0, 0, 0), (9600, "applied", 8, 1, 0, 2),
        ])
    else:
        rows.extend([
            (120, "paired", who, 2, 4, 1), (240, "incoming", 7, 1, 5, 2, 0, 4, 2),
            (6800, "attempt", 7, 1, 5, 0, 0, 0), (6800, "applied", 7, 1, 2, 3),
        ])
    return [event(10*i, "xp."+op, *values, t=t, role=role, link=17) for i, (t, op, *values) in enumerate(rows, 1)]


class ProgressTest(unittest.TestCase):
    def test_balance_is_local_and_is_not_a_grant(self):
        h = event(9, "xp.balance", 4, 8, 95, 0, 8, 99, 0)
        c = event(9, "xp.balance", 4, 9, 12, 0, role="C")
        text = report(h, c)
        self.assertEqual(text, report(c, h))
        self.assertIn("хост — первый замер отрезка — уровень 8, опыт 95, запас 0", text)
        self.assertIn("Последний устойчивый замер — уровень 8, опыт 99, запас 0", text)
        self.assertIn("гость — первый замер отрезка — уровень 9, опыт 12, запас 0", text)
        self.assertEqual(text.count("Последний устойчивый"), 1)
        self.assertEqual(text.count("Более поздний замер не указан"), 1)
        self.assertIn("записаны с задержкой", text)
        self.assertIn("Общий опыт неизвестен", text)
        self.assertNotIn("зачислено", text)
        self.assertNotIn("проверенный переход", text)

    def test_balance_uses_only_last_complete_row_never_joins_segments(self):
        rows = (event(6, "xp.balance", 1, 49, 15999, 0, 50, 0, 1),
                event(10, "xp.balance", 7, 50, 0, 9, 50, 0, 3, link=2))
        text = report(*rows)
        self.assertNotIn("15999", text)
        self.assertIn("уровень 50, опыт 0, запас 9", text)
        self.assertIn("уровень 50, опыт 0, запас 3", text)
        again = report(*rows, event(18, "xp.balance", 12, 8, 100, 0, link=3))
        self.assertNotIn("уровень 50", again)
        self.assertNotIn("Последний устойчивый", again)
        self.assertNotIn("зачислено", again)
        self.assertIn("уровень 50, опыт 0, запас 1", report(rows[0]))

    def test_deferred_balance_preserves_warning_and_does_not_hide_uncertainty(self):
        rows = boundary_rows()
        rows.insert(3, event(35, "xp.balance", 3, 8, 95, 0, 8, 100, 0, link=17, t=1320))
        rows += [event(55, "xp.uncertain", 8, 1, 5, 1, 3, 5, link=17, t=7010),
                 event(56, "xp.halt", 9, link=17, t=7010),
                 event(58, "xp.balance", 53, 8, 95, 0, 8, 105, 0, link=17, t=8800)]
        text = report(*rows)
        self.assertIn("совпадений сумм при подключении 1", text)
        self.assertIn("зачислено по обмену 5", text)
        self.assertIn("опыт 105", text)
        self.assertIn("H#55", text)
        self.assertIn("не повторять вручную", text)
        self.assertIn("остановок обмена 1", text)
        self.assertNotIn("зачислено по обмену 10", text)
        rows[3].args = (100, 8, 95, 0)
        self.assertNotIn("совпадений сумм", report(*rows))

    def test_malformed_balance_never_creates_output(self):
        for fields in ((), (1, 8), (0, 8, 95, 0), (9, 8, 95, 0), (10, 8, 95, 0),
                       (1, 0, 3, 0), (1, 1001, 0, 0), (1, 1, -1, 0), (1, 1, 2**31, 0),
                       (1, 1, 0, -1), (1, 1, 0, True), (1, 1, 1.1, 0), (1, 1, 1, "name"),
                       (1, 8, 9, 0, 8, 9), (1, 8, 9, 0, 8, 8, 0), (1, 8, 9, 0, 7, 0, 0),
                       (1, 8, 9, 0, 1001, 0, 0), (1, 8, 9, 0, 9, 0, -1), (1, 8, 9, 0, 9, 0, 1, 2)):
            with self.subTest(fields=fields):
                self.assertEqual(report(event(9, "xp.balance", *fields)), "")

    def test_hand_signal_does_not_create_rewards(self):
        base = [event(1, "xp.hand_fx", 1), event(2, "xp.hand_fx", 2),
                event(3, "xp.hand_fx", 3), event(4, "xp.hand_fx", 0)]
        value = report(*base)
        self.assertIn("начал работы рук 1", value)
        self.assertIn("остановок сигнала рук 1", value)
        self.assertIn("пропусков наблюдения за руками 1", value)
        self.assertIn("не доказывает изготовление", value)
        self.assertNotIn("зачислено", value)
        after = report(*base, event(5, "xp.offer", 1, 1, 2, 3, 0, 2, 2, 0))
        self.assertIn("предложений за ручную работу 1", after)
        self.assertNotIn("зачислено", after)
        self.assertEqual(report(event(1, "xp.hand_fx", 0), event(2, "xp.hand_fx", 1, 2)), "")

    def test_empty_irrelevant_and_setup(self):
        self.assertEqual(summarize(()), [])
        self.assertEqual(summarize((
            event(1, "save.h_base", 1), event(2, "xp.paired", 1, 4, 5, 1),
            event(3, "quest.catalog", 35), event(4, "quest.observer", 1),
            event(5, "phone.linked", 1, 23456, 1, 2, 7, 0),
            event(6, "phone.reset", 1, 1, 0), event(7, "phone.future", 1),
        )), [])

    def test_reject_malformed_and_impossible_positives(self):
        rows = (
            event(1, "xp.applied", 1, 4, 8), event(2, "xp.applied", 2, 5, 10, 0),
            event(3, "xp.applied", 3, 2, -1, 5), event(4, "xp.applied", 4, 2, 2501, 0),
            event(5, "xp.applied", 5, 2, True, 0), event(6, "xp.applied", 6, 2, 1.5, 0),
            event(7, "xp.level", 3, 0, 1, 2, 9, 0, 0, 1), event(8, "xp.level", 1, 0, 19, 1, 0, 0, 0, 1),
            event(9, "phone.entry", 6, 1, 5, 0, 1, 1), event(10, "phone.entry", 6, 1, 5, 21, 1, 1, 1),
            event(11, "phone.ring_window", 1, 2, 1, 0, 3, 4, 1, 0),
            event(12, "phone.day_ack", 1, 1, 0), event(13, "phone.day_result", 1, -1, 37, 1),
            event(14, "quest.native", 2, 1, 0), event(15, "quest.native", 2, 1, 255, 6),
            event(16, "quest.step", 1, 3, 6), event(17, "quest.step", 2147483648, 3, 4),
            event(18, "xp.halt", 1, role="other"), event(19, "xp.halt", "name"),
        )
        self.assertEqual(summarize(rows), [])

    def test_xp_only_applied_counts_even_for_partial_cap_and_duplicate_row(self):
        grant = event(5, "xp.applied", 1, 4, 2, 5)
        text = report(
            event(1, "xp.offer", 1, 4, 12, 1, 0, 3, 5, 0),
            event(2, "xp.delta", 4, 7, 5, 1, 0),
            event(3, "xp.incoming", 1, 4, 12, 1, 0, 5, 3),
            event(4, "xp.attempt", 1, 4, 7, 5, 3, 1), grant, grant,
            event(6, "xp.receipt", 1, 4, 12, 1),
            event(7, "xp.covered", 2, 4, 8, 12, 5, 0),
            event(8, "xp.receipt", 2, 4, 8, 2),
            event(9, "xp.level", 3, 1, 8, 9, 999, 4, 5, 1),
        )
        self.assertIn("зачислено по обмену 7,", text)
        self.assertIn("из них в запас 5", text)
        self.assertIn("предложено напарнику очков 12", text)
        self.assertIn("уже покрытых предложений 1", text)
        self.assertIn("8→9", text)
        self.assertNotIn("зачислено по обмену 12", text)

    def test_uncertain_even_when_observed_delta_matches(self):
        text = report(
            event(3, "xp.attempt", 2, 6, 10, 0, 0, 0),
            event(4, "xp.uncertain", 2, 6, 10, 1, 3, 10),
            event(5, "xp.level", 3, 2, 7, 8, 990, 0, 0, 0),
            event(6, "xp.halt", 9), event(7, "xp.no_receipt", 3, 1, 70, 1),
            event(8, "xp.receipt", 4, 1, 20, 3),
        )
        self.assertIn("H#4", text)
        self.assertIn("не повторять вручную", text)
        self.assertIn("непроверенных переходов 1", text)
        self.assertIn("остановок обмена 1", text)
        self.assertIn("ожиданий квитанции 1", text)
        self.assertNotIn("7→8", text)
        self.assertNotIn("зачислено по обмену", text)

    def test_attempt_without_result_and_halt_after_payment(self):
        text = report(event(20, "xp.attempt", 3, 1, 1, 0, 2, 0),
                      event(21, "xp.skip", 4, 3, 99, 4), event(22, "xp.boundary", 2, 10, 1))
        self.assertIn("попыток выдачи 1", text)
        self.assertIn("риск переполнения", text)
        self.assertNotIn("зачислено по обмену", text)
        text = report(event(1, "xp.applied", 1, 0, 342, 0), event(2, "xp.interrupted", 1, 0, 342))
        self.assertIn("зачислено по обмену 342", text)
        self.assertIn("прерываний 1", text)

    def test_no_join_by_id_link_or_local_clock(self):
        host = (event(2, "xp.applied", 1, 1, 3, 0, t=99999), event(3, "xp.no_receipt", 1, 1, 3, 1, t=1))
        guest = (event(2, "xp.applied", 1, 1, 5, 0, role="C", t=99999),
                 event(3, "xp.skip", 2, 6, 5, 6, role="C", link=4))
        first = summarize(host + guest)
        self.assertEqual(first, summarize(guest + host))
        self.assertIn("хост — зачислено по обмену 3", first[0])
        self.assertIn("гость — зачислено по обмену 5", first[1])
        self.assertIn("H#3", first[2])
        self.assertIn("C#3", first[2])
        for e in guest:
            e.link, e.t = 555, 123456
        self.assertEqual(first, summarize((host[0], guest[0], guest[1], host[1])))

    def test_boundary_single_and_split_are_warnings_without_recounting(self):
        host = boundary_rows(split=True)
        guest = boundary_rows("C")
        guest.insert(3, guest[2])  # Повтор той же строки файла.
        host.insert(6, event(61, "xp.level", 3, 9, 49, 50, 15997, 0, 0, 1, t=8250, link=17))
        rows = host[:2] + guest + host[2:]
        text = report(*rows)
        self.assertEqual(text.count("совпадений сумм при подключении 1"), 2)
        self.assertEqual(text.count("зачислено по обмену 5"), 2)
        self.assertIn("из них в запас 3", text)
        self.assertIn("из них в запас 2", text)
        self.assertIn("49→50", text)
        self.assertIn("H#80", text)
        self.assertIn("C#50", text)
        self.assertIn("не доказывает повтор", text)
        self.assertIn("разных действий", text)
        self.assertEqual(text, report(*guest, *host))

    def test_boundary_requires_complete_chain(self):
        for split in (False, True):
            rows = boundary_rows(split=split)
            for i in range(len(rows)):
                with self.subTest(split=split, remove=i):
                    self.assertNotIn("совпадений сумм", report(*rows[:i], *rows[i+1:]))
        for op in ("uncertain", "skip", "covered", "interrupted", "receipt", "attempt"):
            rows = boundary_rows()
            rows[-1].op = op
            self.assertNotIn("совпадений сумм", report(*rows))
        for op in ("delta", "halt", "ambiguous", "offer", "paired", "boundary", "applied"):
            rows = boundary_rows()
            rows.insert(3, event(32, "xp."+op, 1, 99, 1, link=17, t=500))
            self.assertNotIn("совпадений сумм", report(*rows))

    def test_boundary_never_combines_roles_epochs_or_stale_chains(self):
        for index, field, value in (
            (0, "role", "C"), (1, "run", "other"), (2, "link", 99), (3, "role", "C"),
            (1, "t", 2001), (2, "t", 110), (2, "t", 4001), (3, "t", 5000),
            (3, "t", False), (4, "t", 12001), (4, "t", 6799),
        ):
            with self.subTest(index=index, field=field, value=value):
                rows = boundary_rows()
                setattr(rows[index], field, value)
                self.assertNotIn("совпадений сумм", report(*rows))

    def test_boundary_excludes_old_links_hands_partial_or_unrelated_grants(self):
        for index, fields in (
            (0, (1, 5, 2)), (0, (1, 5, 3)), (0, (1, -2, 1)), (0, (1, 4, 1)),
            (1, (2, 2, 4, 1)), (1, (1, 2, 4, 3)), (1, (1, 4, 2, 1)),
            (2, (7, 1, 5, 2, 0, 4, 1)), (2, (7, 1, 5, 2, 0, 3, 2)),
            (2, (7, 1, 5, 3, 0, 4, 2)), (2, (7, 1, 5, 2, 3, 4, 2)),
            (2, (7, 1, 6, 2, 0, 4, 2)), (2, (7, 6, 5, 2, 0, 4, 2)),
            (3, (7, 1, 5, 1, 3, 0)), (3, (7, 6, 5, 0, 0, 0)), (3, (8, 1, 5, 0, 0, 0)),
            (4, (7, 6, 2, 3)), (4, (7, 1, -1, 6)), (4, (7, 1, 1, 3)), (4, (7, 1, True, 4)),
        ):
            with self.subTest(index=index, fields=fields):
                rows = boundary_rows()
                rows[index].args = fields
                self.assertNotIn("совпадений сумм", report(*rows))
        for first in (9, 7):
            rows = boundary_rows(split=True)
            for i in (3, 6, 7):
                rows[i].args = (first, *rows[i].args[1:])
            self.assertNotIn("совпадений сумм", report(*rows))

    def test_boundary_does_not_hide_uncertainty_or_exceed_limits(self):
        rows = []
        for role in ("H", "C"):
            rows.extend(boundary_rows(role))
            rows.append(event(51, "xp.balance", 40, 8, 95, 0, 8, 100, 0, role=role))
            rows.extend([event(56, "xp.uncertain", 10, 1, 4, 1, 3, 4, role=role),
                         event(57, "quest.expired", 1, 123456789, 0, role=role),
                         event(58, "phone.day_cancel", 3, 123456789, 2, 1, 0, 0, role=role)])
        lines = summarize(tuple(rows))
        text = "\n".join(lines)
        self.assertEqual(len(lines), 8)
        self.assertEqual(text.count("#"), 3)
        self.assertIn("не повторять вручную", text)
        self.assertIn("не доказывает повтор", text)
        self.assertNotIn("123456789", text)

    def test_quest_ack_and_offer_do_not_imply_completion(self):
        text = report(
            event(1, "quest.wire", 1, 1, 123456, 0), event(2, "quest.wire", 2, 3, 123456, 0),
            event(3, "quest.invoke", 3, 123456, 0, 0), event(4, "quest.invoke", 3, 123456, 0, 2),
            event(5, "quest.native", 1, 123456, 0), event(6, "quest.expired", 3, 123456, 0),
        )
        self.assertIn("сообщений о завершении 1", text)
        self.assertIn("положительных ответов игры 1", text)
        self.assertIn("истёкших заявок 1", text)
        self.assertNotIn("отметок завершения", text)
        self.assertNotIn("местных шагов", text)
        self.assertNotIn("123456", text)

    def test_quest_state_is_separate_from_step_and_instant(self):
        text = report(event(1, "quest.state", 99, -1, 4), event(2, "quest.native", 2, 99, 0, 4),
                      event(3, "quest.step", 99, 1, 5), event(4, "quest.state", 87, 1, 6),
                      event(5, "quest.instant", 87), event(6, "quest.invoke", 3, 99, 0, 1))
        self.assertIn("отметок завершения 1", text)
        self.assertIn("местных шагов 1", text)
        self.assertIn("при опросе 1", text)
        self.assertIn("вызовов без подтверждения 1", text)
        self.assertNotIn("Опыт", text)
        self.assertNotIn("Телефон", text)

    def test_ring_samples_do_not_imply_hearing_or_progress(self):
        text = report(
            event(1, "phone.ring", 1, 1, 1, 7, 10, 0, 1, 2),
            event(2, "phone.ring_window", 1, 1, 1, 2000, 23, 18, 2, 10),
            event(3, "phone.ring", 1, 1, 4, 3, 10, 0, 1, 2, role="C"),
            event(4, "phone.ring_window", 1, 1, 2, 800, 7, 0, 0, -1, role="C"),
        )
        self.assertIn("местных сигналов 1", text)
        self.assertIn("отражённых сигналов 1", text)
        self.assertIn("активным звуком 18", text)
        self.assertIn("активным звуком 0", text)
        self.assertIn("C#4", text)
        self.assertIn("слышал ли игрок", text)
        self.assertNotIn("подтверждений записи", text)

    def test_daily_attempt_receipt_replay_never_becomes_extra_grant(self):
        text = report(
            event(1, "phone.day_entry", 40, 5, 1, 10, 1), event(2, "phone.day_ack", 40, 5, 3),
            event(1, "phone.day_attempt", 7, 5, 10, role="C"),
            event(2, "phone.day_result", 7, 5, 37, 1, role="C"),
            event(3, "phone.day_ack", 7, 5, 1, role="C"), event(4, "phone.day_ack", 7, 5, 2, role="C"),
            event(5, "phone.day_audit", 7, 5, 1, 1, 10, role="C"),
            event(6, "phone.day_audit", 7, 5, 0, 2, 10, role="C"),
        )
        self.assertIn("дневных записей у ответившего 1", text)
        self.assertIn("принято квитанций 1", text)
        self.assertIn("повторов квитанции 1", text)
        self.assertIn("подтверждений записи и остановки 1", text)
        self.assertIn("неудачных перепроверок 1", text)
        self.assertIn("C#6", text)

    def test_daily_stop_or_result_alone_is_not_confirmation(self):
        for code, ok in ((35, 0), (36, 1), (37, 0), (0, 0)):
            with self.subTest(code=code, ok=ok):
                text = report(event(3, "phone.day_result", 8, 4, code, ok), event(4, "phone.day_ack", 8, 4, 2))
                self.assertIn("неясных дневных исходов 1", text)
                self.assertNotIn("подтверждений записи и остановки", text)
                self.assertNotIn("принято квитанций", text)

    def test_ordinary_entry_and_late_check_distinguished(self):
        text = report(
            event(1, "phone.entry", 2, 1, 3, 5), event(2, "phone.entry", 4, 1, 3, 5, 7, 8),
            event(3, "phone.entry", 6, 1, 3, 5, 1, 1, 1), event(4, "phone.entry", 7, 1, 3, 5, 0, 2),
            event(5, "phone.entry", 6, 1, 4, 6, 1, 1, 0), event(6, "phone.entry", 8, 1, 5, 7, 0, 0),
        )
        self.assertIn("подтверждений копии фрагмента 1", text)
        self.assertIn("неясных исходов записи 1", text)
        self.assertIn("неудачных перепроверок 1", text)
        self.assertIn("H#4", text)

    def test_bounded_no_hashes_or_free_text(self):
        rows = tuple(event(i, op, *fields, role=r) for r in ("C", "H")
                     for i, (op, fields) in enumerate((
                         ("xp.halt", (5,)), ("quest.expired", (1, 123456789, 0)),
                         ("phone.day_cancel", (3, 123456789, 2, 1, 0, 0)),
                         ("phone.hidden", ()), ("phone.api_fail", (25,)),
                     ), 1))
        lines = summarize(rows)
        joined = "\n".join(lines)
        self.assertEqual(len(lines), 8)
        self.assertEqual(joined.count("#"), 3)
        for raw in ("123456789", "f00dd00d", "hidden", "api_fail"):
            self.assertNotIn(raw, joined)

    def test_only_wire_receipts_never_imply_delivery_or_an_answer(self):
        text = report(event(1, "xp.receipt", 8, 1, 2487, 1), event(2, "xp.receipt", 9, 1, 2487, 3),
                      event(3, "phone.day_ack", 33, 4, 1), event(4, "phone.day_ack", 33, 4, 2),
                      event(5, "phone.day_ack", 33, 4, 3))
        self.assertIn("квитанций о выдаче 1", text)
        self.assertIn("повторов квитанции 1", text)
        for phrase in ("зачислено", "2487", "записи и остановки", "у ответившего"):
            self.assertNotIn(phrase, text)

    def test_compact_prioritizes_results_and_uncertainty(self):
        text = report(
            event(1, "phone.ring", 1, 1, 1, 7, 1, 1, 1, 0),
            event(2, "phone.ring_window", 1, 1, 1, 1000, 12, 3, 2, 50),
            event(3, "phone.day_input", 1, 2, 5), event(4, "phone.audio_seen", 1, 1),
            event(5, "phone.day_ack", 2, 5, 1), event(6, "phone.day_ack", 2, 5, 2),
            event(7, "phone.day_ack", 3, 6, 3), event(8, "phone.day_entry", 3, 6, 1, 2, 1),
            event(9, "phone.day_result", 2, 5, 37, 1), event(10, "phone.day_result", 4, 7, 36, 0),
            event(11, "phone.day_audit", 2, 5, 0, 2, 2),
        )
        for phrase in ("опущено показателей", "активным звуком 3 из 12", "подтверждений записи и остановки 1",
                       "неясных дневных исходов 1", "неудачных перепроверок 1"):
            self.assertIn(phrase, text)

    def test_no_fake_audio_while_linking_and_no_synthetic_progress(self):
        text = report(event(1, "phone.linked", 1, 888888, 3, 0, 0, 1),
                      event(2, "phone.mirror_skip", 13, 2, 12, 17, 3, 3, 0),
                      event(3, "phone.entry_call", 1, 2), event(4, "phone.day_attempt", 1, 2, 8))
        self.assertIn("уже звонил при подключении 1", text)
        self.assertIn("нет питания", text)
        self.assertIn("попыток принять дневную запись 1", text)
        for phrase in ("888888", "активным звуком", "записи и остановки", "копии фрагмента"):
            self.assertNotIn(phrase, text)


if __name__ == "__main__":
    unittest.main()
