"""Conservative joins of ST7 profile and public-container diagnostics."""
from collections import Counter, defaultdict

_POS, _ZERO, _MS = range(1, 2**31), range(2**31), range(-1, 2**31)
_BIT, _ANSWER, _RESULT = range(2), (1, 2), (1, 2, 3)
_SLOT, _STACK = range(4), range(-1, 1_000_001)
_AGE, _NEED = range(50_001), range(1250, 51_251)
_SAVE = {
    "h_base": ("H", _SLOT),
    "h_slot": ("H", _POS, range(11)),
    "h_check": ("H", _POS, _SLOT, range(1, 9), _MS, _BIT, _MS),
    "h_send": ("H", _POS, _POS, _ANSWER, _AGE),
    "h_reply": ("H", _POS, _POS, _ANSWER, _ANSWER, range(1, 35), _MS),
    "h_expired": ("H", _POS, _POS, range(35), _MS),
    "c_wait": ("C", _POS, _AGE, _NEED, _BIT, _MS),
    "c_store": ("C", _POS, range(1, 16), _ZERO, _MS, _NEED),
    "c_reply": ("C", _POS, _ANSWER),
    "c_repeat": ("C", _POS, _AGE),
    "c_auto": ("C", _BIT, range(3)),
    "cut": ("HC", _RESULT, _ZERO, _BIT, _ZERO, _ZERO),
}
_CHEST = {
    "e_begin": ("C", _POS, _POS, _POS, range(16), _ZERO, _STACK, _STACK),
    "e_host": ("H", _POS, _POS, _RESULT, range(6), _POS, _ZERO, _STACK, _STACK),
    "e_reply": ("C", _POS, _POS, _ANSWER, _POS, _MS, _BIT),
    "e_done": ("C", _POS, _POS, _ANSWER, _POS, range(3), _BIT, _BIT),
    "t_begin": ("C", _POS, _POS, _POS, _POS, range(1, 1_000_001), _STACK, _STACK),
    "t_host": ("H", _POS, _POS, _POS, _RESULT, range(7), _STACK, _STACK, range(1, 1_000_001)),
    "t_reply": ("C", _POS, _RESULT, _POS, _POS, _MS),
    "t_done": ("C", _POS, _ANSWER, range(3)),
    "blocked": ("HC", _POS, _ZERO, range(40), _MS),
    "receipt_only": ("C", _POS, _ANSWER, _RESULT, range(9), _MS),
    "undo_failed": ("C", _POS, _POS, _BIT, _BIT),
}


def _valid(e, schema):
    roles, *fields = schema
    return (type(e.role) is str and e.role in ("H", "C") and e.role in roles and type(e.run) is str and bool(e.run)
            and type(e.n) is int and e.n in _POS and type(e.link) is int and 0 < e.link < 10**9
            and type(e.t) is int and e.t >= 0 and type(e.args) is tuple and len(e.args) == len(fields)
            and all(type(x) is int and x in bounds for x, bounds in zip(e.args, fields)))


def _order(rows):
    if any(a.link != b.link or a.n >= b.n for a, b in zip(rows, rows[1:])):
        return ""
    return " ".join(e.op for e in rows)


_LOAD = {
    ("session", "claim"): ("HC", _BIT),
    ("save", "selected"): ("HC", range(11)),
    ("save", "import_begin"): ("C", _BIT),
    ("save", "import_end"): ("C", _BIT, range(16), range(6), range(4), range(3), _BIT),
    ("save", "armed"): ("HC", _BIT),
    ("save", "restore"): ("HC", range(1, 10)),
    ("save", "slot_missing"): ("C", (3,)),
}
_IMPORT_STEP = (
    "начало импорта", "поля запроса", "выбор папки", "проверка временных файлов",
    "сверка передачи", "чтение входящего файла", "назначение слота",
    "временная запись", "проверка образа", "проверка прежней копии",
    "сохранение старого слота", "перенос в целевой слот", "повторное чтение",
    "сверка нового файла и резервной копии", "подготовка профиля", "завершение импорта",
)
_RESTORE = (
    "", "восстановлен и перечитан", "истекло время восстановления", "изменилась роль",
    "слот отличается от ожидаемого", "подходящего профиля нет, оставлено содержимое из загруженного мира",
    "профиль не прошёл проверку", "инвентарь изменился при загрузке",
    "содержимое после импорта не совпало, замена отменена", "результат замены не подтверждён",
)


def slot_label(code):
    return "AutoSave_0" if code == 10 else f"№ {code}"


