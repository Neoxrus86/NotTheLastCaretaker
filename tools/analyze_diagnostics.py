"""Read local ST7 diagnostics without unpacking files or exposing raw messages."""
from functools import partial
import sys

if __package__:
    from . import analyze_match as reader
    from .diag7 import records, report
else:
    import analyze_match as reader
    from diag7 import records, report


USAGE = """python tools/analyze_diagnostics.py [--minute H@01:46 | --at H@01:52:28 | --around C#165] <log|zip> [<log|zip>]
H — хост, C — гость. Нужны исходный UE4SS.log, копия diag7 или ZIP лаунчера.
Время местное для указанной стороны. Номер записи указан в поле n.
--minute показывает одну минуту выбранной стороны, без общей сводки.
Файлы только читаются. Для журналов без diag7 используйте tools/analyze_match.py."""


def read(path):
    return reader.analyze(path, scanner=partial(records.scan, limits=reader))


def main(args):
    if args in (["--help"], ["-h"]):
        print(USAGE)
        return 0
    focus = None
    if args and args[0] in ("--at", "--around", "--minute"):
        try:
            focus = report.selector(*args[:2])
        except (TypeError, ValueError):
            print(USAGE)
            return 2
        args = args[2:]
    if len(args) not in (1, 2) or any(s.startswith("--") for s in args):
        print(USAGE)
        return 2
    journals, failed = [], False
    for i, path in enumerate(args, 1):
        error = ""
        try:
            journal = read(path)
            if not journal.runs:
                error = "нет пригодных строк diag7. Для прежних сборок используйте analyze_match.py."
            else:
                journals.append(journal)
        except reader.TooLarge:
            error = "превышен лимит размера или числа строк."
        except (records.Invalid, reader.Unsupported):
            error = "неподдерживаемая структура файла или смешаны роли."
        except Exception:
            # IO and archive errors can include personal data in filenames.
            error = "прочитать не удалось. Проверьте целостность файла."
        if error:
            failed = True
            print(f"Журнал {i} — {error}")
    if not journals:
        return 2
    try:
        result, found = report.render(journals, focus)
    except Exception:
        print("Не удалось разобрать числовые данные. Сохраните исходные файлы для проверки.")
        return 2
    print(result)
    return 2 if failed else (0 if found else 1)


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    raise SystemExit(main(sys.argv[1:]))
