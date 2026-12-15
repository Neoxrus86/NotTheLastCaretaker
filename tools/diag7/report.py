"""Join unambiguous diagnostics, with a short local timeline and explicit gaps."""
from __future__ import annotations

from collections import Counter
from itertools import chain
import re

from . import build_power, cargo_recycle, enemies, minute, progress, save_chest, weather
from .vocabulary import OPERATIONS, SOURCES

STATES = ("START", "LOADING", "WAITING", "READY", "PAUSED", "BLOCKED",
          "BAD_SAVE", "WORLD_CHANGED", "PEER_CHANGED", "REUSED")
AREAS = ("", "цикл мода", "обновление мира", "приём сообщения", "персонаж")
ISSUES = {
    "missing": "пропущено строк", "order": "нарушений порядка",
    "malformed": "ошибок формата", "incomplete": "неполных окон",
    "skipped": "пропусков по лимиту", "invalid": "отвергнуто модом",
    "failed": "сбоев записи", "switch": "смен запуска без корректной границы",
    "link": "разрывов учёта соединений", "clock": "сбросов таймера",
}
AT = re.compile(r"([HC])@((?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d)", re.ASCII)
AROUND = re.compile(r"([HC])#([1-9][0-9]{0,11})")
BUILD = 701


def selector(option, value):
    if option == "--minute":
        return minute.select(value)
    match = (AT if option == "--at" else AROUND).fullmatch(value)
    if not match:
        raise ValueError
    return match[1], match[2] if option == "--at" else int(match[2])


def stamp(e):
    return f"{e.role}#{e.n}"


def version(s):
    markers = [e.args for e in s.events if (e.domain, e.op) == ("session", "version")]
    if not markers:
        return 0
    if len(markers) == 1 and len(markers[0]) == 1 and markers[0][0] == BUILD:
        return BUILD
    return None


def paired(journals):
    if len(journals) != 2:
        return False
    if {j.role for j in journals} != {"H", "C"}:
        return False
    if any(j.unreadable or len(j.runs) != 1 for j in journals):
        return False
    a, b = (next(iter(j.runs.values())) for j in journals)
    # The short run hint is deliberately not an identity or a guarantee.
    return (a.run == b.run and version(a) is not None and version(a) == version(b)
            and all(s.opened and not s.issues and not s.pending_limits and
                    not s.pending_metrics and not s.link_pending for s in (a, b)))


def location(e):
    if (e.domain, e.op) == ("perf", "fault") and len(e.args) == 3:
        area, source, line = e.args
        context = AREAS[area] if 0 < area < len(AREAS) else "место неизвестно"
        if 1 <= source <= len(SOURCES) and 1 <= line <= 999999:
            context += f", {SOURCES[source-1]}.lua:{line}"
        return context
    return ""


def description(e):
    if e.op not in OPERATIONS.get(e.domain, ()):
        return "неизвестное событие"
    result = f"{e.domain}.{e.op}"
    if result == "session.transition" and len(e.args) == 2:
        a, b = e.args
        if 0 <= a < len(STATES) and 0 <= b < len(STATES):
            return f"{result} {STATES[a]} → {STATES[b]}"
    if result == "perf.slow" and len(e.args) == 2:
        gap, cost = e.args
        if gap >= -1 and cost >= 0:
            timing = f", интервал {gap} мс" if gap >= 0 else ""
            return f"{result} {cost / 1000:.1f} мс{timing}"
    if result == "save.selected" and len(e.args) == 1 and 0 <= e.args[0] <= (10 if e.role == "H" else 9):
        return f"{result} {save_chest.slot_label(e.args[0])}"
    if (result == "save.h_slot" and e.role == "H" and len(e.args) == 2
            and 1 <= e.args[0] < 2**31 and 0 <= e.args[1] <= 10):
        return f"{result} {save_chest.slot_label(e.args[1])}"
    note = location(e)
    return f"{result} ({note})" if note else result