def valid_stage(e):
    schema = _SAVE.get(e.op) or _LOAD.get((e.domain, e.op))
    return bool(schema and _valid(e, schema)
                and not (e.op == "selected" and e.role == "C" and e.args[0] == 10))


def _terminal(e):
    return e.domain == "session" and (e.op == "ended" or (
        e.op == "transition" and type(e.args) is tuple and len(e.args) == 2
        and type(e.args[1]) is int and 5 <= e.args[1] <= 9))


def _matches(slot, check):
    return (slot and slot.link == check.link and slot.n < check.n
            and check.args[1] == (2 if slot.args[1] == 10 else 1))


def write_summary(session) -> list[str]:
    """New host observations, not proof of a completed write or successful receipt."""
    values = Counter()
    observed = {}
    previous = checked = 0
    conflict = ["Сведения об изменениях слотов противоречивы. Проверьте полный журнал."]
    manual = None
    for e in session.events:
        if e.domain != "save":
            continue
        if e.op == "h_check" and valid_stage(e):
            checked = max(checked, e.args[0])
            if e.args[0] in observed and not _matches(observed[e.args[0]], e):
                return conflict
        if e.op != "h_slot":
            continue
        if (e.run != session.run or session.role != "H" or not valid_stage(e)
                or e.args[0] <= max(previous, checked) or e.n in session.suspect):
            return conflict
        attempt, code = e.args
        previous = attempt
        observed[attempt] = e
        values[code] += 1
        if code != 10:
            manual = e
    if not values:
        return []
    counts = ", ".join(f"{slot_label(i)} × {values[i]}" for i in sorted(values))
    out = [f"H заметил изменения записей — {counts}. Подтверждения профиля учитываются отдельно."]
    if manual:
        out.append(f"H#{manual.n} — последнее замеченное изменение ручного слота {slot_label(manual.args[1])}.")
    return out


def load_summary(session) -> list[str]:
    """Describe local startup observations independently of later checkpoint offers."""
    role = session.role
    chosen = {}
    invalid = False
    missing = None
    version = ended = None
    for e in session.events:
        if (e.domain, e.op) == ("session", "version"):
            version = e
        if ended is None and _terminal(e):
            ended = e
        spec = _LOAD.get((e.domain, e.op))
        if spec is None:
            continue
        if (e.role != role or e.run != session.run or not _valid(e, spec)
                or e.op in chosen or (role == "C" and e.op == "claim" and e.args[0])):
            invalid = True
            continue
        if e.op == "slot_missing":
            missing = e
        chosen[e.op] = e
    claim, selected = chosen.get("claim"), chosen.get("selected")

    def intact(first, last):
        return (not (ended and ended.n <= last.n)
                and (not version or version.n < first.n)
                and not any(first.n <= n <= last.n for n in session.suspect))

    if claim and not intact(claim, claim):
        invalid = True
    if selected and (not claim or _order([claim, selected]) != "claim selected"
                     or not intact(claim, selected)
                     or (selected.args[0] == 10) != bool(claim.args[0])):
        invalid = True
    if not chosen and not invalid:
        return []
    out = []
    if missing:
        out.append(f"C#{missing.n} — игра трижды не нашла исходный слот импорта. "
                   "Причина неизвестна. Сохраните копии до следующего входа.")
    if invalid:
        return out + [f"{role} — противоречивые сведения о загрузке. Проверьте исходный журнал."]
    if selected:
        if role == "H":
            out.append(f"H#{selected.n} — проверен выбор записи хоста {slot_label(selected.args[0])}.")
        else:
            out.append(f"C#{selected.n} — выбран местный слот импорта {slot_label(selected.args[0])}. "
                       "Его номер может отличаться от номера у хоста.")
    if role == "H":
        if claim and not selected:
            slot = ("автосохранение AutoSave_0." if chosen["claim"].args[0] else
                    "ручной слот. Его номер в журнале не указан.")
            out.append(f"H при входе запросил {slot}")
        return out

    begin, end, armed, restore = (chosen.get(op) for op in ("import_begin", "import_end", "armed", "restore"))
    if not (begin or end or armed or restore):
        return out
    chain = [e for e in (claim, selected, begin, end, armed) if e]
    # A pause before import may change the link. Order still matters,
    # but only the stages proving a given result must share a link.
    if any(a.n >= b.n for a, b in zip(chain, chain[1:])):
        return out + ["C — противоречивый порядок этапов импорта. Сверьте полный журнал."]
    if end and not end.args[0]:
        out.append(f"C#{end.n} — отказ импорта на этапе «{_IMPORT_STEP[end.args[1]]}». "
                   "Проверьте резервную копию перед повторной попыткой.")
        return out
    # No positive join from an isolated success marker or through a new link.
    good = (begin and end and begin.args == (1,) and end.args[:3] == (1, 15, 1)
            and end.args[3] in (1, 2, 3) and intact(begin, end)
            and end.args[4:] == (1, 1) and _order([begin, end]) == "import_begin import_end")
    if good:
        suffix = (" Квитанция файла не подтверждена." if end.args[3] in (2, 3) else "")
        out.append(f"C#{end.n} — гость завершил проверенный импорт мира.{suffix}")
    else:
        out.append("C — полная проверка импорта мира в журнале не подтверждена.")
    if restore:
        code = restore.args[0]
        if code == 1 and not (good and armed and armed.args == (1,) and intact(begin, restore)
                              and _order([end, armed, restore]) == "import_end armed restore"):
            out.append(f"C#{restore.n} — есть отметка восстановления рюкзака, полная цепочка не подтверждена.")
        else:
            subject = "рюкзак гостя" if code == 1 else "при проверке рюкзака"
            out.append(f"C#{restore.n} — {subject} {_RESTORE[code]}.")
    elif armed and armed.args[0]:
        out.append(f"C#{armed.n} — запрошена проверка рюкзака, её исход в журнале не найден.")
    return out


