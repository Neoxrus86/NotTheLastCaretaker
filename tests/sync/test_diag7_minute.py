"""Synthetic local diagnostics only. No game, saved profiles or existing logs."""
from contextlib import redirect_stdout
from io import BytesIO, StringIO
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
try:
    from tools import analyze_diagnostics as cli
    from tools.diag7 import minute, records, report
finally:
    sys.path.pop(0)


RUN = "7aa031fc"
SECRET = "never_echo_this"
ID, PID, MARK, ITEM, MACHINE, TICKET = range(197770001, 197770007)
KEY = (ID, PID, MARK)
T = (ID, PID, MACHINE, MARK, TICKET)
GRIP = ("cargo grip", *KEY, 0, 2)
CLAIM = ("cargo claim", *KEY, 1, 1, ITEM, 1, 1)
RELEASE = ("cargo release", *KEY, 1, 1, 0)
TICKETED = ("recycle in_ticket", *T, 0)
BUFFER = ("recycle in_buffer", *T, 1, 7)
CONFIRM = ("recycle in_confirm", *T)


def row(n, body, clock="", role="H", run=RUN, link=1, t=None):
    stamp = f"[{clock}] [Lua] " if clock else ""
    return (f"{stamp}[Coop] diag7 v=1 role={role} run={run} link={link} n={n} "
            f"t={(n-1)*100 if t is None else t} {body}\n").encode("ascii")


def event(n, clock, fields, **kwargs):
    return row(n, "event " + " ".join(map(str, fields)), clock, **kwargs)


def end(n, count, reason="stop", skipped=0, **kwargs):
    return row(n, f"window {reason} span=10000 events={count} skipped={skipped} invalid=0 failed=0", **kwargs)


def content(rows, role="H", run=RUN, build=701):
    kw = {"role": role, "run": run}
    return (row(1, "open start", **kw) + event(2, "01:40:00.000", ("session version", build), **kw)
            + b"".join(event(i, clock, fields, **kw) for i, (clock, fields) in enumerate(rows, 3))
            + end(3+len(rows), 1+len(rows), **kw))


def scan(text):
    return records.scan(BytesIO(text), len(text), limits=cli.reader)


def render(*logs, key="H@01:52"):
    return report.render([scan(p) for p in logs], report.selector("--minute", key))


def filtered(*logs, domain="save", after=None, key="H@01:52"):
    focus = report.selector("--minute", key, domain=domain, after=after)
    return report.render([scan(p) for p in logs], focus)


def lines(text):
    return [s for s in text.splitlines() if re.match(r"^\d\d:\d\d:\d\d [HC]#", s)]


