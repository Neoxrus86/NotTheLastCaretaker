"""Synthetic, offline tests for the standalone after-match report."""
from contextlib import redirect_stdout
import importlib.util
from io import StringIO
from pathlib import Path
import stat
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile

TOOL = Path(__file__).resolve().parents[2] / "tools" / "analyze_match.py"
SPEC = importlib.util.spec_from_file_location("match_reader", TOOL)
reader = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(reader)
START = "session7 LOADING checking selected save"
HOST = "session7 host confirmed advancing world clock for guest"
GUEST = "session7 LOADING live host confirmed, verifying guest import"
LOCAL = "session7 WAITING local save verified, waiting for the other game"
READY = "session7 READY both loads verified"
OFFLINE = "session7 PAUSED bridge offline, waiting for the same games"
RECHECK = "session7 PAUSED bridge reconnected, checking the same games"
END = ". Close both games and bridges, then share the save again."
MARKER = "NEVER_ECHO"


def log(*messages, hour=8):
    prefix = f"[2001-02-03 {hour:02d}:04:05.0000000] [Lua] [Coop] "
    return "".join(prefix + message + "\n" for message in messages).encode("utf-8")


def at(second, message):
    mark = f"08:{second // 60:02}:{second % 60:02}.0000000".encode()
    return log(message).replace(b"08:04:05.0000000", mark)


def hull(roll="1.000", phase="0.500", opposite="2/6", n=10, missing=False, power=True):
    wave = "waveMAE=missing wavePeak=missing" if missing else "waveMAE=2.00cm wavePeak=4.25cm"
    battery = f" gridPairs={n} amountRawMAE=0.010 capacityRawMAE=0.000" if power else ""
    return (f"hull7 pairs={n} phaseMAE={phase}s guestMinusHost=-0.123s {wave} "
            f"zMAE=14.89cm pitchMAE=0.342deg rollMAE={roll}deg opposite={opposite}"
            f"{battery} waveSamples={0 if missing else 2*n}/{4*n}")


class AnalyzeMatchTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.raw = self.folder / (MARKER + ".log")
        self.zip = self.folder / (MARKER + ".zip")

    def archive(self, payload, mode=zipfile.ZIP_DEFLATED):
        with zipfile.ZipFile(self.zip, "w", mode) as z:
            z.writestr("launcher.txt", log(READY, MARKER))
            z.writestr("coop_in.log", MARKER)
            z.writestr("coop_out.log", MARKER)
            z.writestr("UE4SS.log", payload)

    def run_tool(self, *files, code=0):
        output = StringIO()
        with redirect_stdout(output):
            status = reader.main([str(p) for p in files])
        text = output.getvalue()
        self.assertEqual(status, code, text)
        self.assertNotIn(MARKER, text)
        self.assertNotIn(str(self.folder), text)
        self.assertNotIn("[Coop]", text)
        self.assertNotIn("2001-02", text)
        return text

    def test_two_module_kinds_count_independent_directions(self):
        panel = "BP_Module_Rotator_Solar_Panel_Level2_New_C"
        wind = "BP_Module_WindTurbine_Small_C"
        a = [f"build4 native result {panel}"] * 7
        a += [f"build4 sent {panel} frame=BP_Boat_Barge_C mount=V"] * 5
        a += [f"build4 registered {wind}"] * 3
        b = [f"build4 registered {panel}"] * 5
        b += [f"build4 native result {wind}", f"build4 sent {wind} frame=BP_Boat_Barge_C mount=R"] * 3
        self.raw.write_bytes(log(*a))
        self.archive(log(*b, hour=1))
        text = self.run_tool(self.raw, self.zip)
        left, right = text.split("Журнал 2")
        for part, kind, results in ((left, "Солнечные панели ур. 2", (7, 5, 0)),
                                    (left, "Малые ветряки", (0, 0, 3)),
                                    (right, "Солнечные панели ур. 2", (0, 0, 5)),
                                    (right, "Малые ветряки", (3, 3, 0))):
            self.assertIn(f"{kind} — местный результат {results[0]}, отправка {results[1]}, "
                          f"регистрация от напарника {results[2]}.", part)
        self.assertEqual(text.count("350 мс"), 2)
        self.assertEqual(text.count("роль не определена"), 2)
        self.assertEqual(text.count("Признаки версии ST7 не найдены"), 2)
        self.assertNotIn("BP_Module_", text)
        self.assertNotIn("Требуют внимания", text)

    def test_module_legacy_exact_lines_and_complete_records_only(self):
        wind = "BP_Module_WindTurbine_Small_C"
        valid = f"build4 sent {wind} frame=world mount="
        noise = [valid + MARKER, f"build4 registered {wind} {MARKER}", valid + "X",
                 f"build4 native result {wind}2", f"build4 registered {MARKER}",
                 f"build4 sent {wind} frame={MARKER} mount=V", "prefix " + valid]
        self.raw.write_bytes(log(START, *noise) + log(valid).rstrip(b"\n"))
        self.assertNotIn("строк build4", self.run_tool(self.raw))
        self.raw.write_bytes(log(START, valid, *noise, valid).replace(b"\n", b"\r\n"))
        text = self.run_tool(self.raw)
        self.assertIn("Малые ветряки — местный результат 0, отправка 2, регистрация от напарника 0.", text)
        self.assertNotIn("Солнечные панели", text)
        self.assertEqual(text.count("350 мс"), 1)
        self.assertNotIn("Признаки версии ST7 не найдены", text)

    def test_two_roles_two_clocks_no_pair_inference(self):
        example = "7" * 17
        self.raw.write_bytes(b"\xef\xbb\xbf" + log(
            START, f"autoload: loading {example}/{example}_AutoSave_0: true", LOCAL, HOST, READY,
            "profile6 checkpoint offered", "profile6 guest checkpoint confirmed for slot AutoSave_0",
            hour=22).replace(b"\n", b"\r\n"))
        self.archive(log(START, "session7 WAITING guest waiting in menu for two seconds of advancing host game time",
                         GUEST, "autoload: loading <account>/<account>_0: true", LOCAL, READY,
                         "profile6 restored verified guest bag", "profile6 saved local checkpoint", hour=2))
        before = {p: p.read_bytes() for p in self.folder.iterdir()}
        text = self.run_tool(self.raw, self.zip)
        self.assertIn("признаки хоста", text)
        self.assertIn("признаки гостя", text)
        self.assertIn("не доказывают общую сессию", text)
        self.assertEqual(text.count("подтверждения обеих загрузок (1)"), 2)
        self.assertEqual(text.count("запрос перехода принят"), 2)
        for phrase in ("ответы гостя с подтверждением", "местные записи", "восстановления"):
            self.assertIn(phrase, text)
        for fragment in (example, "AutoSave", "<account>", "READY", "profile6"):
            self.assertNotIn(fragment, text)
        self.assertEqual(before, {p: p.read_bytes() for p in self.folder.iterdir()})

    def test_pause_is_not_a_resumed_game_before_first_confirmation(self):
        self.raw.write_bytes(log(START, OFFLINE, LOCAL, READY, OFFLINE, RECHECK, READY,
                                 "session7 PAUSED no live reply, waiting for the same game"))
        text = self.run_tool(self.raw)
        for fragment in ("паузы (4)", "мост вне связи (2)", "повторные подтверждения после паузы (1)",
                         "подтверждения обеих загрузок (2)", "отметка сессии — пауза"):
            self.assertIn(fragment, text)

    def test_new_load_resets_paused_segment(self):
        self.raw.write_bytes(log(START, HOST, READY, OFFLINE, "session7 WORLD_CHANGED local world unloaded" + END,
                                 START, GUEST, READY, "session7 PEER_CHANGED peer ended its world" + END))
        text = self.run_tool(self.raw)
        self.assertIn("признаки обеих ролей", text)
        self.assertIn("выгрузка мира (2)", text)
        self.assertNotIn("повторные подтверждения", text)
        self.assertNotIn("изменение мира или участника", text)

    def test_false_ready_and_torn_tail(self):
        self.raw.write_bytes(log(START, "autoload: loading <account>/<account>_0: true", "state: active",
                                 "ready", "name tag: " + READY, READY + " ignored", READY).rstrip(b"\n"))
        text = self.run_tool(self.raw)
        self.assertIn("о сверке обеих загрузок не найдено", text)
        self.assertIn("неполные", text)
        self.assertNotIn("подтверждения обеих загрузок", text)

    def test_legacy_only_and_no_slot_inference(self):
        self.raw.write_bytes(log("profile6 checkpoint offered", "profile6 guest checkpoint skipped for slot 8",
                                 "profile6 save image timed out"))
        text = self.run_tool(self.raw)
        self.assertIn("Признаки версии ST7 не найдены", text)
        self.assertIn("гость пропустил запись", text)
        self.assertIn("проблемы при проверке сохранения", text)
        self.assertNotIn("8", text)
        self.raw.write_bytes(log("profile6 guest checkpoint confirmed for slot 10", START))
        self.assertIn("роль не определена", self.run_tool(self.raw))

    def test_world_clock_only_identifies_local_role(self):
        tick = "clock H running raw=12000.235000 offset=-30.200000 sky=722.300000"
        for side, label in (("H", "хоста"), ("C", "гостя")):
            self.raw.write_bytes(log(tick.replace(" H ", f" {side} ")))
            text = self.run_tool(self.raw)
            self.assertIn("признаки " + label, text)
            self.assertIn("Признаки версии ST7 не найдены", text)
            self.assertIn("Сообщение о сверке обеих загрузок не найдено", text)
            self.assertNotIn("12000", text)
            self.assertNotIn("722.300000", text)
        self.raw.write_bytes(log(tick, tick.replace(" H ", " C ")))
        text = self.run_tool(self.raw)
        self.assertIn("признаки обеих ролей", text)
        self.assertIn("Возможны разные запуски", text)

    def test_peer_clock_and_noncanonical_values_are_not_owners(self):
        tick = "clock C running raw=15500.000000 offset=0.000000 sky=940.120000"
        self.raw.write_bytes(log(START, tick + " " + MARKER, tick[:-1],
                                 tick.replace("running", "waiting"),
                                 tick.replace(" C ", " guest readback "),
                                 tick.replace("15500", "12345678901"),
                                 tick.replace("sky=940.120000", "sky=-"),
                                 tick.replace("15500", "１"), "peer " + tick,
                                 "clock guest readback seq=8 raw=15500.000000 offset=0.000000"))
        text = self.run_tool(self.raw)
        self.assertIn("роль не определена", text)
        self.assertNotIn(MARKER, text)

    def test_noncanonical_data_and_unknown_events(self):
        invalid = log(READY).replace(b"08:04:05", b"30:04:05")
        self.raw.write_bytes(invalid + log("session7 FUTURE " + MARKER, START) +
                             log(READY).replace(b"[Lua]", b"[Other]") +
                             log(READY).replace(b"READY", b"\xffREADY"))
        text = self.run_tool(self.raw)
        self.assertIn("неполные", text)
        self.assertNotIn("подтверждения обеих загрузок", text)

    def test_truncated_new_segment_never_resumes_old_game(self):
        self.raw.write_bytes(log(READY, OFFLINE, LOCAL, READY))
        text = self.run_tool(self.raw)
        self.assertIn("Возможны разные запуски", text)
        self.assertNotIn("повторные подтверждения", text)

    def test_blocked_and_failed_import(self):
        self.raw.write_bytes(log("session7 BAD_SAVE save import failed" + END,
                                 "autoload: SAVE IMPORT FAILED; staying in the main menu: " + MARKER,
                                 "session7 BLOCKED no verified autoload in this game" + END,
                                 "session7 REUSED bridge already used by a game" + END,
                                 "session7 PEER_CHANGED peer game restarted" + END))
        text = self.run_tool(self.raw)
        for label in ("загрузка отклонена", "ошибка импорта", "блокировка обмена", "повторное использование",
                      "изменение мира или участника"):
            self.assertIn(label, text)

    def test_night_gap_count_excludes_end_and_private_detail(self):
        self.raw.write_bytes(log(HOST, READY, "enemy7 confirmed Night gap id=418132 birth=81722 seconds=5.24 frames=44 target=7",
                                 "enemy7 Night gap end id=418132 birth=81722 observed=9.40 reason=offer",
                                 "enemy7 queue scans=8 full=1 busy=0", "enemy5 survivor reoffer prior=418132 new=418133"))
        text = self.run_tool(self.raw)
        self.assertIn("проблема со сверкой противников (1)", text)
        for hidden in ("418132", "81722", "418133", "target=", "enemy7"):
            self.assertNotIn(hidden, text)

    def test_danger_categories_never_echo_details(self):
        self.raw.write_bytes(log("cargo7 delete unconfirmed — тест id=? state=tomb class=" + MARKER,
                                 "chest4 suspended " + MARKER, "inventory4 write refused, restored=false engine=nil",
                                 "slot7 warning, imported guest slot unavailable. " + MARKER,
                                 "profile6 no checkpoint for this image, cannot restore guest bag, kept imported contents",
                                 "profile6 restore failed, inspect the local checkpoint",
                                 "build4 creation unconfirmed, no retry " + MARKER, "quests unconfirmed " + MARKER,
                                 "recycler7 readback expired id=" + MARKER,
                                 "enemy5 unconfirmed contact id=1 age=0.01s",
                                 "cable7 length unconfirmed, left unchanged (" + MARKER + ")",
                                 "phone7 journal readback event=1 index=2 matched=false", "error: " + MARKER))
        text = self.run_tool(self.raw)
        for label in ("удаление груза не подтверждено", "обмен с ящиком приостановлен", "возврат инвентаря",
                      "импортированный слот", "нет точки", "восстановление не подтверждено", "проверка постройки",
                      "задание не подтверждено", "измельчителя", "звонком", "ошибка мода", "До повторного подбора",
                      "сверкой противников", "троса или кабеля"):
            self.assertIn(label, text)

    def test_xp_handshake_observations_are_not_sent_events(self):
        self.raw.write_bytes(log("xp7 paired", "xp7 boundary local source=1 delta=137 unshared",
                                 "xp7 boundary matched 41", "xp7 boundary ambiguous 42 skip",
                                 "xp7 boundary local source=3 delta=" + MARKER + " unshared",
                                 "xp7 boundary matched 43 " + MARKER))
        text = self.run_tool(self.raw)
        self.assertIn("оставлено локально при подключении (1)", text)
        self.assertIn("совпадения при подключении (1)", text)
        self.assertIn("расхождение или задержка сверки (1)", text)
        self.assertNotIn("местные события (1)", text)
        self.assertNotIn("подтверждённые начисления (1)", text)
        self.assertNotIn("137", text)
        self.assertNotIn(MARKER, text)

    def test_xp_verification_is_not_a_sum(self):
        self.raw.write_bytes(log("xp7 paired", "xp7 local 1 source=2 delta=137 keyed=true",
                                 "xp7 verified 1 source=2 added=137", "xp7 received 1 source=2 delta=137 ok",
                                 "xp7 receipt 2 native", "xp7 no receipt 3", "xp7 received 4 source=2 delta=137 skip",
                                 "xp7 bilateral veto 4 skip", "xp7 suspended " + MARKER))
        text = self.run_tool(self.raw)
        for label in ("подтверждённые начисления (1)", "нет квитанции (1)", "получены квитанции (1)",
                      "пропуски (1)", "обмен приостановлен (1)"):
            self.assertIn(label, text)
        self.assertNotIn("137", text)
        self.assertNotIn("xp7", text)

    def test_xp_checked_series_redact_protocol_and_keep_issue_counts_separate(self):
        self.raw.write_bytes(log("xp7 paired", "xp7 bilateral span 1",
                                 "xp7 ambiguous history source=1 total=137 local=1 peer=2 skip",
                                 "xp7 ambiguous series source=1 retained=137",
                                 "xp7 ambiguous components source=1 matched=2 retained=137",
                                 "xp7 ambiguous remainder source=1 retain=137",
                                 "x7\tE\tH\t" + MARKER + "\t2\t1\t1\t137\tu\t0\t0\t2.3"))
        text = self.run_tool(self.raw)
        self.assertIn("расхождение или задержка сверки (2)", text)
        self.assertIn("разбор дополнительных наград (3)", text)
        self.assertNotIn("подтверждённые начисления", text)
        self.assertNotIn("137", text)
        self.assertNotIn("2.3", text)
        self.assertNotIn("xp7", text)

    def test_hull_after_ready_thresholds_and_guest_without_samples(self):
        rows = (at(0, HOST) + at(0, READY) + at(1, hull(n=1, opposite="1/1"))
                + at(11, hull("4.000")) + at(21, hull()) + at(31, hull(phase="0.499", missing=True))
                + at(41, hull("0.999", opposite="0/3", power=False)))
        self.archive(rows)
        self.raw.write_bytes(log(GUEST, READY))
        text = self.run_tool(self.zip, self.raw)
        self.assertIn("разница крена от 1° — 2 из 3, до 2 подряд", text)
        self.assertIn("времени волн от 0,5 с — 2 из 3.", text)
        self.assertIn("в разные стороны в 4 из 15 замеров", text)
        self.assertEqual(text.count("недостаточно данных для сравнения"), 1)
        self.assertNotIn("Требуют внимания", text)
        for hidden in ("0.123", "0.342", "14.89", "4.25", "0.010", "hull7"):
            self.assertNotIn(hidden, text)

    def test_grid_weights_by_meter_pairs_and_excludes_missing(self):
        a = hull().replace("0.010", "0.120")
        b = hull().replace("gridPairs=10", "gridPairs=5").replace("0.010", "0.300")
        b = b.replace("capacityRawMAE=0.000", "capacityRawMAE=0.090")
        sparse = hull().replace("gridPairs=10", "gridPairs=4").replace("0.010", "900.000")
        self.archive(at(0, READY) + at(10, sparse) + at(20, a) + at(30, hull(power=False))
                     + at(40, b) + at(50, sparse))
        text = self.run_tool(self.zip)
        self.assertIn("пар замеров 15, интервалов 2 из 4", text)
        self.assertIn("разница запаса — 0,18, ёмкости — 0,03", text)
        self.assertIn("за интервал — 0,30", text)
        self.assertIn("Мощность в кВт по ним определить нельзя", text)
        for token in ("900", "gridPairs", "RawMAE", "Требуют внимания"):
            self.assertNotIn(token, text)

    def test_grid_silence_does_not_mean_a_match(self):
        rows = at(0, READY) + at(10, hull()) + at(20, hull(power=False))
        self.raw.write_bytes(rows + at(21, OFFLINE) + at(30, hull()) + at(31, READY)
                             + at(41, hull()) + at(51, hull().replace("gridPairs=10", "gridPairs=1")))
        text = self.run_tool(self.raw)
        self.assertIn("мало парных замеров", text)
        self.assertNotIn("разница запаса", text)
        self.assertIn("разница крена от 1° — 2 из 2", text)
        self.raw.write_bytes(log(GUEST, READY))
        self.assertNotIn("разница запаса", self.run_tool(self.raw))

    def test_grid_ignores_invalid_or_private_values(self):
        for bad in ("100000000.001", "nan", "999999999.999", "-1.000", MARKER, "0.111 " + MARKER):
            row = hull().replace("0.010", bad)
            self.raw.write_bytes(at(0, READY) + at(10, hull()) + at(20, row))
            text = self.run_tool(self.raw)
            self.assertIn("неполные", text)
            self.assertNotIn("разница запаса", text)
        high = hull().replace("0.010", "98765432.123")
        self.raw.write_bytes(at(0, READY) + at(10, hull()) + at(20, high))
        text = self.run_tool(self.raw)
        self.assertNotIn("98765432", text)
        self.assertIn("от 1000", text)
        self.assertIn("ёмкости — меньше 0,01", text)

    def test_hull_chains_do_not_span_pauses_or_gaps(self):
        rows = (at(0, READY) + at(10, hull()) + at(20, hull()) + at(30, hull())
                + at(32, OFFLINE) + at(40, hull()) + at(41, READY)
                + at(51, hull()) + at(61, hull()) + at(71, hull()) + at(90, hull())
                + at(100, hull()) + at(110, hull()))
        self.raw.write_bytes(rows)
        text = self.run_tool(self.raw)
        self.assertIn("разница крена от 1° — 6 из 6, до 2 подряд", text)
        self.assertIn("времени волн от 0,5 с — 6 из 6, до 2 подряд", text)
        self.assertIn("повторные подтверждения после паузы (1)", text)

    def test_hull_no_tilt_or_partial_coverage_is_not_an_all_clear(self):
        for rows in (at(1, hull()) + at(11, hull()) + at(21, hull()),
                     at(1, READY) + at(2, hull()) + at(12, hull()),
                     at(1, READY) + at(12, hull()) + at(22, hull(n=4, opposite="0/0")),
                     at(1, READY) + at(12, hull()) + at(21, hull()).rstrip(b"\n"),
                     at(1, READY) + at(12, hull()) + at(11, hull()),
                     at(1, READY) + at(11, hull()) + at(12, START) + at(22, hull())):
            self.raw.write_bytes(rows)
            text = self.run_tool(self.raw)
            self.assertIn("недостаточно данных для сравнения", text)
            self.assertNotIn("разница крена от", text)
        self.raw.write_bytes(at(1, READY) + at(11, hull()) + at(21, hull("0.000", opposite="0/0")))
        text = self.run_tool(self.raw)
        self.assertIn("разница крена от 1° — 0 из 1", text)
        self.assertIn("недостаточно замеров с креном", text)

    def test_valid_local_clock_measurements_do_not_split_good_hull_windows(self):
        clock = "hull7 localClock elapsed=0.906s waterStep=0.712s shortfall=0.194s paused=false dilation=1.000"
        head = at(0, READY) + at(10, hull())
        self.raw.write_bytes(head + at(11, clock) + at(20, hull())
                             + at(21, clock.replace("false", "true").replace("0.194", "0.193"))
                             + at(30, hull(n=2, opposite="0/0")))
        text = self.run_tool(self.raw)
        self.assertIn("пар замеров 10, интервалов 1 из 1.", text)
        self.assertIn("поздних сводок 1, пар 2", text)
        self.assertIn("записей 2, из них с отметкой паузы 1.", text)
        self.assertIn("за один замер 194 мс.", text)
        self.assertNotIn("0.906", text)

    def test_invalid_local_clock_readings_are_not_evidence(self):
        clock = "hull7 localClock elapsed=0.906s waterStep=0.712s shortfall=0.194s paused=false dilation=1.000"
        for row in (clock + MARKER, clock.replace("194", "192"), clock.replace("194", "179"),
                    clock.replace("0.906", "61.000"), clock.replace("1.000", "100.001"),
                    clock.replace("false", "n/a"), clock[:-1]):
            self.raw.write_bytes(at(0, READY) + at(10, hull()) + at(11, row) + at(20, hull()))
            text = self.run_tool(self.raw)
            self.assertNotIn("Замедление местных часов", text)
            self.assertNotIn("Бортовая сеть", text)
            self.assertNotIn(MARKER, text)

    def test_save_offers_need_distinct_visible_answers(self):
        offer = "profile6 checkpoint offered"
        ok = "profile6 guest checkpoint confirmed for slot 8"
        skip = "profile6 guest checkpoint skipped for slot AutoSave_0"
        self.raw.write_bytes(log(READY, offer, ok, offer, skip))
        text = self.run_tool(self.raw)
        self.assertNotIn("без видимого", text)
        self.assertIn("гость пропустил запись (1)", text)
        self.raw.write_bytes(log(READY, offer, offer, ok, ok, skip, offer))
        text = self.run_tool(self.raw)
        self.assertIn("запросов без видимого ответа (2)", text)
        self.assertIn("ответов без видимого запроса (2)", text)
        self.assertIn("ответы гостя с подтверждением (2)", text)

    def test_save_offers_do_not_pair_across_a_pause_or_incomplete_record(self):
        offer = "profile6 checkpoint offered"
        ok = "profile6 guest checkpoint confirmed"
        for cut in (log(OFFLINE, READY), log(START), log("session7 ignored"),
                    log("world session closed"), log("hull7 pairs=1"),
                    log("profile6 guest checkpoint confirmed for slot " + MARKER),
                    log("profile6 skipped busy save"), log("invalid").replace(b"invalid", b"bad\xff")):
            self.raw.write_bytes(log(READY, offer) + cut + log(ok))
            text = self.run_tool(self.raw)
            self.assertIn("запросов без видимого ответа (1)", text)
            self.assertIn("ответов без видимого запроса (1)", text)
            self.assertNotIn(MARKER, text)

    def test_an_offer_does_not_need_a_local_write_in_the_same_log(self):
        self.raw.write_bytes(log(READY, "profile6 checkpoint offered",
                                 "cable7 mooring final unchanged",
                                 "profile6 guest checkpoint confirmed for slot AutoSave_0"))
        text = self.run_tool(self.raw)
        self.assertIn("из них для автосохранений (1)", text)
        self.assertNotIn("без видимого", text)
        self.raw.write_bytes(log(READY, "profile6 saved local checkpoint"))
        self.assertNotIn("без видимого", self.run_tool(self.raw))

    def test_incomplete_window_or_world_close_stops_snapshot_matching(self):
        reply = "snapshot: peer responded"
        for cut in ("world session closed", "hull7 pairs=1"):
            self.raw.write_bytes(log(READY, OFFLINE, READY, cut, reply))
            self.assertNotIn("с ответом на запрос снимка", self.run_tool(self.raw))
            self.raw.write_bytes(log(READY, OFFLINE, cut, READY, reply))
            self.assertNotIn("повторные подтверждения после паузы", self.run_tool(self.raw))

    def test_prior_hull_format_does_not_cut_checkpoints_or_supply_wave_coverage(self):
        offer = "profile6 checkpoint offered"
        reply = "profile6 guest checkpoint confirmed"
        legacy = hull().split(" waveSamples=")[0]
        self.raw.write_bytes(log(READY, OFFLINE, READY, offer, legacy, reply, "snapshot: peer responded"))
        text = self.run_tool(self.raw)
        self.assertIn("с ответом на запрос снимка (1)", text)
        self.assertNotIn("без видимого", text)
        self.assertIn("недостаточно данных", text)
        for invalid in (legacy + "!", legacy[:-3], legacy.replace("2/6", "7/6")):
            self.raw.write_bytes(log(READY, offer, invalid, reply))
            self.assertIn("запросов без видимого ответа (1)", self.run_tool(self.raw))

    def test_foreign_guest_events_break_host_receipts_only(self):
        start = "cable7 mooring waiting for final sockets"
        back = "cable7 mooring final unchanged"
        offer = "profile6 checkpoint offered"
        reply = "profile6 guest checkpoint confirmed"
        for guest in ("water7 guest wide step_ms=20", "profile6 saved local checkpoint"):
            self.raw.write_bytes(log(READY, start, offer, guest, reply, back))
            text = self.run_tool(self.raw)
            self.assertIn("запросов без видимого ответа (1)", text)
            self.assertIn("ожиданий без итоговой отметки (1)", text)
            self.raw.write_bytes(log(READY, start, guest, back))
            self.assertNotIn("ожиданий без итоговой отметки", self.run_tool(self.raw))

    def test_a_guest_observation_before_a_host_offer_breaks_only_that_interval(self):
        wait = "cable7 mooring waiting for final sockets"
        back = "cable7 mooring final unchanged"
        offer = "profile6 checkpoint offered"
        reply = "profile6 guest checkpoint confirmed"
        self.raw.write_bytes(log(READY, wait, "profile6 saved local checkpoint", offer,
                                 reply, back, wait, offer, reply, back))
        text = self.run_tool(self.raw)
        self.assertIn("ожиданий без итоговой отметки (1)", text)
        self.assertIn("предложений записать профиль от начала ожидания до итога (1)", text)
        self.assertNotIn("без видимого", text)

    def test_mooring_length_request_closed_without_assuming_outcome(self):
        closed = "cable7 length request window closed"
        self.raw.write_bytes(log(READY, "cable7 mooring final unchanged", closed, closed + " " + MARKER))
        text = self.run_tool(self.raw)
        self.assertIn("прежние крепления (1)", text)
        self.assertIn("закончил ждать запрос на коррекцию длины (1)", text)
        self.assertNotIn("подтверждена хостом", text)
        self.assertNotIn("проблема со сверкой троса", text)
        self.raw.write_bytes(log(READY, closed, "cable7 length unconfirmed, left unchanged (expired)"))
        self.assertIn("проблема со сверкой троса или кабеля (1)", self.run_tool(self.raw))

    def test_mooring_receipts_are_separate_from_checkpoint_receipts(self):
        wait = "cable7 mooring waiting for final sockets"
        offer = "profile6 checkpoint offered"
        back = "cable7 mooring final unchanged"
        confirmed = "profile6 guest checkpoint confirmed for slot 8"
        self.raw.write_bytes(log(READY, wait, offer, confirmed, back, wait, back, offer,
                                 "cable7 length host confirmed original pair"))
        text = self.run_tool(self.raw)
        self.assertIn("Швартовка — ожидание (2), прежние крепления (2)", text)
        self.assertIn("длина исходной пары подтверждена хостом (1)", text)
        self.assertIn("предложений записать профиль от начала ожидания до итога (1)", text)
        self.assertNotIn("ожиданий без итоговой отметки", text)
        self.assertIn("ответы гостя с подтверждением (1)", text)

    def test_mooring_does_not_pair_across_a_cut_or_claim_a_save(self):
        wait = "cable7 mooring waiting for final sockets"
        suffix = log("cable7 mooring final connected")
        for cut in (log(OFFLINE, READY), log(START), log("session7 ignored"),
                    log("world session closed"), log("hull7 pairs=1"),
                    log("cable7 stopped: " + MARKER), log("invalid").replace(b"invalid", b"bad\xff")):
            self.raw.write_bytes(log(READY, wait, "profile6 checkpoint offered") + cut + suffix)
            text = self.run_tool(self.raw)
            self.assertIn("новое соединение (1)", text)
            self.assertIn("ожиданий без итоговой отметки (1)", text)
            self.assertNotIn("предложений записать профиль", text)
            self.assertNotIn(MARKER, text)

    def test_mooring_closure_needs_complete_messages(self):
        wait = "cable7 mooring waiting for final sockets"
        end = "cable7 mooring final removed"
        self.raw.write_bytes(log(READY, end, wait, wait, end + MARKER, wait + MARKER))
        text = self.run_tool(self.raw)
        self.assertIn("ожидание (2), снятие (1)", text)
        self.assertIn("ожиданий без итоговой отметки (2)", text)
        self.assertNotIn(MARKER, text)

    def test_mooring_events_do_not_pair_across_incomplete_state(self):
        wait = "cable7 mooring waiting for final sockets"
        offer = "profile6 checkpoint offered"
        end = "cable7 mooring final connected"
        for damaged in ("cable7 mooring final", "cable7 mooring waiting", "cable7 mooring " + MARKER):
            self.raw.write_bytes(log(READY, wait, offer, damaged, end))
            text = self.run_tool(self.raw)
            self.assertIn("ожиданий без итоговой отметки (1)", text)
            self.assertNotIn("предложений записать профиль", text)
            self.assertNotIn(MARKER, text)

    def test_mooring_repeated_wait_and_a_free_final_do_not_reuse_an_offer(self):
        wait = "cable7 mooring waiting for final sockets"
        offer = "profile6 checkpoint offered"
        end = "cable7 mooring final unchanged"
        self.raw.write_bytes(log(READY, wait, offer, wait, end, offer, end, wait, offer, offer, end))
        text = self.run_tool(self.raw)
        self.assertIn("ожиданий без итоговой отметки (1)", text)
        self.assertIn("предложений записать профиль от начала ожидания до итога (2)", text)
        self.assertNotIn("с подтверждением", text)

    def test_unconfirmed_final_is_a_cable_warning_and_not_a_success(self):
        self.raw.write_bytes(log(READY, "cable7 mooring waiting for final sockets",
                                 "cable7 mooring final sockets not confirmed", "cable7 mooring final unchanged"))
        text = self.run_tool(self.raw)
        self.assertIn("крепления не подтверждены (1)", text)
        self.assertIn("проблема со сверкой троса или кабеля (1)", text)
        self.assertNotIn("ожиданий без итоговой отметки", text)

    def test_hull_grid_and_bias_ignore_a_whole_replayed_segment(self):
        sample = hull().replace("-0.123", "0.500")
        run = at(0, READY) + at(10, sample) + at(20, sample)
        self.raw.write_bytes(run + run)
        text = self.run_tool(self.raw)
        self.assertIn("Средняя разница времени волн от 0,5 с — 1 из 1.", text)
        self.assertIn("строгих интервалов с опережением гостя 1, с отставанием 0.", text)
        self.assertIn("пар замеров 10, интервалов 1 из 1.", text)
        self.raw.write_bytes(run + run + at(30, sample))
        text = self.run_tool(self.raw)
        self.assertIn("пар замеров 20, интервалов 2 из 2.", text)
        self.assertIn("строгих интервалов с опережением гостя 2, с отставанием 0.", text)

    def test_hull_and_grid_reject_host_windows_in_guest_segment(self):
        sample = hull()
        self.raw.write_bytes(at(0, GUEST) + at(0, READY) + at(10, sample) + at(20, sample))
        text = self.run_tool(self.raw)
        self.assertIn("недостаточно данных для сравнения", text)
        self.assertNotIn("Бортовая сеть", text)
        self.assertNotIn("Средняя разница времени волн", text)

    def test_hull_bias_separates_ahead_and_behind_without_echo(self):
        def row(bias):
            return hull(phase="0.893").replace("-0.123", bias)

        data = at(0, READY) + at(10, row("0.795"))
        for t, value in enumerate(("0.500", "0.815", "-0.500", "0.499", "-0.499", "0.000"), start=2):
            data += at(t * 10, row(value))
        self.archive(data + data)
        text = self.run_tool(self.zip)
        self.assertIn("интервалов с опережением гостя 2, с отставанием 1.", text)
        self.assertNotIn("0.815", text)
        self.assertNotIn("guestMinusHost", text)

    def test_hull_bias_keeps_sparse_separate_and_does_not_join_files(self):
        early = hull(n=2, opposite="0/0").replace("-0.123", "0.500")
        late = hull().replace("-0.123", "-0.500")
        header = at(0, READY) + at(10, early)
        rows = header + at(19, early) + at(49, late) + at(59, early) + at(69, late)
        self.raw.write_bytes(rows + rows)
        self.archive(header + at(20, early))
        text = self.run_tool(self.raw, self.zip)
        self.assertIn("строгих интервалов с опережением гостя 0, с отставанием 1.", text)
        self.assertIn("разреженных сводок с опережением гостя 1, с отставанием 1.", text)
        self.assertIn("разреженных сводок с опережением гостя 1, с отставанием 0.", text)

    def test_hull_bias_skips_warmup_foreign_and_malformed(self):
        ahead = hull().replace("-0.123", "0.500")
        header = at(0, READY) + at(10, ahead)
        for rows in (header + at(20, hull().replace("-0.123", "-0.499")),
                     header + at(41, ahead), header + at(20, ahead + MARKER),
                     header + at(11, OFFLINE) + at(20, ahead),
                     at(0, GUEST) + header + at(20, ahead) + at(30, ahead),
                     header + at(20, hull(phase="0.499").replace("-0.123", "0.500"))):
            self.raw.write_bytes(rows)
            self.assertNotIn("Среднее смещение времени волн", self.run_tool(self.raw))

    def test_hull_rejects_invalid_truncated_and_sensitive_values(self):
        valid = hull()
        for invalid in (hull("NaN"), hull("999.000"), hull(opposite="6/5"), hull(opposite="1/11"),
                        hull(phase="0.001"), valid + " " + MARKER, valid.replace("20/40", "41/40"),
                        valid.replace("20/40", "20/30"), valid.replace("20/40", "0/40"),
                        valid.replace("gridPairs=10", "gridPairs=11"), valid.replace("4.25cm", "0.01cm"),
                        valid.replace("pairs=10", "pairs=" + "1"*5000), valid[:-2]):
            self.raw.write_bytes(at(0, READY) + at(10, valid) + at(20, invalid) + at(30, valid))
            text = self.run_tool(self.raw)
            self.assertIn("недостаточно данных для сравнения", text)
            self.assertIn("неполные", text)
            self.assertNotIn("разница крена от", text)
        self.raw.write_bytes(at(0, READY) + at(10, valid) + at(20, "name tag: " + valid))
        self.assertIn("недостаточно данных", self.run_tool(self.raw))

    def test_night_tracking_pause_is_not_a_claim_or_gap(self):
        self.raw.write_bytes(log(GUEST, READY, *["enemy6 suspended Night id=33947"] * 11))
        text = self.run_tool(self.raw)
        self.assertIn("приостановки сопровождения (11)", text)
        for hidden in ("33947", "со сверкой противников", "Требуют внимания", "гибель противника"):
            self.assertNotIn(hidden, text)

    def test_four_independent_enemy_signals_and_no_extra_id(self):
        self.archive(log(HOST, READY, "enemy6 suspended Night id=789123",
                         "enemy7 confirmed Night gap id=789123 birth=82922 seconds=5.35 frames=27 target=3",
                         "enemy7 Night gap end id=789123 birth=82922 observed=9.50 reason=offer",
                         "enemy5 unconfirmed contact id=789123 age=0.70s",
                         "enemy5 unconfirmed kill id=789123 age=0.50s",
                         "enemy5 unconfirmed kill id=789123 age=0.50s " + MARKER,
                         "enemy6 suspended Night id=" + MARKER))
        text = self.run_tool(self.zip)
        for label in ("приостановки сопровождения (1)", "подтверждённая проблема со сверкой противников (1)",
                      "контакт не подтверждён сверкой противников (1)", "гибель противника не подтверждена (1)"):
            self.assertIn(label, text)
        self.assertNotIn("789123", text)
        self.assertNotIn("82922", text)

    def test_phone_call_context_and_journal_checks_are_independent(self):
        self.raw.write_bytes(log(HOST, READY, "phone7 linked barge power=true ring=true counter=7 day=8",
                                 "phone7 skipped unpaired or busy call", "phone7 idle journal reason=bound index=-"))
        self.archive(log(GUEST, READY, "phone7 linked barge power=true ring=false counter=7 day=6",
                         "phone7 native ring event=67893 counter=7 audio=true",
                         "phone7 journal unavailable event=67893 reason=bound",
                         "phone7 counters differ, mirror skipped", "phone7 idle journal reason=bound index=-"))
        text = self.run_tool(self.raw, self.zip)
        for label in ("телефон уже звонил (1)", "при проверке готовности (1)", "местный звонок (1)",
                      "из-за состояния привязки телефона (1)", "счётчики звонков различаются"):
            self.assertEqual(text.count(label), 1)
        for hidden in ("67893", "phone7", "ring=", "counter=", "day=", "bound"):
            self.assertNotIn(hidden, text)

    def test_ordinary_phone_logs_do_not_expand_report_or_break_hull(self):
        prefix = at(0, READY) + at(23, hull())
        tail = at(33, hull())
        self.raw.write_bytes(prefix + tail)
        reference = self.run_tool(self.raw)
        self.raw.write_bytes(prefix + at(25, "phone7 linked barge power=true ring=false counter=9 day=13")
                             + at(26, "phone7 idle journal reason=bound index=-")
                             + at(27, "phone7 native ring event=1 counter=9 audio=true")
                             + at(28, "phone7 journal readback event=1 index=2 matched=true") + tail)
        self.assertEqual(self.run_tool(self.raw), reference)

    def test_phone_guard_reasons_are_fixed_labels_only(self):
        self.raw.write_bytes(log(READY, "phone7 journal unavailable event=4 reason=pending-save",
                                 "phone7 journal unavailable event=5 reason=peer-baseline",
                                 "phone7 journal unavailable event=6 reason=example",
                                 "phone7 skipped journal event=4 reason=changed",
                                 "phone7 journal readback event=4 index=2 matched=false",
                                 "phone7 mirror start unconfirmed"))
        text = self.run_tool(self.raw)
        for label in ("при сохранении (1)", "исходные данные журналов различаются (1)",
                      "журнал недоступен при звонке (1)", "запись журнала пропущена (1)",
                      "связанная со звонком запись не подтверждена (1)", "начало повторного звонка не подтверждено (1)"):
            self.assertIn(label, text)
        self.assertNotIn("example", text)

    def test_early_signal_is_separate_from_hearing_and_failure(self):
        self.raw.write_bytes(log(START, "phone7 early sound offered", READY,
                                 "phone7 ended early offer on local change"))
        self.archive(log(START, "phone7 early sound relayed", "phone7 released early sound on local change", READY))
        text = self.run_tool(self.raw, self.zip)
        for label in ("предложена передача сигнала", "предложение снято", "игра приняла сигнал",
                      "сопровождение завершено"):
            self.assertIn(label, text)
        for hidden in ("услыш", "пропущен", "начало повторного звонка не подтверждено", "Ежедневный звонок"):
            self.assertNotIn(hidden, text)
        self.raw.write_bytes(log(READY, "phone7 mirror start unconfirmed"))
        text = self.run_tool(self.raw)
        self.assertIn("начало повторного звонка не подтверждено", text)
        self.assertNotIn("игра приняла сигнал", text)

    def test_daily_one_record_two_checks_and_separate_receipt(self):
        pair = "phone7 daily paired index=5"
        check = "phone7 daily readback index=5 matched=true"
        self.raw.write_bytes(log(HOST, READY, pair, "phone7 daily index=5 recorded and stopped no retry", check, check))
        text = self.run_tool(self.raw)
        self.assertIn("местная игра подтвердила запись и остановила звонок (1)", text)
        self.assertIn("успешные повторные проверки (2)", text)
        self.assertNotIn("получено подтверждение", text)
        for event, expected, absent in [
            ("cancelled reason=expired", "срок ожидания истёк", "получено подтверждение"),
            ("receipt index=5", "получено подтверждение напарника", "срок ожидания истёк"),
        ]:
            self.archive(log(GUEST, READY, pair, "phone7 daily answer observed index=5", "phone7 daily " + event))
            text = self.run_tool(self.zip)
            self.assertIn("звонки сопоставлены (1)", text)
            self.assertIn("замечено действие ответа (1)", text)
            self.assertIn(expected, text)
            self.assertNotIn(absent, text)
            self.assertNotIn("местная игра подтвердила запись", text)

    def test_daily_local_transition_is_not_a_receipt(self):
        for role in (HOST, GUEST):
            self.raw.write_bytes(log(role, READY, "phone7 daily journal index=2 playbackDelta=1",
                                     "phone7 daily journal index=0 playbackDelta=0",
                                     "phone7 daily journal index=20 playbackDelta=1",
                                     "phone7 daily journal index=2 playbackDelta=0 " + MARKER))
            text = self.run_tool(self.raw)
            self.assertIn("локальная запись с ростом счётчика (1)", text)
            self.assertIn("локальная запись без роста счётчика (1)", text)
            self.assertNotIn("получено подтверждение напарника", text)
            self.assertNotIn("местная игра подтвердила запись", text)

    def test_daily_unconfirmed_results_and_later_mismatch(self):
        self.raw.write_bytes(log(READY, *("phone7 daily index=9 " + result + " no retry" for result in
                                         ("changed", "uncertain", "unconfirmed", "stop withheld", "stop uncertain")),
                                 "phone7 daily readback index=9 matched=true", "phone7 daily readback index=9 matched=false",
                                 "phone7 daily unavailable reason=baseline", "phone7 daily unsupported local state",
                                 "phone7 daily cancelled reason=peer"))
        text = self.run_tool(self.raw)
        for label in ("изменилось до записи (1)", "результат записи не подтверждён (2)", "не отправлена (1)",
                      "остановка не подтверждена (1)", "успешные повторные проверки (1)", "несовпадение (1)",
                      "сверка недоступна (1)", "местное состояние не поддерживается (1)", "сверка отменена (1)"):
            self.assertIn(label, text)
        for hidden in ("хост отметил запись", "срок ожидания истёк", "phone7", "index=", "baseline", "no retry"):
            self.assertNotIn(hidden, text)

    def test_daily_lookalikes_do_not_confirm(self):
        self.raw.write_bytes(log(READY, "phone7 daily receipt index=2 " + MARKER, "phone7 daily paired index=-",
                                 "phone7 daily index=2 recorded and stopped", "phone7 daily readback index=2 matched=true?"))
        self.assertNotIn("Ежедневный звонок", self.run_tool(self.raw))

    def test_contested_intake_and_output_are_independent_across_logs(self):
        tag = f" id=910431 state=mapped class={MARKER}"
        self.raw.write_bytes(log(HOST, READY, "cargo7 simultaneous grip, host wins" + tag,
                                 "recycler7 host physical intake verified",
                                 "recycler7 recycler output verified id=910431 count=3"))
        self.archive(log(GUEST, READY, "cargo7 contested intake waiting for release" + tag,
                         "cargo7 delete unconfirmed " + MARKER))
        text = self.run_tool(self.raw, self.zip)
        host, guest = text.split("Журнал 2")
        self.assertIn("одновременный захват с приоритетом хоста (1)", host)
        self.assertIn("хост отметил приём измельчителем (1)", host)
        self.assertIn("сверка предмета на выходе (1)", host)
        self.assertNotIn("после спора", host)
        self.assertIn("ожидание отпускания после спора (1)", guest)
        self.assertIn("удаление груза не подтверждено (1)", guest)
        self.assertNotIn("на выходе", guest)
        for hidden in ("910431", "снятия после отпускания", "успешно", "переработан"):
            self.assertNotIn(hidden, text)

    def test_both_intake_paths_share_only_a_release_notice(self):
        tag = " id=? state=unregistered class=?"
        self.raw.write_bytes(log(GUEST, READY, "cargo7 contested intake waiting for release" + tag,
                                 "cargo7 recycler removal waiting for release" + tag,
                                 "cargo7 recycler removal after release id=17 state=tomb class=?"))
        text = self.run_tool(self.raw)
        self.assertEqual(text.count("Груз (независимые отметки)"), 1)
        self.assertIn("ожидание отпускания после спора (1)", text)
        self.assertIn("ожидание отпускания при захвате гостя (1)", text)
        self.assertIn("местная отметка снятия после отпускания (1)", text)
        self.assertNotIn("приём измельчителем", text)

    def test_cancelled_removal_warns_once_even_without_delete_notice(self):
        for extra in ((), ("cargo7 delete unconfirmed " + MARKER,)):
            self.raw.write_bytes(log(GUEST, READY, "cargo7 recycler removal cancelled id=12 state=mapped class=X", *extra))
            text = self.run_tool(self.raw)
            self.assertIn("снятие отменено (1)", text)
            self.assertEqual(text.count("До повторного подбора"), 1)
            self.assertNotIn("снятия после отпускания", text)

    def test_no_intake_inferred_from_machine_material_grip_or_bad_suffix(self):
        self.raw.write_bytes(log(READY, "recycler7 host machine verified", "recycler7 material verified id=8 count=1",
                                 "recycler7 host physical intake verified " + MARKER,
                                 "recycler7 recycler output verified id=8 count=0",
                                 "cargo7 recycler removal after release id=8 state=tomb class=X " + MARKER))
        self.assertNotIn("Груз (", self.run_tool(self.raw))
        self.raw.write_bytes(log(READY, "cargo7 simultaneous grip, host wins id=2 state=mapped class=X"))
        text = self.run_tool(self.raw)
        self.assertIn("одновременный захват", text)
        self.assertNotIn("приём измельчителем", text)
        self.assertNotIn("снятия после отпускания", text)

    def test_daily_conflict_is_distinct_from_expired_and_other_cancellation(self):
        self.raw.write_bytes(log(READY, "phone7 daily cancelled reason=conflict",
                                 "phone7 daily cancelled reason=expired", "phone7 daily cancelled reason=peer"))
        text = self.run_tool(self.raw)
        self.assertIn("сверка отменена из-за несовпадения данных (1)", text)
        self.assertIn("срок ожидания истёк (1)", text)
        self.assertIn("сверка отменена (1)", text)
        self.assertNotIn("получено подтверждение", text)

    def test_guest_wave_steps_do_not_include_initial_drift_or_verified(self):
        probe = "water5 guest level=91.232 hostEstimate=91.243 difference=-0.011s rtt=0.274s"
        self.raw.write_bytes(log(HOST, READY, probe.replace("guest ", "guest seq=4 ")))
        self.archive(log(READY, "water5 guest aligned once delta=6.765s before=41.233 after=47.998",
                         "water7 guest wide step_ms=12", "water7 guest wide step_ms=45",
                         "water5 guest drift delta=0.045s before=81.105 after=81.150",
                         "water7 guest verified step_ms=45 local_loss_ms=951", probe, probe.replace("91.", "99.")))
        host, guest = self.run_tool(self.raw, self.zip).split("Журнал 2")
        self.assertNotIn("Время волн у гостя", host)
        self.assertIn("признаки гостя", guest)
        self.assertIn("первичное выравнивание подтверждено (1)", guest)
        self.assertIn("шаги при повышенной задержке (2), суммарно 57 мс", guest)
        for hidden in ("мало последующих", "Требуют внимания", "91.232", "6.765", "951", "water7"):
            self.assertNotIn(hidden, guest)

    def test_wave_follow_does_not_cross_a_pause_bad_line_or_new_step(self):
        step = "water7 guest wide step_ms=19"
        probe = "water5 guest level=60.112 hostEstimate=60.126 difference=-0.014s rtt=0.305s"
        later = probe.replace("60.", "68.")
        for tail in (log(OFFLINE, RECHECK, READY, later), log(step, later), log(probe),
                     log("bad", later).replace(b"bad", b"\xff")):
            self.raw.write_bytes(log(READY, step, probe) + tail)
            text = self.run_tool(self.raw)
            self.assertIn("мало последующих замеров", text)
            self.assertNotIn("первичное выравнивание подтверждено", text)

    def test_initial_alignment_and_ordinary_path_without_wide_steps(self):
        ordinary = ("water5 guest drift delta=0.045s before=81.105 after=81.150",
                    "water7 guest verified step_ms=45 local_loss_ms=951")
        self.raw.write_bytes(log(GUEST, READY, *ordinary))
        self.assertNotIn("Время волн у гостя", self.run_tool(self.raw))
        self.raw.write_bytes(log(READY, "water5 guest aligned once delta=0.125s before=12.331 after=12.456", *ordinary))
        text = self.run_tool(self.raw)
        self.assertIn("первичное выравнивание подтверждено (1)", text)
        self.assertNotIn("шаги при повышенной задержке", text)
        self.assertNotIn("суммарно", text)

    def test_wave_invalid_steps_and_error_do_not_imply_alignment(self):
        fake = "water5 guest aligned once delta=1.203s before=72.005 after=72.005"
        step = "water7 guest wide step_ms="
        self.raw.write_bytes(log(READY, fake, "water5 guest level change not verified, further corrections disabled",
                                 *(step + x for x in ("11", "46", "012", "-12", "45 " + MARKER, "4" * 1000)),
                                 "name tag: " + step + "34") + log(step + "26").rstrip(b"\n"))
        text = self.run_tool(self.raw)
        self.assertNotIn("Время волн у гостя", text)
        self.assertIn("ошибка синхронизации времени или воды (1)", text)
        self.assertIn("неполные", text)

    def test_resume_counts_at_most_one_response_before_next_boundary(self):
        reply = "snapshot: peer responded"
        self.raw.write_bytes(log(READY, reply, OFFLINE, reply, READY, reply, reply, OFFLINE, READY, OFFLINE, reply))
        text = self.run_tool(self.raw)
        self.assertIn("повторные подтверждения после паузы (2)", text)
        self.assertIn("из них с ответом на запрос снимка (1)", text)
        self.raw.write_bytes(log(READY, OFFLINE, READY, START, reply))
        self.assertNotIn("с ответом на запрос снимка", self.run_tool(self.raw))

    def test_ack_types_hide_slots_and_ignore_rejections(self):
        ack = "profile6 guest checkpoint confirmed"
        self.raw.write_bytes(log(READY, ack, ack + " for slot 8", ack + " for slot AutoSave_0",
                                 "profile6 guest checkpoint skipped for slot 8", ack + " for slot 8 " + MARKER))
        text = self.run_tool(self.raw)
        self.assertIn("ответы гостя с подтверждением (3)", text)
        self.assertIn("из них для ручных сохранений (1)", text)
        self.assertIn("из них для автосохранений (1)", text)
        self.assertNotIn("8", text)
        self.assertNotIn("AutoSave", text)

    def test_stopped_cable_is_not_the_same_as_missing_length_confirmation(self):
        self.raw.write_bytes(log(READY, "cable7 stopped: " + MARKER, "cable7 mooring final unchanged",
                                 "cable7 length final readback unconfirmed, no retry"))
        text = self.run_tool(self.raw)
        self.assertIn("управление тросом остановлено (1)", text)
        self.assertIn("проблема со сверкой троса или кабеля (1)", text)

    def test_sparse_coverage_template_keeps_the_strict_sample_intact(self):
        # Synthetic timings and values. Match aggregate coverage only.
        rows = at(0, HOST) + at(0, READY) + at(1, hull(n=1, opposite="0/0")) + at(11, hull(n=8))
        regular = [(10, 6)] * 9 + [(10, 5)]
        sparse = [(10, 3)] * 17 + [(10, 2)] * 4 + [(18, 3)] * 4 + [(18, 2)]
        raised = [(10, 3), (17, 2), (10, 4), (18, 2), (28, 6), (11, 3), (12, 3), (10, 4), (10, 3)]
        second = 11
        for group, phase in ((regular, "0.250"), (sparse, "0.250"), (raised, "0.675")):
            for delay, n in group:
                second += delay
                rows += at(second, hull("0.300", phase, "0/0", n))
        self.archive(rows)
        counts, _ = reader.analyze(self.zip)
        self.assertEqual((counts["hull_host"], counts["hull_windows"], counts["grid_pairs"]), (47, 10, 59))
        text = self.run_tool(self.zip)
        self.assertIn("разница времени волн от 0,5 с — 0 из 10", text)
        self.assertIn("поздних сводок 35, пар 103, промежутков свыше 15 с — 8", text)
        self.assertIn("Разница времени волн от 0,5 с — сводок 9, пар 30, групп 1", text)
        self.assertNotIn("Разница крена от 1° — сводок", text)
        self.assertNotIn("0.675", text)

    def test_sparse_thresholds_count_pairs_once_and_split_groups_independently(self):
        rows = at(0, READY) + at(10, hull())
        for t, n, roll, phase in ((20, 2, "1.000", "0.500"), (30, 4, "0.999", "0.500"),
                                  (40, 7, "1.000", "0.500"), (50, 1, "1.000", "0.500"),
                                  (60, 3, "1.000", "0.499"), (70, 2, "1.000", "0.500")):
            rows += at(t, hull(roll, phase, "0/0", n))
        self.raw.write_bytes(rows)
        text = self.run_tool(self.raw)
        self.assertIn("разница времени волн от 0,5 с — 1 из 1", text)
        self.assertIn("поздних сводок 5, пар 12", text)
        self.assertIn("Разница времени волн от 0,5 с — сводок 4, пар 9, групп 3", text)
        self.assertIn("Разница крена от 1° — сводок 4, пар 8, групп 2", text)

    def test_sparse_boundaries_and_long_holes(self):
        sample = hull(n=4, opposite="0/0")
        self.raw.write_bytes(at(0, READY) + at(11, hull()) + at(20, sample) + at(35, hull())
                             + at(51, hull()) + at(81, hull()) + at(112, sample) + at(122, sample))
        text = self.run_tool(self.raw)
        self.assertIn("разница крена от 1° — 1 из 1", text)
        self.assertIn("поздних сводок 4, пар 28, промежутков свыше 15 с — 2", text)
        self.assertIn("Разница крена от 1° — сводок 4, пар 28, групп 3", text)

    def test_sparse_pause_reconnect_and_damaged_records_never_join_groups(self):
        sample = hull(n=3, opposite="0/0")
        first = at(0, READY) + at(10, hull()) + at(20, sample)
        for boundary in (at(21, OFFLINE) + at(31, sample) + at(32, READY),
                         at(22, START) + at(32, READY), at(32, sample + " " + MARKER), at(32, "hull7 pai"),
                         at(32, sample).replace(b"[Coop]", b"[Coop]\xff")):
            self.raw.write_bytes(first + boundary + at(42, sample) + at(52, sample))
            text = self.run_tool(self.raw)
            self.assertIn("Разница времени волн от 0,5 с — сводок 2, пар 6, групп 2", text)
            self.assertIn("недостаточно данных для сравнения", text)

    def test_sparse_does_not_use_unanchored_old_or_foreign_reports(self):
        sample = hull(n=3, opposite="0/0")
        header = at(0, READY) + at(10, hull())
        for rows in (at(10, hull()) + at(20, sample), at(0, READY) + at(30, sample),
                     at(0, READY) + at(8, hull()) + at(20, sample), header + at(19, sample),
                     header + at(20, hull()), header + at(41, sample),
                     header + at(11, OFFLINE) + at(20, sample) + at(30, sample),
                     at(0, GUEST) + header + at(20, sample), header + at(20, sample + " " + MARKER),
                     header + at(11, "world session closed") + at(20, sample) + at(30, sample)):
            self.raw.write_bytes(rows)
            self.assertNotIn("Вне строгой выборки", self.run_tool(self.raw))
        self.raw.write_bytes(header + at(20, sample) + at(20, sample) + at(10, hull()) + at(20, sample))
        self.assertIn("поздних сводок 1, пар 3", self.run_tool(self.raw))

    def test_sparse_copied_block_and_separate_files_do_not_combine(self):
        block = at(0, READY) + at(10, hull()) + at(20, hull(n=3, opposite="0/0"))
        self.raw.write_bytes(block + block)
        self.archive(block)
        text = self.run_tool(self.raw, self.zip)
        self.assertEqual(text.count("поздних сводок 1, пар 3"), 2)
        self.assertEqual(text.count("Разница крена от 1° — сводок 1, пар 3, групп 1"), 2)

    def test_sparse_low_values_show_coverage_only(self):
        self.raw.write_bytes(at(0, READY) + at(10, hull()) + at(20, hull("0.999", "0.499", "0/0", 1)))
        text = self.run_tool(self.raw)
        self.assertIn("поздних сводок 1, пар 1", text)
        self.assertNotIn("— сводок", text)
        self.assertNotIn("Бортовая сеть", text)

    def test_only_archive_root_log_is_read(self):
        self.archive(log(START), zipfile.ZIP_STORED)
        calls = []
        original = zipfile.ZipFile.open

        def spy(z, item, *args, **kwargs):
            calls.append(item.filename)
            return original(z, item, *args, **kwargs)

        with patch.object(zipfile.ZipFile, "open", spy):
            self.assertIn("сверке обеих загрузок не найдено", self.run_tool(self.zip))
        self.assertEqual(calls, ["UE4SS.log"])

    def test_unknown_or_corrupt_input_does_not_hide_other_side(self):
        self.raw.write_bytes(log(READY))
        for malformed in (b"", b"PK\x03\x04", log(READY), b"\x00\x01"):
            self.zip.write_bytes(malformed)
            text = self.run_tool(self.zip, self.raw, code=2)
            self.assertEqual(text.count("подтверждения обеих загрузок (1)"), 1)
        self.raw.write_bytes(log("state: active", "ready", "session7 FUTURE " + MARKER))
        self.run_tool(self.raw, code=2)

    def test_zip_rejects_missing_duplicate_extra_or_link(self):
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            for names in (("launcher.txt",), ("UE4SS.log", "UE4SS.log"), ("UE4SS.log", "../" + MARKER),
                          ("UE4SS.log", "ue4ss.log")):
                with zipfile.ZipFile(self.zip, "w") as z:
                    for name in names:
                        z.writestr(name, log(READY))
                self.run_tool(self.zip, code=2)
        item = zipfile.ZipInfo("UE4SS.log")
        item.external_attr = (stat.S_IFLNK | 0o777) << 16
        with zipfile.ZipFile(self.zip, "w") as z:
            z.writestr(item, log(READY))
        self.run_tool(self.zip, code=2)

    def test_crc_failure_discards_partial_report(self):
        self.archive(log(START, READY), zipfile.ZIP_STORED)
        self.zip.write_bytes(self.zip.read_bytes().replace(START.encode(), b"x"*len(START)))
        self.assertNotIn("подтверждения обеих загрузок", self.run_tool(self.zip, code=2))

    def test_unsupported_zip_metadata_before_payload(self):
        for field, value in [(8, 1), (10, 99)]:
            with zipfile.ZipFile(self.zip, "w") as z:
                z.writestr("UE4SS.log", log(READY))
            data = bytearray(self.zip.read_bytes())
            pos = data.index(b"PK\x01\x02")
            struct.pack_into("<H", data, pos + field, value)
            self.zip.write_bytes(data)
            with patch.object(zipfile.ZipFile, "open") as opened:
                self.run_tool(self.zip, code=2)
                opened.assert_not_called()

    def test_changing_input_and_errors_do_not_leak(self):
        self.raw.write_bytes(log(READY))
        scan = reader.scan

        def changing(stream, size):
            result = scan(stream, size)
            self.raw.write_bytes(log(START, OFFLINE, READY))
            return result

        for action in (changing, OSError(MARKER)):
            with patch.object(reader, "scan", side_effect=action):
                text = self.run_tool(self.raw, code=2)
                self.assertNotIn("подтверждения обеих загрузок", text)

    def test_volume_and_directory_limits(self):
        self.raw.write_bytes(log(START, READY))
        self.archive(log(START, READY))
        for target, field in [(self.raw, "LOG_LIMIT"), (self.zip, "LOG_LIMIT"),
                              (self.zip, "ZIP_LIMIT"), (self.raw, "ROW_LIMIT")]:
            with patch.object(reader, field, 1):
                self.assertIn("лимит", self.run_tool(target, code=2))
        blob = bytearray(self.zip.read_bytes())
        length = struct.unpack_from("<I", blob, len(blob)-10)[0]
        struct.pack_into("<I", blob, len(blob)-10, length + 8192)
        blob[-22:-22] = bytes(8192)
        self.zip.write_bytes(blob)
        with patch.object(zipfile, "ZipFile") as opened:
            self.assertIn("лимит", self.run_tool(self.zip, code=2))
            opened.assert_not_called()

    def test_oversized_line_never_becomes_an_event(self):
        self.raw.write_bytes(log(START) + b"x" * reader.LINE_LIMIT + log(READY))
        text = self.run_tool(self.raw)
        self.assertIn("слишком длинные", text)
        self.assertNotIn("подтверждения обеих загрузок", text)

    def test_standalone_cli_and_private_errors(self):
        self.raw.write_bytes(log(READY, "error: " + MARKER))
        for args, expected in [([], 2), ([self.raw], 0), ([self.raw, self.zip], 2), ([self.zip]*3, 2)]:
            result = subprocess.run([sys.executable, "-I", "-B", "-X", "utf8", str(TOOL), *args],
                                    capture_output=True, cwd=self.folder, timeout=10)
            self.assertEqual(result.returncode, expected)
            self.assertEqual(result.stderr, b"")
            self.assertNotIn(MARKER.encode(), result.stdout)


if __name__ == "__main__":
    unittest.main()
