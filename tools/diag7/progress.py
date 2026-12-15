"""Краткие итоги только по видимым событиям одного запуска."""

from collections import Counter

_SOURCES = {0, 1, 2, 3, 4, 6, 7, 8}
_HALTS = ("причина неизвестна", "несовместим интерфейс игры", "сменился персонаж или мир",
          "нет истории опыта", "потерян начальный замер", "расходится местная история",
          "расходится история при подключении", "слишком много напарников",
          "переполнена история разрыва", "игра не подтвердила выдачу", "обработка прервана")
_SKIPS = ("", "неоднозначная группа", "запрет напарника", "неоднозначность при подключении",
          "риск переполнения", "нет исходного замера", "истёк срок проверки")


def balance(e):
    """Each delayed row is self-contained. Never pair two rows by link, time or role."""
    a = e.args
    if (type(a) is not tuple or len(a) not in (4, 7)
            or any(type(v) is not int or not 0 <= v <= 2147483647 for v in a)
            or type(e.n) is not int or not 0 < a[0] < e.n or not 1 <= a[1] <= 1000):
        return ""
    start = f"первый замер отрезка — уровень {a[1]}, опыт {a[2]}, запас {a[3]}"
    if len(a) == 4:
        return start + ". Более поздний замер не указан"
    if not a[1] <= a[4] <= 1000 or a[4] == a[1] and a[5] < a[2]:
        return ""
    return start + f". Последний устойчивый замер — уровень {a[4]}, опыт {a[5]}, запас {a[6]}"


def valid_applied(a):
    """The minute index and the aggregate use the same reward gate."""
    return (len(a) == 4 and a[0] > 0 and a[1] in _SOURCES
            and min(a[2:]) >= 0 and 0 < sum(a[2:]) <= 2500)


def _xp(op, a, add):
    # У предложения, попытки и квитанции разные суммы. В выдачу попадает только applied.
    match op, a:
        case "hand_fx", (1,):
            add("начал работы рук", priority=3)
        case "hand_fx", (2,):
            add("остановок сигнала рук", priority=3)
        case "hand_fx", (3,):
            add("пропусков наблюдения за руками", priority=2)
        case "applied", (_, _, regular, cap) if valid_applied(a):
            add("зачислено по обмену", regular + cap, priority=0)
            if cap:
                add("из них в запас", cap, priority=1)
        case "level", (phase, i, before, after, old, new, _, ok) if (
            phase in (1, 2, 3) and (i == 0 if phase < 3 else i > 0)
            and min(before, after) > 0 and before != after and min(old, new) >= 0
        ):
            if ok == 1 and 0 < after - before <= 8:
                add("последний проверенный переход", f"{before}→{after}", priority=0)
            elif ok == 0:
                add("непроверенных переходов", detail="переход уровня не подтверждён")
        case "offer", (i, s, amount, evidence, _, _, _, _) if i > 0 and s in _SOURCES and 0 < amount <= 2500:
            add("предложено напарнику очков", amount, priority=2)
            if s == 1 and evidence == 3:
                add("предложений за ручную работу", priority=2)
        case "incoming", (i, s, amount, _, _, _, _) if i > 0 and s in _SOURCES and 0 < amount <= 2500:
            add("входящих предложений")
        case "receipt", (i, s, _, status) if i > 0 and s in _SOURCES and 1 <= status <= 3:
            add(("квитанций о выдаче", "квитанций о покрытии", "ответов о пропуске")[status - 1])
        case "ambiguous", (s, _, _, _, _, _) if s in _SOURCES:
            add("неоднозначных групп", detail="неясно, совпадают ли награды")
        case "covered", (i, s, amount, prior, _, _) if i > 0 and s in _SOURCES and 0 < amount <= prior:
            add("уже покрытых предложений", priority=1)
        case "attempt", (i, s, amount, _, _, _) if i > 0 and s in _SOURCES and amount > 0:
            add("попыток выдачи")
        case "uncertain", (i, s, amount, _, _, _) if i > 0 and s in _SOURCES and amount > 0:
            add("неясных исходов", detail="выдача могла состояться, не повторять вручную", priority=0)
        case "interrupted", (i, s, _) if i > 0 and s in _SOURCES:
            add("прерываний", detail="обработка могла прерваться после начисления")
        case "skip", (i, s, _, why) if i > 0 and s in _SOURCES and 1 <= why <= 6:
            add("пропусков до выдачи", detail=_SKIPS[why])
        case "no_receipt", (i, s, _, 0 | 1) if i > 0 and s in _SOURCES:
            add("истекло ожиданий квитанции", detail="нет квитанции об опыте", priority=2)
        case "boundary", (s, _, 1 | 2 | 3) if s in _SOURCES:
            add("вне обмена при подключении")
        case "not_offered", (s, _, why, _) if s in _SOURCES and 1 <= why <= 4:
            reason = ("слишком велика сумма", "очередь занята", "кончились номера", "награда отклонена")
            add("не отправлено наград", detail=reason[why - 1])
        case "halt", (why,) if 0 <= why < len(_HALTS):
            add("остановок обмена", detail=_HALTS[why], priority=0)