class MinuteTests(unittest.TestCase):
    def test_xp_minute_is_the_delay_not_a_new_grant(self):
        text, ok = render(content([("01:52:18.100", ("xp balance", 2, 8, 95, 0, 8, 99, 0))]))
        self.assertTrue(ok)
        self.assertIn("Опыт · отложенная запись замера", text)
        self.assertNotIn("зачисление", text)
        self.assertNotIn("опыт 99", text)
        self.safe(text)

    def safe(self, text):
        for forbidden in (RUN, SECRET, "19777", "2026-", "t=", "link=", "run=", "private", "2147483647"):
            self.assertNotIn(forbidden, text)
        self.assertLessEqual(len(lines(text)), minute.MAX_ROWS)
        self.assertLessEqual(len((text+"\n").encode("utf8")), minute.MAX_BYTES)

    def test_save_receipt_survives_repeated_clock_notes(self):
        noise = [(f"01:52:{i:02}.000", ("water deny", 12, 802, 450)) for i in range(40)]
        for role, save, label in (
            ("H", [("save h_slot", 1, 8), ("save h_check", 1, 1, 1, 215, 1, 2050),
                   ("save h_send", 1, ID, 1, 803), ("save h_reply", 1, ID, 1, 1, 1, 2062)],
             "ответ гостя"),
            ("C", [("save c_wait", ID, 803, 2053, 1, 2902),
                   ("save c_store", ID, 1, 557, 2902, 2053), ("save c_reply", ID, 1)],
             "отправка ответа"),
        ):
            rows = noise + [("01:52:56.000", fields) for fields in save]
            output, ok = render(content(rows, role=role), key=f"{role}@01:52")
            self.assertTrue(ok)
            self.assertIn(f"{role}#{len(rows)+2} Сохранение · {label}", output)
            self.assertIn("Вода · отказ", output)
            if role == "H":
                self.assertIn("Сохранение · смена записи", output)
            self.safe(output)
        output, _ = render(content(noise + [("01:52:59.000", ("save h_reply", 0, ID, 1, 1, 1, 0))]))
        self.assertNotIn("ответ гостя", output)
        self.safe(output)

    def test_selector(self):
        for good in ("H@00:00", "C@23:59", "H@01:46"):
            self.assertIsInstance(report.selector("--minute", good), minute.Minute)
        for bad in ("", "C@1:46", "H@01:46:00", "X@01:46", "H@24:00", "h@01:46",
                    "H@01:60", "H@01:46\n", "H@0１:46", "H@00:00-C@00:10", "H#1"):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                report.selector("--minute", bad)

    def test_domain_keeps_both_sets_of_local_save_events(self):
        noise = [("01:52:02.100", ("water deny", 2, 500, 120))] * 35
        stages = [("save h_slot", 2, 4), ("save h_check", 2, 1, 1, 215, 1, 2050),
                  ("save h_send", 2, ID, 1, 803), ("save h_reply", 2, ID, 1, 1, 1, 2062)]
        host = content(noise + [("01:52:03.001", e) for e in stages]
                       + [("01:52:05.902", (e[0], 3, *e[2:])) for e in stages])
        guest = content([("01:52:04.000", ("save c_reply", ID, 1))], role="C")
        self.assertNotIn("№ 4", render(host)[0])
        with (patch.object(report, "paired", side_effect=AssertionError),
              patch.object(report, "section", side_effect=AssertionError)):
            text, ok = filtered(host, guest)
            self.assertEqual(filtered(guest, host), (text, True))
            self.assertEqual(filtered(host), (text, True))
            self.assertTrue(ok)
            self.assertEqual(len(lines(text)), 8)
            self.assertIn("Событий раздела 8 из 43", text)
            for cue in ("смена записи № 4", "проверка записи", "отправка запроса", "ответ гостя"):
                self.assertEqual(text.count(cue), 2)
            self.assertNotIn("C#", text)
            self.assertNotIn("Вода", text)
            self.assertNotIn("--after", text)
            self.safe(text)
            text, ok = filtered(host, guest, key="C@01:52")
            self.assertTrue(ok)
            self.assertIn("C#3 Сохранение · отправка ответа", text)
            self.assertNotIn("H#", text)
            self.safe(text)

    def test_domain_cursor_never_skips_anchors_under_either_budget(self):
        rows = [("01:52:05.000", ("save h_check", i, 1, 1, 0, 1, 0) if i%3 else GRIP)
                for i in range(1, 61)]
        expected = [i+2 for i in range(1, 61) if i%3]
        data = content(rows)
        for limit in (minute.MAX_BYTES, 1024):
            visited, after = [], None
            with patch.object(minute, "MAX_BYTES", limit):
                for _ in range(len(expected)):
                    text, ok = filtered(data, after=after)
                    self.assertTrue(ok)
                    self.safe(text)
                    page = [int(re.search(r"H#([0-9]+)", line)[1]) for line in lines(text)]
                    self.assertEqual(page, expected[len(visited):len(visited)+len(page)])
                    self.assertIn("--around H#" + str(page[0]), text)
                    visited.extend(page)
                    if len(visited)==len(expected):
                        self.assertNotIn("--after", text)
                        break
                    after = str(page[-1])
                    self.assertIn("--minute H@01:52 --domain save --after " + after, text)
                self.assertEqual(visited, expected)
        self.assertFalse(filtered(data, after=str(expected[-1]))[1])
        self.assertFalse(filtered(data, after="999999999999")[1])
        self.assertFalse(filtered(data, domain="phone")[1])
        self.assertIn("H#6", lines(filtered(data, after="5")[0])[0])

    def test_domain_does_not_group_hands_or_discard_minute_warnings(self):
        data = content([("01:52:04.321", e) for e in (GRIP, CLAIM, RELEASE, TICKETED, BUFFER, CONFIRM)])
        self.assertEqual(len(lines(render(data)[0])), 1)
        for d in ("cargo", "recycle"):
            text, ok = filtered(data, domain=d)
            self.assertTrue(ok)
            self.assertEqual(len(lines(text)), 3)
            self.assertNotIn("→", text)
            self.safe(text)
        repeated = content([("01:52:50.000", GRIP), ("", GRIP), ("01:52:20.000", ("save h_slot", 1, 0))])
        text, ok = filtered(repeated, after="4")
        self.assertTrue(ok)
        self.assertIn("неоднозначна", text)
        self.assertIn("без местного времени 1", text)
        self.assertEqual(len(lines(text)), 1)
        self.assertFalse(filtered(data, data)[1])
        self.assertFalse(filtered(data, key="C@01:52")[1])
        self.assertFalse(filtered(content([("01:53:00.000", ("save h_slot", 1, 4))]))[1])

    def test_domain_labels_require_prior_checks(self):
        for d, stage, forbidden, role in (
            ("save", ("save h_slot", 1, 11), "смена записи", "H"),
            ("save", ("save h_slot", 1, 1), "смена записи", "C"),
            ("save", ("save selected", 10), "AutoSave_0", "C"),
            ("save", ("save h_check", 1), "проверка записи", "H"),
            ("save", ("save "+SECRET, 2147483647), SECRET, "H"),
            ("xp", ("xp applied", 2, 1, 2501, 0), "зачисление", "C"),
            ("xp", ("xp balance", 4, 8, 95, 0), "запись замера", "H"),
            ("perf", ("perf timer", 90000, 4), "интервал таймера", "H"),
            ("cargo", ("cargo grip", -1), "захват", "H"),
        ):
            data = content([("01:52:01.000", stage)], role=role)
            text, ok = filtered(data, key=role+"@01:52", domain=d)
            self.assertTrue(ok)
            self.assertIn("без расшифровки", text)
            self.assertNotIn(forbidden, text)
            self.safe(text)
        for build in (701, 702):
            text, ok = filtered(content([("01:52:01.000", ("save h_slot", 2, 10))], build=build))
            self.assertTrue(ok)
            self.assertEqual("AutoSave_0" in text, build==701)
            self.assertEqual("версия не поддержана" in text, build!=701)

    def test_domain_options_rejected_before_reading_any_file(self):
        prefix = ["--minute", "H@01:52"]
        valid = ["--domain", "save"]
        bad = [valid, ["--at", "H@01:52:00", *valid], ["--around", "H#1", *valid],
               [*prefix, "--after", "9"], [*prefix, *valid, *valid],
               [*prefix, *valid, "--after", "2", "--after", "3"]]
        bad += [[*prefix, "--domain", d] for d in (SECRET, "Save", "save ", "*", "save,cargo", "save\n")]
        bad += [[*prefix, *valid, "--after", n] for n in ("", "0", "01", "-1", "+1", "1.0", "H#1",
                                                             "１２", "1\n", "1000000000000", SECRET)]
        with patch.object(cli, "read") as read:
            for args in [a+[SECRET] for a in bad] + [prefix+["--domain"], prefix+valid+["--after"]]:
                out = StringIO()
                with redirect_stdout(out):
                    self.assertEqual(cli.main(args), 2, args)
                self.assertNotIn(SECRET, out.getvalue())
            read.assert_not_called()
        for d in records.DOMAINS:
            self.assertFalse(filtered(content([]), domain=d)[1])
            self.assertIn(d, cli.USAGE)

    def test_0146_and_0152_with_exact_half_open_boundaries(self):
        rows = [("01:45:59.9999999", GRIP), ("01:46:00.000", ("phone day_entry", 7, 3, 0, 0, 0)),
                ("01:46:59.9999999", ("perf fault", 1, 20, 388)), ("01:47:00.000", GRIP),
                ("01:52:28.999", GRIP), ("01:52:47.000", RELEASE), ("01:53:00.000", GRIP)]
        h = content(rows)
        text, ok = render(h, key="H@01:46")
        self.assertTrue(ok)
        self.assertEqual(len(lines(text)), 2)
        for expected in ("01:46:00 H#4 Телефон", "01:46:59 H#5 Цикл игры", "--around H#4"):
            self.assertIn(expected, text)
        self.assertNotIn("01:47", text)
        self.assertNotIn("01:45", text)
        self.assertNotIn("388", text)
        self.safe(text)
        text, ok = render(h)
        self.assertTrue(ok)
        self.assertIn("01:52:28 H#7", text)
        self.assertIn("01:52:47 H#8", text)
        self.assertNotIn("01:53", text)

    def test_two_clocks_never_join_or_run_general_summary(self):
        host = content([("01:52:28.001", GRIP), ("01:52:47.000", RELEASE)])
        guest = content([("01:52:28.001", ("session transition", 2, 3))], role="C")
        with (patch.object(report, "paired", side_effect=AssertionError),
              patch.object(report, "section", side_effect=AssertionError),
              patch.object(report.cargo_recycle, "trace", side_effect=AssertionError)):
            single, ok = render(host)
            self.assertTrue(ok)
            for a, b in ((host, guest), (guest, host)):
                self.assertEqual(render(a, b), (single, True))
                text, ok = render(a, b, key="C@01:52")
                self.assertTrue(ok)
                self.assertIn("C#3 Сеанс", text)
                self.assertNotIn("H#", text)
                self.assertNotIn("Предмет", text)
        self.safe(single)

    def test_needs_one_run_on_requested_side(self):
        a = content([("01:52:28.001", GRIP)])
        b = content([("01:52:28.002", GRIP)], run="1298ea77")
        for args in ((a+b,), (a, a), (a, b), (content([], role="C"),)):
            text, ok = render(*args)
            self.assertFalse(ok)
            self.assertIn("один запуск", text)
            self.safe(text)

    def test_midnight_separates_actions(self):
        host = content([("2026-03-11 23:59:59.9999999", GRIP),
                        ("2026-03-12 00:00:00.000", RELEASE),
                        ("2026-03-12 00:00:59.999", ("quest state", ITEM, 4, 5)),
                        ("2026-03-12 00:01:00.000", ("xp level", ITEM))])
        before, ok = render(host, key="H@23:59")
        self.assertTrue(ok)
        self.assertIn("H#3", before)
        self.assertNotIn("H#4", before)
        text, ok = render(host, key="H@00:00")
        self.assertTrue(ok)
        self.assertIn("00:00:00 H#4", text)
        self.assertIn("00:00:59 H#5", text)
        self.assertNotIn("H#3", text)
        self.assertNotIn("H#6", text)
        self.assertNotIn("неоднозначна", text)
        self.safe(text)

    def test_repeated_minute_by_day_rollback_or_elapsed_time(self):
        for first, second, elapsed in (
                ("2026-02-22 01:52:28.000", "2026-02-23 01:52:28.000", 50),
                ("01:52:28.111", "01:52:28.110", 50),
                ("01:52:28.1110001", "01:52:28.111", 50),
                ("01:52:28.000", "01:52:47.000", 86_419_000)):
            payload = (row(1, "open start") + event(2, first, GRIP, t=10)
                       + event(3, second, RELEASE, t=10+elapsed) + end(4, 2, t=100+elapsed))
            text, ok = render(payload)
            self.assertTrue(ok)
            self.assertEqual(len(lines(text)), 2)
            self.assertIn("неоднозначна", text)
            self.assertLess(text.index("H#2"), text.index("H#3"))
            self.safe(text)

    def test_jump_on_window_and_reconnect(self):
        payload = (row(1, "open start") + event(2, "01:52:28.000", GRIP)
                   + end(3, 1, "link", clock="01:53:58.000")
                   + row(4, "open resume", "01:52:35.000", link=2)
                   + event(5, "01:52:47.000", RELEASE, link=2) + end(6, 1, link=2))
        text, ok = render(payload)
        self.assertTrue(ok)
        self.assertIn("неоднозначна", text)
        self.assertEqual(len(lines(text)), 2)
        self.assertNotIn("→", text)
        self.safe(text)

    def test_absent_clock_empty_minute_and_partial_evidence(self):
        old = row(1, "open start") + event(2, "", GRIP) + end(3, 1)
        text, ok = render(old)
        self.assertFalse(ok)
        self.assertIn("Неизвестно", text)
        self.assertNotIn("нет записанных событий", text)
        text, ok = render(content([("01:49:00.001", GRIP)]))
        self.assertFalse(ok)
        self.assertIn("нет записанных событий", text)
        text, ok = render(content([("", GRIP)]))
        self.assertFalse(ok)
        self.assertIn("Данные неполны", text)
        self.assertIn("без местного времени 1", text)
        text, ok = render(content([("", GRIP), ("01:52:28.333", CLAIM)]))
        self.assertTrue(ok)
        self.assertIn("H#4", text)
        self.assertNotIn("H#3", text)
        self.safe(text)

    def test_hidden_names_and_unknown_build(self):
        rows = [("01:52:28.000", ("cargo "+SECRET, 2147483647)),
                ("01:52:29.000", ("perf fault", 1, 20, ITEM)),
                ("01:52:30.000", ("cargo grip", -1))]
        for v in (701, 702):
            text, ok = render(content(rows, build=v))
            self.assertTrue(ok)
            self.assertIn("без расшифровки", text)
            self.assertEqual("версия не поддержана" in text, v!=701)
            self.assertNotIn("захват", text)
            self.safe(text)

    def test_unambiguous_hand_and_machine(self):
        for fields in ((GRIP, RELEASE), (TICKETED, BUFFER, CONFIRM), (GRIP, CLAIM, RELEASE, TICKETED, BUFFER, CONFIRM)):
            sequence = [(f"01:52:{28+i:02}.000", args) for i, args in enumerate(fields)]
            text, ok = render(content(sequence))
            self.assertTrue(ok)
            self.assertEqual(len(lines(text)), 1)
            self.assertIn("→", text)
            self.assertIn(f"Не показано {max(0,len(fields)-3)}.", text)
            self.assertIn(f"H#{2+len(sequence)}", text)
            self.safe(text)

    def test_no_coalescing_on_partial_key_reuse_or_conflict(self):
        other_grip = ("cargo grip", ID+500, PID+500, MARK, 0, 2)
        other_ticket = ("recycle in_ticket", ID, PID, MACHINE+1, MARK+1, TICKET, 0)
        for seq in ((GRIP, GRIP, CLAIM, RELEASE), (GRIP, CLAIM, RELEASE, RELEASE),
                    (RELEASE, CLAIM, GRIP), (GRIP, RELEASE, CLAIM),
                    (GRIP, CLAIM, ("cargo map", ID, PID, 1, ITEM+1, 1, 1)),
                    (GRIP, CLAIM, ("recycle in_candidate", ID, PID, MACHINE, ITEM+1, 1), TICKETED),
                    (GRIP, ("cargo release", ID, PID, 0, 1, 1, 0)), (GRIP, other_grip, CLAIM),
                    (GRIP, ("cargo claim", *KEY, 2, 1, ITEM, 1, 1), RELEASE),
                    (GRIP, CLAIM, ("cargo release", ID, PID+3, MARK+7, 1, 1, 0)),
                    (TICKETED, CONFIRM, BUFFER), (TICKETED, BUFFER, CONFIRM, other_ticket),
                    (GRIP, CLAIM, ("cargo notice", ID, PID, 0, 100, 0, 0, 0, 1))):
            text, ok = render(content([("01:52:28.000", f) for f in seq]))
            self.assertTrue(ok)
            self.assertNotIn("→", text, seq)
            self.safe(text)
        host = content([("01:52:28.000", GRIP), ("01:52:47.000", RELEASE), ("01:54:28.000", other_grip)])
        self.assertNotIn("→", render(host)[0])

    def test_partial_time_on_one_hand_and_equal_instant_with_mixed_precision(self):
        text, ok = render(content([("01:52:28.000", GRIP), ("", CLAIM), ("01:52:47.000", RELEASE)]))
        self.assertTrue(ok)
        self.assertNotIn("→", text)
        self.safe(text)
        text, ok = render(content([("01:52:28.1000000", GRIP), ("01:52:28.100", RELEASE)]))
        self.assertTrue(ok)
        self.assertIn("→", text)
        self.assertNotIn("неоднозначна", text)
        self.safe(text)

    def test_skipped_unreadable_or_lost_record_disables_grouping(self):
        events = event(2, "01:52:28.000", GRIP) + event(3, "01:52:47.000", RELEASE)
        prior = row(1, "open start")
        for p, expected in (
                (prior + events + row(4, "limit cargo skipped=2 metrics=1") + end(5, 2, skipped=2), "пропусков по лимиту 2"),
                (prior + events + b"broken [Coop] diag7 " + SECRET.encode() + b"\n" + end(4, 2), "нечитаемых строк 1"),
                (prior + events.replace(b"n=3 ", b"n=4 ") + end(5, 1), "пропущено строк 1")):
            text, ok = render(p)
            self.assertTrue(ok)
            self.assertIn(expected, text)
            self.assertNotIn("→", text)
            self.safe(text)

    def test_bounded_output_finds_both_ends_under_load(self):
        events = [(f"01:52:{sec:02}.000", ("perf slow", 120, 7000)) for sec in range(60) for _ in range(6)]
        events[170] = ("01:52:28.000", GRIP)
        events[284] = ("01:52:47.000", ("recycle in_lost", *T, 3, 1, 1))
        text, ok = render(content(events))
        self.assertTrue(ok)
        self.assertEqual(len(lines(text)), minute.MAX_ROWS)
        self.assertIn("01:52:28", text)
        self.assertIn("01:52:47", text)
        self.assertIn("Не показано 348.", text)
        self.safe(text)

    def test_file_and_zip_cli_and_no_side_effects(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root/(SECRET+".zip")
            with zipfile.ZipFile(path,"w") as z:
                z.writestr("UE4SS.log", content([("01:52:28.000", GRIP)]))
            before = path.read_bytes()
            for args, status in ((["--minute","H@01:52",str(path)],0),(["--minute","C@01:52",str(path)],1),
                                 (["--minute","H@01:52","--domain","cargo",str(path)],0),
                                 (["--minute","H@01:52","--domain","cargo","--after","2",str(path)],0),
                                 (["--minute","H@01:52","--domain","cargo","--after","3",str(path)],1),
                                 (["--minute","H@01:52","--domain","save",str(path)],1),
                                 (["--minute","H@01:52",str(path),str(root/SECRET)],2),
                                 (["--minute","H@99:51",str(path)],2),(["--minute"],2)):
                out = StringIO()
                with redirect_stdout(out):
                    self.assertEqual(cli.main(args),status)
                self.safe(out.getvalue())
            self.assertEqual(before,path.read_bytes())
            self.assertEqual(list(root.iterdir()),[path])


if __name__=="__main__":
    unittest.main()
