"""Read-only ST7 summaries. A motion command does not prove a physical outcome."""
from bisect import bisect_right
from collections import Counter, defaultdict
import re


_MAX = 2**31 - 1
_I, _Z, _B, _S, _Q = (1, _MAX), (0, _MAX), (0, 1), (1, 2), (1, 9999)
_K = (_I, _I, _I)
_SCHEMA = {
    "cargo": {
        "grip": (*_K, _B, (0, 3)), "grant": (*_K, _B, _Z, _Z),
        "early": (_Z, _Z, _Z, (-1, 9999), _S),
        "claim": (*_K, _S, _S, _Z, (-1, 9999), _B),
        "release": (_I, _I, _Z, (0, 2), _B, _Z),
        "motion": (*_K, _S, _S, (0, 2), (0, 2), (0, 7)),
        "priority": (_I, _I, _Z, _Z, (1, 5)), "interrupted": (_I, _I, _Z),
        "support": (*_K, (3, 6), _S, (0, 8)), "deck": (*_K, (1, 4), (1, 18), (0, 32)),
        "weld_gap": (_I, _I, _Z, (1, 3), (2, 18), (0, 3600), (0, 1800), (-950, 950)),
        "parent_gap": (_I, _I, (0, 0), (1, 3), (0, 3600), (0, 900)),
        "delete": (_I, _I, _Z, (1, 11), _Z), "intake": (*_K, _S),
        "notice": (_Z, _Z, _Z, (1, 59), (0, 11), (0, 2), _Z, (-1, 9999)),
        "map": (_I, _Z, (1, 5), _Z, (-1, 9999), _B),
        "mapped": (_I, _I, (0, 9)), "resample": _K,
        "rekey": (*_K, _I, _I), "buffer": (*_K, _S, (1, 96)),
        "endplay": (_I, _I, _Z, (-1, 255), (0, 3), _Z, (-1, 9999), _B),
    },
    "recycle": {
        "in_candidate": (*_K, _I, (1, 1)), "in_ticket": (*_K, _I, _I, _B),
        "in_buffer": (*_K, _I, _I, (-1, 9999), (-1, 9999)), "in_confirm": (*_K, _I, _I),
        "in_ticket_refused": (*_K, _I, (1, 4)), "in_lost": (*_K, _Z, _Z, (1, 14), _B, _B),
        "out_receipt": (_I, _Z, _Z, _I, _Q, (1, 10), _Z, (0, 8)),
        "out_birth": (_I, _Z, _I, _I, _Q, (1, 8), (1, 8)),
        "out_origin": (_I, _Z, _I, _I, (-1, 9999), (1, 8)), "out_wait": (_I, _Z, _Z, (1, 8)),
        "out_discard": (_I, _I, (1, 16), _Q, (-1, _MAX), (-1, _MAX)),
        "out_debit_refused": (_Z, _Z, (-1, _MAX), (-1, _MAX), (1, 3)),
        "out_spawn_refused": (_I, _Z, (1, 4), _Q, (-1, _MAX)),
        "out_skipped": (_Z, _Z, _Z, (1, 5)), "binding": (_Z, (1, 4)),
        "out_debit": (_Z, _I, _Z, (-1, _MAX), (0, 4)),
        "i7_refusal": ((1, 10), _Z, _Z), "gate": (_Z, (1, 5), _B, _B),
    },
    "cable": {
        "length": ((1, 11), _I, _I, _Z, _Z, _Z, _Z, _Z),
        "length_closed": (_I, (1, 999999999)),
        "length_fail": ((0, 11), _Z, _Z),
        "pair": ((1, 18), _I, _Z, _Z, _Z, _Z, _B, _Z),
        "finish": ((1, 10), _I, _Z, _Z, _B, _B, _B),
    },
}


def _records(events):
    rows = {}
    for e in events:
        try:
            spec = _SCHEMA.get(e.domain, {}).get(e.op)
            if (not spec or type(e.role) is not str or e.role not in ("H", "C") or type(e.run) is not str or not e.run
                    or not isinstance(e.args, tuple) or len(e.args) != len(spec)
                    or any(type(v) is not int or not 0 <= v < 10**12 for v in (e.link, e.n, e.t))
                    or not e.n or not 0 < e.link < 10**9
                    or any(type(v) is not int or not lo <= v <= hi for v, (lo, hi) in zip(e.args, spec))):
                continue
            a = e.args
            if (e.op == "map" and ((a[2] < 5) != bool(a[1]) or a[2] == 5 and any(a[3:5]))
                    or e.op == "out_birth" and a[5] > a[6]
                    or e.op.startswith("in_") and e.role != "H"
                    or e.op == "out_origin" and a[5] <= 2 and (e.role == "H") != (a[5] == 1)
                    or e.op == "out_receipt" and a[5] <= 5 and (e.role == "H") != (a[5] in (1, 3, 5))
                    or e.op == "resample" and e.role != "H"
                    or e.op == "intake" and (e.role == "H") != (a[3] == 1)
                    or e.op == "priority" and (e.role == "H") != (a[4] <= 3)
                    or e.op == "finish" and (a[0] == 7 and a[3] or a[0] == 8 and (not a[2] or a[2] != a[3])
                                             or a[0] == 9 and (not a[3] or a[2] == a[3]))
                    or e.op == "length_closed" and e.role != "H"
                    or e.op == "length" and a[0] == 8 and (not all(a[3:]) or not 1 <= a[3] - a[7] <= 6
                                                           or (a[3] - a[7]) * a[4] > 120)
                    or e.op == "length" and (e.role == "H") != (a[0] in (2, 3, 6))):
                continue
            if e.op == "weld_gap":
                # The cause bits were sampled before rounding. At equality either
                # side of the strict 9 mm / 1 degree comparison is possible.
                flags, _, gap, turn, height = a[3:]
                if (abs(height) > gap or (gap < 9 if flags & 1 else gap > 9)
                        or (turn < 10 if flags & 2 else turn > 10)):
                    continue
            if e.op == "parent_gap":
                phase, gap, span = a[3:]
                if (e.role != "C" or (gap < 80 if phase == 1 else gap > 9)
                        or (span != 0 if phase == 3 else span < 240)):
                    continue
            key = e.run, e.role, e.n
            prior = rows.setdefault(key, e)
            if prior and (prior.link, prior.t, prior.domain, prior.op, prior.args) != (e.link, e.t, e.domain, e.op, e.args):
                rows[key] = None
        except (AttributeError, TypeError):
            continue
    return (row for row in rows.values() if row is not None)


