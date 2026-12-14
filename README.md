> **Experimental fork · Архив тестовых сборок**

> Two players, matching builds only. Use a backup of the world. Updates in the original launcher replace these scripts.

> Инструкции прошлых выпусков в [архиве](docs/sync/archive) приведены для истории. Они относятся к старым ZIP-файлам. Сохраняйте копии игры и мода перед испытаниями.

> The following introduction and videos describe [the original project](https://github.com/MrSkelee/NotTheLastCaretaker).

# Not the Last Caretaker

*You're not the last anymore.* Co-op mod for **The Last Caretaker**: play it with a friend. **Unofficial · 2 players · beta**

[![Two players in the same world](docs/media/poster.jpg)](https://mrskelee.github.io/NotTheLastCaretaker/#video)

**[Watch the video](https://mrskelee.github.io/NotTheLastCaretaker/#video)**

## Install (both players)

1. Install **[UE4SS for The Last Caretaker](https://www.nexusmods.com/thelastcaretaker/mods/4)**.
2. Download **[NotTheLastCaretaker.zip](https://github.com/MrSkelee/NotTheLastCaretaker/releases/latest)**.
3. Extract it into `<game folder>/Voyage/Binaries/Win64`.

## Play

1. Close the game and open **Launcher\NotTheLastCaretaker.exe**. Same password for both players.
2. The host picks the save and presses **Host**. The friend presses **Join** next to the host's name, or the host presses **Invite**.
3. When you are connected, the game starts and **loads the save by itself**. The friend gets a copy of it in a slot of their own.

The launcher also checks that both of you have the same mod and game version, and updates the mod with one click.

Not on the same Wi-Fi? Use a VPN: with Hamachi or Radmin you see each other in the launcher, with Tailscale use the invite code. [Something not working?](docs/TROUBLESHOOTING.md)

## What works

| ✅ Shared | ❌ Not yet |
|---|---|
| Players, names, held items, flashlight, attacks | Backpacks |
| Doors, ladders, buttons, levers, lights, elevators | Quests, building |
| Items, engine cylinders, batteries and fuel cans | Fabricator animation |
| Containers, cables, power, repairs, shredder | |
| The boat (one at the helm) and its paint | |
| Monsters: egg sacks, sharks and the others around the world | |
| Time of day, weather and waves | |

Game version **0.8.5.651027** · [Report a bug](../../issues/new?template=bug_report.yml) · [MIT license](LICENSE)

Fan-made, not affiliated with the developers. You need your own copy of the game. The launcher source is in [`launcher/`](launcher).