def _boundary_match(trail, e):
    """Одна локальная цепочка. Ключа объекта и разбиения в boundary нет."""
    if e.op == "boundary":
        trail.clear()
        if (len(e.args) == 3 and e.args[0] in _SOURCES and 0 < e.args[1] <= 2500 and e.args[2] == 1
                and type(e.t) is int and e.t >= 0):
            trail.append(e)
        return False
    if not trail:
        return False
    first = trail[0]
    if ((e.run, e.link) != (first.run, first.link) or type(e.t) is not int
            or not trail[-1].t <= e.t <= first.t + 12_000):
        trail.clear()
        return False
    if e.op in ("level", "balance") or (e.op == "hand_fx" and e.args in ((1,), (2,), (3,))):
        return False
    if len(trail) == 8 or e.op not in ("paired", "incoming", "attempt", "applied"):
        trail.clear()
        return False
    trail.append(e)
    if e.op != "applied" or len(trail) not in (5, 8):
        return False

    # При восстановлении связи incoming может оказаться перед paired.
    source, amount, _ = first.args
    # Одна или две полные тройки incoming → attempt → applied. Не ищем подмножества.
    count = 1 if len(trail) == 5 else 2
    paired, offers = None, {}
    for row in trail[1:count + 2]:
        match row.op, row.args:
            case "paired", (side, local, peer, 0 | 1) if (
                paired is None and side == (1 if e.role == "H" else 2) and min(local, peer) > 0
                and row.t - first.t <= 2000
            ):
                paired = peer, local
            case "incoming", (i, s, n, 0 | 1 | 2, 0, home, bound) if (
                0 < i and i not in offers and s == source and 0 < n <= amount and row.t - first.t <= 4000
            ):
                offers[i] = n, (home, bound), row.t
            case _:
                return False
    if not paired or len(offers) != count or max(offers) - min(offers) != count - 1:
        return False
    total = 0
    payments = trail[count + 2:]
    for attempt, grant in zip(payments[::2], payments[1::2]):
        if attempt.op != "attempt" or grant.op != "applied" or len(grant.args) != 4:
            return False
        i, s, regular, cap = grant.args
        n = regular + cap
        offer = offers.pop(i, None)
        if (not offer or offer[:2] != (n, paired) or attempt.t - offer[2] < 6000
                or s != source or min(regular, cap) < 0 or attempt.args != (i, s, n, 0, 0, 0)):
            return False
        total += n
    return total == amount


def _quest(op, a, add):
    # Один переход может иметь также instant, native или invoke. Не складываем их.
    match op, a:
        case "state", (_, before, status) if status != before and status in (4, 5, 6):
            add({4: "отметок активности", 5: "отметок готовности", 6: "отметок завершения"}[status], priority=1)
        case "native", (2, _, index, 4 | 5 | 6) if 0 <= index <= 254:
            add("подтверждений местных шагов", priority=1)
        case "step", (_, index, 4 | 5) if 0 <= index <= 254:
            add("отметок шага при опросе", priority=1)
        case "wire", (1 | 2, code, _, _) if 1 <= code <= 5:
            add(("объявлений активности", "сообщений о шаге", "сообщений о завершении",
                 "запросов при подключении", "ответов при подключении")[code - 1])
        case "invoke", (1 | 2 | 3, _, _, phase) if 0 <= phase <= 3:
            if phase == 0:
                add("попыток применения")
            elif phase in (1, 3):
                add("вызовов без подтверждения", detail="игра не подтвердила вызов задания")
            else:
                add("положительных ответов игры")
        case "expired", (1 | 2 | 3 | 4 | 5, _, _):
            add("истёкших заявок", detail="заявка по заданию истекла", priority=2)
        case "observer", (0,):
            add("сбоев наблюдения", detail="нет наблюдателя шагов")