def _claims(rows):
    """Match both claims before pairing any motion or presenting a remote hand."""
    claim, release, identity = {}, {}, {}
    for e in rows:
        if e.op not in ("claim", "motion"):
            continue
        a = e.args
        side = a[3]
        local = e.role, e.link, a[1]
        if identity.setdefault(side, local) != local:
            return
        if e.op == "claim":
            if claim.setdefault(side, e).args != a:
                return
        elif side not in claim or claim[side].n >= e.n:
            return
        elif a[4] == 2:
            release.setdefault(side, e)
    if len(claim) == 2 and identity[1][0] != identity[2][0]:
        a, b = claim[1].args, claim[2].args
        if (a[0] == b[0] and a[2] == b[2] and a[4:] == b[4:] and a[5] and a[6] > 0
                and (a[4] != 2 or a[1] == b[1] == a[0])):
            return release


def _receipt(rows):
    """Machine 0 is the unrelated-material fallback. C may lack a PID while queued."""
    stages, bodies, links = {}, {}, {}
    desc = rows[0].args[2:5]
    for e in rows:
        _, pid, machine, _, _, stage, _, _ = e.args
        role = e.role
        if (not machine or desc != e.args[2:5] or stage > 5 or not pid and stage != 2
                or (role == "H") != (stage in (1, 3, 5))
                or links.setdefault(role, e.link) != e.link or pid and bodies.setdefault(role, pid) != pid):
            return
        stages.setdefault(stage, e.n)
    complete = len(stages) == 5 and stages[1] < stages[3] < stages[5] and stages[2] < stages[4]
    return desc[2] if 5 in stages else 0, complete


def _examples(group):
    first = {e.role: e for e in reversed(group)}
    return [first[k] for k in ("H", "C") if k in first]


def length_closed(e):
    return (e.domain, e.op) == ("cable", "length_closed") and next(_records((e,)), None) is e


def _cable(e, counts, issue):
    """Count local observations, never combine two local revisions as one action."""
    a, op = e.args, e.op
    code = a[0]
    counts["cable"] += 1
    if op == "finish":
        if code in (3, 4, 5, 6, 10):
            issue(1, "итог швартовки не подтверждён", e)
        elif code in (7, 8, 9):
            counts["finish"] += 1
    elif op == "length_closed":
        counts["length_closed"] += 1
    elif op == "length" and code == 10 and all(a[3:]) and a[3] == a[7]:
        counts["length_same"] += 1
    elif op == "length_fail" or op == "length" and code in (9, 11):
        issue(2, "исходную длину троса подтвердить не удалось", e)
    elif op == "length" and code == 8:
        counts["restored"] += 1
    elif op == "pair":
        if code in (16, 18) or code == 8 and a[7] in (3, 4, 6):
            issue(2, "проверка пары концов троса остановилась", e)
        elif code == 2 and a[2] and a[3]:
            counts["pair"] += 1


def _listed(counts, *fields):
    return ", ".join(f"{label} — {counts[name]}" for name, label in fields if counts[name])


def _reconnected(events):
    links = {}
    for e in events:
        role = getattr(e, "role", None)
        if role in ("H", "C") and type(getattr(e, "link", None)) is int:
            if links.setdefault(role, e.link) != e.link:
                return True
    return False


def _priority_pairs(rows):
    """Require both reversed marks and independent, matching claims, never just a wire ID."""
    marks = [e for e in rows if e.op == "priority"]
    groups = {(e.run, e.args[0]): [] for e in marks}
    if not groups:
        return {}
    bodies = {(e.run, e.role, e.args[1]): set() for e in marks}
    hands = {(e.run, m): set() for e in marks for m in e.args[2:4] if m}
    for e in rows:
        wire, pid, mark = _key(e)
        if wire and (e.run, e.role, pid) in bodies:
            bodies[e.run, e.role, pid].add(wire)
        if wire and (e.run, mark) in hands:
            hands[e.run, mark].add(wire)
        key = e.run, wire
        if key in groups:
            groups[key].append(e)
    pairs = {}
    for (run, wire), group in groups.items():
        priority = [e for e in group if e.op == "priority"]
        if len(priority) != 2 or {e.role for e in priority} != {"H", "C"}:
            continue
        h, c = sorted(priority, key=lambda e: e.role != "H")
        home, away = h.args[3], h.args[2]
        if (not home or not away or home == away or c.args[2:4] != (home, away)
                or h.args[4] not in (1, 2) or c.args[4] != 4):
            continue
        handles = {e.role: (e.link, e.args[1]) for e in priority}
        if (any(hands[run, m] != {wire} for m in (home, away))
                or any(bodies[run, e.role, e.args[1]] != {wire} for e in priority)
                or any(handles[e.role] != (e.link, _key(e)[1]) or e.op in ("rekey", "interrupted") for e in group)):
            continue
        claims = [e for e in group if e.op == "claim"]
        grips = [e for e in group if e.op == "grip"]
        if len(grips) != 2 or {e.role for e in grips} != {"H", "C"}:
            continue
        hg, cg = sorted(grips, key=lambda e: e.role != "H")
        by_hand = {(e.role, e.args[2], e.args[3]): e for e in claims}
        owner = by_hand.get(("H", home, 1))
        guest = by_hand.get(("C", away, 1))
        peer = by_hand.get(("C", home, 2))
        if (len(claims) == 3 and owner and guest and peer and hg.args[2] == home and cg.args[2] == away
                and hg.n < owner.n < h.n and cg.n < guest.n < c.n < peer.n
                and guest.args[4:7] == owner.args[4:7] and _claims([owner, peer]) is not None):
            pairs[run, wire, home] = group
    return pairs