def _profile(h, c, checks, slots):
    if _order(h) not in ("h_send h_reply", "h_send h_send h_reply"):
        return
    if _order(c) not in ("c_wait c_store c_reply", "c_wait c_store c_reply c_repeat"):
        return
    attempt, _, answer, kind, sends, duration = h[-1].args
    if len(checks[attempt]) != 1 or min(sends, 2) != len(h)-1:
        return
    start = checks[attempt][0]
    if attempt in slots and not _matches(slots[attempt], start):
        return
    if (start.args[1:3] != (kind, 1) or start.link != h[0].link or start.n >= h[0].n
            or not 0 <= start.args[3] <= 2000 or not start.args[4] or start.args[5] < start.args[3]+1249
            or any(e.args[0] != attempt or e.args[2] != i for i, e in enumerate(h[:-1], 1))):
        return
    wait, store, reply = (e.args for e in c[:3])
    ages = [e.args[3] for e in h[:-1]]
    # The guest echoes the exact transmitted age. Only the first two
    # sends are individual records. A later repeat may be the first seen.
    received = [e.args[1] for e in c if e.op in ("c_wait", "c_repeat")]
    if (ages != sorted(set(ages)) or received != sorted(set(received))
            or any(age not in ages and (sends <= 2 or age <= ages[-1]) for age in received)
            or (duration >= 0 and duration < max(ages[-1], received[-1])-1)):
        return
    if (wait[2] != wait[1]+1250 or store[4] != wait[2] or store[2] < 550
            or (len(c) == 4 and sends == 1)
            or reply[1] != answer or (store[1] in (1, 2)) != (answer == 1)):
        return
    if answer == 1 and (not wait[3] or wait[4] < wait[2] or store[3] < store[4] or store[2] > 2000):
        return
    return ("manual" if kind == 1 else "auto") if answer == 1 else "skip", duration, store[2]


def _chest(h, c):
    if len(h) != 1 or len(c) != 3:
        return
    a, r, d = (e.args for e in c)
    b = h[0].args
    if h[0].op == "e_host" and _order(c) == "e_begin e_reply e_done":
        if not (a[1] == b[1] == r[1] == d[1] and b[2] == r[2] == d[2] and b[4] == r[3] == d[3]):
            return
        if d[5] and r[5] == d[6]:
            return
        if not (a[4:] == (0, -1, -1) or a[4] and min(a[5:]) >= 0 and a[5] != a[6]):
            return
        if b[2] == 2 and b[3] and d[4] and d[5] and b[4] >= a[2] and b[5:] == (0, -1, -1):
            return "deny", r[4]
        if (b[2] == 1 and not b[3] and b[4] > a[2] and not d[4] and d[5] and a[4] == b[5] != 0
                and min(*a[-2:], *b[-2:]) >= 0 and a[6]-a[5] == b[7]-b[6] != 0):
            return "edit", r[4]
    if h[0].op == "t_host" and _order(c) == "t_begin t_reply t_done":
        if not (a[1:3] == b[1:3] and a[1] != a[2] and b[3] == r[1] == d[1] and a[4] == b[7]):
            return
        if a[5] < 0 or a[5]+a[4] > 1_000_000 or a[6] < a[4]:
            return
        if b[3] == 2 and b[4] and d[2] != 2 and (b[5:7] == (-1, -1) or min(b[5:7]) >= 0):
            return "deny", r[4]
        if (b[3] == 1 and not b[4] and d[2] != 1 and min(*a[-2:], *b[5:7]) >= 0
                and b[5]-a[5] == a[6]-b[6] == a[4]):
            return "pair", r[4]