def overview(s):
    ver = {0: "без версии", BUILD: str(BUILD), None: "версия не поддержана"}[version(s)]
    ending = "есть граница завершения" if s.final else "конец запуска не записан"
    lines = [
        f"{s.role} · {ver} · #{s.first}–{s.last}, строк {s.records}, событий {len(s.events)}, "
        f"окон {s.windows}, отрезок {(s.time-s.start)/1000:.1f} с, {ending}."
    ]
    if s.issues:
        facts = [f"{note} {s.issues[k]}" for k, note in ISSUES.items() if s.issues[k]]
        points = ", ".join(f"{s.role}#{n}" for n in s.positions)
        lines.append("Ограничения — " + ", ".join(facts) + (f" ({points})." if points else "."))
    if any(s.skipped.values()):
        details = [f"{key} {count}" for key, count in sorted(s.skipped.items()) if count]
        lines.append("Ограничены " + ", ".join(details)
                     + f". Из них пропущено метрик {sum(s.lost_metrics.values())}.")
    steps = [e for e in s.events if e.domain == "session" and e.op == "transition"
             and len(e.args) == 2 and 0 <= e.args[1] < len(STATES)]
    if steps:
        labels = [f"{STATES[e.args[1]]} #{e.n}" for e in steps]
        if len(labels) > 9:
            labels = labels[:3] + ["…"] + labels[-5:]
        pause = None
        waits = []
        for e in steps:
            if e.args[1] == 4:
                pause = e
            elif pause and e.args[1] == 3:
                waits.append(e.t-pause.t)
                pause = None
            elif e.args[1] >= 5:
                pause = None
        lines.append("Соединение — " + " → ".join(labels) + ".")
        if waits:
            lines.append(f"Возвратов после паузы {len(waits)}, самая долгая {max(waits)/1000:.2f} с.")
    ended = next((e for e in s.events if e.domain == "session" and e.op == "ended" and not e.args), None)
    if ended:
        lines.append(f"Мост подтвердил завершение пары ({stamp(ended)}).")
    return lines


def timing(s):
    lines = []

    def sample(domain, name, desc, scale=1):
        point = s.metrics.get((domain, name))
        if point and point.low is not None and point.low >= 0:
            return (f"{desc} {point.total / point.count / scale:.2f} / "
                    f"{point.high / scale:.2f} ({point.count})")
        return None

    costs = [sample("perf", "play_gap_ms", "интервал"),
             sample("perf", "play_loop_us", "цикл", 1000)]
    if any(costs):
        lines.append("В игре, среднее / максимум в мс (замеров) — " +
                     ", ".join(x for x in costs if x) + ".")
    elif ("perf", "loop_us") in s.metrics:
        cost = sample("perf", "loop_us", "цикл", 1000)
        if cost:
            lines.append(f"Включая загрузку, среднее / максимум в мс (замеров) — {cost}.")
    data = [sample("avatar", "pose_gap_ms", "интервал поз, мс"),
            sample("avatar", "pose_age_ms", "возраст позы, мс"),
            sample("avatar", "error_mm", "ошибка положения, мм")]
    if any(data):
        lines.append("Персонаж, среднее / максимум (замеров) — " +
                     ", ".join(x for x in data if x) + ".")
    info = []
    for domain, key, desc in (
        ("avatar", "switches", "смен движения"), ("avatar", "gait_mismatch", "расхождений шага"),
        ("avatar", "craft_frames", "кадров крафта"), ("avatar", "bad_pose", "плохих поз"),
        ("build", "early_wait", "ожиданий результата постройки"),
        ("build", "early_result", "поздних результатов постройки"),
        ("build", "weld_pending", "повторных проверок крепления генератора"),
        ("net", "invalid_rx", "отклонено входящих"), ("net", "invalid_tx", "отклонено исходящих"),
        ("net", "read_limit", "чтений на пределе"), ("net", "old_link", "от старой пары"),
        ("net", "cleared", "снято с очереди"), ("net", "cut_batch", "остаток при обрыве"),
        ("net", "callback_error", "ошибок обработчика"), ("avatar", "frame_error", "ошибок персонажа"),
        ("perf", "loop_error", "ошибок цикла"), ("perf", "adapter_error", "ошибок обновления мира"),
    ):
        m = s.metrics.get((domain, key))
        if m and m.low is None and m.total:
            info.append(f"{desc} {m.total}")
    if info:
        lines.append("Счётчики — " + ", ".join(info) + ".")
    problems = [e for e in s.events if e.domain == "perf" and e.op in {"slow", "fault"}]
    if problems:
        counts = Counter(e.op for e in problems)
        picks = [e for e in problems if e.op == "fault"][:2]
        costly = [e for e in problems if e.op == "slow" and len(e.args) == 2]
        if costly:
            picks.append(max(costly, key=lambda e: max(e.args[0]*1000, e.args[1])))
        if picks:
            marks = ", ".join(f"{stamp(e)} {description(e)}" for e in picks)
            lines.append(f"Примеров ошибок {counts['fault']}, задержек {counts['slow']}. {marks}.")
    return lines


def seconds(hms):
    h, m, s = map(int, hms.split(":"))
    return h * 3600 + m * 60 + s


