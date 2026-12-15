"""Only synthetic diagnostic rows, no game or user data."""
from __future__ import annotations

from contextlib import redirect_stdout
from io import BytesIO, StringIO
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from tools import analyze_diagnostics as cli
from tools.diag7 import records as rec, report, vocabulary

ROLE_ID = "70cc2b19"
MARK = "DO_NOT_ECHO_112233"


def row(n, message, role="H", run=ROLE_ID, link=1, t=None, clock=""):
    return ((f"[{clock}] " if clock else "") + f"[Coop] diag7 v=1 role={role} run={run} "
            f"link={link} n={n} t={(n-1)*10 if t is None else t} {message}\n").encode()


def window(count, kind="period", span=100, skipped=0):
    return (f"window {kind} span={span} events={count} skipped={skipped} invalid=0 failed=0")


def data(*items, **kw):
    return b"".join(row(i, text, **kw) for i, text in enumerate(items, 1))


def fixture(**kw):
    return data("open start", "event session version 701", "event session transition 1 3",
                "stats perf span=100 play_gap_ms=3/120/20/60 play_loop_us=2/3000/1000/2000",
                window(2, "stop"), **kw)


def scan(payload):
    return rec.scan(BytesIO(payload), len(payload), limits=cli.reader)


def only(log):
    s, = log.runs.values()
    return s


class ChannelTests(unittest.TestCase):
    def test_numeric_boundaries(self):
        self.assertEqual(rec.metric_field("v=2/-10/-15/5")[1].total, -10)
        self.assertEqual(rec.metric_field("k=0")[1].total, 0)
        for token in ("a=1/2/1/2", "v=2/0/-4/2", "q=0/0/0/0", "t=1/2/3",
                      "m=1//3/3", "x=2/-3/-2147483648/1", "k=-1", "t=NaN",
                      "t=0x1", "g=2.4", "q=-", "SPAN=1", "span=2", "x=1=2"):
            with self.subTest(token=token), self.assertRaises(rec.Invalid):
                rec.metric_field(token)

    def test_complete_metrics_and_negative_samples(self):
        s = only(scan(data(
            "open start", "stats avatar span=100 n=4 a=2/-10/-20/10",
            "stats avatar span=100 b=1", window(0),
            "stats avatar span=100 n=3 a=3/5/-5/10", window(0, "stop"))))
        self.assertEqual(s.metrics["avatar", "n"], rec.Metric(2, 7))
        self.assertEqual(s.metrics["avatar", "a"], rec.Metric(5, -5, -20, 10))
        self.assertEqual((s.windows, s.issues, s.segments, s.final), (2, {}, 1, True))

    def test_ignored_text_and_clock_formats(self):
        payload = (b"\xef\xbb\xbf" + row(1, "open start").replace(b"\n", b"\r\n")
                   + b"[unrelated] notes\n" + b"z" * (cli.reader.LINE_LIMIT + 1) + b"\n"
                   + b"[2026-12-15 01:52:28.1234567] [Lua] " + row(2, "event session version 701")
                   + row(3, "event save armed 1", clock="01:52:28.125"))
        log = scan(payload)
        self.assertFalse(log.unreadable)
        self.assertEqual([x.time for x in only(log).events], ["01:52:28.123", "01:52:28.125"])

    def test_guard_mixed_roles_and_budgets(self):
        with self.assertRaises(rec.Invalid):
            scan(fixture() + fixture(role="C"))
        for key, cap in (("MAX_RECORDS", 2), ("MAX_EVENTS", 1), ("MAX_RUNS", 0)):
            with self.subTest(key=key), patch.object(rec, key, cap), self.assertRaises((rec.Invalid, cli.reader.TooLarge)):
                scan(fixture())
        with patch.object(cli.reader, "LOG_LIMIT", 3), self.assertRaises(cli.reader.TooLarge):
            scan(fixture())
        with patch.object(cli.reader, "ROW_LIMIT", 3), self.assertRaises(cli.reader.TooLarge):
            scan(fixture())
        with self.assertRaises(cli.reader.Unsupported):
            rec.scan(BytesIO(b"a\n"), 100, limits=cli.reader)

    def test_unknown_and_truncated_rows(self):
        log = scan(row(1, "open start") + row(2, "event save armed 1").rstrip())
        self.assertEqual(log.unreadable, 1)
        for broken in (b"[Coop] diag7 v=2\n", b"[Coop] diag7 v=1 \xc0\n",
                       b"[Coop] diag7 " + b"x" * 600 + b"\n",
                       row(1, "open start", run="00000000"), b"not us [Coop] diag7\n"):
            self.assertEqual(scan(broken).unreadable, 1)

    def test_missing_does_not_merge_broken_window(self):
        log = scan(row(1, "open start") + row(3, "stats perf span=100 x=100")
                   + row(4, window(0)) + row(5, "stats perf span=100 x=1") + row(6, window(0)))
        s = only(log)
        self.assertEqual(s.issues["missing"], 1)
        self.assertEqual(s.issues["incomplete"], 1)
        self.assertEqual(s.metrics["perf", "x"].total, 1)

    def test_partial_head_and_unclosed_tail(self):
        first = only(scan(row(9, "event save armed 0")))
        self.assertEqual(first.issues["missing"], 8)
        ended = only(scan(data("open start", "stats net span=100 a=42")))
        self.assertTrue(ended.issues["incomplete"])
        self.assertFalse(ended.metrics)
        self.assertFalse(ended.final)
        ordinary = only(scan(data("open start", "event save armed 1")))
        self.assertFalse(ordinary.issues)
        self.assertFalse(ordinary.final)

    def test_bad_metrics_do_not_pollute_next_window(self):
        for problem in ("stats perf span=100 x=1 x=2", "stats perf span=101 x=3",
                        "stats perf span=100 cost=-5", "event perf a 22222222222"):
            log = scan(data("open start", "stats perf span=100 z=35", problem, window(0),
                            "stats perf span=100 z=7", window(0)))
            s = only(log)
            self.assertEqual(s.metrics["perf", "z"].total, 7)
            self.assertIn("malformed", s.issues)

    def test_malformed_events_never_enter_timeline(self):
        for message in ("event other op 3", "event cargo key -2147483648",
                        "event session op 1 2 3 4 5 6 7 8 9", "event net 1 2",
                        "event session abc NaN", "event perf name 1 "):
            s = only(scan(data("open start", message)))
            self.assertFalse(s.events)
            self.assertTrue(s.issues["malformed"])

    def test_limit_visible(self):
        log = scan(data("open start", "limit night skipped=7 metrics=2",
                        window(0, skipped=7)))
        self.assertEqual(only(log).lost_metrics["night"], 2)
        text, _ = report.render([log])
        self.assertIn("night 7", text)
        self.assertIn("метрик 2", text)

    def test_link_required_and_duplicate_rejected(self):
        head = data("open start", window(0, kind="link"))
        valid = only(scan(head + row(3, "open resume", link=2)))
        self.assertEqual(valid.segments, 2)
        self.assertFalse(valid.issues)
        for tail in (row(3, "open resume"), row(3, "event save armed 1", link=2),
                     row(2, "open start"), row(3, "open resume", link=2, t=0)):
            self.assertTrue(only(scan(head + tail)).issues)

    def test_switch_after_stop_and_interleaving(self):
        ended = fixture() + fixture(run="1234fdef")
        self.assertEqual(len(scan(ended).runs), 2)
        mixed = data("open start", "event save armed 0") + fixture(run="1234fdef")
        mixed += row(3, window(1))
        self.assertTrue(all("switch" in s.issues for s in scan(mixed).runs.values()))


class ApplicationTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.base = Path(folder.name) / (MARK + "_два слова")
        self.base.mkdir()
        self.host = self.base / "H.log"
        self.guest = self.base / "C.zip"
        self.host.write_bytes(fixture())
        self.archive(fixture(role="C"))

    def archive(self, content, extra=False):
        with zipfile.ZipFile(self.guest, "w", compression=zipfile.ZIP_DEFLATED) as z:
            z.writestr("UE4SS.log", content)
            z.writestr("launcher.txt", MARK)
            z.writestr("coop_in.log", MARK)
            z.writestr("coop_out.log", MARK)
            if extra:
                z.writestr("other.txt", "unrecognized")

    def invoke(self, *args, expected=0):
        out = StringIO()
        with redirect_stdout(out):
            self.assertEqual(cli.main(list(map(str, args))), expected)
        text = out.getvalue()
        for sensitive in (MARK, ROLE_ID, str(self.base), "untrusted", "Users/Example", "10.0.0.10"):
            self.assertNotIn(sensitive, text)
        return text

    def test_pair_file_zip_either_order(self):
        for a, b in ((self.host, self.guest), (self.guest, self.host)):
            out = self.invoke(a, b)
            self.assertIn("Общая сводка", out)
            self.assertIn("40.00 / 60.00", out)
            self.assertIn("1.50 / 2.00", out)
            self.assertLess(out.index("H · 701"), out.index("C · 701"))

    def test_old_pilots_and_missing_side(self):
        self.assertIn("Один журнал", self.invoke(self.guest))
        old = data("open start", "event session claim 0")
        self.host.write_bytes(old)
        self.assertIn("отдельно", self.invoke(self.guest, self.host))
        self.archive(old.replace(b"role=H", b"role=C"))
        self.assertIn("Общая сводка", self.invoke(self.guest, self.host))

    def test_no_join_on_ambiguous_logs(self):
        self.assertIn("отдельно", self.invoke(self.host, self.host))
        for other in (fixture(run="22334455"), fixture() + fixture(run="12345678"),
                      fixture().replace(b"n=2 ", b"n=3 "), fixture() + b"[Coop] diag7 truncated",
                      fixture().replace(b" 701\n", b" 702\n"), fixture() + row(6, "open resume"),
                      fixture().replace(b"events=2", b"events=3"), fixture().replace(b"failed=0", b"failed=1"),
                      data("open start", "limit night skipped=3", window(0, skipped=3)),
                      data("open start", "event session version 701", "stats perf span=10 x=1")):
            self.host.write_bytes(other)
            out = self.invoke(self.host, self.guest)
            self.assertIn("отдельно", out)
            self.assertNotIn("Общая сводка", out)

    def test_hidden_fields_and_editor_names(self):
        self.host.write_bytes(
            b"Users/Example/private.log: " + MARK.encode() + b" 10.0.0.10\n" +
            data("open start", "event perf fault 1 20 235", "event net untrusted 9900",
                 "event perf fault 2 99 101", "event perf slow 950 32000",
                 "stats net span=100 untrusted=10000 callback_error=2", window(4)))
        out = self.invoke("--around", "H#2", self.host)
        self.assertIn("main.lua:235", out)
        self.assertIn("неизвестное событие", out)
        self.assertIn("ошибок обработчика 2", out)
        self.assertIn("интервал 950 мс", out)
        self.assertNotIn("9900", out)

    def test_reconnect_and_stop(self):
        payload = data("open start", "event session transition 2 3", "event session transition 3 4",
                       window(2, kind="link")) + row(5, "open resume", link=2)
        payload += row(6, "event session transition 4 3", link=2, t=1520)
        payload += row(7, "event session ended", link=2, t=2000)
        payload += row(8, "event session transition 4 5", link=2, t=2050)
        payload += row(9, window(3, "stop"), link=2, t=2050)
        self.host.write_bytes(payload)
        out = self.invoke(self.host)
        self.assertIn("1.50 с", out)
        self.assertIn("завершение пары (H#7)", out)
        self.assertIn("BLOCKED", out)

    def test_time_selector_local_clock_midnight(self):
        self.host.write_bytes(row(1, "open start") +
                              row(2, "event cargo grip 3", clock="23:59:59.975") +
                              row(3, "event cargo release 2", clock="00:00:01.250") +
                              row(4, "event cargo delete 2", clock="00:00:16.001"))
        out = self.invoke("--at", "H@00:00:00", self.host)
        self.assertIn("H#2 · 23:59:59.975", out)
        self.assertIn("H#3 · 00:00:01.250", out)
        self.assertNotIn("cargo.delete", out)
        self.assertIn("нет записанных событий", self.invoke("--at", "H@12:34:00", self.host, expected=1))

    def test_lookup_bounded_and_role_specific(self):
        self.assertIn("нужен один", self.invoke("--around", "C#1", self.host, expected=1))
        self.assertIn("вне", self.invoke("--around", "H#99999", self.host, expected=1))
        self.assertIn("нет местных", self.invoke("--at", "H@00:22:07", self.host, expected=1))
        self.host.write_bytes(data("open start", *["event session claim 0"] * 50))
        out = self.invoke("--around", "H#26", self.host)
        self.assertIn("Показано 9 из 50", out)
        self.assertIn("H#26", out)
        self.assertEqual(out.count("session.claim"), 9)

    def test_malformed_cli_and_input_errors(self):
        self.invoke("--help")
        for args in ([], ["--around"], ["--around", "C#0", self.guest],
                     ["--at", "X@01:22:00", self.guest], ["--at", "H@24:31:00", self.guest],
                     ["--hello", self.guest], [self.host] * 3):
            self.invoke(*args, expected=2)
        self.archive(fixture(), extra=True)
        self.invoke(self.guest, expected=2)
        self.invoke(self.host, self.base / MARK, expected=2)
        self.host.write_bytes(b"ST6 " + MARK.encode() + b"\n")
        self.assertIn("analyze_match.py", self.invoke(self.host, expected=2))
        with patch.object(cli, "read", side_effect=cli.reader.TooLarge):
            self.assertIn("лимит", self.invoke(self.host, expected=2))
        with patch.object(cli, "read", side_effect=OSError(MARK)):
            self.invoke(self.host, expected=2)

    def test_script_from_unrelated_directory(self):
        for args in ([self.host, self.guest], ["--around", "H#2", self.host]):
            run = subprocess.run([sys.executable, "-B", "-X", "utf8", str(ROOT / "tools/analyze_diagnostics.py"),
                                  *map(str, args)], cwd=self.base, capture_output=True, encoding="utf8", timeout=30)
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertEqual(run.stderr, "")
            self.assertIn("Sync Test 7", run.stdout)
            self.assertNotIn(MARK, run.stdout)
        self.assertEqual(set(self.base.iterdir()), {self.host, self.guest})

    def test_vocabulary_follows_lua(self):
        scripts = ROOT / "mod/ue4ss/Mods/LastCaretakerCoop/Scripts"
        source = (scripts / "coop_diag.lua").read_text("utf8")
        names = source.split("local names = [[\n")[1].split("]]")[0].split()
        self.assertEqual(tuple(names), vocabulary.SOURCES)
        self.assertEqual(len(names), len(set(names)))
        self.assertLessEqual({f.stem for f in scripts.glob("*.lua")}, set(names))
        for p in scripts.glob("*.lua"):
            for domain, op in re.findall(r"""\.event\(\s*["'](\w+)["']\s*,\s*["'](\w+)["']""",
                                         p.read_text("utf8")):
                self.assertIn(op, vocabulary.OPERATIONS.get(domain, ()))


if __name__ == "__main__":
    unittest.main()
