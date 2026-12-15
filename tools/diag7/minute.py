"""Index a single local wall-clock minute. No peer timestamps or raw payloads."""
from __future__ import annotations

from bisect import bisect_right
from collections import defaultdict
from typing import NamedTuple
import re

from . import cargo_recycle as cargo
from . import progress, save_chest
from .records import DOMAINS, Event, PERF_SPLITS
from .vocabulary import OPERATIONS

MAX_ROWS = 12
MAX_BYTES = 4096
_SELECTOR = re.compile(r"([HC])@((?:[01][0-9]|2[0-3]):[0-5][0-9])")
_AREA = {
    "session": "Сеанс", "perf": "Цикл игры", "net": "Связь", "avatar": "Персонаж",
    "save": "Сохранение", "chest": "Сундук", "build": "Постройка", "cable": "Швартовка",
    "cargo": "Предмет", "recycle": "Измельчитель", "xp": "Опыт", "quest": "Задание",
    "night": "Противники", "boat": "Корабль", "water": "Вода", "phone": "Телефон",
}
# Labels identify the observed stage, not a conclusion about its success.
_CUES = {
    "cargo": {"grip": "захват", "claim": "заявка", "grant": "ответ на заявку",
              "release": "отпускание", "intake": "извещение о приёме", "notice": "проверка",
              "delete": "удаление", "endplay": "выбытие", "weld_gap": "расхождение крепления",
              "parent_gap": "дистанция до цели на палубе",
              "interrupted": "прерывание", "priority": "приоритет"},
    "recycle": {"in_ticket": "заявка", "in_buffer": "буфер", "in_confirm": "проверка приёма",
                "in_lost": "прерванный приём", "in_ticket_refused": "отказ",
                "out_receipt": "квитанция выхода", "out_birth": "появление материала"},
    "session": {"transition": "смена состояния", "ended": "завершение"},
    "perf": {"fault": "ошибка", "slow": "задержка", "frame": "кадровый интервал",
             "timer": "интервал таймера", "parts": "части вызова"},
    "save": {"selected": "выбор слота", "h_slot": "смена записи",
             "import_begin": "начало импорта", "import_end": "итог импорта",
             "restore": "итог проверки рюкзака", "h_expired": "истёк срок",
             "h_reply": "ответ гостя", "c_reply": "отправка ответа",
             "slot_missing": "слот трижды недоступен"},
    "chest": {"e_begin": "начало правки", "e_done": "итог правки", "t_begin": "начало переноса",
              "t_done": "итог переноса", "blocked": "блокировка", "reopen": "повторное открытие"},
    "phone": {"ring": "звонок", "end_call": "конец наблюдения", "callback": "уведомление",
              "day_input": "действие", "day_entry": "запись", "day_result": "итог передачи",
              "day_cancel": "отмена", "mirror_skip": "пропуск сигнала"},
    "quest": {"state": "состояние", "step": "шаг", "invoke": "попытка", "expired": "истёк срок"},
    "xp": {"hand_fx": "работа рук", "offer": "предложение", "incoming": "входящее предложение",
           "applied": "зачисление", "receipt": "ответ", "uncertain": "неясный исход",
           "attempt": "попытка выдачи", "skip": "пропуск", "level": "проверка уровня"},
    "night": {"damage": "урон", "lamp": "фонарь", "life": "состояние"},
    "build": {"reject": "отказ", "rollback": "откат", "result": "итог", "ack_timeout": "нет ответа"},
    "boat": {"ejected": "выход", "helm": "штурвал", "jump": "скачок"},
    "water": {"gap": "разрыв", "loss": "потеря", "deny": "отказ"},
    "cable": {"length_fail": "длина", "finish": "итог",
              "length_closed": "завершено ожидание запроса на коррекцию длины"},
}


class Minute(NamedTuple):
    role: str
    clock: str


class DomainMinute(NamedTuple):
    role: str
    clock: str
    domain: str
    after: int


class _Mark(NamedTuple):
    event: Event
    text: str
    priority: int


def select(value, domain=None, after=None):
    m = _SELECTOR.fullmatch(value)
    if not m:
        raise ValueError
    if domain is None and after is None:
        return Minute(*m.groups())
    if domain not in DOMAINS or (after is not None and not re.fullmatch(r"[1-9][0-9]{0,11}", after)):
        raise ValueError
    return DomainMinute(*m.groups(), domain, int(after) if after else 0)