def summarize(events, guarded=False, proof=None) -> list[str]:
    """No shared timeline. Within each role require one uninterrupted, unambiguous chain."""
    rows, checks = defaultdict(list), defaultdict(list)
    additional = defaultdict(list)
    slots, last_slot = {}, 0
    confirmed, omitted = [], 0
    counts, peaks, examples = Counter(), {}, {}
    blocked, sent, runs, latest = set(), defaultdict(set), set(), {}

    def example(e):
        if len(examples) < 3 and type(e.role) is str and e.role in ("H", "C") and type(e.n) is int and e.n in _POS:
            examples[e.role, e.n] = f"{e.role}#{e.n}"

    for e in events:
        domain, op = getattr(e, "domain", None), getattr(e, "op", None)
        if type(domain) is not str or type(op) is not str:
            continue
        if domain == "session" and getattr(e, "role", None) in ("H", "C") and hasattr(e, "args"):
            if _terminal(e) or (op == "transition" and type(e.args) is tuple
                                and len(e.args) == 2 and e.args[1] == 4):
                latest.pop(e.role, None)
            continue
        if guarded and domain == "chest" and op in ("receipt_only", "e_recheck", "relay_wait", "relay", "reopen"):
            if e.args and e.args[0] > 0:
                additional[e.args[0]].append(e)
            else:
                blocked.add(("chest", 0))
        spec = {"save": _SAVE, "chest": _CHEST}.get(domain, {}).get(op)
        if not spec:
            continue
        if not all(hasattr(e, k) for k in ("role", "run", "link", "n", "t", "args")):
            counts["invalid"] += 1
            blocked.add((domain, 0))
            continue
        if not _valid(e, spec):
            counts["invalid"] += 1
            if op == "h_slot":
                if type(e.args) is tuple and e.args and type(e.args[0]) is int:
                    slots[e.args[0]] = None
                latest.pop("H", None)
                example(e)
                continue
            # Quarantine a recoverable reference. Without one, do not
            # certify a chain through an unknown boundary in this domain.
            i = int(op.startswith("h_") or op == "blocked")
            key = e.args[i] if type(e.args) is tuple and len(e.args) > i else 0
            if op != "c_auto":
                safe = op not in ("h_check", "cut") and type(key) is int and key in _POS
                blocked.add((domain, key if safe else 0))
            example(e)
            continue
        if op == "h_base":
            latest.pop("H", None)
            continue
        runs.add(e.run)
        v = e.args
        if op == "c_auto":
            if e.n > latest.get("auto", 0) and (v[0] or v[1] == 0):
                latest["auto"] = e.n
                counts["changed" if v[0] else "baseline"] += 1
            else:
                counts["invalid"] += 1
                example(e)
        elif op == "h_slot":
            latest.pop("H", None)
            slots[v[0]] = e if v[0] > last_slot and v[0] not in slots else None
            last_slot = max(last_slot, v[0])
        elif op == "h_check":
            latest["H"] = v[0]
            checks[v[0]].append(e)
        elif op == "cut":
            latest.pop(e.role, None)
            blocked.update(("save", k) for k in v[3:] if k)
            counts["cut"] += 1
            example(e)
        elif op in ("blocked", "undo_failed", "receipt_only"):
            counts[op] += 1
            if op != "receipt_only":
                k = v[1] if op == "blocked" else v[0]
                if k:
                    blocked.add(("chest", k))
            example(e)
        else:
            k = v[1] if op.startswith("h_") else v[0]
            rows[domain, k].append(e)
            # A second request supersedes the old one even if a cut record is missing.
            if op == "c_wait":
                latest["C"] = k
            if op in ("h_send", "h_reply", "c_store", "c_reply") and latest.get(e.role) != v[0]:
                blocked.add(("save", k))
            if op == "h_send":
                sent[v[0]].add(k)
            if op == "h_expired":
                counts["expired"] += 1
            counts["seen_h"] += op == "h_reply"
            counts["seen_c"] += op == "c_reply"
            if op in ("e_host", "t_host"):
                outcome = v[2 if op == "e_host" else 3]
                counts["denied_h"] += outcome == 2
                counts["fault_h"] += outcome == 3

    for attempt, group in checks.items():
        if attempt not in sent:
            if group[-1].args[2] == 2 and group[-1].args[1] == 3:
                counts["rotation"] += 1
            else:
                counts["no_offer"] += 1
                example(group[-1])
        elif len(sent[attempt]) > 1:
            blocked.update(("save", k) for k in sent[attempt])
    for (domain, k), group in rows.items():
        h = [e for e in group if e.role == "H"]
        c = [e for e in group if e.role == "C"]
        result = None
        if len(runs) == 1 and (domain, k) not in blocked and (domain, 0) not in blocked:
            result = _profile(h, c, checks, slots) if domain == "save" else _chest(h, c)
            if result and guarded:
                # Include the initiating slot/check or a receipt-only retry,
                # even if the final replies themselves look unambiguous.
                if domain == "save":
                    attempt = h[-1].args[0]
                    more = checks[attempt] + ([slots[attempt]] if attempt in slots else [])
                else:
                    more = additional.get(k, [])
                if not proof or not proof.same(group + more):
                    result = None
        if not result:
            counts[domain+"_gap"] += 1
            example(group[0])
            continue
        counts[result[0]] += 1
        if guarded and proof and result[0] in ("manual", "auto"):
            # Only an explicit validated h_slot can name a save. c_store 2
            # means that the identical profile was already on disk.
            slot = slots.get(h[-1].args[0])
            if slot and (refs := proof.markers(slot)):
                stored = "записан и перечитан" if c[1].args[1] == 1 else "совпал с уже сохранённым"
                repeat = f", повтор C#{c[3].n}" if len(c) == 4 else ""
                confirmed.append(f"READY H#{refs[0]} и C#{refs[1]} · H#{slot.n} слот {slot_label(slot.args[1])} · "
                                 f"C#{c[1].n} профиль гостя {stored} · ответ C#{c[2].n}{repeat}, "
                                 f"у хоста подтверждение H#{h[-1].n}.")
                if len(confirmed) > 3:
                    confirmed.pop(1)
                    omitted += 1
        if result[0] in ("deny", "skip"):
            example(h[-1])
        labels = ("H до ответа по профилю", "C до решения по профилю") if domain == "save" else ("C до ответа по ящику",)
        for label, duration in zip(labels, result[1:]):
            if duration >= 0:
                peaks[label] = max(peaks.get(label, 0), duration)

    out, n = [], counts
    if checks or any(d == "save" for d, _ in rows):
        out.append(f"Профиль гостя — отметок ответа у H {n['seen_h']}, у C {n['seen_c']}, "
                   f"проверок H без видимого запроса {n['no_offer']}, отдельно ротаций {n['rotation']}.")
        out.append(f"Полные цепочки профиля с подтверждением — ручные {n['manual']}, авто {n['auto']}. "
                   f"С пропуском {n['skip']}, неполных или спорных {n['save_gap']}.")
    if omitted:
        confirmed[0] += f" Пропущено промежуточных подтверждений в списке — {omitted}."
    out.extend(confirmed)
    if n["expired"] or n["cut"]:
        out.append(f"Профиль — истечений срока {n['expired']}, прерванных этапов {n['cut']}.")
    if n["baseline"] or n["changed"]:
        out.append(f"Автосохранения гостя — смен отметки {n['changed']}, исходных наблюдений {n['baseline']}.")
    if any(d == "chest" for d, _ in rows):
        out.append(f"Ящики — согласованных правок {n['edit']}, парных переносов {n['pair']}, "
                   f"полных цепочек отказов {n['deny']}, неполных или спорных {n['chest_gap']}.")
    if any(n[k] for k in ("blocked", "undo_failed", "receipt_only", "denied_h", "fault_h")):
        out.append(f"Отметки ящиков — отказов H {n['denied_h']}, непроверенных записей H {n['fault_h']}, "
                   f"приостановок {n['blocked']}, неподтверждённых возвратов {n['undo_failed']}, "
                   f"переходов к запросу только квитанции {n['receipt_only']}.")
    if peaks:
        out.append("Наибольшие местные задержки — " + ", ".join(f"{k} {v} мс" for k, v in peaks.items()) + ".")
    if counts["invalid"] or len(runs) > 1:
        out.append("Сопоставление ограничено из-за повреждённых записей или разных запусков.")
    if examples:
        out.append("Для проверки — " + ", ".join(examples.values()) + ".")
    return out