def _gap_label(a):
    stage = "после отпускания" if a[2] else "без метки захвата"
    cause = ("положение", "поворот", "положение и поворот")[a[3] - 1]
    return (f"расхождение креплений {stage}, вне допуска {cause} "
            f"({a[5] / 10:.1f} см, {a[6] / 10:.1f}°, по высоте {a[7] / 10:+.1f} см, замер {a[4]})")


def _admitted(events, rows, proof):
    """Index the *whole* run, including cleanup, unmatched and unfinished rows.

    Pending output checks survive R:reset. A repeated hand or receipt from
    outside the common interval must veto the key, never disappear in a filter.
    """
    hands, receipts = {}, {}
    if not proof or sum(e.domain in ("cargo", "recycle") for e in events) != sum(
            e.domain in ("cargo", "recycle") for e in rows):
        return hands, receipts

    def record(index, key, value):
        if key and index.setdefault(key, value) != value:
            index[key] = None

    for e in rows:
        a = e.args
        interval = proof.key(e)
        if e.op in ("out_receipt", "out_wait", "i7_refusal"):
            record(receipts, a[1] if e.op == "i7_refusal" else a[0], interval)
        elif e.domain in ("cargo", "recycle"):
            wire, _, mark = _key(e)
            record(hands, mark, interval and (interval, wire))
            if e.op == "priority":
                record(hands, a[3], interval and (interval, wire))
            elif e.op == "rekey":
                record(hands, a[4], interval and (interval, a[3]))
    return hands, receipts


def _cuts(events):
    """A peer-only pause can leave this role's link unchanged."""
    cuts = defaultdict(list)
    for e in events:
        if getattr(e, "domain", None) == "session" and e.op in ("transition", "ended", "ready_pair"):
            cuts[e.role, e.run].append(e.n)
    return cuts


def _same_local(group, cuts):
    first = group[0]
    edges = cuts.get((first.role, first.run))
    if not edges:
        return True
    start, end = min(e.n for e in group), max(e.n for e in group)
    return bisect_right(edges, start) == bisect_right(edges, end)


