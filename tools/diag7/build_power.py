"""Bounded Russian summary of build events from a single diagnostic run."""
from __future__ import annotations

from collections import Counter, defaultdict

_MISSING = -2147483647
_SIZE = {
    "phase": 2, "completion": 1, "native": 6, "result": 3, "queue": 7, "offer_tx": 5, "offer_rx": 4,
    "registered": 1, "ack_rx": 3, "ack_timeout": 2, "replay": 2,
    "reject": 2, "body_reject": 2, "rollback": 2, "binding": 3, "reset": 4,
    "retire": 2, "end_play": 2, "source_debit": 2,
    "gen_register": 2, "gen_first": 3, "bat_tx": 4, "bat_capacity": 3, "bat_compare": 8,
}


def _valid(op, role, a):
    if not isinstance(op, str) or op not in _SIZE or not isinstance(a, tuple) or len(a) != _SIZE[op]:
        return False
    if not all(type(v) is int and abs(v) <= 2147483647 for v in a):
        return False
    if op in ("bat_compare", "bat_capacity"):
        amounts = a[1:] if op == "bat_capacity" else a[2:6]
        return (role == "C" and a[0] >= 0 and all(v >= 0 or v == _MISSING for v in amounts)
                and (op == "bat_capacity" or a[1] in (1, 2, 3)))
    if op in ("bat_tx", "gen_first"):
        return role == "H"
    if min(a) < 0:
        return False
    if op == "source_debit":
        return role == "C" and a[0] > 0
    if op == "phase":
        return 1 <= a[1] <= 5
    if op == "queue":
        return a[3] == (1 if role == "H" else 2) and a[5] <= a[4] <= 1 and a[6] <= 1
    if op == "native":
        return a[0] > 0 and max(a[4:]) <= 1
    if op == "result":
        return a[0] > 0 and 1 <= a[1] <= 16
    if op == "offer_tx":
        return a[1] > 0 and a[2] <= 3 and max(a[3:]) <= 1
    if op == "offer_rx":
        return a[2] <= 3 and a[3] <= 1
    if op == "ack_rx":
        return a[2] <= 1
    if op == "reject":
        return 1 <= a[1] <= 44
    if op == "body_reject":
        return 1 <= a[1] <= 19
    if op == "rollback":
        return 1 <= a[1] <= 3
    return True


def _decimal(v):
    return f"{v // 10000},{v % 10000:04d}".rstrip("0").rstrip(",")


_METER = {"load_read": 8, "meter_read": 7, "meter_value": 6, "meter_guard": 1}


def _reading(op, a):
    if (not isinstance(a, tuple) or len(a) != _METER[op]
            or not all(type(v) is int and abs(v) <= 2147483647 for v in a) or a[0] < 1):
        return False
    if op == "meter_guard":
        return a[0] <= 4
    if op == "load_read":
        return (0 <= a[7] <= 31 and min(a[1:4]) >= 0 and sum(a[1:4]) <= 32
                and all(v == _MISSING or (v >= 0 and a[i + 1] and not a[7] & (1 << i))
                        for i, v in enumerate(a[4:7])))
    if op == "meter_read":
        _, charge, cap, rate, screens, state, size = a
        return (((charge == cap == rate == _MISSING) or 0 <= charge <= cap and cap > 0)
                and 0 <= screens <= 32 and (1 <= size <= 256 if screens == 1 else size == _MISSING)
                and (state == 3 or state == 0 and screens == 0 or state == 2 and screens > 1
                     or state in (1, 4) and screens == 1))
    return (0 <= a[1] <= a[2] <= 100_000_000 and a[2] > 0 and 0 <= a[3] <= 1000
            and abs(a[4]) <= 100_000_000 and a[5] in (1, 2))