def _phone(op, a, add):
    match op, a:
        case "ring", (1 | 2, event, kind, _, _, _, _, _) if event > 0 and 1 <= kind <= 4:
            add("местных сигналов" if kind in (1, 3) else "отражённых сигналов", priority=2)
        case "linked", (1 | 2, _, flags, _, _, _) if 0 <= flags <= 15 and flags & 2:
            add("уже звонил при подключении")
        case "ring_window", (_, _, 1 | 2, _, total, active, _, _) if 0 <= active <= total and total > 0:
            add("замеров при звонке", total)
            add("из них с активным звуком", active)
            if not active:
                add("интервалов без активности", detail="при опросе не замечено воспроизведение")
        case "audio_seen", (1 | 2, event) if event > 0:
            add("отметок воспроизведения")
        case "end_call", (4, _, _, _, _, _):
            add("обрывов по питанию", detail="аппарат потерял питание")
        case "mirror_skip", (why, _, _, _, _, _, _) if 1 <= why <= 18:
            reason = {13: "нет питания", 14: "различаются счётчики", 16: "сменилась дата"}
            add("пропусков копии", detail=reason.get(why, "копия звонка пропущена"), priority=2)
        case "counter_mismatch", (_, _, _):
            add("расхождений счётчика", detail="разные счётчики телефона")
        case "day_denied", (_, idx) if -1 <= idx < 20:
            add("отказов до дневного обмена", detail="нет допуска к дневному обмену")
        case "day_input", (1, event, idx) if event > 0 and 0 <= idx < 20:
            add("отметок ответа на дневной звонок")
        case "day_entry", (event, idx, 0 | 1, _, 0 | 1) if event > 0 and 0 <= idx < 20:
            add("дневных записей у ответившего", priority=1)
        case "day_attempt", (event, idx, _) if event > 0 and 0 <= idx < 20:
            add("попыток принять дневную запись")
        case "day_result", (event, idx, code, ok) if event > 0 and 0 <= idx < 20 and ok in (0, 1):
            if (code, ok) == (37, 1):
                add("подтверждений записи и остановки", priority=0)
            else:
                add("неясных дневных исходов", detail="запись и остановка вместе не подтверждены", priority=0)
        case "day_ack", (event, idx, stage) if event > 0 and 0 <= idx < 20 and stage in (1, 2, 3):
            add(("отправлено квитанций", "повторов квитанции", "принято квитанций")[stage - 1],
                priority=1 if stage == 3 else 3)
        case "day_audit", (event, idx, ok, 1 | 2, _) if event > 0 and 0 <= idx < 20 and ok in (0, 1):
            _audit(ok, add)
        case "day_cancel", (_, event, idx, _, _, _) if event > 0 and 0 <= idx < 20:
            add("отмен дневного обмена", detail="дневной обмен отменён")
        case "n_reject", (reason, _, _, _, _, _, _) if 0 <= reason <= 23:
            add("отказов дневного обмена", detail="обмен по звонку отклонён")
        case "entry", (2, _, _, idx) if 0 <= idx < 20:
            add("подтверждений ответа")
        case "entry", (6, _, _, idx, called, accepted, changed) if (
            0 <= idx < 20 and {called, accepted, changed} <= {0, 1}
        ):
            if (called, accepted, changed) == (1, 1, 1):
                add("подтверждений копии фрагмента", priority=1)
            else:
                add("неясных исходов записи", detail="результат открытия фрагмента неясен")
        case "entry", (7, _, _, idx, ok, 1 | 2) if 0 <= idx < 20 and ok in (0, 1):
            _audit(ok, add)
        case "entry", (8, _, _, idx, 0 | 1, 0 | 1) if 0 <= idx < 20:
            add("отметок нового фрагмента со сменой счётчика")
        case "entry_drop", (1, _, _) | (2, _, _, _):
            add("пропусков открытия")
        case "lookup", (0 | 1 | 2 | 3,):
            add("неудачных поисков аппарата", detail="телефон не определён")
        case "api_fail", (_,):
            add("ошибок проверки журнала", detail="не подтверждён доступ к журналу")


def _audit(ok, add):
    if ok:
        add("совпадений при перепроверке")
    else:
        add("неудачных перепроверок", detail="запись при перепроверке не подтверждена", priority=0)