def summarize(events, switched=False, proof=None) -> list[str]:
    """Report observed stages only. Never subtract clocks or compare links across peers."""
    counts, examples, out = Counter(), {}, []
    turns, receipts, feeds = defaultdict(list), defaultdict(list), defaultdict(list)
    seen, tickets, births = set(), defaultdict(set), {}

    def issue(priority, text, *rows):
        if text not in examples:
            refs = " ".join(f"{r.role}#{r.n}" for r in rows)
            examples[text] = (priority, f"{refs} — {text}.")

    events = tuple(events)
    rows = tuple(_records(events))
    split = switched or _reconnected(events)
    hands, outputs = _admitted(events, rows, proof)
    cuts = _cuts(events) if split else {}
    measured = {(e.run, e.role, e.link, e.n + 1, e.args[:2]): e.args[2]
                for e in rows if e.op == "weld_gap"}
    for e in rows:
        a, op, host = e.args, e.op, e.role == "H"
        local = e.run, e.role, e.link
        if e.domain == "cable":
            _cable(e, counts, issue)
        elif op in ("claim", "motion"):
            turns[e.run, a[0], a[2]].append(e)
        elif op == "out_receipt":
            receipts[e.run, a[0]].append(e)
        elif op in ("in_ticket", "in_buffer", "in_confirm") and host:
            feeds[local, a[0], a[3]].append(e)
            tickets[local, a[4]].add(a[:5])
        elif op == "grip":
            seen.add((local, op, a[:3]))
        elif op in ("resample", "buffer", "rekey", "endplay"):
            seen.add((local, op, a[:3]))
        elif op == "mapped":
            seen.add((local, op, a[:2]))
        elif op == "map":
            if a[2] in (4, 5):
                issue(2, "сопоставление или появление второй копии не подтверждено", e)
            else:
                seen.add((local, f"map{a[2]}", a[:2]))
        elif op == "early" and a[4] == 1 and any(a[:2]):
            seen.add((local, "pre", a[:2]))
        elif op == "release" and (a[2] or a[3] == 2):
            seen.add((local, "letgo", a[:3]))
        elif op == "grant":
            seen.add((local, "early" if a[3] else "held", a[:3]))
        elif op == "priority" and (a[2] or a[3]):
            seen.add((local, "priority", a[:4]))
        elif op == "interrupted":
            issue(2, "связь прервалась во время захвата", e)
        elif op == "support" and a[3] == 3 and a[5] in (1, 2) and a[4] != a[5]:
            issue(0, "предмет закрепился у одного игрока на барже, у другого на причале", e)
        elif (op == "deck" and a[3] == 4 and a[4] >= 2
              or op == "support" and a[3] == 6 and a[4] == 1 and a[5] >= 2):
            seen.add((local, op, a[:3]))
        elif op == "weld_gap":
            counts["gaps"] += 1
        elif op == "parent_gap":
            counts[f"parent{a[3]}"] += 1
        elif op == "notice":
            code = a[3]
            if code in (1, 2, 7, 8, 17, 18, 21, 27, 33, 34, 35, 36):
                issue(1, "у предмета расходятся идентификаторы или содержимое", e)
            elif code in (4, 5, 6, 9, 13, 23, 26, 30, 32):
                issue(2, "для переноса не удалось подтвердить предмет", e)
            elif code == 49:
                mark = measured.get((*local, e.n, a[:2]))
                if mark is None or (a[2] and a[2] != mark):
                    issue(0, "уже существующее крепление на палубе расходится с переданным", e)
            elif code == 47:
                issue(2, "отправитель не получил подтверждения крепления на палубе", e)
            elif 40 <= code <= 51:
                issue(2, "проверка крепления не завершилась штатно", e)
            elif 52 <= code <= 58:
                issue(1, "проверка удаления прервана или отклонена", e)
            elif code in (20, 24, 29, 31):
                issue(3, "ответ задержался или истёк срок ожидания", e)
            elif code in (14, 15, 16):
                issue(3, "обмен заблокирован для личной добычи или зарезервированной выдачи", e)
        elif op == "delete":
            if a[3] in (1, 2, 7, 8):
                seen.add((local, "delete_sent" if a[3] <= 2 else "delete_accepted", a[:3]))
            if a[3] in (3, 4, 5, 6) and not host and a[2]:
                seen.add((local, f"delete{a[3]}", a[:3]))
            if a[3] in (6, 9, 11):
                issue(0, "удаление спорное, перед повторным подбором сверьте предмет и сумки", e)
        elif op == "intake":
            seen.add((local, "sent" if host else op, a[:3]))
        elif op == "in_candidate":
            seen.add((local, "candidate", a[:3]))
        elif op in ("in_ticket_refused", "in_lost"):
            if host and op == "in_lost" and a[3] and a[4]:
                feeds[local, a[0], a[3]].append(e)
            issue(2, "измельчителю не хватило данных для подтверждения входа", e)
        elif op == "out_origin" and not host and a[5] == 2:
            issue(0, "у гостя отмечена местная выдача измельчителя", e)
        elif op == "out_origin" and a[5] >= 3:
            issue(3, "проверка происхождения выдачи не завершена", e)
        elif op == "out_birth" and a[1]:
            stage = local, a[0], a[1], a[5]
            if births.setdefault(stage, a) != a:
                issue(1, "на одно место в партии записаны разные выходные предметы", e)
            seen.add((local, "birth", a[:3]))
        elif op == "out_debit" and not a[4] and a[0] and a[2] and 0 < a[3] <= 9999:
            seen.add((local, "debit", a[:2]))
        elif op == "out_discard" and a[2] == 4:
            issue(0, "число единиц на выходе расходится со списанием", e)
        elif op in ("out_discard", "out_debit_refused", "out_spawn_refused") or op == "out_debit" and a[4]:
            issue(1, "выход измельчителя не удалось связать со списанием", e)
        elif op == "i7_refusal":
            issue(3, "отклонена команда проверки выхода измельчителя", e)
        elif op == "out_skipped" and a[3] != 5:
            issue(2, "не удалось начать проверку выходного предмета", e)
        elif (op == "binding" and a[1] == 2 or op == "gate" and a[1] in (3, 4, 5)):
            issue(2, "проверьте управление измельчителем у гостя", e)
        elif op == "out_wait" and a[2]:
            counts["wait"] += 1

    for (_, role, _), op, _key in seen:
        counts[role if op == "grip" else op] += 1
    for group in turns.values():
        if not any(r.op == "motion" and r.args[4] == 2 for r in group):
            continue
        counts["release"] += 1
        pair = _claims(group) if not split or hands.get(group[0].args[2]) else None
        if pair and len(pair) == 2:
            counts["both"] += 1
            counts["throw"] += bool(pair[2].args[7] & 2)
        else:
            issue(4, "для отпускания нет однозначной пары записей", *_examples(group))
    for (local, _, _), group in feeds.items():
        stages = {e.op: e for e in group}
        if "in_lost" in stages:
            continue
        if (not _same_local(group, cuts) or len(tickets[local, group[0].args[4]]) != 1
                or len({e.args[:5] for e in group}) != 1
                or any(stages[e.op].args != e.args for e in group)):
            issue(2, "нет однозначной цепочки приёма измельчителем", group[0])
            continue
        i, b, c = (stages.get(k) for k in ("in_ticket", "in_buffer", "in_confirm"))
        if c:
            counts["confirm"] += 1
            if i and b and i.n < b.n < c.n and 0 < b.args[5] <= b.args[6]:
                counts["feed"] += 1
        else:
            issue(4, "у входа измельчителя нет записи о завершении проверки", group[0])
    for group in receipts.values():
        if not any(e.args[2] for e in group):
            continue
        # The link counters advance independently. Only the host observation
        # stands alone when the stages span multiple rounds.
        mixed = split and not outputs.get(group[0].args[0]) and len({r.role for r in group}) > 1
        local_rows = [r for r in group if r.role == "H"] if mixed else group
        result = _receipt(local_rows) if local_rows else None
        counts["receipt"] += 1
        if result:
            counts["verified"] += bool(result[0])
            counts["units"] += result[0]
            counts["both_receipts"] += result[1]
        if mixed:
            issue(3, "квитанции двух сторон вне подтверждённого общего отрезка", *_examples(group))
        elif not result or not result[1]:
            reason = next((e for e in group if e.args[5] >= 6), None)
            sample = next((e for e in group if e.role == "H"), group[0])
            other = next((e for e in group if e.args[2:5] != sample.args[2:5]), None)
            if other:
                issue(0, "при том же номере расходятся машина, тип или количество", sample, other)
            elif reason:
                issue(2, "ожидание проверки выхода закрыто без подтверждения", reason)
            else:
                issue(4, "неполная или неоднозначная квитанция на выход", *_examples(group))
    c = counts
    if any(c[k] for k in ("H", "C", "early", "held", "letgo", "pre")):
        out.append(f"Захваты по журналам — у хоста {c['H']}, у гостя {c['C']}. Наблюдений до готовности — {c['pre']}. "
                   f"Отпусканий — {c['letgo']}, ответов в руке — {c['held']}, после отпускания — {c['early']}.")
    mapping = _listed(c, ("map1", "публикаций"), ("map2", "созданных копий"),
                      ("map3", "сопоставлений с загрузкой"), ("mapped", "ответов на публикацию"),
                      ("rekey", "смен привязки"), ("buffer", "захватов с ожиданием движения"),
                      ("resample", "запросов свежей позы"), ("endplay", "отметок выбытия"),
                      ("parent1", "ранних расхождений с целью"), ("parent2", "серий близких целей"),
                      ("parent3", "последующих подтверждений крепления"))
    if mapping:
        out.append(f"В записях о предметах {mapping}.")
    if c["release"]:
        out.append(f"Отпускания с заявкой и движением в обоих журналах — {c['both']} из {c['release']}. "
                   f"Из них быстрых бросков — {c['throw']}. Команда движения не доказывает итоговое положение.")
    elif turns:
        out.append("Есть заявка или движение в руке. Команда отпускания в журнале не зафиксирована.")
    if c["gaps"]:
        worst = max((r for r in rows if r.op == "weld_gap"), key=lambda r: (r.args[5], r.args[6]))
        prefix = f"отметок расхождения — {c['gaps']}, максимальная дистанция, " if c["gaps"] > 1 else ""
        issue(0, prefix + _gap_label(worst.args), worst)
    if c["priority"] or c["deck"] or c["support"] or c["gaps"]:
        whole = not split or proof and proof.count == 1 and proof.same(rows)
        pairs = _priority_pairs(rows) if c["priority"] >= 2 and whole else {}
        note = (" Обе стороны отметили одну пару захватов." if c["priority"] == 2 and len(pairs) == 1
                else f" Пар захватов с обеими отметками — {len(pairs)}." if pairs else "")
        out.append(f"Местных отметок о приоритете хоста — {c['priority']}.{note} Отметок о подтверждении крепления "
                   f"на палубе — {c['deck']}, на причале — {c['support']}.")
        if c["gaps"]:
            out[-1] += f" Сверок с расхождением на палубе — {c['gaps']}."
    if c["candidate"] or c["confirm"] or c["intake"] or c["sent"]:
        out.append(f"У измельчителя наблюдений на входе — {c['candidate']}. Однозначных подтверждений у хоста — {c['confirm']}, "
                   f"из них с записью о росте буфера — {c['feed']}. Отправок после захвата H — {c['sent']}. "
                   f"У гостя извещений при спорном захвате — {c['intake']}.")
    checks = _listed(c, ("delete_sent", "попыток отправки"), ("delete_accepted", "принятых команд"),
                     ("delete3", "ожиданий уступившей руки"), ("delete4", "отложенных команд"),
                     ("delete5", "повторных проверок"), ("delete6", "отмен"))
    if checks:
        out.append(f"В записях об удалении {checks}.")
    if c["receipt"] or c["wait"] or c["birth"] or c["debit"]:
        out.append(f"На выходе измельчителя записей о списании — {c['debit']}, о телах — {c['birth']}. "
                   f"Подтверждений от хоста — {c['verified']} ({c['units']} ед.). "
                   f"Полных пар квитанций — {c['both_receipts']} из {c['receipt']}. Отметок ожидания — {c['wait']}.")
    if c["cable"]:
        out.append(f"Местных записей о швартовке — {c['cable']}, согласований пары — {c['pair']}, "
                   f"подтверждений восстановления длины — {c['restored']}, итогов крепления или снятия — {c['finish']}.")
        if c["length_closed"]:
            out[-1] += (f" Хост закончил ждать запрос на коррекцию длины ({c['length_closed']})."
                        " По этой отметке нельзя определить длину у гостя.")
        if c["length_same"]:
            out[-1] += f" Гость измерил прежнюю длину без коррекции ({c['length_same']})."
    out.extend(line for _, line in sorted(examples.values(), key=lambda p: p[0])[:min(3, 10 - len(out))])
    return out