def _hands(rows, cuts):
    """Use explicit local hand or ticket evidence, never closeness or item type.

    Index collisions across the entire run before calling the existing hand
    checker on each disjoint group. No scan of the full log per candidate.
    """
    hands, bodies, tickets = defaultdict(list), defaultdict(set), defaultdict(set)
    maps, candidates = defaultdict(set), defaultdict(set)
    for e in rows:
        wire, pid, hand = cargo._key(e)
        if wire and pid:
            bodies[e.link, wire].add(pid)
        if e.op == "map":
            maps[e.link, wire].add(e.args[2:5])
        elif e.op == "in_candidate":
            candidates[e.link, wire, pid, e.args[2]].add(e.args[3:])
        if hand:
            hands[e.link, hand].append(e)
        if e.op in {"in_ticket", "in_buffer", "in_confirm", "in_lost"}:
            tickets[e.link, e.args[4]].add(e.args[:5])
    groups = {}
    for (link, hand), group in hands.items():
        if len(group) < 2 or any(not e.time for e in group):
            continue
        wire, pid, _ = cargo._key(group[0])
        claims = [e for e in group if e.op == "claim"]
        stages = tuple(e.op for e in group)
        if not claims:
            if stages not in (("grip", "release"), ("in_ticket", "in_buffer", "in_confirm")):
                continue
        elif len(claims) != 1 or not claims[0].args[5] or claims[0].args[6] <= 0:
            continue
        else:
            claim = claims[0].args
            if claim[4] == 1 and any(method > 3 or (asset, count) != claim[5:7]
                                     for method, asset, count in maps.get((link, wire), ())):
                continue
            if any(e.op == "in_ticket" and evidence != {claim[5:7]}
                   for e in group if (evidence := candidates.get((link, wire, pid, e.args[2])))):
                continue
        if (not wire or not pid or len(bodies[link, wire]) != 1
                or bisect_right(cuts, group[0].n) != bisect_right(cuts, group[-1].n)
                or ("grip" in stages and stages[0] != "grip")
                or ("claim" in stages and "release" in stages and stages.index("release") < stages.index("claim"))
                or any(op in stages for op in ("priority", "rekey", "in_ticket_refused"))
                or any(stages.count(op) > 1 for op in ("release", "in_ticket", "in_buffer", "in_confirm", "in_lost"))
                or any(e.op in {"in_ticket", "in_buffer", "in_confirm", "in_lost"}
                       and len(tickets[link, e.args[4]]) != 1 for e in group)
                or not cargo._hand(group, wire, hand)):
            continue
        for e in group:
            groups[e.n] = group[0].n
    return groups


_SAVE_DETAIL = {"h_check": "проверка записи", "h_send": "отправка запроса",
                "c_wait": "запрос на проверке", "c_store": "решение о записи", "c_repeat": "повтор ответа"}


def _index(rows, session, reliable, supported, perf_detail, flat=False):
    """Use only fixed captions and checked save-slot labels, in sequence order."""
    verified, groups = set(), {}
    if supported and (not flat or any(e.domain in ("cargo", "recycle") for e in rows)):
        source = [e for e in session.events if e.domain in ("cargo", "recycle")]
        items = list(cargo._records(source))
        verified = {e.n for e in items}
        if reliable and len(source) == len(items):
            cuts = [e.n for e in session.events if e.domain == "session"
                    and e.op in ("transition", "ready_pair", "ended")]
            groups = _hands(items, sorted(session.clock_breaks + cuts))

    table = defaultdict(list)
    for e in rows:
        known = (supported and e.op in OPERATIONS.get(e.domain, ())
                 and (e.domain != "save" or save_chest.valid_stage(e))
                 and (e.domain != "perf" or e.op not in PERF_SPLITS or perf_detail and perf_detail(e))
                 and ((e.domain, e.op) != ("xp", "applied") or progress.valid_applied(e.args))
                 and ((e.domain, e.op) != ("xp", "balance") or bool(progress.balance(e)))
                 and ((e.domain, e.op) != ("cable", "length_closed") or cargo.length_closed(e))
                 and (e.domain not in ("cargo", "recycle") or e.n in verified))
        cue = _CUES.get(e.domain, {}).get(e.op) if known else None
        if flat and known and e.domain == "save":
            cue = _SAVE_DETAIL.get(e.op, cue)
            if e.op in ("selected", "h_slot"):
                cue += " " + save_chest.slot_label(e.args[-1])
        label = _AREA.get(e.domain, "Событие")
        if known and (e.domain, e.op) == ("xp", "balance"):
            label += " · отложенная запись замера"
        if cue or not known:
            label += " · " + (cue or "без расшифровки")
        # Preserve a number suitable for --around. Never format e.args, e.op or run.
        text = f"{e.time[:8]} {e.role}#{e.n} {label}"
        priority = 0 if cue else (1 if known else 2)
        table[groups.get(e.n, e.n)].append(_Mark(e, text, priority))
    return table


def _pick(table):
    """Prefer key stages in different categories, then cover different seconds."""
    ranked = sorted(table.values(), key=lambda group: min(item.priority for item in group))
    selected, seen, seconds, topics = [], set(), set(), set()
    for phase in ("topic", "second", "rest"):
        for group in ranked:
            if len(selected) == MAX_ROWS:
                return selected
            first = group[0].event
            if first.n in seen:
                continue
            key = min(group, key=lambda x: x.priority)
            topic = (key.event.domain, key.event.op if not key.priority else None)
            if ((phase == "topic" and topic in topics)
                    or (phase == "second" and first.time[:8] in seconds)):
                continue
            selected.append(group)
            seen.add(first.n)
            topics.add(topic)
            seconds.add(first.time[:8])
    return selected


