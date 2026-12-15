"""Synthetic, anonymous event sequences for the build and battery summary."""
import re
import unittest
from collections import namedtuple

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7.build_power import summarize
finally:
    sys.path.pop(0)

Event = namedtuple("Event", "role run link n t domain op args")
Named = namedtuple("Named", "role run link n t domain name args")


def ev(n, op, *args, role="H", link=4, run="test_run", domain="build"):
    return Event(role, run, link, n, 1000 * n, domain, op, args)


def built(role="H", key=2178371, other_link=17):
    origin = 1 if role == "H" else 2
    peer = "C" if role == "H" else "H"
    left = [
        ev(10, "native", 8, 1, 0, 356782, 0, 0, role=role),
        ev(11, "result", 8, 13, 639285, role=role),
        ev(12, "result", 8, 7, 639285, role=role),
        ev(13, "queue", key, 639285, 356782, origin, 1, 1, 0, role=role),
        ev(14, "offer_tx", key, 1, 3, 1, 0, role=role),
        ev(15, "offer_tx", key, 2, 3, 1, 1, role=role),
        ev(16, "ack_rx", key, 2, origin - 1, role=role),
    ]
    right = [
        ev(2, "offer_rx", key, 356782, 3, 2 - origin, role=peer, link=other_link),
        ev(3, "ack_tx", key, role=peer, link=other_link),
        ev(4, "registered", key, role=peer, link=other_link),
    ]
    return tuple(left + right if role == "H" else right + left)