# Only fixed labels and range-checked measurements belong in the trace.
# Never expose a reference. A ticket identifies the input, never a recipe or output.
_LABELS = {
    "grip": "захват", "grant": "ответ получен", "interrupted": "связь прервалась",
    "early": "ранний захват", "mapped": "публикация подтверждена", "rekey": "смена привязки",
    "resample": "запрос свежей позы", "buffer": "движение отложено", "endplay": "выбытие",
    "priority": "приоритет H", "in_candidate": "проверка входа", "in_ticket": "выбытие учтено",
    "in_buffer": "рост буфера", "in_confirm": "вход подтверждён", "in_lost": "свидетельство отклонено",
    "in_ticket_refused": "отказ в проверке входа", "out_wait": "ожидание проверки выхода",
    "out_debit": "списание", "out_birth": "выходной предмет", "out_origin": "проверка происхождения",
    "out_skipped": "проверка не открыта", "out_discard": "нет связи со списанием",
    "out_debit_refused": "отказ проверки списания", "out_spawn_refused": "отказ проверки выдачи",
    "i7_refusal": "команда отклонена", "binding": "управление машиной", "gate": "таймер измельчителя",
}
_NOTICE = (
    "", "конфликт номеров", "номер использован повторно", "регистрация в руке", "нет регистрации",
    "нет постоянного номера", "постоянство не проверено", "другой объект", "номер изменился", "отказ регистрации",
    "ожидание публикации", "ожидание копии", "предмет выбывает", "не опубликован", "личная добыча",
    "личный сброс", "зарезервированный выход", "дубль номера", "повтор номера", "неподвижный предмет",
    "ранний захват истёк или сменился мир", "предмет изменился", "новый предмет в руке", "предмет не опознан",
    "ждут ответ", "частые заявки", "у получателя нет регистрации", "расходится номер или состав",
    "много захватов", "истёк срок ожидания движения", "нет описания", "повторы публикации прекращены",
    "нет ресурса для копии", "конфликт копии", "изменён загруженный предмет", "не совпал сохранённый номер",
    "изменён поздно загруженный предмет", "ждут отпускания", "рука ещё занята", "поздняя проверка прошла",
    "опора изменилась", "проверка причала отклонена", "истёк срок проверки причала", "причал не проверен",
    "причал не подтверждён", "лимит проверок палубы", "крепление изменилось", "палуба не подтверждена",
    "другое тело или дальность", "иное крепление", "крепление не прочитано", "установка отклонена",
    "повтор удаления отклонён", "сменилась регистрация", "удаление отклонено по номеру", "занят или изменён",
    "другой тип", "очередь проверок заполнена", "удаление после переработки отменено", "объект вне категории грузов",
)


