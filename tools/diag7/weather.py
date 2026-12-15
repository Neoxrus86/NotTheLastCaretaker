"""Summarize clock, hull and weather observations. Never pair role totals."""
from __future__ import annotations


def _fmt(value, places=1, signed=False):
    value = round(value, places) or 0
    prefix = "+" if signed and value > 0 else ""
    return prefix + f"{value:.{places}f}".replace(".", ",")


def _pairs(n):
    end = n % 10 if not 11 <= n % 100 <= 14 else 0
    return f"{n} " + ("пару" if end == 1 else "пары" if 2 <= end <= 4 else "пар")


def _sample(data, group, key, low, high):
    m = data.get((group, key))
    if (m and m.count > 0 and m.low is not None and m.high is not None
            and low <= m.low <= m.high <= high
            and m.low * m.count <= m.total <= m.high * m.count):
        return m


def _counter(data, group, key):
    m = data.get((group, key))
    if m and m.low is None and m.high is None and m.total >= 0:
        return m.total


def _example(events, role, group, op):
    for e in events:
        if (e.role != role or e.domain != group or e.op != op or type(e.n) is not int
                or not 1 <= e.n < 10**12 or not all(type(v) is int for v in e.args)):
            continue
        if op == "loss" and len(e.args) == 5:
            span, level, water, count, steady = e.args
            if (2000 <= span <= 1800000 and 150 <= min(level, water)
                    and max(level, water) <= span and abs(level - water) <= 41
                    and 7 <= count <= span // 120 and 1500 <= steady <= span):
                yield e
        elif op == "hull" and len(e.args) == 8:
            n, bias, phase, roll, tilted, opposite, valid, wave = e.args
            if (0 < n <= 10000000 and abs(bias) <= phase + 1 and 0 <= phase <= 1800000
                    and 0 <= roll <= 180000 and 0 <= opposite <= tilted <= n
                    and 0 <= valid <= 4 * n and (wave == -1 if not valid else 0 <= wave <= 60000000)):
                yield e


def _clocks(events, metrics):
    days = []
    for role in ("H", "C"):
        data = metrics.get(role, {})
        span = _sample(data, "water", "span_us", 120000, 2500000)
        level = _sample(data, "water", "level_loss_us", -1500001, 1500001)
        water = _sample(data, "water", "water_loss_us", -1500001, 1500001)
        event = max(_example(events, role, "water", "loss"), key=lambda e: e.args[1], default=None)
        text = ""
        if span and level and water and span.count == level.count == water.count:
            text = (f"Отставание от таймера {role} за {_fmt(span.total / 1e6)} с —"
                    f" уровень {_fmt(level.total / 1000, signed=True)} мс,"
                    f" вода {_fmt(water.total / 1000, signed=True)} мс.")
            if event:
                text += f" Эпизод {role}#{event.n}."
        elif event:
            elapsed, lag, water_lag, _, _ = event.args
            text = (f"За {_fmt(elapsed / 1000)} с в {role}#{event.n} уровень отстал"
                    f" на {lag} мс, вода на {water_lag} мс.")
        if role == "C":
            late = _sample(data, "water", "q_late_ms", 380, 650)
            if (late and late.count <= 10_000_000
                    and late.low * (late.count - 1) + late.high <= late.total
                    <= late.high * (late.count - 1) + late.low):
                text += f" Запоздалых ответов о времени воды при запуске у C — {late.count}."
        if text:
            yield text.lstrip()
        day = _sample(data, "water", "sim_loss_us", -650001, 650001)
        duration = _sample(data, "water", "sim_span_us", 40000, 1000000)
        if day and duration and day.count == duration.count:
            days.append(f"{role} {_fmt(day.total / 1000, signed=True)} мс за {_fmt(duration.total / 1e6)} с")
    if days:
        yield "Отставание суточных часов от таймера " + ", ".join(days) + "."


def _estimate(metrics):
    # Host ACKs echo guest estimates. They are not independent observations.
    for role in ("C", "H"):
        data = metrics.get(role, {})
        bias = _sample(data, "water", "phase_ms", -300000, 300000)
        rtt = _sample(data, "water", "rtt_ms", 2, 650)
        if bias and rtt and bias.count == rtt.count:
            return (f"Средняя сетевая оценка фазы C минус H"
                    f" {_fmt(bias.total / bias.count, signed=True)} мс"
                    f" ({role}, ответов {bias.count}).")


def _hull(events, metrics):
    # Only H accepts a hull pair. A sent frame on C is not a match.
    host = metrics.get("H", {})
    roll = _sample(host, "boat", "h_roll_mdeg", 0, 180000)
    signed = _sample(host, "boat", "h_phase_ms", -1800000, 1800000)
    phase = _sample(host, "boat", "h_abs_phase_ms", 0, 1800000)
    waves = _sample(host, "boat", "h_wave_mm", 0, 60000000)
    matched = (signed and phase and signed.count == phase.count
               and abs(signed.total) <= phase.total + signed.count)
    if roll or matched:
        n = roll.count if roll else signed.count
        angle = roll.total / n if roll else None
        tilted = _counter(host, "boat", "h_tilt")
        opposite = _counter(host, "boat", "h_opposite")
        if matched and n == signed.count:
            bias, absolute = signed.total / n, phase.total / n
        else:
            bias = None
        valid = waves.count if waves and waves.count <= 4 * n else 0
        wave = waves.total / valid if valid else None
        source = f"Хост сопоставил {_pairs(n)}."
    else:
        # The same samples can also appear in the aggregate. Select one
        # recorded window only when the aggregate is unavailable.
        event = max(_example(events, "H", "boat", "hull"), key=lambda e: e.args[0], default=None)
        if not event:
            estimate = _estimate(metrics)
            if estimate:
                yield estimate
            missed = _counter(metrics.get("C", {}), "boat", "h_rtt")
            yield "Нет данных о принятых парах крена и высоты воды." + (
                f" Пропусков по задержке у C {missed}." if missed else "")
            return
        n, bias, absolute, angle, tilted, opposite, valid, wave = event.args
        source = f"Только окно H#{event.n} (пар измерений — {n})."
    if bias is not None:
        yield (f"{source} Среднее смещение фазы C минус H {_fmt(bias, signed=True)} мс,"
               f" по модулю {_fmt(absolute)} мс.")
    else:
        yield f"{source} Нет согласованной оценки фазы."
    if valid:
        yield f"Средняя разница высоты воды {_fmt(wave / 10)} см по {valid} из {4*n} точек."
    else:
        yield "Нет сопоставимых показаний высоты воды."
    if angle is None:
        yield "Показаний для сравнения крена нет."
        return
    peak = f", максимум {_fmt(roll.high / 1000, 3)}°" if roll else ""
    detail = ""
    if tilted and tilted <= n and opposite is not None and opposite <= tilted:
        detail = f" Разный знак при обоих наклонах от 0,5° — {opposite} из {tilted}."
    elif tilted and tilted <= n and opposite is None:
        detail = f" Пар с обоими наклонами от 0,5° — {tilted}."
    yield f"Разница крена в среднем {_fmt(angle / 1000, 3)}°{peak}." + detail


def _weather_events(events):
    # Weather serials restart on reconnect. Link numbers are local.
    # Keep separate record counts even when serials and links coincide.
    acks = {"H": 0, "C": 0}
    target = native = observed = None
    for e in events:
        a = e.args
        if (e.domain != "water" or e.role not in acks or len(a) != 8
                or not all(type(x) is int for x in a) or not 0 < a[0] <= 2147483647):
            continue
        if e.op == "wx_native" and e.role == "C":
            _, point, age, temp, rain, angle, speed, prior = a
            if (point in (0, 1) and 0 <= prior <= age <= 750
                    and abs(temp) <= 350000 and abs(rain) <= 500000 and abs(speed) <= 450000
                    and (angle == 360001 or abs(angle) <= 180000)):
                native = a
            continue
        if e.op == "wx_target" and e.role == "H" and a[1] in (0, 1):
            temp, rain, angle, speed, cloud, fog = a[2:]
        elif e.op == "wx_ack" and 0 <= a[7] <= 1000000:
            temp, rain, angle, speed, cloud, fog = a[1:7]
        else:
            continue
        if not (abs(temp) <= 5000000 and 0 <= rain <= 100000000
                and abs(angle) <= 36000000 and 0 <= speed <= 10000000
                and 0 <= cloud <= 1000000 and 0 <= fog <= 10000000):
            continue
        if e.op == "wx_target":
            target = a
        else:
            acks[e.role] += 1
            observed = a
    return native, target, observed, acks


def _weather(events, metrics):
    host, guest = metrics.get("H", {}), metrics.get("C", {})
    native, target, observed, acks = _weather_events(events)
    t = _sample(guest, "water", "wx_temp_milli", 0, 350000)
    r = _sample(guest, "water", "wx_rain_milli", 0, 500000)
    w = _sample(guest, "water", "wx_speed_milli", 0, 450000)
    direction = _sample(guest, "water", "wx_dir_mdeg", 0, 180000)
    marked = _sample(guest, "water", "wx_tagged", 0, 1)
    source = _sample(host, "water", "wx_peer", 0, 1)
    lines = []
    if t and r and w and t.count == r.count == w.count:
        n = t.count
        values = [m.total / n for m in (t, r, w)]
        point = marked.total if marked and marked.count == n else None
        bearing = direction.total / direction.count if direction and direction.count <= n else None
        nd = direction.count if bearing is not None else 0
        label = f"Средние отклонения у гостя от цели (проб {n})"
    elif native:
        _, point, _, temp, rain, angle, speed, _ = native
        n = nd = 1
        values = abs(temp), abs(rain), abs(speed)
        bearing = abs(angle) if angle != 360001 else None
        label = "Отклонения у гостя от цели в одной пробе"
    else:
        values = None
    if values:
        temp, rain, speed = (_fmt(x / 1000, 3) for x in values)
        lines.append(f"{label} — температура {temp}, осадки {rain}, скорость ветра {speed} км/ч.")
        details = []
        if bearing is not None:
            details.append(f"Средняя разница направления ветра {_fmt(bearing / 1000, 2)}° (проб {nd}).")
        if point is not None:
            details.append(f"Цель для точки гостя отмечена в {point} из {n}.")
        if details:
            lines.append(" ".join(details))
    else:
        if source:
            lines.append(f"Хост рассчитал погоду в точке гостя в {source.total} из {source.count} полных передач.")
        if target or observed:
            if target:
                temp, rain, _, speed = target[2:6]
                label = "Цель для точки гостя" if target[1] else "Местная цель хоста"
            else:
                temp, rain, _, speed = observed[1:5]
                label = "Показания из ответа гостя"
            lines.append(f"{label} — температура {_fmt(temp / 10000, 2)}, осадки {_fmt(rain / 10000, 3)},"
                         f" ветер {_fmt(speed / 10000, 2)} км/ч.")
        if not lines and (t or r or w or marked or direction):
            lines.append("Набор погодных измерений неполный.")
        if len(lines) < 2:
            skipped = []
            for data, key, label in (
                (guest, "wx_missing", "без показаний гостя"),
                (guest, "wx_stale", "без свежей цели"),
                (host, "wx_no_target", "без полной цели хоста"),
                (guest, "wx_ack_gap", "без полного ответа у C"),
                (host, "wx_ack_gap", "без полного ответа у H"),
            ):
                count = _counter(data, "water", key)
                if count:
                    skipped.append(f"{label} — {count}")
            if skipped:
                lines.append("Проб " + ", ".join(skipped) + ".")
    if observed:
        counts = ", ".join(f"у {k} — {acks[k]}" for k in ("C", "H") if acks[k])
        note = f"Записей ответа о погоде {counts}. Сравнить вид неба нельзя."
    elif values or target or observed or source:
        note = "По этим данным нельзя сравнить вид неба."
    elif lines:
        note = "Сравнение погоды недоступно."
    else:
        note = "Прямых замеров погоды нет."
    return lines, note


def summarize(events, metrics) -> list[str]:
    """Use only known numeric fields of one run. Return at most nine lines."""
    lines = [*_clocks(events, metrics), *_hull(events, metrics)]
    weather, note = _weather(events, metrics)
    lines.extend(weather)
    if any(_counter(metrics.get(role, {}), "water", key)
           for role in ("H", "C") for key in ("gaps", "sim_gaps")):
        limit = "Ряды часов прерывались, пробелы в расчёт не входят."
    elif "H" in metrics and "C" in metrics:
        limit = "Охват сторон может различаться."
    else:
        limit = "Нет двух журналов для независимой сверки."
    lines.append(f"{note} {limit}")
    return lines
