# Changelog

## Sync Test 6 · 2C2F0FF7 (14 December 2026)

Windows preview for one host and one guest, tested with game 0.11.0.655540. Both players need the same Lua files and bridge. The launcher update is optional.

- Record nearby chest contents during startup. Reconcile competing transfers and printer withdrawals, and suspend ambiguous edits. Wait at least 20 seconds after both players load.
- Tie the guest backpack checkpoint to a verified host save. Read large saves in stages and wait for the host's confirmation before exiting. Test 5 bags have no automatic migration.
- Prioritize verified Night contacts, track which player was targeted and recheck isolated attacks after a sidestep. Guest health still comes from the local game.
- Improve time correction and reject stale updates. Guard item removal against repeated or ambiguous events.
- Include a read-only Windows file and log checker, an optional side-by-side launcher and a [two-player guide](docs/sync/PLAY-RU.md). See [results and remaining limits](docs/sync/test-6.md).

## Original mod history

## 0.3.1-beta (December 2026)
- Monsters: the ones born from egg sacks and random spawners (sharks too) are the host's and appear on the friend; a kill on one PC removes them on the other
- Time of day, weather (rain, storms, clouds, fog, wind) and waves follow the host
- Boat paint, the shredder and the machines' inventories are shared
- Grates knocked off with a hit, objects pushed or drifting on the water, broken pieces of the map: the same on both PCs
- Fixes: errors that skipped some machines and some monsters

## 0.3.0-beta (December 2026)
- New launcher, Launcher\NotTheLastCaretaker.exe: host or join with buttons, friends on the same network or VPN appear by themselves, invites, invite codes
- The game starts and loads the shared save by itself
- Both players must have the same mod and game version, checked before connecting
- One-click mod updates from GitHub

## 0.2.0-beta (December 2026)
- The project is now called **Not the Last Caretaker**, with a new site and a video
- Rewritten network layer (TCP, password, automatic reconnection)
- New: items, cables and power, levers, lights, held equipment, flashlight, attack animations, egg sacks and their monsters, elevators, containers, the boat
- The host's save is sent to the friend automatically; different mod versions are refused; names above the players
- Doors are animated while they are dragged; ladders, repairs, engine cylinders and single-use batteries are shared
- Cables: either player can plug, unplug and move any end
- Only one player at a time can steer the boat

## 0.1.0 (July 2026)
- Proof of concept: player position and doors