class TestBuildPower(unittest.TestCase):
    def report(self, seq):
        rows = summarize(tuple(seq))
        self.assertIsInstance(rows, list)
        self.assertLessEqual(len(rows), 7)
        text = "\n".join(rows)
        self.assertNotRegex(text, r"[:;]|test_run|2178371|356782|639285|2147483647")
        self.assertLessEqual(len(re.findall(r"[HC]#[0-9]+", text)), 3)
        return text

    def test_directions_and_late_id(self):
        for role in "HC":
            text = self.report(built(role))
            self.assertIn("Результатов в игре 1, с отправкой 1", text)
            self.assertIn("повторных 1", text)
            self.assertIn("по меткам 1", text)
            self.assertIn("с квитанцией 1", text)
            self.assertNotIn("без отметки об успехе", text)
            self.assertIn(role + "#13", text)
            self.assertIn(role + "#16", text)
            self.assertIn(("C" if role == "H" else "H") + "#4", text)

    def test_registration_needs_both_events_in_role_order(self):
        a = list(built())
        for i in (3, 5, 6, 7, 9):
            text = self.report(a[:i] + a[i + 1:])
            self.assertNotIn("по меткам 1", text)
        for replacement in (
            a[7]._replace(args=(2178371, 109, 3, 1)),
            a[7]._replace(run="another"),
            a[7]._replace(link=15),
            a[7]._replace(domain="chest"),
        ):
            self.assertNotIn("по меткам 1", self.report(a[:7] + [replacement] + a[8:]))

    def test_ack_after_replay_not_a_new_registration(self):
        seq = built()[:-1] + (ev(5, "replay", 2178371, 1, role="C", link=17),)
        text = self.report(seq)
        self.assertIn("с квитанцией 1", text)
        self.assertIn("по меткам 0", text)

    def test_local_reset_and_retry(self):
        a = list(built())
        prefix = a[:5] + [ev(21, "reset", 0, 0, 1, 0)]
        late = a[6]._replace(n=23, link=5, args=(2178371, 1, 0))
        self.assertIn("с квитанцией 0", self.report(prefix + [late] + a[7:]))
        again = a[5]._replace(n=22, link=5)
        current = a[6]._replace(n=23, link=5)
        self.assertIn("по меткам 1", self.report(prefix + [again, current] + a[7:]))

    def test_duplicate_missing_or_conflicting_identity(self):
        for key in (0, 2178371):
            a = list(built(key=key))
            if key:
                a.insert(4, a[3]._replace(n=14))
            self.assertNotIn("по меткам 1", self.report(a))
        a = list(built())
        a[0] = a[0]._replace(args=(8, 1, 739285, 356782, 1, 1))
        self.assertIn("Результатов в игре 1, с отправкой 0", self.report(a))

    def test_seven_results_five_sends_and_missed_mount(self):
        h = []
        for i in range(1, 8):
            h.append(ev(i * 10, "native", i, 0, i, 77, 1, 1))
            if i <= 5:
                h += [ev(i * 10 + 1, "result", i, 6, i),
                      ev(i * 10 + 2, "queue", i + 100, i, 77, 1, 1, 0, 0),
                      ev(i * 10 + 3, "offer_tx", i + 100, 1, 3, 1, 0)]
        self.assertIn("Результатов в игре 7, с отправкой 5", self.report(h))
        self.assertIn("панелей", self.report(h))
        self.assertIn("H#60", self.report(h))
        text = self.report(h + [ev(71, "result", 7, 13, 7), ev(72, "result", 7, 1, 7)])
        self.assertIn("без отметки об успехе 1", text)
        self.assertNotIn("потеряны", text)

    def test_ignores_unknown_and_incomplete_data(self):
        self.assertEqual([], summarize(()))
        self.assertEqual("", self.report([
            ev(1, "queue", 1, 2), ev(2, "ack_rx", 1, 1, 1, domain="other"),
            ev(3, "unknown", 1), ev(4, "bat_compare", *([0] * 8), role="C"),
            ev(5, "queue", 1, 2, 3, 2, 1, 0, 0),
            ev(6, "native", 7, 2, 3, 4, 5, 6), ev(7, "source_debit", 1, 2),
        ]))
        self.assertEqual(self.report(built()), self.report(Named(*e) for e in built()))

    def test_battery_comparisons_ignore_rate_and_other_samples(self):
        seq = [
            ev(1, "bat_tx", 4, 0, 60000000, -910000),
            ev(2, "bat_compare", 4, 1, 59999000, 59999003, 59999003, 60000000, 910000, 0, role="C"),
            ev(3, "bat_compare", 5, 2, 59999999, 59000000, 59999999, 60000000, 2, -3, role="C"),
        ]
        first = self.report(seq[:2])
        self.assertIn("0,0003", first)
        result = self.report(seq)
        self.assertIn("99,9999", result)
        self.assertIn("подтверждённых коррекций 1", result)
        self.assertIn("расход устройств", result)
        self.assertNotRegex(result, r"ватт|кВт|910000")

    def test_capacity_missing_and_unverified(self):
        missing = -2147483647
        text = self.report([
            ev(1, "bat_capacity", 1, 59000000, 61000000, role="C"),
            ev(2, "bat_compare", 2, 3, missing, 1, missing, 3, missing, 0, role="C"),
        ])
        self.assertIn("Несовпадений ёмкости 1", text)
        self.assertIn("без подтверждения 1", text)
        self.assertNotIn("Наибольшая", text)

    def test_limits_and_explicit_failures(self):
        events = list(built())
        events += [
            ev(6, "ack_timeout", 56, 8, role="C"),
            ev(7, "body_reject", 56, 16, role="C"),
            ev(8, "reject", 56, 38, role="C"),
            ev(9, "rollback", 56, 1, role="C"),
            ev(10, "binding", 56, 1, 0, role="C"),
            ev(11, "bat_capacity", 1, 3, 4, role="C"),
            ev(12, "bat_compare", 4, 3, 10, 20, 20, 30, 0, 0, role="C"),
            ev(13, "source_debit", 2, 4, role="C"),
        ]
        text = self.report(events)
        self.assertIn("C#6", text)
        self.assertIn("C#12", text)
        self.assertIn("C#11", text)
        self.assertIn("Цена неизвестна", text)
        self.assertIn("крепления", text)

    def test_single_side_never_reports_zero_on_absent_peer(self):
        text = self.report(built()[:7])
        self.assertIn("Принято квитанций у H 1", text)
        self.assertIn("нужны записи партнёра", text)
        self.assertNotIn("у C 0", text)

    def test_failed_send_and_failed_origin_do_not_gain_an_ack(self):
        a = list(built())
        a[5] = a[5]._replace(args=(2178371, 2, 3, 0, 1))
        self.assertIn("с квитанцией 0", self.report(a))
        a[5] = a[5]._replace(args=(2178371, 2, 3, 1, 1))
        a[6] = a[6]._replace(args=(2178371, 1, 0))
        self.assertIn("с квитанцией 0", self.report(a))

    def test_generator_cache_does_not_imply_a_consumer_reading(self):
        text = self.report([ev(9, "gen_register", 72, 218), ev(10, "gen_first", 72, 8, 3)])
        self.assertIn("Регистраций генераторов", text)
        self.assertNotIn("коррекц", text)
        self.assertIn("нельзя определить расход", text)