def _label(e):
    op, a = e.op, e.args
    if op == "claim":
        return "заявка отправлена" if a[3] == 1 else "заявка принята"
    if op == "in_buffer" and not 0 < a[5] <= a[6]:
        return "нет точного замера буфера"
    if op == "motion":
        if a[3] == 1:
            return "движение отправлено" if a[4] == 1 else "отпускание отправлено"
        if a[4] == 2 and a[7] & 2:
            return "распознан быстрый бросок"
        return "вызов перемещения" if a[4] == 1 else "вызов отпускания"
    if op == "release":
        return ("отпускание до ответа", "отпускание", "уступил H")[a[3]]
    if op == "support":
        return ("конфликт опор", "сверка причала", "причал проверен", "причал подтверждён")[a[3] - 3]
    if op == "weld_gap":
        return _gap_label(a)
    if op == "parent_gap":
        if a[3] == 3:
            return "местное крепление проверено, отправлено подтверждение"
        label = "цель трижды в стороне" if a[3] == 1 else "цель трижды рядом"
        return f"{label}, последняя дистанция {a[4] / 10:.1f} см, интервал {a[5]} мс"
    if op == "deck":
        return ("сверка палубы", "устойчивый замер", "крепление проверено", "палуба подтверждена")[a[3] - 1]
    if op == "map":
        return ("привязка перед публикацией", "копия создана", "найден загруженный предмет",
                "привязка отклонена", "создание не подтверждено")[a[2] - 1]
    if op == "delete":
        return ("подготовлена команда удаления", "подготовлена расширенная команда", "ждут освобождения руки",
                "удаление отложено", "повторная проверка", "удаление отменено", "команда принята при наличии предмета",
                "команда принята без тела", "спорное удаление", "запрошена сверка", "обрыв связи")[a[3] - 1]
    if op == "intake":
        return "извещение о переработке отправлено" if a[3] == 1 else "получено извещение о переработке"
    if op == "out_receipt":
        return ("проверка в очереди", "проверка в очереди", "предложение отправлено", "ответ отправлен",
                "выход перепроверен", "истёк срок", "пометка удаления", "создание под вопросом",
                "смена мира", "смена роли")[a[5] - 1]
    if op == "notice":
        return _NOTICE[a[3]]
    return _LABELS[op]


def _key(e):
    """Return the wire ID, local body and hand. Never use the asset as an identity."""
    a = e.args
    if e.domain == "cargo":
        if e.op == "early":
            return 0, a[0], 0
        if e.op in ("map", "mapped"):
            return a[0], a[1], 0
        if e.op == "priority":
            return a[0], a[1], a[2] or a[3]
        return a[:3]
    if e.op.startswith("in_"):
        return a[0], a[1], a[3] if e.op != "in_candidate" else 0
    return 0, 0, 0


_CLOCK = re.compile(r"([01][0-9]|2[0-3]):([0-5][0-9]):([0-5][0-9])(?:\.[0-9]{3})?")


def _seconds(value):
    match = _CLOCK.fullmatch(value) if isinstance(value, str) else None
    if match:
        return int(match[1]) * 3600 + int(match[2]) * 60 + int(match[3])


def _nearest(rows, role, value):
    by_line = type(value) is int and 0 < value < 10**12
    target = None if by_line else _seconds(value)
    if not by_line and target is None:
        return []
    best, choices = (25 if by_line else 15), []
    for e in rows:
        if e.role != role:
            continue
        if by_line:
            delta = abs(e.n - value)
        else:
            stamp = _seconds(getattr(e, "time", None))
            if stamp is None:
                continue
            gap = abs(target - stamp)
            delta = min(gap, 86400 - gap)
        if delta < best:
            best, choices = delta, []
        if delta == best:
            choices.append(e)
    return choices


def _steps(group, picked):
    """Preserve journal order, collapse identical stages and retain the selected row."""
    entries = {}
    for e in group:
        label = _label(e)
        if label not in entries or picked is e:
            entries[label] = e
    rows = sorted(entries.items(), key=lambda pair: pair[1].n)
    shown, skipped = [], False
    for i, (label, e) in enumerate(rows):
        if i >= 4 and i < len(rows) - 5 and e is not picked:
            if not skipped:
                shown.append("…")
            skipped = True
            continue
        shown.append(f"{e.role}#{e.n} {label}")
        skipped = False
    return " → ".join(shown) + "."


