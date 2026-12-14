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
TEXT = """Дополнительный лаунчер Sync Test 6 для Windows

Архив {name}
Код мода {code}
SHA-256 файла NotTheLastCaretaker.exe
{digest}

Сначала установите основной пакет Sync Test 6 с кодом {code} на оба ПК.
Лаунчер можно заменить отдельно на каждом ПК. В этот архив игра и мод не входят.

1. Сверьте SHA-256 архива с опубликованной суммой. Распакуйте архив вне игры
   в отдельную папку. У двух архивов разные списки SHA256SUMS.
   Сверьте файл EXE с указанной выше суммой. При расхождении остановитесь.
2. Закройте игру, лаунчер и мост. Сохраните копии сохранений и старого EXE вне игры.
3. Замените только файл Voyage/Binaries/Win64/Launcher/NotTheLastCaretaker.exe
   одноимённым файлом из подпапки Launcher в архиве. Оставьте мост и Scripts как есть.
4. Запускайте этот EXE из папки Launcher обычным двойным щелчком. Откройте одно
   окно на ПК. Сверьте код мода {code} у обоих игроков до подключения.

Пакет не подписан. Показываемое имя игры определено по размеру файла игры.
Кнопка Releases открывает страницу релизов в браузере. Обновления ставятся вручную.
При смене профиля Steam закройте лаунчер и снова выберите сохранение.
Выгруженные через Save local logs диагностические файлы могут содержать личные данные.
Для отката закройте игру, лаунчер и мост и верните прежний EXE из своей копии.
В старом лаунчере пропускайте Update и Update now, чтобы сохранить патч.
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
            or RELEASES.encode("utf-16-le") not in data or b"CheckUpdate\0" in data):
        raise ValueError("Expected the reviewed Windows Sync Test launcher")
    return data


def build(files: dict, exe: Path, expected: str, code: str) -> dict:
    if not re.fullmatch(r"(?:[a-fA-F0-9]{8}|[a-fA-F0-9]{64})", code):
        raise ValueError("Expected a Lua fingerprint of 8 or 64 hex digits")
    data = checked_exe(exe, expected)
    # Apply the main packager's complete index checks in memory. Never call
    # its output routine with the main package or open a previous release ZIP.
    version, _ = mod.build(files, expect=code)
    digest = mod.sha(data)
    name = f"NTLC-Sync-Test-6-Launcher-{version[:8]}-{digest[:8].upper()}.zip"
    if mod.PRIVATE.search(TEXT):
        raise ValueError("Unexpected private data in launcher instructions")
    guide = TEXT.format(name=name, code=version[:8], digest=digest).encode("utf-8")
    payload = {EXE: data, "LICENSE": files["LICENSE"], GUIDE: guide}
    payload["SHA256SUMS"] = mod.sums(payload)
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as archive:
        for key, value in sorted(payload.items()):
            entry = zipfile.ZipInfo(key, (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, value)
    with zipfile.ZipFile(buf) as archive:
        if archive.namelist() != sorted(payload) or any(
                archive.read(k) != v for k, v in payload.items()):
            raise ValueError("Launcher ZIP verification failed")
    result = {name: buf.getvalue()}
    result[name + ".sha256"] = mod.sums(result)
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True, type=Path, help="Approved local launcher build")
    parser.add_argument("--sha256", required=True, help="Expected full SHA-256 of that build")
    parser.add_argument("--expect", required=True, help="Expected 8- or 64-digit Lua fingerprint")
    parser.add_argument("--out", type=Path, default=mod.ROOT / "dist", help="Destination directory")
    parser.add_argument("--verify", action="store_true", help="Check existing ZIP and checksum without writing")
    args = parser.parse_args(argv)
    result = build(mod.indexed(), args.exe, args.sha256, args.expect)
    mod.output(args.out, result, args.verify)
    name = next(iter(result))
    print("Verified", name, "SHA256", mod.sha(result[name]))


if __name__ == "__main__":
    main()
