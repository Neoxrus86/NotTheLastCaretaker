"""Night observations from diagnostic records. No file, network or game access.

A focus and its scope are consecutive local records. Other counts refer to
one role only. Link numbers, local times, serials and hashed epochs are not
join keys across roles. Missing summaries must not turn into a zero count.
"""
from __future__ import annotations

from collections import Counter


_LENGTH = {"lamp": 3, "focus": 8, "scope": 8, "life": 7, "claim": 7, "damage": 7, "offset_sum": 8, "offset_run": 8}
_MISSING = "н/д"


def _valid(role, op, args):
    if op == "offset_run":
        if role != "C" or len(args) != 8 or any(type(x) is not int for x in args):
            return False
        span, clearance, change, flags = args[4:]
        return (all(0 < x <= 2147483647 for x in args[:4]) and 1000 <= span <= 1800
                and 0 <= clearance <= 1000 and -1280 <= change <= 1280
                and 1 <= flags <= 255 and 0 < (flags & 15) < 15
                and (not flags & 32 or flags & 128 != 0)
                and (clearance <= 650 if flags & 128 else clearance >= 650))
    if len(args) != _LENGTH[op] or any(type(x) is not int or not -1 <= x <= 2147483647
                                      for x in args):
        return False
    if op == "lamp":
        side, new, old = args
        return side in (1, 2) and 0 <= new <= 8 and new != old and old <= 8
    if min(args[:3]) < 0:
        return False
    if op == "focus":
        return (args[1] == (1 if role == "H" else 2) and min(args[3:5]) >= 0
                and 0 <= args[7] <= 16)
    if op == "scope":
        return (0 <= args[5] <= args[4] and 0 <= args[6] <= (4 if role == "H" else 1)
                and args[7] >= 0 and (role != "H" or args[7] <= 1))
    if op == "offset_sum":
        n, eligible, large, both, same, other, peak, growing = args
        return (role == "C" and min(args) >= 0 and 0 < n <= 1000000
                and both <= large <= eligible <= n and same + other <= large
                and growing <= large and (peak >= 720 if large else peak <= 720)
                and (eligible > 0 or peak == 0) and peak <= 9000)
    if min(args[3:]) < 0:
        return False
    if op == "life":
        return 2 <= args[4] <= 17
    if op == "claim":
        return (args[3] in (1, 2) and args[4] in ((1,) if role == "C" else (2, 3, 4, 5, 6, 8))
                and (args[4] == 3 or args[2] > 0))
    return (role == "C" and args[5] in (0, 1, 2, 3)
            and (args[5] != 3 or args[2] > 0 and args[6] <= 115))


def _binary(v):
    if v is None:
        return None
    n, hits, low, high = v.count, v.total, v.low, v.high
    if (any(type(x) is not int for x in (n, hits, low, high))
            or n < 1 or not 0 <= hits <= n
            or low != int(hits == n) or high != int(hits > 0)):
        return None
    return n, hits


def _steps(metrics):
    """Use only C and only internally complete partitions in the received windows."""
    guest = metrics.get("C", {})
    names = ("step_trial", "step_back", "step_kept", "step_other",
             "step_alone", "step_repeat", "step_skip")
    data = {name: _binary(guest["night", name]) for name in names if ("night", name) in guest}
    if not data:
        return None
    incomplete = "Данные о шагах C неполны. Доля возвратов неизвестна"
    if None in data.values():
        return incomplete

    skipped, other = data.pop("step_skip", (0, 0))
    parts = []
    if data:
        trial, attempts = data.get("step_trial", (0, 0))
        back, kept, rest, alone, repeated = (data.get(name, (0, 0)) for name in names[1:6])
        # One result belongs to both partitions. An omitted category can be
        # inferred empty only if the other categories account for every trial.
        if (not trial or sum(m[0] for m in (back, kept, rest)) != trial
                or alone[0] + repeated[0] != trial or repeated[0] > attempts
                or sum(m[1] for m in (back, kept, rest)) != alone[1] + repeated[1]):
            return incomplete
        parts.append(f"В доступных замерах C на следующем кадре у начала шага {back[0]}/{trial}, "
                     f"у расчётной точки {kept[0]}/{trial}")
        parts.append(f"После чтения мод повторил попытку в {attempts}/{trial} случаях")
        gains = [f"{name} {m[1]}/{m[0]}" for name, m in
                 (("без новой записи мода", alone), ("с повторной записью", repeated)) if m[0]]
        parts.append("К следующему снимку сближение более чем на 10 см " + ", ".join(gains))
    if skipped:
        parts.append(f"Исключено замеров C {skipped}, из них с другой командой до чтения {other}")
    return ". ".join(parts)