def _meter_summary(rows):
    # Sample numbers are local. Demand and battery are separate observations.
    # Report a widget value only for an uninterrupted, local three-record chain.
    groups, gaps = {}, defaultdict(Counter)
    for e, op in rows:
        if (not _reading(op, e.args) or type(e.n) is not int or e.n <= 0
                or type(e.t) is not int or e.t < 0 or type(e.link) is not int or e.link <= 0):
            gaps["неверных записей"][e.role] += 1
        elif op == "meter_guard":
            gaps[("лимит списка", "нет баржи", "ошибок проверки", "нет модуля")[e.args[0] - 1]][e.role] += 1
        else:
            key = e.run, e.role, e.link, e.args[0]
            g = groups.setdefault(key, {})
            g[op] = e if op not in g else None

    types = ("stab", "printer", "recycler")
    data, previous, last, repeat = {}, {}, {}, Counter()
    for (run, role, link, sample), g in groups.items():
        load, meter, value = (g.get(op) for op in ("load_read", "meter_read", "meter_value"))
        if None in g.values():
            gaps["повторных номеров"][role] += 1
            continue
        key = run, role, link
        if key in last and sample != last[key] + 1:
            gaps["разрывов нумерации"][role] += 1
        last[key] = sample
        d = data.setdefault(role, defaultdict(list))
        broken = not load or not meter
        if load:
            demand = load.args[4:7]
            for k, x in zip(types, demand):
                if x != _MISSING:
                    d[k].append(x)
            if _MISSING in demand:
                gaps["неполных замеров спроса"][role] += 1
            else:
                d["total"].append(sum(demand))
        if meter:
            _, charge, cap, _, _, state, size = meter.args
            if load and (load.n + 1 != meter.n or load.t > meter.t
                         or bool(load.args[7] & 16) != (state == 3)
                         or (load.args[7] & 8 and charge != _MISSING)):
                broken = True
            if charge == _MISSING or (load and load.args[7] & 8):
                gaps["нет данных батареи"][role] += 1
            else:
                d["charge"].append(charge)
                d["limit"].append(cap)
            if state != 1:
                gaps[("без списка", "", "несколько приборов", "ошибок ссылок", "текст не прочитан")[state]][role] += 1
                broken |= value is not None
            elif value and meter.n + 1 == value.n and meter.t <= value.t and not broken:
                _, amount, maximum, percent, delta, _ = value.args
                d["amount"].append(amount)
                d["max"].append(maximum)
                d["percent"].append(percent * 1000)
                d["delta"].append(delta)
                fields = size, value.args[1:]
                old = previous.get(key)
                length = 1
                if old and old[0] + 1 == sample and old[1] < load.n and old[2] <= load.t and old[3] == fields:
                    length += old[4]
                previous[key] = sample, value.n, value.t, fields, length
                repeat[role] = max(repeat[role], length)
            else:
                broken = True
        if broken:
            gaps["разрывов выборки"][role] += 1

    def span(values, fmt=_decimal):
        if not values:
            return "нет"
        a, b = min(values), max(values)
        return fmt(a) if a == b else f"{fmt(a)}…{fmt(b)}"

    def sides(formatter):
        return ", ".join(f"у {r} {formatter(data[r], r)}" for r in "HC" if r in data)

    def screen(d, role):
        if not d["delta"]:
            return "нет"
        same = f", подряд одинаковых {repeat[role]}" if repeat[role] >= 3 else ""
        return (f"{span(d['amount'], str)}/{span(d['max'], str)} Вт·ч, {span(d['percent'])} %, "
                f"дельта {span(d['delta'], str)} Вт (замеров {len(d['delta'])}{same})")

    lines = []
    if any(d["total"] for d in data.values()):
        lines.append("Сумма спроса трёх групп в игровых единицах " + sides(
            lambda d, _: f"{span(d['total'])} (замеров {len(d['total'])})" if d["total"] else "нет суммы") + ".")
    if any(d[k] for d in data.values() for k in types):
        lines.append("Спрос стабилизаторов / фабрикаторов / переработчиков " +
                     sides(lambda d, _: " / ".join(span(d[k]) for k in types)) + ".")
    if any(d["charge"] for d in data.values()):
        lines.append("Запас батареи " + sides(
            lambda d, _: f"{span(d['charge'])} из {span(d['limit'])} (замеров {len(d['charge'])})"
            if d["charge"] else "нет") + ".")
    if any(d["delta"] for d in data.values()):
        lines.append("Поля прибора " + sides(screen) + ". Данные могли устареть. Обновление и видимость не проверены.")
    if gaps:
        issues = [k + " " + ", ".join(f"{r} {v[r]}" for r in "HC" if v[r]) for k, v in gaps.items()]
        lines.append("Ограничения замеров · " + " · ".join(issues) + ".")
    return lines