MISSING = -2147483647


def reading(n=20, sample=1, role="H", link=4, demand=8000, delta=-125):
    return (
        ev(n, "load_read", sample, 1, 1, 2, demand * 10000, 1000000, 2000000, 0, role=role, link=link),
        ev(n + 1, "meter_read", sample, 59997500, 60000000, -456780, 1, 1, 88, role=role, link=link),
        ev(n + 2, "meter_value", sample, 6000, 6000, 998, delta, 1, role=role, link=link),
    )


class TestLocalMeters(unittest.TestCase):
    def report(self, *events):
        out = summarize(events)
        self.assertLessEqual(len(out), 12)
        text = "\n".join(out)
        self.assertNotRegex(text, r"[:;]|test_run|other_game|2178371|456780|2147483647|secret")
        self.assertLessEqual(len(re.findall(r"[HC]#[0-9]+", text)), 3)
        return text

    def test_demand_storage_screen_do_not_imply_matching_peers(self):
        h = reading(20, 2178371, "H")
        c = reading(610, 2178371, "C", link=19, demand=0, delta=0)
        text = self.report(*h, *c)
        self.assertIn("у H 8300 (замеров 1), у C 300 (замеров 1)", text)
        self.assertIn("у H 8000 / 100 / 200, у C 0 / 100 / 200", text)
        self.assertIn("5999,75 из 6000", text)
        self.assertIn("6000/6000 Вт·ч, 99,8 %, дельта -125 Вт", text)
        self.assertIn("дельта 0 Вт", text)
        self.assertIn("могли устареть", text)
        self.assertNotIn("совпад", text.lower())
        self.assertNotIn("у C", self.report(*h))
        self.assertEqual(text, self.report(*(Named(*e) for e in h+c)))

    def test_chain_requires_same_role_session_link_sample_and_adjacent_records(self):
        load, meter, value = reading()
        for i, item in enumerate((load, meter, value)):
            for key, bad in (("role", "C"), ("run", "other_game"), ("link", 16),
                             ("args", (44,) + item.args[1:]), ("n", 109), ("t", 5555555 if i != 2 else 0)):
                items = [load, meter, value]
                items[i] = item._replace(**{key: bad})
                text = self.report(*items)
                self.assertNotIn("дельта", text)
                self.assertIn("разрывов выборки", text)
            text = self.report(*[e for e in (load, meter, value) if e != item])
            self.assertNotIn("дельта", text)
            self.assertIn("разрывов выборки", text)
            text = self.report(load, meter, value, item)
            self.assertNotIn("дельта", text)
            self.assertIn("повторных номеров", text)

    def test_screen_status_is_local_and_no_numeric_fallback(self):
        load, meter, value = reading()
        for state, screens, why in ((0, 0, "без списка"), (2, 2, "несколько приборов"),
                                    (3, 0, "ошибок ссылок"), (4, 1, "текст не прочитан")):
            first = load._replace(args=load.args[:-1] + (16 if state == 3 else 0,))
            last = meter._replace(args=meter.args[:4] + (screens, state, 88 if screens == 1 else MISSING))
            text = self.report(first, last)
            self.assertIn(why, text)
            self.assertIn("5999,75", text)
            self.assertNotIn("дельта", self.report(first, last, value))
            self.assertNotIn("разрывов выборки", text)
        self.assertNotIn("дельта", self.report(load, meter, value._replace(args=value.args[:-1] + (7,))))

    def test_missing_value_and_mask_exclude_partial_totals(self):
        load, meter, value = reading()
        first = load._replace(args=(1, 1, 1, 2, MISSING, 1000000, 2000000, 9))
        second = meter._replace(args=(1, MISSING, MISSING, MISSING, 1, 1, 88))
        text = self.report(first, second, value)
        self.assertIn("у H нет / 100 / 200", text)
        self.assertIn("неполных замеров спроса", text)
        self.assertIn("нет данных батареи", text)
        self.assertNotIn("Сумма", text)
        self.assertNotIn("Запас батареи", text)
        self.assertIn("99,8 %", text)
        zero = load._replace(args=(1, 1, 1, 2, 0, 0, 0, 0))
        self.assertIn("у H 0 (замеров 1)", self.report(zero, meter, value))

    def test_repeat_counts_require_consecutive_samples_and_same_display_fields(self):
        original = reading(20, 3) + reading(40, 4)
        same = reading(60, 5)
        self.assertIn("подряд одинаковых 3", self.report(*original, *same))
        for last in (reading(60, 6), reading(60, 5, link=5), reading(60, 5, role="C"),
                     reading(60, 5, delta=12), reading(60, 5)[:2],
                     tuple(e._replace(run="other_game") for e in same),
                     (same[0], same[1]._replace(args=same[1].args[:-1] + (87,)), same[2])):
            self.assertNotIn("подряд одинаковых", self.report(*original, *last))

    def test_serial_holes_stay_local_and_do_not_imply_a_lost_peer(self):
        text = self.report(*reading(20, 1), *reading(60, 3))
        self.assertIn("разрывов нумерации H 1", text)
        self.assertIn("замеров 2", text)
        self.assertNotIn("разрывов нумерации", self.report(*reading(), *reading(60, 7, link=12)))
        self.assertNotIn("разрывов нумерации", self.report(*reading(), *reading(60, 9, role="C")))

    def test_conflicting_flags_cannot_turn_into_readings(self):
        load, meter, value = reading()
        report = self.report(load._replace(args=load.args[:-1] + (8,)), meter, value)
        self.assertNotIn("Запас батареи", report)
        self.assertNotIn("дельта", report)
        self.assertIn("разрывов выборки", report)

    def test_invalid_input_and_guard_events(self):
        row = reading()[0]
        for malformed in ((), ("secret",), (True,) + row.args[1:], (1, 33, 0, 0, 0, 0, 0, 0),
                          (1, 1, 1, 2, -1, 5000, 2000, 0), (1, 1, 1, 2, 0, 0, 0, 1)):
            self.assertIn("неверных записей", self.report(row._replace(args=malformed)))
        skipped = self.report(*(ev(i, "meter_guard", i) for i in range(1, 5)))
        for why in ("лимит списка", "нет баржи", "ошибок проверки", "нет модуля"):
            self.assertIn(why, skipped)

    def test_full_build_report_keeps_all_limits_and_meter_warnings(self):
        items = list(built())
        items.extend((ev(6, "ack_timeout", 56, 8, role="C"),
                      ev(9, "rollback", 56, 1, role="C"),
                      ev(11, "bat_capacity", 1, 3, 4, role="C"),
                      ev(12, "bat_compare", 4, 3, 10, 20, 20, 30, 0, 0, role="C"),
                      ev(13, "source_debit", 2, 4, role="C"),
                      ev(15, "meter_guard", 1, role="C"), *reading(role="C")))
        text = self.report(*items)
        for token in ("C#6", "C#12", "C#11", "Цена неизвестна", "лимит списка", "дельта -125 Вт"):
            self.assertIn(token, text)


if __name__ == "__main__":
    unittest.main()
