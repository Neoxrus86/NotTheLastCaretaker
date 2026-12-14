# Not the Last Caretaker · Sync Test

Experimental two-player fork of [MrSkelee/NotTheLastCaretaker](https://github.com/MrSkelee/NotTheLastCaretaker) for **The Last Caretaker** on Windows. Tested locally with game **0.11.0.655540**, Steam build **27024100**. Each player needs their own game. Unofficial, [MIT](LICENSE).

**Use a copy of your world.** A fresh host save can replace a guest's personal inventory. Save valuables in a shared chest, verify both views and wait for transfers to settle before saving on the host. An interrupted transfer on Sync Test 5 can lose or duplicate items.

[Установка и проверка на русском](docs/sync/README.md) · [История обновлений](docs/sync/archive/README.md) · [Результаты двух экземпляров игры](docs/sync/archive/st5/report-ru.md)

## Install on both computers

1. Exit the game, launcher and bridge. Back up all saves and the installed mod outside the game. If needed, set up the original mod and UE4SS using the [original instructions](docs/sync/upstream.md).
2. Use the same revision of this repository on both computers. In `Voyage/Binaries/Win64`, use [CoopBridge.ps1](mod/CoopBridge.ps1) and replace the entire `ue4ss/Mods/LastCaretakerCoop/Scripts` directory with [Scripts](mod/ue4ss/Mods/LastCaretakerCoop/Scripts) from this checkout. Keep the launcher and enabled.txt. Never merge old scripts into the new set.
3. Open the original launcher. Use the same password, choose a test save on the host, host and join. **Skip the launcher's Update button** because it installs the upstream release. A GitHub source archive is not a complete install.
4. To roll back, exit both games and restore the previous scripts and bridge on both machines. Restoring code does not restore game progress.

## What has evidence

| System | Current evidence on Sync Test 5 (`AAFBD83F`) |
| --- | --- |
| Loose cargo and chests | Identical beams, exact object IDs and simultaneous transfers tested locally. Keep personal bags separate. |
| Night swarms | Host identities, guest replicas and confirmed deaths. Guest contact damage still uses game logic on the guest. |
| Sky and sea | Shared world seconds, climate layers and bounded wave time adjustment. Ocean simulation runs on each computer. |
| Progression | Limited quest steps, finished structures and fabricator visuals. Consumables, rewards and full campaign continuity require further tests. |

## Reproduce offline checks

Use Python 3.12 and `lupa==2.8`. Run `python -B -X utf8 tests/sync/run.py` from this repository. It checks Lua 5.4 syntax and runs each suite in a fresh temporary folder with simulated engine objects. Use `--scripts PATH` to test an unpacked build. See also [native import and TCP tests](tests/README.md). Offline suites do not exercise game physics or Steam.

Do not post saves, account IDs, network addresses, access codes, raw logs or screenshots containing personal data. Report the script fingerprint, game version, player roles and minimal steps to reproduce.