def _body(rows, anchor):
    """An unmarked publication or intake observation may precede several hands."""
    wire, pid, mark = _key(anchor)
    if not wire or not pid or mark:
        return mark
    if anchor.op == "in_candidate":
        matches = {r.args[3] for r in rows if r.op == "in_ticket" and r.args[:3] == anchor.args[:3]
                   and r.link == anchor.link and r.n > anchor.n}
    elif anchor.op == "mapped" or anchor.op == "map" and anchor.args[2] <= 3:
        matches = {r.args[2] for r in rows if r.op == "claim" and r.args[:2] == (wire, pid)
                   and r.link == anchor.link and r.args[4] == 1}
    else:
        return 0
    return next(iter(matches)) if len(matches) == 1 else 0


def _hand(rows, wire, mark):
    """One local body, one uninterrupted hand, at most one machine and ticket."""
    group = [r for r in rows if _key(r)[2] == mark]
    if not group:
        return []
    first = group[0]
    pid = _key(first)[1]
    if (not pid or any(_key(r) != (wire, pid, mark) or r.link != first.link for r in group)
            or any(r.link == first.link and _key(r)[0] == wire and _key(r)[1] not in (0, pid) for r in rows)
            or sum(r.op == "grip" for r in group) > 1):
        return []
    claims = {r.args for r in group if r.op == "claim"}
    if len(claims) > 1:
        return []
    claim = next(iter(claims), None)
    if claim and any((r.op == "motion" and r.args[3] != claim[3])
                     or (r.op in ("grip", "grant") and claim[3] != 1) for r in group):
        return []
    evidence = [r for r in group if r.op in ("in_ticket", "in_buffer", "in_confirm", "in_lost")]
    if evidence:
        ticket = evidence[0].args[:5]
        stages = {r.op: r.n for r in evidence}
        if (not ticket[4] or any(r.args[:5] != ticket for r in evidence)
                or any(r.op in ("in_ticket", "in_buffer", "in_confirm", "in_lost")
                       and r.link == first.link and r.args[4] == ticket[4] and r.args[:5] != ticket for r in rows)
                or {"in_confirm", "in_lost"} <= stages.keys()
                or any(stages[x] >= stages[y] for x, y in (("in_ticket", "in_buffer"),
                       ("in_ticket", "in_confirm"), ("in_buffer", "in_confirm")) if x in stages and y in stages)):
            return []
    # An extra stage is shown only with independent corroboration. No inference
    # from proximity to an ordinary unmarked delete or to a material output.
    extra = []
    related = [r for r in rows if r.link == first.link and _key(r)[:2] == (wire, pid)]
    if claim and claim[5] and claim[6] > 0:
        mapped = [r for r in related if r.op in ("map", "mapped")]
        maps = {r.args[2:5] for r in mapped if r.op == "map"}
        if claim[4] == 1 and maps:
            if len(maps) != 1 or any(m[0] > 3 or m[1:] != claim[5:7] for m in maps):
                return []
            extra.extend(mapped)
    candidate = [r for r in related if r.op == "in_candidate"]
    tickets = [r for r in related if r.op == "in_ticket"]
    if (len(candidate) == len(tickets) == 1 and tickets[0].args[3] == mark
            and candidate[0].args[:3] == tickets[0].args[:3] and candidate[0].n < tickets[0].n):
        if claim and candidate[0].args[3:] != claim[5:7]:
            return []
        extra.append(candidate[0])
    return group + extra


def _context(rows, focus):
    role, value = focus
    near = _nearest(rows, role, value)
    if len(near) <= 1:
        return near
    # The local refusal may immediately follow the exact comparison. Prefer
    # the measurement for a time query only if both rows identify one body.
    if len(near) == 2:
        gap, note = sorted(near, key=lambda e: e.n)
        if (gap.op == "weld_gap" and note.op == "notice" and note.args[3] == 49
                and gap.args[:2] == note.args[:2] and (not note.args[2] or note.args[2] == gap.args[2])
                and note.n == gap.n + 1 and (gap.run, gap.link) == (note.run, note.link)):
            return [gap]
    # --at selects a whole second. Multiple stages of one hand are usable.
    # Do not break a tie between different hands or different links by row order.
    keyed = {_key(e) for e in near if _key(e)[2]}
    if keyed and any(e.op in ("weld_gap", "parent_gap") and not e.args[2] for e in near):
        return near
    if len(keyed) == 1 and len({e.link for e in near}) == 1:
        key = next(iter(keyed))
        if all(key) and all(_key(e)[:2] == key[:2] for e in near):
            return [next(e for e in near if _key(e) == key)]
    if all(e.op == "out_receipt" and e.args[0] == near[0].args[0] for e in near) and _receipt(near):
        return near[:1]
    if len({(e.link, e.op, e.args) for e in near}) == 1:
        return near[:1]
    return near


