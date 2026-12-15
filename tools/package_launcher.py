"""Package one approved Sync Test launcher. Never build, execute or patch the EXE.

Use the same staged files as tools/package.py. Reproduction requires the exact
approved executable, since the Windows Framework compiler varies PE metadata.
"""
from __future__ import annotations

import argparse
import io
from pathlib import Path
import re
import stat
import zipfile

if __package__:
    from . import package as mod
else:
    import package as mod


EXE = "Launcher/NotTheLastCaretaker.exe"
GUIDE = "INSTALL-LAUNCHER-RU.txt"
RELEASES = "https://github.com/Neoxrus86/NotTheLastCaretaker/releases"
TEXT = """Дополнительный лаунчер Sync Test 7 для Windows

Архив {name}
Код мода {code}
SHA-256 файла NotTheLastCaretaker.exe
{digest}

Сначала установите основной комплект Sync Test 7 с кодом {code} на оба ПК.
Версию 1.1.0-sync7 можно поставить рядом со штатным лаунчером 1.0.1.
Игра и мод в этот ZIP не входят.

1. Сверьте SHA-256 ZIP с опубликованной суммой. Распакуйте ZIP вне игры
   в отдельную папку. В каждом ZIP свой SHA256SUMS. Сверьте SHA-256
   распакованного EXE со значением выше. При несовпадении остановитесь.
2. Закройте игру, лаунчер и мост. Дождитесь синхронизации Steam. Сохраните
   копии сохранений, настроек и прежнего лаунчера вне игры и облака.
3. Включите показ расширений. В распакованной папке Launcher переименуйте
   NotTheLastCaretaker.exe в NotTheLastCaretaker-Sync7.exe. Скопируйте его в
   Voyage/Binaries/Win64/Launcher. Сохраните исходный файл
   Voyage/Binaries/Win64/Launcher/NotTheLastCaretaker.exe на месте.
   Если файл с именем -Sync7.exe уже есть, сравните SHA-256. Совпадающий
   файл можно оставить. Отличающийся сохраните в проверенном резерве
   до замены. Не кладите EXE прямо в Win64.
   Мост и Scripts оставьте как есть.
4. Снова сверьте SHA-256 нового файла. Откройте только один лаунчер на ПК.
   Сверьте код мода {code} у обоих до подключения. В исходном лаунчере
   пропускайте Update и Update now. Они могут затереть обновление.
5. После Host и Join дождитесь Shared world verified на обоих ПК. При PAUSED
   оставьте игры открытыми до нового подтверждения. При вылете закройте обе
   игры и лаунчеры, дождитесь выхода мостов и проверьте импорт по INSTALL-RU.txt.

EXE не подписан. Если Windows блокирует запуск, оставьте защиту включённой
и пользуйтесь штатным лаунчером. Версия игры в окне определяется по размеру
файла. Кнопка Releases открывает страницу выпусков. Обновления ставятся
вручную. После смены профиля Steam заново откройте лаунчер и выберите мир.
Архив Save local logs может содержать личные данные. Храните его у себя.

Чтобы вернуться к штатному лаунчеру, закройте игру, лаунчер и мост.
В следующий раз откройте прежний NotTheLastCaretaker.exe.
В нём нет индикатора ST7 READY. Проверяйте готовность по INSTALL-RU.txt.
"""


def checked_exe(path: Path, expected: str) -> bytes:
    """The pinned digest is mandatory. Header and string checks only catch mix-ups."""
    if not re.fullmatch(r"[a-fA-F0-9]{64}", expected):
        raise ValueError("Expected a full SHA-256 digest for the approved EXE")
    info = path.lstat()
    if (path.suffix.lower() != ".exe" or not stat.S_ISREG(info.st_mode)
            or not 128 <= info.st_size <= 4 * 1024 * 1024):
        raise ValueError("Expected a regular launcher EXE")
    data = path.read_bytes()
    if len(data) != info.st_size or mod.sha(data) != expected.lower():
        raise ValueError("Launcher SHA-256 mismatch")
    pe = int.from_bytes(data[60:64], "little")
    if (not data.startswith(b"MZ") or pe < 64 or data[pe:pe + 4] != b"PE\0\0"
            or data[pe + 92:pe + 94] != b"\x02\0"  # Windows GUI subsystem
            or b"BSJB" not in data or b"PrepareBridge\0" not in data
            or b"HostDigest\0" not in data or "1.1.0-sync7".encode("utf-16-le") not in data
            or RELEASES.encode("utf-16-le") not in data or b"CheckUpdate\0" in data):
        raise ValueError("Expected the reviewed Windows Sync Test launcher")
    return data


def build(files: dict, exe: Path, expected: str, code: str, *, share: bool = False) -> dict:
    if not re.fullmatch(r"(?:[a-fA-F0-9]{8}|[a-fA-F0-9]{64})", code):
        raise ValueError("Expected a Lua fingerprint of 8 or 64 hex digits")
    data = checked_exe(exe, expected)
    # Build both archives in memory. Ignore any files in the output directory.
    version, update = mod.build(files, expect=code)
    digest = mod.sha(data)
    name = f"NTLC-Sync-Test-7-Launcher-{version[:8]}-{digest[:8].upper()}.zip"
    if mod.PRIVATE.search(TEXT):
        raise ValueError("Unexpected private data in launcher instructions")
    guide = TEXT.format(name=name, code=version[:8], digest=digest).encode("utf-8")
    payload = {EXE: data, "LICENSE": files["LICENSE"], GUIDE: guide}
    payload["SHA256SUMS"] = mod.sums(payload)
    launcher = mod.zip_bundle(name, payload)
    if share:
        return share_bundle(update, launcher, version[:8], digest[:8].upper())
    return launcher