def _short(facts, ranks):
    # Оставляем результаты и сбои впереди служебных отметок, сохраняя связанные величины.
    if "из них в запас" in facts:
        label = "зачислено по обмену"
        facts[label] = f"{facts[label]}, из них в запас {facts.pop('из них в запас')}"
    if "замеров при звонке" in facts:
        total = facts.pop("замеров при звонке")
        active = facts.pop("из них с активным звуком")
        facts["замеров с активным звуком"] = f"{active} из {total}"
        ranks["замеров с активным звуком"] = 1
    labels = list(facts)
    if len(labels) > 8:
        labels = sorted(labels, key=ranks.get)[:7]
    fields = [f"{label} {facts[label]}" for label in labels]
    if len(labels) < len(facts):
        fields.append(f"опущено показателей {len(facts) - len(labels)}")
    return ", ".join(fields)


def summarize(events: tuple, check_boundary=True) -> list[str]:
    """Отдельные свидетельства каждой роли без сведения часов, номеров связи и ссылок."""
    groups, examples, ranks = {}, {}, {}
    sections = {"xp": ("Опыт", _xp), "quest": ("Задания", _quest), "phone": ("Телефон", _phone)}
    last = {"H": 0, "C": 0}
    trails = {"H": [], "C": []}
    snapshots = {}
    coincidence = False
    observed_hands = False

    def add(label, value=1, *, detail=None, priority=None):
        facts = groups.setdefault(key, Counter())
        if priority is None:
            priority = 1 if detail else 3
        ranks.setdefault(key, {})[label] = priority
        if isinstance(value, str):
            facts[label] = value
        else:
            facts[label] += value
        if detail and (key not in examples or priority < examples[key][0]):
            examples[key] = priority, f"{e.role}#{e.n} ({detail})"

    for e in events:
        if e.role not in last or e.domain not in sections or type(e.n) is not int or e.n <= last[e.role]:
            continue
        if type(e.args) is not tuple or len(e.args) > 8 or any(
            type(x) is not int or abs(x) > 2147483647 for x in e.args
        ):
            if e.domain == "xp":
                trails[e.role].clear()
            continue
        last[e.role] = e.n
        key = e.domain, e.role
        if (e.domain, e.op) == ("xp", "balance"):
            value = balance(e)
            if not value:
                trails[e.role].clear()
                continue
            snapshots[key] = value
        sections[e.domain][1](e.op, e.args, add)
        if (e.domain, e.op) == ("xp", "hand_fx") and e.args in ((1,), (2,), (3,)):
            observed_hands = True
        if check_boundary and e.domain == "xp" and _boundary_match(trails[e.role], e):
            coincidence = True
            add("совпадений сумм при подключении", detail="выдача после подключения")
            trails[e.role].clear()

    lines = []
    for domain, (title, _) in sections.items():
        for role, name in (("H", "хост"), ("C", "гость")):
            facts = groups.get((domain, role))
            snapshot = snapshots.get((domain, role))
            if facts or snapshot:
                fields = [_short(facts, ranks[domain, role])] if facts else []
                if snapshot:
                    fields.append(snapshot)
                lines.append(f"{title}, {name} — " + ", ".join(fields) + ".")
    if examples:
        lines.append("Проверить в журнале — " + ", ".join(x for _, x in sorted(examples.values())[:3]) + ".")
    if lines:
        limits = ["Пропуск записи в журнале не доказывает потерю."]
        if snapshots:
            limits.append("Показан последний записанный отрезок каждой стороны. Замеры записаны с задержкой "
                          "и не подтверждают состояние при выходе или в сохранении. "
                          "Номер в замере и время записи не определяют источник и момент начисления.")
        if snapshots or any(d == "xp" for d, _ in groups):
            limits.append("Попытка не гарантирует выдачу. Общий опыт неизвестен.")
            if observed_hands:
                limits.append("Остановка работы рук не доказывает изготовление или награду.")
        if not check_boundary and any("вне обмена при подключении" in facts for facts in groups.values()):
            limits.append("Проверка совпадения сумм при подключении пропущена из-за неполных данных.")
        if coincidence:
            limits.append("Сумма выдачи совпала с местной прибавкой при подключении. "
                          "Это не доказывает повтор. У разных действий суммы тоже могут совпасть.")
        if any(d == "quest" for d, _ in groups):
            limits.append("Обмен по заданию не доказывает его выполнение.")
        if any(d == "phone" for d, _ in groups):
            limits.append("Неизвестно, слышал ли игрок звонок.")
        lines.append(" ".join(limits))
    return lines
