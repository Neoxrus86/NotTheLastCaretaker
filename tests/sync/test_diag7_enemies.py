"""No game or log files are needed for these tests."""
from collections import namedtuple
import re
import unittest

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools.diag7.enemies import summarize
finally:
    sys.path.pop(0)


Event = namedtuple("Event", "role run link n t domain op args time")
Metric = namedtuple("Metric", "count total low high", defaults=(None, None))


def event(role, n, op, *args, link=1):
    return Event(role, "private-run", link, n, 920000+n, "night", op, args, "private-clock")


def stats(**fields):
    return {("night", key): value if isinstance(value, Metric) else Metric(1, value)
            for key, value in fields.items()}


class NightReport(unittest.TestCase):
    def output(self, events=(), **metrics):
        text = summarize(tuple(events), metrics)
        self.assertIsInstance(text, list)
        self.assertLessEqual(len(text), 7)
        value = "\n".join(text)
        self.assertNotRegex(value, r"[:;]|private|987654321|765432198")
        self.assertLessEqual(len(re.findall(r"[HC]#\d+", value)), 3)
        return value

    def test_host_gap_reference_does_not_describe_guest_summary_peak(self):
        missing = event("H", 595, "scope", 8, 10, 5, -1, 100, 3, 2, 1)
        stats_c = stats(gap_cm=Metric(13, 2176, 2, 1143))
        text = self.output([missing], C=stats_c)
        self.assertIn("(H#595). Наибольшее", text)
        self.assertIn("до поправки — 1143 см.", text)
        self.assertNotIn("1143 см (H#", text)

    def test_silent_on_unrelated_streams(self):
        other = event("H", 1, "lamp", 2, 1, 0)._replace(domain="avatar")
        unknown = event("H", 2, "private-name", 987654321)
        self.assertEqual(self.output((other, unknown), C={("avatar", "lamp"): Metric(1, 2)}), "")

    def test_verified_three_point_series_bounded_and_not_added_to_totals(self):
        data = (event("C", 1, "offset_sum", 310, 300, 8, 7, 1, 3, 1300, 2),
                event("C", 2, "offset_run", 1, 10, 2, 1, 1010, 525, 90, 130),
                event("C", 3, "offset_run", 1, 20, 2, 1, 1440, 691, -105, 1))
        value = self.output(data)
        self.assertIn("8/300", value)
        self.assertIn("Серий из трёх крупных ошибок в 10 м у C 2", value)
        self.assertIn("с ростом на 90 см или больше 1", value)
        self.assertNotIn("8/300", self.output(data[1:]))
        self.assertIn("Серий из трёх", self.output(data[1:]))

    def test_malformed_series_never_prove_proximity(self):
        for args in ((999, 490, 90, 136), (1801, 480, 90, 136), (1050, 1001, 0, 1),
                     (1100, 0, 0, 8), (1100, 500, 0, 15), (1050, 0, 1300, 136),
                     (1100, 0, 0, 0), (1100, 701, 100, 168)):
            value = self.output((event("C", 1, "offset_run", 1, 2, 3, 4, *args),))
            self.assertIn("некорректные события 1", value)
            self.assertNotIn("Серий из трёх", value)

    def test_lamp_totals_are_not_capped_or_added_to_examples(self):
        data = tuple(event(role, i, "lamp", side, 1, 2)
                     for role, side in (("H", 2), ("C", 1)) for i in range(1, 11))
        value = self.output(data, C=stats(lamp_on_peer=Metric(12, 0, 0, 0), lamp=26),
                            H=stats(lamp_on_peer=Metric(12, 12, 1, 1), lamp=26))
        self.assertIn("по сводкам — C подготовил 12, H применил 12", value)
        self.assertIn("По отдельным записям C 10, H 10", value)
        old = self.output(data, C=stats(lamp=26), H=stats(lamp=26))
        self.assertIn("C подготовил 10, H применил 10", old)
        self.assertIn("Число записей ограничено", old)
        self.assertNotIn("по сводкам", old)

    def test_lamp_mixed_directions_and_missing_summary(self):
        value = self.output(C=stats(lamp_on_peer=Metric(17, 5, 0, 1)),
                            H=stats(lamp_on_peer=Metric(22, 9, 0, 1)))
        self.assertIn("C подготовил 12, H применил 9", value)
        self.assertNotIn("отдельным записям", value)
        single = self.output((event("C", 1, "lamp", 1, 1, 2),),
                             H=stats(lamp_on_peer=Metric(3, 3, 1, 1)))
        self.assertIn("C подготовил н/д, H применил 3", single)
        self.assertIn("По отдельным записям C 1, H н/д", single)

    def test_lamp_zero_is_not_a_missing_summary(self):
        value = self.output(C=stats(lamp_on_peer=Metric(7, 7, 1, 1)),
                            H=stats(lamp_on_peer=Metric(6, 6, 1, 1)))
        self.assertIn("C подготовил 0, H применил 6", value)
        self.assertEqual(self.output(C=stats(lamp_on_peer=Metric(7, 7, 1, 1)),
                                     H=stats(lamp_on_peer=Metric(4, 0, 0, 0))), "")

    def test_lamp_rejects_non_binary_summaries(self):
        for bad in (Metric(2, 1), Metric(3, 4, 0, 1), Metric(3, -1, 0, 0),
                    Metric(3, 1, 0, 0), Metric(4, 4, 0, 1), Metric(2, 1, 0, 3),
                    Metric(2, True, 0, 1), Metric(0, 0, 0, 0)):
            self.assertEqual(self.output(H=stats(lamp_on_peer=bad)), "")

    def test_lamp_unfinished_window_keeps_the_sources_separate(self):
        events = tuple(event("C", i, "lamp", 1, 1, 2) for i in (1, 2, 3))
        value = self.output(events, C=stats(lamp_on_peer=Metric(2, 0, 0, 0)))
        self.assertIn("C подготовил 2, H применил н/д", value)
        self.assertIn("По отдельным записям C 3, H н/д", value)

    def test_lamp_excludes_opposite_sources_and_never_pairs_links(self):
        data = (event("H", 1, "lamp", 1, 1, 2),
                event("H", 2, "lamp", 2, 1, 2, link=7),
                event("H", 3, "lamp", 2, 7, 1, link=7),
                event("C", 101, "lamp", 2, 1, 2, link=3),
                event("C", 102, "lamp", 1, 1, 2, link=3),
                event("C", 103, "lamp", 1, 2, 1, link=3),
                event("C", 104, "lamp", 1, 1, 2, link=3))
        value = self.output(data)
        self.assertIn("C подготовил 2, H применил 1", value)
        self.assertIn("сбоев или истечений на H 1", value)
        self.assertIn("H#3", value)

    def test_geometry_requires_adjacent_local_focus(self):
        a = event("H", 41, "focus", 987654321, 1, 30, 765432198, 8, 498, 780, 4)
        b = event("H", 42, "scope", 987654321, 30, 765432198, -1, 10, 1, 4, 0)
        value = self.output((a,b))
        self.assertIn("H 1/1, C н/д", value)
        self.assertIn("В конусе H 1", value)
        self.assertIn("преграды не проверялись", value)
        for different in (b._replace(link=2), b._replace(n=45), b._replace(run="second"),
                          b._replace(args=(9,) + b.args[1:]),
                          b._replace(args=(987654321, 28) + b.args[2:]),
                          b._replace(args=(987654321, 30, 5) + b.args[3:])):
            self.assertNotIn("В конусе", self.output((a, different)))

    def test_focus_excludes_host_fallback_and_local_only(self):
        value = self.output((
            event("H", 1, "focus", 4, 1, 5, 10, 4, 1501, 400, 4),
            event("H", 2, "scope", 4, 5, 10, -1, 0, 0, 4, 1),
            event("C", 1, "focus", 8, 2, 6, 0, 0, -1, 125, 16),
            event("C", 2, "focus", 8, 2, 7, 12, 5, 1500, 500, 4),
            event("C", 3, "focus", 8, 2, 8, 12, 5, 300, 420, 14)))
        self.assertIn("H н/д, C 1/2", value)
        self.assertIn("только местная у C", value)
        self.assertNotIn("В конусе", value)

    def test_repeated_scope_counts_observations_only(self):
        value = self.output((
            event("H", 3, "scope", 8, 10, 5, -1, 100, 3, 2, 1),
            event("C", 7, "scope", 8, 10, 5, 30, 72, 5, 1, 6),
            event("C", 8, "scope", 8, 11, 6, 15, 62, 2, 1, 8)),
            C=stats(gap_cm=Metric(3, 150, 15, 105)))
        self.assertIn("H 3/100, C 7/134", value)
        self.assertIn("105 см", value)

    def test_death_not_inferred_from_pause_defer_or_local_notice(self):
        value = self.output((
            event("H", 11, "life", 4, 12, 5, 7, 15, 5230, 15),
            event("H", 12, "life", 4, 16, 5, 7, 14, 0, 10),
            event("C", 28, "life", 6, 22, 5, 7, 12, 18, 0),
            event("C", 29, "life", 6, 23, 5, 7, 16, 3, 0),
            event("C", 30, "life", 6, 24, 5, 7, 17, 4, 0)))
        self.assertNotIn("о гибели", value)
        self.assertNotIn("отметки гибели", value)
        self.assertIn("разрывы по отметкам H 1", value)
        self.assertIn("H предложил повторно 1", value)
        self.assertIn("C восстановил из истории 0", value)
        self.assertIn("H#11", value)

    def test_metrics_do_not_add_sides_or_repeat_events(self):
        value = self.output((event("H", 5, "life", 3, 22, 19, 3, 11, 1, 0),
                             event("C", 4, "life", 9, 22, 19, 3, 11, 0, 0)),
                            H=stats(death=128, resume=2), C=stats(death=123, removed=118, lost=2, resume=1))
        self.assertIn("H отправил 128, C принял 123", value)
        self.assertIn("о снятии 118, о потере 2", value)
        self.assertIn("H предложил повторно 2", value)
        self.assertIn("C восстановил из истории 1", value)

    def test_only_stage_five_confirms_absence(self):
        data = tuple(event("H", i, "claim", 7, 15, 9, kind, stage, 0, 30)
                     for i, (kind,stage) in enumerate(((2,2),(2,4),(1,5),(2,6),(2,8),(1,3)),1))
        data += (event("C", 1, "claim", 8, 16, 9, 2, 1, 0, 0),
                 event("C", 2, "damage", 8, 17, 0, 400, 3, 1, 0),
                 event("C", 3, "damage", 8, 17, 9, 0, 0, 3, 115))
        value = self.output(data)
        self.assertIn("после контакта 0, после действия игрока 1", value)
        self.assertIn("C связал урон с гибелью в записях 1", value)
        self.assertIn("Отказов H 3", value)

    def test_guest_alone_never_proves_host_action(self):
        value = self.output((event("C", 3, "claim", 9, 12, 7, 2, 1, 0, 0),))
        self.assertIn("Заявки в записях C 1", value)
        self.assertNotIn("H подтвердил", value)

    def test_metrics_only_and_missing_data(self):
        value = self.output(H=stats(offer=91, bound=83, death=42, claim=2, diag_guard=1, suppressed=48))
        self.assertIn("H 83, C н/д", value)
        self.assertIn("H отправил 42, C принял н/д", value)
        self.assertIn("H отложил 2", value)
        self.assertIn("Пропуски по лимиту датчика 48, ошибки датчика 1", value)
        self.assertNotIn("подтвердил отсутствие", value)

    def test_suppressed_attempts_have_a_separate_budget_per_role(self):
        value = self.output(H=stats(suppressed=6, cut_life=2, cut_focus=4),
                            C=stats(suppressed=16, cut_gap=3, cut_lamp=5, cut_damage=7, cut_claim=1))
        self.assertIn("Пропуски по лимиту датчика 22, ошибки датчика 0", value)
        self.assertIn("H — наблюдение 4, состояние 2", value)
        self.assertIn("C — пауза 3, фонарь 5, урон 7, заявка 1", value)
        mixed = self.output(H=stats(suppressed=5), C=stats(suppressed=2, cut_lamp=7))
        self.assertNotIn("фонарь 7", mixed)
        self.assertIn("разбивка неполна", mixed)
        mixed = self.output(H=stats(suppressed=5, cut_focus=1), C=stats(suppressed=2, cut_lamp=2))
        self.assertNotIn("наблюдение 1", mixed)
        self.assertIn("C — фонарь 2", mixed)
        self.assertNotIn("фонарь 25", self.output(H=stats(cut_lamp=25)))

    def test_missing_or_contradictory_lamp_total_is_not_zero(self):
        for part in (stats(cut_lamp=7), stats(cut_lamp=7, suppressed=2),
                     stats(cut_lamp=7, suppressed=0), stats(cut_lamp=7, suppressed=Metric(1, 0, 0, 0))):
            for host in ({}, stats(diag_guard=1), stats(suppressed=3, cut_life=3)):
                value = self.output(H=host, C=part)
                self.assertIn("точная сумма неизвестна", value)
                self.assertIn("C — разбивка неполна", value)
                self.assertNotIn("фонарь 7", value)
                if ("night", "cut_life") in host:
                    self.assertIn("H — состояние 3", value)
        self.assertNotIn("неизвестна", self.output(C=stats(suppressed=5)))

    def test_complete_summary_precedes_an_individual_run(self):
        items = (event("C", 1, "offset_sum", 60, 0, 0, 0, 0, 0, 0, 0),
                 event("C", 2, "offset_run", 1, 10, 2, 1, 1000, 0, 120, 177))
        for other in ({}, {"H": stats(offer=4, death=1, resume=1, claim=1), "C": stats(gap_cm=Metric(1, 920, 920, 920))}):
            value = self.output(items, **other)
            self.assertIn("В полученных сводках", value)
            self.assertIn("нет пригодных пар", value)
            self.assertIn("у C 1", value)
            self.assertIn("за пределы", value)

    def test_malformed_known_events_not_printed_or_counted(self):
        value = self.output((event("H", 1, "focus", 987654321),
                             event("H", 2, "scope", 1, 2, 4, -1, 19, 29, 1, 1),
                             event("H", 3, "claim", 1, 2, 0, 2, 5, 0, 0),
                             event("C", 4, "lamp", 1, 1, 1),
                             event("C", 5, "damage", 1, 3, 7, 0, 0, 3, 116)))
        self.assertIn("некорректные события 5", value)
        self.assertNotIn("подтвердил", value)

    def test_all_groups_remain_bounded(self):
        data = (event("H", 1, "lamp", 2, 1, 2),
                event("H", 2, "focus", 8, 1, 50, 19, 1, 188, 973, 4),
                event("H", 3, "scope", 8, 50, 19, -1, 8, 3, 4, 0),
                event("H", 4, "life", 8, 51, 19, 1, 15, 5500, 7),
                event("H", 5, "life", 8, 51, 19, 1, 11, 2, 0),
                event("H", 6, "claim", 8, 52, 12, 2, 5, 0, 45))
        value = self.output(data)
        self.assertEqual(len(value.splitlines()), 7)
        self.assertIn("H#4", value)
        self.assertIn("H#6", value)

    def test_focus_gap_is_not_a_distance_to_the_nearest_local_copy(self):
        a = event("C", 19, "focus", 9, 2, 81, 47, 9, 512, 534, 4)
        b = event("C", 20, "scope", 9, 81, 47, 1016, 8, 0, 0, 48)
        output = self.output((a, b))
        self.assertIn("ошибка привязанной копии свыше 7,2 м у 1/1", output)
        self.assertIn("ближайшая была другой в 1 из 1", output.lower())
        self.assertIn("C#20", output)
        other = b._replace(args=b.args[:-1] + (47,))
        self.assertIn("другой в 0 из 1", self.output((a, other)))
        unknown = b._replace(args=b.args[:-1] + (0,))
        self.assertIn("Ближайшая местная не определена", self.output((a, unknown)))

    def test_unmatched_or_unsupported_focus_is_excluded(self):
        a = event("C", 11, "focus", 5, 2, 18, 7, 8, 1000, 505, 4)
        b = event("C", 12, "scope", 5, 18, 7, 721, 3, 0, 0, 6)
        for issue in (b._replace(n=19), b._replace(link=5), b._replace(run="second"),
                      b._replace(args=(9,) + b.args[1:]), b._replace(args=(5,17) + b.args[2:]),
                      b._replace(args=(5,18,4) + b.args[3:]),
                      b._replace(args=(5,18,7,720) + b.args[4:])):
            self.assertNotIn("ошибка привязанной", self.output((a, issue)))
        for issue in (a._replace(args=a.args[:-1]+(14,)),
                      a._replace(args=a.args[:5]+(1001,505,4)),
                      a._replace(args=a.args[:4]+(0,600,505,4))):
            self.assertNotIn("ошибка привязанной", self.output((issue, b)))

    def test_full_windows_replace_overlapping_focus_counts(self):
        data = (event("C", 10, "focus", 8, 2, 18, 4, 5, 530, 440, 4),
                event("C", 11, "scope", 8, 18, 4, 876, 12, 0, 0, 7),
                event("C", 50, "offset_sum", 102, 91, 2, 1, 0, 1, 1021, 1),
                event("C", 70, "offset_sum", 114, 90, 1, 0, 1, 0, 982, 0))
        output = self.output(data)
        self.assertIn("ошибка привязанной копии свыше 7,2 м у 3/181", output)
        self.assertIn("Обе позиции в 10 м у 1", output)
        self.assertIn("ближайшая местная другая у 1", output)
        self.assertNotIn("4/182", output)

    def test_impossible_summary_does_not_contribute(self):
        output = self.output((event("H", 1, "offset_sum", 12, 11, 4, 3, 1, 1, 950, 2),
                              event("C", 3, "offset_sum", 12, 11, 4, 3, 1, 4, 950, 2),
                              event("C", 4, "offset_sum", 12, 11, 4, 6, 1, 1, 950, 2)))
        self.assertIn("некорректные события 3", output)
        self.assertNotIn("ошибка привязанной", output)

    def test_seven_lines_with_an_extra_position_warning(self):
        data = (event("H", 1, "lamp", 2, 1, 2),
                event("H", 2, "life", 8, 51, 19, 1, 15, 5500, 7),
                event("H", 3, "life", 8, 51, 19, 1, 11, 2, 0),
                event("H", 4, "claim", 8, 52, 12, 2, 5, 0, 45),
                event("C", 9, "focus", 9, 2, 51, 15, 2, 495, 420, 4),
                event("C", 10, "scope", 9, 51, 15, 776, 7, 1, 0, 4))
        output = self.output(data)
        self.assertIn("Ошибка копии свыше 7,2 м у 1/1", output)
        self.assertIn("другой в 1 из 1", output)

    def test_empty_window_never_erases_a_previous_individual_warning(self):
        data = (event("C", 1, "offset_sum", 100, 0, 0, 0, 0, 0, 0, 0),)
        self.assertIn("нет пригодных пар", self.output(data))
        data += (event("C", 9, "focus", 9, 2, 51, 15, 2, 495, 420, 4),
                 event("C", 10, "scope", 9, 51, 15, 776, 7, 1, 0, 4))
        self.assertIn("7,2 м у 1/1", self.output(data))


    def test_guest_step_partitions(self):
        values = stats(step_trial=Metric(11, 10, 0, 1), step_back=Metric(6, 1, 0, 1),
                       step_kept=Metric(4, 4, 1, 1), step_other=Metric(1, 0, 0, 0),
                       step_repeat=Metric(9, 4, 0, 1), step_alone=Metric(2, 1, 0, 1),
                       step_skip=Metric(3, 2, 0, 1))
        text = self.output(C=values)
        for expected in ("у начала шага 6/11", "у расчётной точки 4/11", "10/11",
                         "без новой записи мода 1/2", "с повторной записью 4/9",
                         "Исключено замеров C 3", "до чтения 2"):
            self.assertIn(expected, text)
        self.assertEqual(self.output(H=values), "")
        for key in ("step_alone", "step_back", "step_trial", "step_kept", "step_other", "step_repeat"):
            partial = values.copy()
            del partial["night", key]
            text = self.output(C=partial, H=values)
            self.assertIn("Доля возвратов неизвестна", text)
            self.assertNotIn("6/11", text)

    def test_step_validation(self):
        values = stats(step_trial=Metric(2, 2, 1, 1), step_kept=Metric(2, 1, 0, 1),
                       step_repeat=Metric(2, 1, 0, 1))
        self.assertIn("у начала шага 0/2", self.output(C=values))
        for key, bad in (("step_trial", Metric(2, 1, 0, 1)),
                         ("step_repeat", Metric(2, 2, 1, 1)),
                         ("step_kept", Metric(2, 3, 1, 1)),
                         ("step_other", Metric(1, 0, 0, 1)),
                         ("step_skip", Metric(0, 0, 0, 0)),
                         ("step_back", Metric(1, True, 1, 1)),
                         ("step_trial", Metric(1, 1))):
            self.assertIn("Доля возвратов неизвестна", self.output(C={**values, ("night", key): bad}))

    def test_skips_and_older_recorders(self):
        text = self.output(C=stats(step_skip=Metric(8, 1, 0, 1)))
        self.assertIn("Исключено замеров C 8", text)
        self.assertNotIn("у начала", text)
        self.assertNotIn("шаг", self.output(C=stats(death=7, removed=4)))
        self.assertEqual(self.output(C=stats()), "")
        self.assertEqual(self.output(), "")

    def test_steps_with_all_lines(self):
        data = (event("C", 1, "lamp", 1, 1, 0),
                event("C", 2, "focus", 9, 2, 51, 15, 2, 495, 420, 4),
                event("C", 3, "scope", 9, 51, 15, 776, 7, 1, 0, 4))
        text = self.output(data, C=stats(death=3, removed=2, pause=1, claim=1,
                                          step_trial=Metric(1, 1, 1, 1),
                                          step_back=Metric(1, 0, 0, 0),
                                          step_repeat=Metric(1, 0, 0, 0)))
        self.assertIn("у начала шага 1/1", text)
        self.assertIn("7,2 м", text)


if __name__ == "__main__":
    unittest.main()
