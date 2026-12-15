"""Optional actor and end-of-tick details, accepted only inside a complete window."""

GROUPS = {
    "actors_us": ("Объекты", {
        "a_build_us": "стройка", "a_cargo_us": "груз и появление предметов",
        "a_poll_us": "опрос состояний", "a_device_us": "двери и механизмы",
        "a_sockets_us": "опрос разъёмов", "a_links_us": "связи и швартовы",
        "a_machines_us": "оборудование и напарник",
    }),
    "tail_us": ("Завершение", {
        "t_extras_us": "среда и плавающие объекты", "t_chests_us": "ящики и входы производства",
        "t_profile_us": "профиль и прогресс", "t_boxes_us": "прочие контейнеры",
        "t_ship_us": "суда и питание", "t_gear_us": "снаряжение и резервный кадр",
        "t_finish_us": "перемещения, кабели и вывод",
    }),
}
FIELDS = tuple(("perf", k) for _, names in GROUPS.values() for k in names)


def _fits(parent, points, n):
    if not all(p and p.count == n and p.low is not None and 0 <= p.low <= p.high <= 10_000_000
               for p in [parent, *points]):
        return False
    low, high = sum(p.low for p in points), sum(p.high for p in points)
    return (sum(p.total for p in points) == parent.total
            and low <= parent.low and high >= parent.high
            and all(low - p.low + p.high <= parent.high and high - p.high + p.low >= parent.low
                    for p in points))


def check_window(data, damaged):
    """After the existing coarse check, before merge. Never join partial groups."""
    if not any(key in data for key in FIELDS):
        return None
    full, loops = (data.get(("perf", k)) for k in ("full_us", "play_loop_us"))
    # The two measurements round raw durations and endpoints, respectively.
    if (not damaged and full and loops and loops.low is not None and loops.low >= 0
            and full.count == loops.count and abs(full.total - loops.total) <= full.count
            and abs(full.low - loops.low) <= 1 and abs(full.high - loops.high) <= 1
            and not any(("perf", key) in data for key in ("split_drop", "loop_error", "adapter_error"))
            and all(_fits(data.get(("perf", parent)), [data.get(("perf", k)) for k in names],
                          full.count) for parent, (_, names) in GROUPS.items())):
        return True
    for key in FIELDS:
        data.pop(key, None)
    return False


def _ms(value):
    return "<0,01" if 0 < value < 5 else f"{value / 1000:.2f}".replace(".", ",")


def summarize(s):
    valid, lost = s.stage_windows[True], s.stage_windows[False]
    if not valid:
        return [f"{s.role} · Подробная разбивка неполна. Пригодных окон нет."] if lost else []
    n = s.metrics[FIELDS[0]].count
    note = f", исключено {lost}" if lost else ""
    if n < 3:
        note += ", мало наблюдений"
    lines = []
    for title, names in GROUPS.values():
        points = [(names[k], s.metrics["perf", k]) for k in names]
        leaders = sorted(points, key=lambda p: -p[1].total)[:2]
        means = ", ".join(f"{label} {_ms(m.total/n)}" for label, m in leaders if m.total > 0)
        label, peak = max(points, key=lambda p: p[1].high)
        coverage = f" (окон {valid}, циклов {n}{note})" if not lines else ""
        detail = (f"В среднем за цикл, мс — {means}. Пик этапа — {label} {_ms(peak.high)} мс."
                  if means else "Все замеры равны нулю при текущем шаге часов.")
        lines.append(f"{s.role} · {title}{coverage}. {detail}")
    return lines