START = """Sync Test 7 · {code} · один хост и один гость на Windows

Для обновления установленного NotTheLastCaretaker с Sync Test 6.
Оба игрока используют одинаковую версию игры и один комплект.
Для проверки возьмите копию мира. Подробности в INSTALL-RU.txt.

1. Закройте игру, мост и лаунчер. Дождитесь синхронизации Steam.
   Сделайте и проверьте резервные копии на обоих ПК по INSTALL-RU.txt.
   Сохраните личные миры и профили гостя. При первом импорте или
   несовпадении записи гостю нужен свободный ручной слот от 0 до 9.

2. Сверьте контрольные суммы с опубликованными хостом. Каждый вложенный
   ZIP распакуйте в отдельную папку вне игры. Не копируйте эту папку
   целиком в игру. Настройки соединения остаются прежними.

   Основное обновление для обоих игроков
   {main}
   SHA-256 {main_sum}

   Замените Scripts целиком и CoopBridge.ps1 по INSTALL-RU.txt.
   Гость может передать Codex текст CODEX-RU.txt и два файла основного
   обновления, ZIP и его .sha256. Эта команда устанавливает только мод.

   Дополнительный лаунчер
   {addon}
   SHA-256 {addon_sum}

   После обновления мода следуйте INSTALL-LAUNCHER-RU.txt.
   Штатный лаунчер сохраните. При блокировке нового используйте старый.
   Пропускайте Update и Update now. Используйте доверенную сеть.

3. Хост выбирает проверенную копию мира и нажимает Host. Гость нажимает
   Join. Дождитесь Shared world verified у обоих или проверьте свежий
   статус по INSTALL-RU.txt. После появления напарника подождите 20 с.
   Сверьте содержимое одного ящика и проверьте свои рюкзаки. При разных
   мирах прекратите обмен, сохраните журналы и не перезаписывайте мир.

4. Перед выходом завершите обмен и печать, отпустите вещи, сверьте ящик.
   Пять секунд ничего не трогайте. Хост сохраняет один раз в отдельном
   ручном слоте. Оба остаются в игре до подтверждения профиля и минимум
   пять секунд после записи. Если идёт проверка Check-Coop.ps1, дождитесь
   её результата. В одном окне проверки нужна одна запись.

   В журнале хоста ищите новую строку с номером этого слота вместо N
   profile6 guest checkpoint confirmed for slot N

   Без подтверждения прежнюю надёжную копию особенно важно сохранить.
   Логи обоих игроков соберите до следующего запуска. Рюкзак гостя
   можно проверить при следующей игре с тем же файлом мира хоста.
"""


def share_bundle(update, launcher, code, exe_code):
    """Ship only freshly built archives, their checksums and the four guides."""
    main, = (key for key in update if key.endswith(".zip"))
    addon, = (key for key in launcher if key.endswith(".zip"))
    guide = START.format(code=code, main=main, addon=addon, main_sum=mod.sha(update[main]),
                         addon_sum=mod.sha(launcher[addon]))
    if mod.PRIVATE.search(START):
        raise ValueError("Unexpected private data in start guide")
    payload = {"START-RU.txt": guide.encode("utf-8")}
    for name, pair, docs in ((main, update, ("INSTALL-RU.txt", "CODEX-RU.txt")),
                             (addon, launcher, (GUIDE,))):
        if set(pair) != {name, name + ".sha256"} or pair[name + ".sha256"] != mod.sums({name: pair[name]}):
            raise ValueError("Unexpected inner package contents")
        payload.update(pair)
        with zipfile.ZipFile(io.BytesIO(pair[name])) as archive:
            for doc in docs:
                payload[doc] = archive.read(doc)
    return mod.zip_bundle(f"NTLC-Sync-Test-7-For-Two-{code}-{exe_code}.zip", payload)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True, type=Path, help="Approved local launcher build")
    parser.add_argument("--sha256", required=True, help="Expected full SHA-256 of that build")
    parser.add_argument("--expect", required=True, help="Expected 8- or 64-digit Lua fingerprint")
    parser.add_argument("--out", type=Path, default=mod.ROOT / "dist", help="Destination directory")
    parser.add_argument("--verify", action="store_true", help="Check existing ZIP and checksum without writing")
    parser.add_argument("--share", action="store_true",
                        help="Package both updates and instructions in a single outer ZIP")
    args = parser.parse_args(argv)
    result = build(mod.indexed(), args.exe, args.sha256, args.expect, share=args.share)
    mod.output(args.out, result, args.verify)
    name = next(iter(result))
    print("Verified", name, "SHA256", mod.sha(result[name]))


if __name__ == "__main__":
    main()