def nearby(groups, focus):
    """Select events in one run and role. No assumption of aligned clocks."""
    role, value = focus
    candidates = [s for s in groups if s.role == role]
    if len(candidates) != 1:
        return ["Для поиска нужен один запуск выбранной стороны."], False
    s, = candidates
    if isinstance(value, str):
        rows = [e for e in s.events if e.time is not None]
        if not rows:
            return ["В событиях этой стороны нет местных отметок времени."], False
        target = seconds(value)

        def distance(e):
            gap = abs(seconds(e.time[:8]) - target)
            return min(gap, 86400 - gap)

        selected = [e for e in rows if distance(e) <= 15]
        title = f"Рядом с {role}@{value} (±15 с по часам этой стороны)"
    else:
        if not s.first <= value <= s.last:
            return ["Номер строки вне записанного отрезка."], False

        def distance(e):
            return abs(e.n - value)

        selected = [e for e in s.events if distance(e) <= 25]
        title = f"События в пределах 25 номеров от {role}#{value}"
    brief = sorted(sorted(selected, key=distance)[:9], key=lambda e: e.n)
    if not brief:
        return [title + ". В этом диапазоне нет записанных событий."], False
    lines = [title + f". Показано {len(brief)} из {len(selected)}."]
    for e in brief:
        lines.append(f"  {stamp(e)} · {e.time or '—'} · +{e.t/1000:.3f} с · {description(e)}")
    return lines, True


def section(sessions):
    events = tuple(chain.from_iterable(s.events for s in sessions))
    groups = {e.domain for e in events}
    metrics = {s.role: s.metrics for s in sessions}
    groups.update(g for mm in metrics.values() for g, _ in mm)
    lines = []
    omitted = sum(1 for e in events if e.op not in OPERATIONS.get(e.domain, ()))
    if omitted:
        lines.append(f"Неизвестных событий {omitted}. Их текст и поля скрыты.")
    for s in sessions:
        lines.extend(overview(s))
        if version(s) == BUILD:
            lines.extend(save_chest.load_summary(s))
            lines.extend(save_chest.write_summary(s))
        lines.extend(timing(s))
    if any(version(s) is None for s in sessions):
        lines.append("Разбор игровых действий отключён из-за неизвестного выпуска.")
        return lines
    # Domain readers interpret numeric field layouts only. Bound their output
    # independently. The CLI handles parse errors without echoing inputs.
    for domains, parser, extra in (
            ({"save", "chest"}, save_chest, ()),
            ({"cargo", "recycle", "cable"}, cargo_recycle, ()),
            ({"build"}, build_power, ()),
            ({"phone", "quest", "xp"}, progress, ()),
            ({"night"}, enemies, (metrics,)),
            ({"boat", "water"}, weather, (metrics,))):
        if groups & domains:
            lines.extend(parser.summarize(events, *extra)[:12])
    return lines


def render(journals, focus=None):
    """Return (printable summary, successful lookup). Takes one or two journals."""
    if isinstance(focus, minute.Minute):
        return minute.render(journals, focus, version)
    lines = ["Sync Test 7 · H — хост, C — гость. # — номер записи diag7."]
    single = len(journals) == 1
    join = paired(journals)
    sessions = [s for j in journals for s in j.runs.values()]
    for i, j in enumerate(journals, 1):
        if j.unreadable:
            lines.append(f"Журнал {i} · пропущено нечитаемых строк diag7 {j.unreadable}.")
    if not sessions:
        return "\n".join(lines + ["Нет пригодных строк diag7."]), False
    found = True
    if focus:
        excerpt, found = nearby(sessions, focus)
        lines += [""] + excerpt
        selected = sessions if join else [s for s in sessions if s.role == focus[0]]
        if found and all(version(s) is not None for s in selected):
            events = tuple(chain.from_iterable(s.events for s in selected))
            trail = cargo_recycle.trace(events, focus)
            if trail:
                lines += ["", "Предметы и измельчитель — ближайшие записи по каждой стороне."]
                lines += trail[:5]
    if join:
        lines.extend(("", "Общая сводка по совпавшей короткой метке. Сверьте, что это одна игра."))
        lines.extend(section(sorted(sessions, key=lambda s: s.role != "H")))
    else:
        if single:
            lines.append("Один журнал. Действия другой стороны независимо не проверены.")
        else:
            lines.append("Журналы разобраны отдельно. Нет однозначной пары полных отрезков H и C.")
        for number, j in enumerate(journals, 1):
            for index, s in enumerate(j.runs.values(), 1):
                lines.extend(("", f"Журнал {number} · запуск {index} · {s.role}"))
                lines.extend(section([s]))
    lines += ["", "Числа относятся только к записанным событиям и закрытым окнам метрик.",
              "Отсутствие финальной строки само по себе не доказывает вылет."]
    return "\n".join(lines), found
