"""Cross-domain CLI checks with synthetic ST7 journal bytes, no game or user logs."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
try:
    from tools import analyze_diagnostics as cli
finally:
    sys.path.pop(0)


class Journal:
    def __init__(self, role="H", build=701):
        self.data = []
        self.link = 1
        self.count = 0
        self.role = role
        self.begin = 0
        self.append("open start", 0)
        self.event(f"session version {build}", 1)

    def append(self, body, ms):
        n = len(self.data) + 1
        stamp = f"01:{52+ms//60000:02d}:{ms//1000%60:02d}.{ms%1000:03d}"
        self.data.append((f"[2026-02-01 {stamp}] [Lua] [Coop] diag7 v=1 role={self.role} "
                          f"run=70c429d1 link={self.link} n={n} t={ms} {body}\n").encode())
        return n

    def event(self, body, ms):
        self.count += 1
        return self.append("event " + body, ms)

    def close(self, ms, reason="stop", skipped=0):
        self.append(f"window {reason} span={ms-self.begin} events={self.count} skipped={skipped} invalid=0 failed=0", ms)
        self.count = 0
        self.begin = ms
        if reason == "link":
            self.link += 1
            self.append("open resume", ms)

    def bytes(self):
        return b"".join(self.data)


def run(*journals, flags=()):
    with tempfile.TemporaryDirectory() as tmp:
        paths = []
        for j in journals:
            path = Path(tmp) / f"{j.role}-private.log"
            path.write_bytes(j.bytes())
            paths.append(str(path))
        out = StringIO()
        with redirect_stdout(out):
            status = cli.main([*flags, *paths])
        text = out.getvalue()
    assert status == 0, (status, text)
    assert "70c429d1" not in text and "private" not in text and "184410" not in text
    return text


H = "18441001 18441002 18441003"
C = "18441001 18441004 18441003"
T = "18441001 18441002 18441005 18441003 18441006"
PERF = ("perf frame 90000 2000 40000 48000 1", "perf timer 260000 40000 220000",
        "perf parts 40000 31000 2000 1000 5000 8000 6000 9000")


def intake():
    h = Journal()
    h.close(30000, "period")
    for i, op in enumerate((f"cargo grip {H} 0 2", f"cargo claim {H} 1 1 18441007 1 1",
                            f"cargo grant {H} 0 1 20", "recycle in_candidate 18441001 18441002 18441005 18441007 1",
                            f"recycle in_ticket {T} 0", f"cargo endplay {H} 0 3 18441007 1 1",
                            f"recycle in_buffer {T} 1 7", f"recycle in_confirm {T}",
                            f"cargo intake {H} 1")):
        h.event(op, 47900+i*10)
    return h


def pair(reconnect):
    h, c = Journal(), Journal("C")
    h.event(f"cargo claim {H} 1 1 18441007 1 1", 10)
    h.event(f"cargo motion {H} 1 2 0 0 4", 20)
    for i, phase in enumerate((1, 3, 5)):
        h.event(f"recycle out_receipt 18441011 18441008 18441005 18441009 3 {phase} {int(phase>1)} 0", 30+i)
    h.close(100)
    if reconnect:
        c.event("session transition 3 4", 80)
        c.close(90, "link")
        c.event("session transition 4 3", 100)
    c.event(f"cargo claim {C} 2 1 18441007 1 1", 110)
    c.event(f"cargo motion {C} 2 2 0 0 6", 120)
    for i, phase in enumerate((2, 4)):
        c.event(f"recycle out_receipt 18441011 18441010 18441005 18441009 3 {phase} 0 0", 130+i)
    c.close(200)
    return h, c


def boundary():
    h = Journal()
    for ms, op in ((10, "boundary 6 5 1"), (120, "paired 1 1 4 1"), (240, "incoming 7 6 5 2 0 4 1"),
                   (6800, "attempt 7 6 5 0 0 0"), (6800, "applied 7 6 2 3")):
        h.event("xp " + op, ms)
    return h


class CrossChecks(unittest.TestCase):
    def test_receipt_balance_and_payment_have_independent_local_times(self):
        h = intake()
        h.event("xp offer 1 6 4 2 0 1 1 0", 49200)
        h.event("xp balance 13 8 95 0 8 99 0", 60300)
        h.close(60300)
        c = Journal("C")
        c.close(30000, "period")
        c.event("xp incoming 1 6 4 2 0 1 1", 51000)
        c.event("xp attempt 1 6 4 0 0 0", 57700)
        c.event("xp applied 1 6 3 1", 57700)
        c.close(60100)
        text = run(h, c)
        self.assertIn("Однозначных подтверждений у хоста — 1", text)
        self.assertIn("из них с записью о росте буфера — 1", text)
        self.assertIn("Опыт, гость", text)
        self.assertEqual(text.count("зачислено по обмену 4"), 1)
        here = run(h, c, flags=("--minute", "H@01:52"))
        self.assertIn("01:52:47 H#11 Измельчитель · проверка приёма", here)
        self.assertIn("01:52:49 H#13 Опыт · предложение", here)
        self.assertNotIn("зачисление", here)
        self.assertNotIn("C#", here)
        here = run(c, h, flags=("--minute", "C@01:52"))
        self.assertIn("01:52:57 C#6 Опыт · зачисление", here)
        self.assertNotIn("Измельчитель", here)
        deferred = run(h, c, flags=("--minute", "H@01:53"))
        self.assertIn("01:53:00 H#14 Опыт · отложенная запись замера", deferred)
        self.assertNotIn("зачисление", deferred)
        self.assertNotIn("Измельчитель", deferred)

    def test_unsupported_build_and_corrupt_xp_fields(self):
        unknown = Journal(build=702)
        unknown.event("xp balance 2 8 95 0 8 99 0", 30000)
        unknown.close(30000)
        for flags in (("--around", "H#3"), ("--at", "H@01:52:30")):
            self.assertNotIn("опыт 99", run(unknown, flags=flags))
        for data, label in (("applied 1 5 5 0", "зачисление"), ("applied 1 6 0 0", "зачисление"),
                            ("balance 3 8 95 0", "отложенная запись")):
            h = Journal()
            h.event("xp " + data, 10)
            h.close(10)
            here = run(h, flags=("--minute", "H@01:52"))
            self.assertNotIn(label, here)
            self.assertIn("без расшифровки", here)

    def test_reconnect_disables_both_cross_role_pair_counts(self):
        for reconnect in (False, True):
            h, c = pair(reconnect)
            text = run(h, c, flags=("--around", "H#3"))
            self.assertEqual("обоих журналах — 1 из 1" in text, not reconnect)
            self.assertEqual("Полных пар квитанций — 1 из 1" in text, not reconnect)
            self.assertIn("Подтверждений от хоста — 1 (3 ед.)", text)
            if reconnect:
                self.assertIn("Видна смена соединения", text)

    def test_missing_middle_or_skipped_xp_breaks_boundary_chain(self):
        for damage in ("none", "missing", "limit", "metrics", "unreadable"):
            h = boundary()
            if damage == "missing":
                # Hide a possible extra observation between incoming and attempt.
                for i in (5, 6):
                    h.data[i] = h.data[i].replace(f"n={i+1} ".encode(), f"n={i+2} ".encode())
                h.data.insert(5, b"")
                h.count += 1
            if damage in ("limit", "metrics"):
                h.append(f"limit xp skipped=1 metrics={int(damage == 'metrics')}", 7000)
            h.close(7000, skipped=int(damage in ("limit", "metrics")))
            if damage == "unreadable":
                h.data.insert(5, b"[Coop] diag7 damaged\n")
            text = run(h)
            self.assertIn("зачислено по обмену 5", text)
            self.assertEqual("совпадений сумм при подключении" in text, damage in ("none", "metrics"))

    def test_balance_cursor_on_intake_is_not_an_experience_receipt(self):
        h = intake()
        self.assertIn(b"in_confirm", h.data[10])
        h.event("xp balance 11 8 95 0 8 99 0", 60000)
        h.close(60000)
        text = run(h, flags=("--around", "H#13"))
        self.assertIn("после #11", text)
        self.assertIn("не определяют источник и момент начисления", text)
        self.assertNotIn("зачислено по обмену", text)
        self.assertNotIn("Опыт", run(h, flags=("--minute", "H@01:52")))

    def test_conflicting_intake_outcomes_cannot_form_a_complete_trail(self):
        h = intake()
        contradiction = h.data[10].replace(b"in_confirm", b"in_lost").replace(b"\n", b" 8 1 1\n")
        h.data.insert(11, contradiction)
        h.close(49000)
        text = run(h, flags=("--around", "H#11"))
        self.assertIn("нарушений порядка", text)
        self.assertNotIn("Однозначных подтверждений у хоста — 1", text)
        self.assertNotIn("H#11 вход подтверждён", text)
        self.assertNotIn("H#11 Измельчитель · проверка приёма", run(h, flags=("--minute", "H@01:52")))


    def test_identical_replay_is_one_observation(self):
        h = intake()
        h.event("xp applied 1 6 8 0", 55000)
        h.close(60000)
        h.data.insert(13, h.data[12])  # replay exact applied
        h.data.insert(11, h.data[10])  # replay exact in_confirm
        text = run(h)
        self.assertIn("одинаковых повторов строк 2", text)
        self.assertIn("зачислено по обмену 8", text)
        self.assertNotIn("зачислено по обмену 16", text)
        self.assertIn("Однозначных подтверждений у хоста — 1", text)
        self.assertEqual(run(h, flags=("--minute", "H@01:52")).count("H#13 Опыт · зачисление"), 1)

    def test_duplicate_number_cannot_choose_between_uncertain_and_applied(self):
        h = Journal()
        h.event("xp applied 1 6 8 0", 10)
        h.event("xp uncertain 1 6 8 1 3 8", 10)
        h.data[-1] = h.data[-1].replace(b"n=4 ", b"n=3 ")
        h.event("xp applied 2 6 2 0", 40)
        h.close(100)
        text = run(h)
        self.assertIn("нарушений порядка", text)
        self.assertIn("зачислено по обмену 2", text)
        self.assertNotIn("зачислено по обмену 10", text)
        here = run(h, flags=("--minute", "H@01:52"))
        self.assertNotIn("H#3 Опыт · зачисление", here)
        self.assertIn("H#5 Опыт · зачисление", here)

    def test_torn_perf_window_and_real_parent_gap(self):
        c = Journal("C")
        c.event("cargo parent_gap 18441001 18441004 0 1 101 270", 500)
        for i, stage in enumerate(PERF):
            c.event(stage, 900+i)
        c.append("stats perf span=30000 fr_span_us=1/90000/90000/90000 fr_cb_us=1/2000/2000/2000", 30000)
        c.close(30000)
        text = run(c, flags=("--around", "C#3"))
        self.assertIn("без метки руки", text)
        self.assertIn("неполная или несогласованная разбивка", text)
        self.assertNotIn("Кадровые вызовы Lua, интервалов", text)
        self.assertIn("perf.timer интервал 260,0", text)
        minute = run(c, flags=("--minute", "C@01:52"))
        self.assertIn("дистанция до цели на палубе", minute)
        self.assertNotIn("90000", minute)
        self.assertIn("неполная статистика времени вызовов", minute)
        for caption in ("кадровый интервал", "интервал таймера", "части вызова"):
            self.assertIn(caption, minute)

    def test_invalid_perf_or_wrong_role_gap_has_no_stage_in_minute(self):
        for build in (701, 702):
            h = Journal(build=build)
            h.event("cargo parent_gap 18441001 18441004 0 1 101 270", 500)
            h.event(PERF[0] if build != 701 else "perf frame 90000 2000 40000 48000 0", 1000)
            h.close(30000)
            minute = run(h, flags=("--minute", "H@01:52"))
            self.assertNotIn("дистанция до цели на палубе", minute)
            self.assertNotIn("кадровый интервал", minute)
            self.assertNotIn("90000", minute)



def duplicate(journal, number, alternative=None):
    row = journal.data[number-1]
    if alternative is not None:
        row = row.split(b" event ", 1)[0] + b" event " + alternative.encode("ascii") + b"\n"
    journal.data.insert(number, row)


class Conflicts(unittest.TestCase):
    def test_other_domains_do_not_keep_a_contradicted_outcome(self):
        for role, event, alternative, caption in (
            ("C", "build bat_compare 9 2 400 405 0 0 1 0", "build bat_compare 9 3 400 405 0 0 0 0",
             "подтверждённых коррекций 1"),
            ("H", "build ack_rx 9 1 1", "build ack_timeout 9 1", "Принято квитанций у H 1"),
            ("H", "night claim 7 15 9 1 5 0 30", "night claim 7 15 9 1 6 0 30", "после действия игрока 1"),
            ("C", "night damage 8 17 9 0 0 3 115", "night damage 8 17 9 0 0 1 0", "связал урон с гибелью в записях 1"),
            ("H", "quest state 7 5 6", "quest state 7 5 4", "отметок завершения 1"),
            ("C", "phone day_result 1 2 37 1", "phone day_result 1 2 36 0", "подтверждений записи и остановки 1"),
            ("C", "save c_auto 1 1", "save c_auto 0 0", "смен отметки 1"),
            ("C", "chest receipt_only 7 1 1 1 20", "chest undo_failed 7 2 0 0", "только квитанции 1"),
            ("H", "session ended", "session transition 3 4", "Мост подтвердил завершение пары"),
            ("H", "perf timer 260000 40000 220000", "perf fault 1 1 8", "Примеры для --around"),
            ("C", "water loss 8000 900 900 15 6000", "water loss 8000 400 400 15 6000", "уровень отстал"),
            ("H", "boat hull 10 30 300 10 4 2 4 150", "boat hull 10 20 200 10 1 0 3 80", "Только окно H#3"),
            ("H", "cable finish 7 12 14 0 1 0 0", "cable finish 3 12 14 0 1 0 0", "снятия — 1"),
        ):
            with self.subTest(example=event):
                j = Journal(role)
                j.event(event, 100)
                j.close(30000)
                self.assertIn(caption, run(j))
                duplicate(j, 3)
                self.assertIn(caption, run(j))
                duplicate(j, 3, alternative)
                self.assertNotIn(caption, run(j))
                self.assertIn(f"{role}#3", run(j, flags=("--minute", f"{role}@01:52")))
                self.assertIn("без расшифровки", run(j, flags=("--minute", f"{role}@01:52")))

    def test_conflicting_slot_and_restore_markers_are_not_positives(self):
        c = Journal("C")
        for i, op in enumerate(("session claim 0", "save selected 0", "save import_begin 1",
                                 "save import_end 1 15 1 1 1 1", "save armed 1", "save restore 1")):
            c.event(op, 100+i)
        c.close(30000)
        duplicate(c, 8)
        self.assertIn("рюкзак гостя восстановлен и перечитан", run(c))
        duplicate(c, 8, "save restore 9")
        self.assertNotIn("рюкзак гостя восстановлен и перечитан", run(c))
        self.assertIn("завершил проверенный импорт", run(c))
        self.assertNotIn("итог проверки рюкзака", run(c, flags=("--minute", "C@01:52")))
        duplicate(c, 4, "save selected 9")
        self.assertNotIn("save.selected №", run(c, flags=("--around", "C#4")))
        self.assertNotIn("выбор слота", run(c, flags=("--minute", "C@01:52")))

    def test_conflicting_version_disables_unsupported_interpretation(self):
        h = Journal()
        h.event("xp applied 7 6 8 0", 100)
        h.close(30000)
        duplicate(h, 2, "session version 702")
        self.assertIn("версия не поддержана", run(h))
        self.assertNotIn("зачислено по обмену", run(h))
        self.assertNotIn("Опыт · зачисление", run(h, flags=("--minute", "H@01:52")))

    def test_late_collision_retracts_merged_statistics_but_replay_does_not(self):
        c = Journal("C")
        c.append("stats night span=30000 death=1 d_end=1 d_clear=1", 30000)
        c.close(30000, "period")
        c.event("xp applied 7 6 8 0", 40000)
        c.close(60000)
        c.data.extend(c.data[2:4])
        self.assertIn("отсутствие подтверждено 1", run(c))
        self.assertIn("одинаковых повторов строк 2", run(c))
        c.data.append(c.data[2].replace(b"d_clear", b"d_unknown"))
        text = run(c)
        self.assertNotIn("отсутствие подтверждено 1", text)
        self.assertIn("сбросов накопленных метрик", text)
        self.assertIn("зачислено по обмену 8", text)

    def test_same_number_with_submillisecond_or_date_change_is_not_a_replay(self):
        for alternate in (b"01:52:00.1000001", b"01:52:00.1000000"):
            c = Journal("C")
            c.event("xp applied 7 6 8 0", 100)
            c.close(30000)
            row = c.data[2].replace(b"01:52:00.100", alternate)
            if alternate.endswith(b"0"):
                row = row.replace(b"2026-02-01", b"2026-02-02")
            c.data.append(row)
            self.assertNotIn("зачислено по обмену", run(c))

    def test_eventless_first_link_and_reconnect_after_pair_are_visible(self):
        h, c = pair(False)
        source = c.data[1:]
        c = Journal("C")
        c.data.pop()
        c.count = 0
        c.close(0, "link")
        for row in source:
            old = int(row.split(b" n=")[1].split()[0])
            c.data.append(row.replace(f"link=1 n={old} ".encode(), f"link=2 n={old+2} ".encode()))
        text = run(h, c, flags=("--around", "H#3"))
        self.assertIn("Видна смена соединения", text)
        self.assertIn("включая начало", text)
        self.assertNotIn("обоих журналах — 1 из 1", text)
        self.assertNotIn("Полных пар квитанций — 1 из 1", text)
        h, c = pair(False)
        c.data.pop()
        c.count = 5
        c.close(200, "link")
        c.event("session transition 4 3", 300)
        c.close(500)
        text = run(h, c)
        self.assertIn("включая начало", text)
        self.assertNotIn("обоих журналах — 1 из 1", text)


if __name__ == "__main__":
    unittest.main()