def _brief(group):
    if len(group) <= 3:
        return " → ".join(x.text for x in group), len(group)
    middle = min(group[1:-1], key=lambda x: (x.event.op not in ("in_confirm", "in_lost"),
                                              x.event.op != "release", x.priority))
    return " → ".join(x.text for x in (group[0], middle, group[-1])) + " …", 3


def _notes(journal, session, untimed, repeated, supported):
    warnings = []
    if untimed:
        warnings.append(f"событий без местного времени {untimed}")
    if journal.unreadable:
        warnings.append(f"нечитаемых строк {journal.unreadable}")
    if session.issues:
        issues = session.issues
        for k, text in (("missing", "пропущено строк"), ("skipped", "пропусков по лимиту"),
                        ("replay", "одинаковых повторов строк"),
                        ("invalid", "отклонено модом"), ("failed", "ошибок записи")):
            if issues[k]:
                warnings.append(f"{text} {issues[k]}")
        if any(k not in ("missing", "skipped", "invalid", "failed", "replay") for k in issues):
            warnings.append("нарушены порядок, формат или границы окон")
    if session.perf_partial - {"water"}:
        warnings.append("неполная статистика времени вызовов")
    if not session.final:
        warnings.append("конец запуска не записан")
    if not supported:
        warnings.append("версия не поддержана")
    if repeated:
        warnings.append("местная минута неоднозначна, записи не объединены")
    return ["Ограничения всего запуска — " + ", ".join(warnings) + "."] if warnings else []


def render(journals, focus, version, perf_detail=None):
    """Bounded minute report. Never consult the other side's event stream."""
    role, clock = focus[:2]
    filtered = isinstance(focus, DomainMinute)
    heading = f"Sync Test 7 · {role} · {clock} · местная минута, только эта сторона."
    if filtered:
        heading += f" Раздел — {_AREA[focus.domain]}."
    choices = [(j, s) for j in journals if j.role == role for s in j.runs.values()]
    if len(choices) != 1:
        return heading + "\nДля поиска нужен один запуск выбранной стороны.", False
    journal, session = choices[0]
    rows = [e for e in session.events if e.time and e.time[:5] == clock]
    untimed = sum(not e.time for e in session.events)
    build = version(session)
    supported = build is not None
    repeated = bool(rows) and (rows[-1].t - rows[0].t >= 60_000 or any(
        rows[0].n < n <= rows[-1].n for n in session.clock_breaks))
    notes = _notes(journal, session, untimed, repeated, supported)
    if not rows:
        if untimed == len(session.events):
            result = "Нет событий с местным временем. Неизвестно, что происходило в эту минуту."
        elif untimed or session.issues or journal.unreadable:
            result = "Среди событий с временем совпадений нет. Данные неполны."
        else:
            result = "В эту минуту нет записанных событий."
        return "\n".join([heading, result, *notes]), False

    groupable = not (filtered or repeated or journal.unreadable or session.issues)
    # Keep warnings for the entire run and minute. Pages must be contiguous
    # in local n, without topic ranking or grouped hand actions.
    if filtered:
        total = len(rows)
        matches = [e for e in rows if e.domain == focus.domain]
        rows = matches[bisect_right(matches, focus.after, key=lambda e: e.n):]
        if not rows:
            result = ("После этого номера в разделе нет записанных событий с указанным временем."
                      if matches else "В разделе нет записанных событий с указанным временем.")
            return "\n".join([heading, result, *notes]), False
    table = _index(rows[:MAX_ROWS] if filtered else rows, session, groupable, supported,
                   perf_detail if build else None, flat=filtered)
    picks = list(table.values()) if filtered else sorted(_pick(table), key=lambda g: g[0].event.n)
    tip = f"Подробности по номеру — --around {role}#{picks[0][0].event.n}."
    # Reserve room for totals and line endings. Omitted anchors are counted,
    # including those condensed inside a single verified hand.
    remaining = MAX_BYTES - len("\n".join([heading, *notes, tip]).encode()) - 256
    if filtered:
        more = f"Далее — --minute {role}@{clock} --domain {focus.domain} --after "
        remaining -= len(more.encode()) + 16
    shown, anchors = [], 0
    for group in picks:
        line, n = _brief(group)
        cost = len(line.encode()) + 1
        if cost <= remaining:
            shown.append(line)
            remaining -= cost
            anchors += n
        elif filtered:
            break
    summary = (f"Строк в указателе {len(shown)} из {len(table)}. "
               f"Показано номеров {anchors} из {len(rows)}. Не показано {len(rows)-anchors}.")
    if filtered:
        summary = (f"Событий раздела {len(matches)} из {total} за минуту. "
                   f"Показано {anchors}. Осталось {len(rows)-anchors}.")
        if 0 < anchors < len(rows):
            tip += "\n" + more + str(rows[anchors-1].n)
    return "\n".join([heading, summary, *shown, *notes, tip]), bool(shown)