def summarize(events: tuple, guarded=False, proof=None) -> list[str]:
    """Use order on each individual side. Never align link numbers or clocks."""
    count = Counter()
    examples = {}
    # Hashes are hints, not persistent identities. Drop ambiguous matches.
    queued, pending, offers, registered = {}, {}, {}, {}
    echoed, ambiguous, far = {}, set(), set()
    waiting = {}
    results, jobs, sent = {}, {}, set()
    epoch = Counter()
    gap = None
    sides = set()
    readings = []
    intervals = {}
    usable = guarded and proof is not None
    for e in events:
        if e.role not in ("H", "C"):
            continue
        sides.add(e.role)
        if e.domain != "build":
            continue
        role, a = e.role, e.args
        op = getattr(e, "op", None) or getattr(e, "name", None)
        if isinstance(op, str) and op in _METER:
            readings.append((e, op))
            continue
        # A retry may complete a pre-pause job. Keep local counts but never
        # turn a registration on a different round into its matching peer.
        if usable and op in ("queue", "offer_tx", "offer_rx", "ack_tx", "ack_rx", "ack_timeout",
                             "replay", "registered", "retire", "end_play", "offline"):
            if (not a or op in _SIZE and not _valid(op, role, a)
                    or op == "ack_tx" and len(a) != 1 or op == "offline" and len(a) != 2):
                usable = False
            else:
                label = proof.key(e)
                if intervals.setdefault((e.run, a[0]), label) != label:
                    intervals[e.run, a[0]] = None
        if not _valid(op, role, a):
            continue
        count[op] += 1
        count[role, op] += 1
        examples.setdefault(op, e)
        k = e.run, role, a[0]
        other = e.run, "C" if role == "H" else "H", a[0]
        local = e.link, epoch[e.run, role]
        if op == "reset":
            epoch[e.run, role] += 1
        elif op == "phase":
            count["start"] += a[1] == 1
            count["cancel"] += a[1] == 3
        elif op == "queue":
            count["proven"] += a[4]
            count["far"] += a[5]
            if k in queued or not a[0]:
                ambiguous.add(k)
            queued[k] = e
            if a[4] and a[1] and a[2]:
                identity = e.run, role, local, a[1], a[2]
                jobs[identity] = None if identity in jobs else (e, k)
            if a[5]:
                far.add(k)
                examples.setdefault("far", e)
        elif op == "offer_tx":
            count["retry"] += a[4]
            if k in queued:
                sent.add(k)
            if k in queued and a[3]:
                pending[k] = local, a[1]
            else:
                pending.pop(k, None)
        elif op == "offer_rx":
            if other in offers and offers[other][1] != a[1]:
                ambiguous.add(other)
            offers[other] = local, a[1]
        elif op == "registered":
            if other in registered:
                ambiguous.add(other)
            if other in offers and offers[other][0] == local:
                registered[other] = offers[other][1], e
        elif op == "ack_rx":
            if pending.pop(k, None) == (local, a[1]):
                echoed[k] = e
        elif op in ("end_play", "retire", "ack_timeout"):
            pending.pop(k, None)
            if op != "ack_timeout":
                offers.pop(other, None)
        elif op == "result":
            # A runtime ID can first appear after the native callback.
            if (trace := results.get((k, local))) and a[2]:
                if not trace[1]:
                    trace[1] = a[2]
                elif trace[1] != a[2]:
                    trace[1] = -1
            # Codes 10..14 belong to the far-mount check. An eventual pass
            # supersedes the wait. Expiry alone does not imply object loss.
            if 10 <= a[1] <= 14:
                waiting[k] = e
            elif a[1] in (6, 7):
                waiting.pop(k, None)
        elif op == "native":
            results[k, local] = [e, a[2]]
            waiting.pop(k, None)
        elif op == "binding" and a[1:] == (1, 0):
            count["detached"] += 1
            examples.setdefault("detached", e)
        elif op == "bat_compare":
            count["compare", a[1]] += 1
            if a[1] == 3:
                examples.setdefault("unverified", e)
            # Each record contains both values. Never join two sampled
            # streams by their message sequence or calculate demand from it.
            if _MISSING not in a[2:4]:
                gap = max(gap or 0, abs(a[2] - a[3]))

    identities = Counter((e.run, e.role, loc, uid, e.args[3])
                         for (_, loc), (e, uid) in results.items())
    for (_, loc), (e, uid) in results.items():
        key = e.run, e.role, loc, uid, e.args[3]
        job = jobs.get(key)
        if (not job or identities[key] != 1 or job[0].n <= e.n
                or job[1] in ambiguous or job[1] not in sent):
            count["untraced"] += 1
            examples.setdefault("untraced", e)
    matched = echoed.keys() - ambiguous
    paired = [k for k in echoed if k in matched and k in registered
              and queued[k].args[2] and registered[k][0] == queued[k].args[2]
              and (not guarded or usable and intervals.get((k[0], k[2])))]
    if paired:
        k = next((k for k in paired if k in far), paired[0])
        examples["job"], examples["remote"], examples["receipt"] = queued[k], registered[k][1], echoed[k]
    if waiting:
        examples["waiting"] = next(iter(waiting.values()))
    lines = []
    marks = []

    def add(line, *keys):
        for key in keys:
            if (e := examples.get(key)) is not None and type(e.n) is int and 0 < e.n < 10**12:
                marks.append((key, len(lines), f"{e.role}#{e.n}"))
        lines.append(line)

    def both(op):
        return ", ".join(f"у {r} {count[r, op]}" for r in "HC" if r in sides)

    if count["native"] or count["queue"]:
        line = f"Заявок {count['queue']}, с проверкой результата {count['proven']}."
        if count["native"]:
            seen = count["native"] - count["untraced"]
            line += f" Результатов в игре {count['native']}, с отправкой {seen}."
        add(line, "untraced", "job")
    elif count["phase"] or count["completion"]:
        add(f"У принтера видно запусков {count['start']}, отмен {count['cancel']}. Записей о результатах здесь нет.")
    if count["offer_tx"] or count["ack_rx"] or count["ack_timeout"]:
        add(f"Отправок {both('offer_tx')}, в том числе повторных {count['retry']}. "
            f"Принято квитанций {both('ack_rx')}.", "receipt")
    if count["registered"] or count["offer_rx"] or count["replay"] or matched:
        if len(sides) == 2:
            add(f"Регистраций {both('registered')}. Совпадений заявки, регистрации и квитанции по меткам {len(paired)}.",
                "remote")
        else:
            add(f"Регистраций {both('registered')}. Для сверки нужны записи партнёра.")
    if count["far"] or waiting:
        detail = (f"Проверок крепления без отметки об успехе {len(waiting)}."
                  if waiting else "Причину прежней пропажи панелей это не доказывает.")
        add(f"На расстоянии от 9 м заявок {count['far']}, с квитанцией {len(far & matched)}. {detail}",
            "waiting", "far")
    elif count["native"] or count["queue"]:
        add("Дальних заявок не видно. Версия о пропаже панелей из-за порога 9 м остаётся непроверенной.")
    issues = []
    count["refusals"] = count["reject"] + count["body_reject"]
    for op, title in (("ack_timeout", "без ответа после повторов"),
                      ("refusals", "записей об отказе"), ("rollback", "отметок отката"),
                      ("detached", "переходов без видимого крепления")):
        if count[op]:
            issues.append(f"{title} {count[op]}")
    if issues:
        add(", ".join(issues).capitalize() + ".", "ack_timeout", "body_reject", "reject", "detached", "rollback")

    if count["source_debit"]:
        text = f"Списаний из ящиков {count['source_debit']}. Цена неизвестна."
        if len(lines) < 5:
            add(text)
        else:
            lines[0] += " " + text
    if count["bat_compare"] or count["bat_capacity"]:
        states = [count["compare", k] for k in (1, 2, 3)]
        line = (f"Сверок заряда в допуске {states[0]}, подтверждённых коррекций {states[1]}, "
                f"без подтверждения {states[2]}.")
        if count["bat_capacity"]:
            line += f" Несовпадений ёмкости {count['bat_capacity']}."
        add(line, "unverified", "bat_capacity")
    if any(count[k] for k in ("bat_compare", "bat_capacity", "bat_tx", "gen_register", "gen_first")):
        if gap is not None:
            detail = f"Наибольшая разница заряда при сверке {_decimal(gap)}."
        elif count["gen_register"]:
            detail = f"Регистраций генераторов {both('gen_register')}."
        else:
            detail = "Сравнимой пары показаний заряда нет."
        add(detail + " По запасу энергии нельзя определить расход устройств.")

    # Show at most three original record positions. No key, class or run hash.
    priority = ("ack_timeout", "unverified", "bat_capacity", "waiting", "untraced", "body_reject",
                "reject", "detached", "rollback", "job", "remote", "receipt", "far")
    used = set()
    for _, i, position in sorted(marks, key=lambda x: priority.index(x[0])):
        if position not in used and len(used) < 3:
            lines[i] += " " + position
            used.add(position)
    if readings:
        lines.extend(_meter_summary(readings))
    return lines