def summarize(events, metrics) -> list[str]:
    """Return at most seven short lines. References are local journal positions."""
    seen = {"H": Counter(), "C": Counter()}
    samples = {"H": Counter(), "C": Counter()}
    references = {}
    active = set()
    invalid = 0
    last = None

    def remember(label, e):
        if type(e.n) is int and 0 < e.n < 10**12:
            references.setdefault(label, f"{e.role}#{e.n}")

    for e in events:
        role, op, a = e.role, e.op, e.args
        if e.domain != "night" or role not in seen or op not in _LENGTH:
            continue
        if not _valid(role, op, a):
            invalid += 1
            last = None
            continue
        active.add(role)
        count = seen[role]
        group = samples[role]
        group[op] += 1
        if op == "lamp":
            if a[0] == (2 if role == "H" else 1):
                group["guest_lamp"] += 1
                if a[1] == 1:
                    count["on"] += 1
                    if role == "H":
                        remember("lit", e)
                elif role == "H" and a[1] in (3, 4, 5, 7, 8):
                    count["fault"] += 1
                    remember("lamp_fault", e)
        elif op == "focus":
            if a[3] and 0 <= a[5] <= 1500:
                count["near"] += 1
                count["bound"] += a[7] == 4
                if a[7] != 4:
                    remember("unbound", e)
            if role == "C" and a[7] == 16:
                count["local"] += 1
            last = e
            continue
        elif op == "scope":
            count["objects"] += a[4]
            count["unlinked"] += a[5]
            if a[5]:
                remember("missing", e)
            same_snapshot = (last is not None and last.role == role and last.run == e.run
                             and last.link == e.link and last.n + 1 == e.n and a[0] and a[2]
                             and (last.args[0], last.args[2], last.args[3]) == a[:3])
            if role == "H" and same_snapshot and 0 <= last.args[5] <= 1500:
                group["geometry"] += 1
                if a[6] in (3, 4):
                    count["cone"] += 1
                    remember("cone", e)
            if (role == "C" and same_snapshot and last.args[4] > 0 and last.args[7] == 4
                    and 0 <= last.args[5] <= 1000 and 0 <= a[3] <= 9000):
                count["focused"] += 1
                if a[3] > 720:
                    count["large_focus"] += 1
                    if a[7] and 0 <= last.args[6] <= 1500:
                        count["known_nearest"] += 1
                        count["different"] += a[7] != a[2]
                    remember("large_focus", e)
        elif op == "offset_run":
            count["runs"] += 1
            count["rising"] += a[6] >= 90
            remember("large", e)
        elif op == "offset_sum":
            for key, value in zip(("examined", "eligible", "large", "both", "same", "other"), a):
                count[key] += value
            if a[2]:
                remember("large", e)
        elif op == "life":
            if a[4] == 15 and role == "H" and a[2] and a[3] and a[5] >= 5200:
                count["gap"] += 1
                remember("gap", e)
            if a[4] == 11:
                count["death"] += 1
                remember("death", e)
            if (role == "C" and a[4] == 13) or (role == "H" and a[4] == 14):
                count["resume"] += 1
                remember("resume", e)
        elif op == "damage" and a[5] == 3:
            count["used"] += 1
            remember("contact", e)
        elif op == "claim":
            if a[4] == 1:
                count["claim_sent"] += 1
            elif a[4] == 5:
                count["player" if a[3] == 1 else "touch"] += 1
                remember("confirmed", e)
            elif a[4] in (3, 6, 8):
                count["denied"] += 1
                remember("denied", e)
        last = None

    def metric(role, key, field="total"):
        data = metrics.get(role, {}).get(("night", key))
        if data is None or data.count <= 0 or (field == "total") != (data.low is None):
            return None
        value = getattr(data, field)
        return value if type(value) is int and value >= 0 else None

    def stat(role, key):
        value = metric(role, key)
        return value if value is not None else _MISSING

    def recorded(role, key, group=None):
        if role not in active or group and not samples[role][group]:
            return _MISSING
        return seen[role][key]

    def ratio(role, top, bottom):
        c = seen[role]
        return f"{c[top]}/{c[bottom]}" if c[bottom] else _MISSING

    def has(*keys):
        return any(metric(r, k) is not None for r in ("H", "C") for k in keys)

    lines = []
    # Keep scarce references for adverse outcomes and verified decisions.
    priority = ("gap", "denied", "lamp_fault", "large", "large_focus", "confirmed", "resume", "contact",
                "missing", "unbound", "cone", "lit", "death")
    selected = [key for key in priority if key in references][:3]
    used = set()
    h, c = seen["H"], seen["C"]

    def add(text, *keys):
        example = next((references[k] for k in selected
                        if k in keys and references[k] not in used), None)
        if example and len(used) < 3:
            used.add(example)
            text += f" ({example})"
        lines.append(text + ".")

    def lamp_total(role):
        # Each transition into state 1 contributes one binary sample before
        # the event quota. H observes the remote lamp, C its own.
        score = _binary(metrics.get(role, {}).get(("night", "lamp_on_peer")))
        if score is None:
            return None
        n, peer = score
        return peer if role == "H" else n - peer

    prepared, applied = lamp_total("C"), lamp_total("H")
    details = any(s["guest_lamp"] for s in samples.values())
    totals = prepared is not None or applied is not None
    if details or (prepared or 0) + (applied or 0) > 0:
        local = recorded("C", "on", "guest_lamp")
        remote = recorded("H", "on", "guest_lamp")
        if totals:
            sent = _MISSING if prepared is None else prepared
            shown = _MISSING if applied is None else applied
            text = f"Включения фонаря гостя по сводкам — C подготовил {sent}, H применил {shown}"
            if details:
                text += f". По отдельным записям C {local}, H {remote}"
        else:
            text = (f"Включения фонаря гостя по отдельным записям — C подготовил {local}, "
                    f"H применил {remote}. Число записей ограничено")
        if h["fault"]:
            text += f". По записям сбоев или истечений на H {h['fault']}"
        add(text, "lamp_fault", "lit")

    if h["near"] or c["near"] or c["local"]:
        text = (f"Снимки ближайшей к гостю цели с привязкой H {ratio('H', 'bound', 'near')}, "
                f"C {ratio('C', 'bound', 'near')}")
        if c["local"]:
            text += f", только местная у C в {c['local']}"
        if samples["H"]["geometry"]:
            text += f". В конусе H {h['cone']}, преграды не проверялись"
        add(text, "unbound", "cone")
    elif has("bound", "offer"):
        add(f"Подтверждения привязки в сводках H {stat('H', 'bound')}, C {stat('C', 'bound')}. "
            f"Предложения H {stat('H', 'offer')}, C {stat('C', 'offer')}")

    error = metric("C", "gap_cm", "high")
    near_line = None
    if h["objects"] or c["objects"] or error is not None:
        text = (f"В 10 м от гостя без привязки по снимкам H {ratio('H', 'unlinked', 'objects')}, "
                f"C {ratio('C', 'unlinked', 'objects')}")
        near_line = len(lines)
        add(text, "missing")
        if error is not None:
            # This is an aggregate over scans, including unlogged details.
            # A nearby H# link is only an example of a missing attachment.
            lines[near_line] += f" Наибольшее расхождение выбранной цели по сводкам C до поправки — {error} см."

    def guest_outcomes():
        # Only positive counts from the guest. Receipt and resolution may be
        # logged in different windows, including at either end of a slice.
        parts = (("d_clear", "отсутствие подтверждено"),
                 ("d_late", "позднее по истории"),
                 ("d_first", "местная гибель до приёма"),
                 ("d_overlap", "местный статус после приёма"),
                 ("d_no_pair", "без подтверждённой пары"),
                 ("d_unknown", "неясный исход"))
        total = metric("C", "d_end")
        values = [(label, metric("C", key)) for key, label in parts]
        shown = [(label, n) for label, n in values if n]
        extra = []
        if total or shown:
            if sum(n for label, n in shown) != total:
                extra.append("Разбивка исходов C неполна")
            else:
                extra.append("Исходы C по сводкам — " +
                             ", ".join(f"{label} {n}" for label, n in shown))
                if total != metric("C", "death"):
                    extra.append("Приём и исход могут попасть в разные окна")
        elif metric("C", "d_watch"):
            extra.append("Зарегистрированы проверки C, итог в сводках отсутствует")
        far, stale = metric("C", "d_far"), metric("C", "d_stale")
        if far:
            extra.append(f"Попыток приёма вне допуска 125 см у C — {far}")
        if stale:
            extra.append(f"Попыток без свежего положения у C — {stale}")
        return ". ".join(extra)

    outcomes = guest_outcomes()
    if outcomes or has("death", "removed", "lost") or h["death"] or c["death"]:
        if has("death"):
            text = f"Сообщения о гибели по сводкам — H отправил {stat('H', 'death')}, C принял {stat('C', 'death')}"
        else:
            text = f"Отдельные отметки гибели H {recorded('H', 'death')}, C {recorded('C', 'death')}"
        if has("removed", "lost"):
            text += f". Ответы C о снятии {stat('C', 'removed')}, о потере {stat('C', 'lost')}"
        if outcomes:
            text = (text + ". " + outcomes if has("death", "removed", "lost") or h["death"] or c["death"]
                    else outcomes)
        add(text, "death")

    if h["gap"] or h["resume"] or c["resume"] or has("resume", "pause", "refusal"):
        text = f"Долгие разрывы по отметкам H {recorded('H', 'gap')}"
        if has("resume"):
            text += f". По сводкам H предложил повторно {stat('H', 'resume')}, C восстановил из истории {stat('C', 'resume')}"
        elif h["resume"] or c["resume"]:
            text += (f". По отметкам H предложил повторно {recorded('H', 'resume')}, "
                     f"C восстановил из истории {recorded('C', 'resume')}")
        elif has("pause", "refusal"):
            text += f". Приостановки C {stat('C', 'pause')}, отказы C {stat('C', 'refusal')}"
        add(text, "gap", "resume")

    if samples["C"]["damage"] or samples["C"]["claim"] or samples["H"]["claim"] or has("deny", "claim"):
        if samples["C"]["damage"]:
            text = f"C связал урон с гибелью в записях {c['used']}"
        elif has("claim"):
            text = f"По сводкам C отправил заявок {stat('C', 'claim')}, H отложил {stat('H', 'claim')}"
        else:
            text = f"Заявки в записях C {recorded('C', 'claim_sent', 'claim')}"
        if samples["H"]["claim"]:
            text += (f". H подтвердил отсутствие после контакта {h['touch']}, "
                     f"после действия игрока {h['player']}")
        if h["denied"] or metric("H", "deny"):
            text += f". Отказов H {metric('H', 'deny') or h['denied']}"
        add(text, "denied", "confirmed", "contact")

    # Prefer full, filtered windows. The older nearest-target snapshots are
    # sparse and overlap these windows, so never add the two populations.
    examples = (f"Серий из трёх крупных ошибок в 10 м у C {c['runs']}, "
                f"из них с ростом на 90 см или больше {c['rising']}")
    if c["runs"] and not (c["examined"] or c["large_focus"]):
        if len(lines) == 6 and near_line is not None:
            lines[near_line] += " " + examples + "."
        else:
            add(examples, "large")
    if c["examined"] or c["large_focus"]:
        if c["examined"] and (c["large"] or not c["large_focus"]):
            label = "large"
            ratio_text = ratio("C", "large", "eligible")
            detail = (f"Обе позиции в 10 м у {c['both']}, ближайшая местная другая у {c['other']}"
                      if c["large"] else f"Исключено {c['examined'] - c['eligible']} из {c['examined']}")
            prefix = "По всем проверенным целям C в 10 м от гостя"
        else:
            label = "large_focus"
            ratio_text = ratio("C", "large_focus", "focused")
            detail = (f"Ближайшая была другой в {c['different']} из {c['known_nearest']} проверенных"
                      if c["known_nearest"] else "Ближайшая местная не определена")
            prefix = "На снимках C до 10 м"
        if c["runs"]:
            detail += ". " + examples
        text = f"{prefix} ошибка привязанной копии свыше 7,2 м у {ratio_text}. {detail}"
        if label == "large" and not c["eligible"]:
            text = f"В полученных сводках положения на C нет пригодных пар. {detail}"
            if c["runs"]:
                text += ". Отдельная серия может выходить за пределы сводок"
        if len(lines) == 6 and near_line is not None:
            compact = (text if label == "large" and not c["eligible"] else
                       f"Ошибка копии свыше 7,2 м у {ratio_text}. {detail}")
            lines[near_line] += " " + compact + "."
        else:
            add(text, label)

    step_text = _steps(metrics)
    if step_text:
        if len(lines) >= 6:
            lines[near_line if near_line is not None else -1] += " " + step_text + "."
        else:
            add(step_text)

    categories = (("cut_focus", "наблюдение"), ("cut_life", "состояние"),
                  ("cut_gap", "пауза"), ("cut_lamp", "фонарь"),
                  ("cut_damage", "урон"), ("cut_claim", "заявка"))
    # Reconcile separately. An older version may have only an aggregate.
    # A category cannot exceed its own total or borrow the other peer's.
    skipped, uncertain, breakdown = 0, False, []
    for role in ("H", "C"):
        total = metric(role, "suppressed") or 0
        skipped += total
        parts = [(label, metric(role, key) or 0) for key, label in categories]
        subtotal = sum(n for _, n in parts)
        if subtotal and subtotal == total:
            breakdown.append(f"{role} — " + ", ".join(f"{name} {n}" for name, n in parts if n))
        elif subtotal:
            breakdown.append(f"{role} — разбивка неполна")
            uncertain |= subtotal > total
    errors = sum(metric(r, "diag_guard") or 0 for r in ("H", "C"))
    if lines or skipped or uncertain or errors or invalid:
        note = "Снимки разновременны. Привязка не доказывает видимость, гибель не доказывает награду"
        if skipped or uncertain or errors or invalid:
            total_text = "— точная сумма неизвестна" if uncertain else str(skipped)
            note = f"Снимки разновременны. Пропуски по лимиту датчика {total_text}, ошибки датчика {errors}"
            if invalid:
                note += f", некорректные события {invalid}"
            note = ". ".join([note] + breakdown)
        add(note)
    return lines