def _unmarked_removal(rows, shown, key):
    """Describe adjacent local observations only. A plain delete has no hand token."""
    group = _priority_pairs(rows).get(key)
    if not group:
        return
    if any(r.op in ("notice", "in_lost", "in_ticket_refused") for r in group):
        return
    phases = {"in_ticket", "in_buffer", "in_confirm", "intake", "release", "delete", "endplay"}
    h = [r for r in group if r.role == "H" and r.op in phases]
    c = [r for r in group if r.role == "C" and r.op in phases]
    if ([r.op for r in h] != ["in_ticket", "endplay", "in_buffer", "in_confirm", "intake", "delete"]
            or [r.op for r in c] != ["intake", "delete", "release", "delete", "delete", "endplay"]):
        return
    # The marked portion must have passed the normal hand, object and ticket checks.
    marked = {(r.role, r.n) for r in shown}
    if any((r.role, r.n) not in marked for r in h[:5] + c[:4]):
        return
    claim = next((r for r in shown if r.role == "H" and r.op == "claim"), None)
    grant = next((r for r in shown if r.role == "H" and r.op == "grant"), None)
    if (not claim or not grant or not claim.n < grant.n < h[0].n or grant.args[3]
            or claim.args[6:] != (1, 1) or h[1].args[3:] != (0, 3, claim.args[5], 1, 1)
            or not 0 < h[2].args[5] <= h[2].args[6] or c[1].args[3] != 3
            or c[2].args[3] != 2 or c[3].args[3] != 5):
        return
    # No intervening diagnostic row, no missing sequence number, same local millisecond.
    # Never use a cross-machine timestamp or the proximity of two similar items.
    if any(b.n != a.n + 1 or b.t != a.t for a, b in ((h[4], h[5]), (c[3], c[4]), (c[4], c[5]))):
        return
    if (h[5].args[2:] != (0, 1, 0) or c[4].args[2:] != (0, 7, 0)
            or c[5].args[2:] != (0, 0, 1, claim.args[5], 0, 0)):
        return
    return (f"Отдельно, без метки захвата — H#{h[5].n} подготовлена команда удаления, "
            f"C#{c[4].n} команда принята при наличии предмета, "
            f"C#{c[5].n} движок отметил выбытие по команде.")


def trace(events, focus, switched=False, proof=None) -> list[str]:
    """One nearby action. Pass both journals only after report.paired accepts them."""
    if not isinstance(focus, tuple) or len(focus) != 2 or focus[0] not in ("H", "C"):
        return []
    events = tuple(events)
    rows = [e for e in _records(events) if e.domain in ("cargo", "recycle")]
    selected = _context(rows, focus)
    if not selected:
        return []
    if len(selected) != 1 or len({e.run for e in rows if e.role == focus[0]}) != 1:
        return ["Рядом несколько возможных действий. Уточните номер записи через --around."]
    pick = selected[0]
    local = [e for e in rows if e.role == pick.role]
    peer = [e for e in rows if e.role != pick.role and e.run == pick.run]
    # Link counters are local. Only the joint round marker can restore a match.
    hands, outputs = _admitted(events, rows, proof)
    split = switched or _reconnected(e for e in events if getattr(e, "run", None) == pick.run)
    alone = [_steps([pick], pick)]
    if pick.op == "parent_gap":
        return alone + ["Наблюдение гостя без метки руки. Близость к цели сама по себе не доказывает совпадение креплений."]
    if pick.op == "weld_gap" and not pick.args[2]:
        return alone + ["Сверка без метки руки возможна и после переподключения. Поздние захваты не присоединены."]
    if pick.op == "out_receipt":
        if not pick.args[2]:
            return alone + ["Материал без установленного источника. Связь с рецептом неизвестна."]
        mine, theirs = ([e for e in part if e.op == "out_receipt" and e.args[0] == pick.args[0]]
                        for part in (local, peer))
        result = _receipt(mine + theirs)
        if (not split or outputs.get(pick.args[0])) and result and result[1]:
            return [_steps(mine, pick), _steps(theirs, pick), "Квитанция выхода не указывает конкретный вход."]
        one = _receipt(mine) and _same_local(mine, _cuts(events))
        return ([_steps(mine, pick)] if one else alone) + ["Полная пара квитанций не установлена."]
    wire, pid, _ = _key(pick)
    mark = _body(local, pick)
    if not (wire and pid and mark):
        return alone + ["Для привязки к конкретному захвату недостаточно данных."]
    mine = _hand(local, wire, mark)
    if not any(e is pick for e in mine) or not _same_local(mine, _cuts(events)):
        return alone + ["Неоднозначная привязка. Другие записи не присоединены."]
    lines = [_steps(mine, pick)]
    shown = mine
    theirs = _hand(peer, wire, mark) if peer and (not split or hands.get(mark)) else []
    if split and theirs and not proof.same(mine + theirs):
        theirs = []
    if (theirs and not any(e.op == "notice" and e.args[3] in (1, 2, 7, 8, 17, 18, 21, 27, 33, 34, 35, 36)
                           for e in mine + theirs) and _claims(mine + theirs) is not None):
        lines.append(_steps(theirs, pick))
        shown = mine + theirs
        if any(e.op == "in_confirm" for e in shown) and (not split or proof.count == 1 and proof.same(rows)):
            note = _unmarked_removal(rows, shown, (pick.run, wire, mark))
            if note:
                lines.append(note)
    elif split:
        lines.append("Не подтверждена встречная заявка в общем отрезке. Показана только выбранная сторона."
                     if proof else "Видна смена соединения или нет общей отметки. Показана только выбранная сторона.")
    else:
        lines.append("Однозначной встречной заявки в доступных данных нет.")
    ops = {e.op for e in shown}
    if "claim" in ops and "grant" not in ops and any(e.op == "claim" and e.args[3] == 1 for e in shown):
        lines.append("В журнале отправителя нет подтверждения заявки.")
    if "in_confirm" not in ops and ops & {"in_ticket", "in_lost", "in_buffer"}:
        lines.append("Подтверждения входа в измельчитель в цепочке нет.")
    elif "in_confirm" not in ops and ops & {"grip", "claim"} and not any(
            e.op == "motion" and e.args[4] == 2 for e in shown):
        lines.append("В цепочке нет команды отпускания или подтверждения входа в измельчитель.")
    elif "motion" in ops and "in_confirm" not in ops and not any(e.op == "deck" and e.args[3] == 4 or
                                                               e.op == "support" and e.args[3] == 6 for e in shown):
        lines.append("Команда движения не доказывает конечное положение предмета.")
    return lines
