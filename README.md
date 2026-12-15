# Not the Last Caretaker · Sync Test 7

**Windows preview for one host and one guest.** Both players need their own copy of The Last Caretaker and the same game version, scripts and bridge. The local two-process tests used Steam **0.11.0.655540**, build **27024100**. A full two-PC session over the internet is still pending.

[По-русски](docs/sync/README.md) · [Test results](docs/sync/test-7.md) · [Local diagnostics in Russian](docs/sync/diagnostics/README.md) · [Full log analysis](docs/sync/analyze-match-ru.md) · [Previous release](https://github.com/Neoxrus86/NotTheLastCaretaker/releases/tag/sync-test-6-2c2f0ff7) · [Original mod](https://github.com/MrSkelee/NotTheLastCaretaker) · [Original README](docs/sync/upstream.md) · [MIT](LICENSE)

## Protect your world

Play on **a copy of a known good save**. After a crash, verify the timestamp and the actual world before choosing a save. The last slot selected in a menu may have failed to write. If you see different worlds, stop exchanging items. Close both games and launchers and preserve the logs and save files before trying again.

The guest imports a copy of the host world. The two local slot numbers may differ. Restoring a guest backpack requires the same saved world and a matching [guest profile](docs/sync/guest-profile.md). A first import or a different autosave can give the guest the host's items. Move valuables into a chest and check its contents together before changing versions.

## Files and SHA-256

| Archive | SHA-256 |
|---|---|
| `NTLC-Sync-Test-7-For-Two-DEC1DA35-E02C52D1.zip` · both archives and Russian guides | `079d82b787aff4f2b423874265e08a4f0b901ef1333ddd3345bfb1023ab24e99` |
| `NTLC-Sync-Test-7-DEC1DA35.zip` for both players | `6e7b98da56cc1e0faccd9f7cea60af04e69c219ad12e9dae611582f1bd88ee31` |
| `NTLC-Sync-Test-7-Launcher-DEC1DA35-E02C52D1.zip` with optional launcher 1.1.0-sync7 | `9069dc227ba564751d09c6d96c34ef4756031405e2375287146f682ff0ee65cf` |

For a single download, use the **For-Two** bundle. Read `START-RU.txt`, then unpack each inner ZIP in its own directory. Keep the original launcher. The second launcher is optional.

These checksums refer to the tested packages. The [packager](tools/package.py) builds from the Git index. Reproducing the [launcher archive](tools/package_launcher.py) requires the same executable. Recompiling the Windows application can change its checksum.

## Upgrade both PCs

1. Close the game, launcher and bridge. Wait for Steam. Back up `%LOCALAPPDATA%\Voyage\Saved`, the mod, launcher, bridge and all `Win64\coop_*` entries outside the game and cloud storage. Verify your backups. Resolve [unfinished imports](docs/sync/save-guard.md) first.
2. For a first installation, start with [MrSkelee's original mod and UE4SS](docs/sync/upstream.md). We tested `v0.3.1-beta`. From Test 6, replace **the entire** `ue4ss\Mods\LastCaretakerCoop\Scripts` directory and `CoopBridge.ps1` under `Voyage\Binaries\Win64`. Keep `enabled.txt`. Verify `SHA256SUMS`. The eight-character code identifies Lua only.
3. We recommend installing the [launcher](docs/sync/launcher.md) alongside the original. Rename its EXE to `NotTheLastCaretaker-Sync7.exe` before copying it to `Win64\Launcher`. Skip **Update** and **Update now** in the original launcher. Use a trusted network and a separate game password. The bridge transfers the world without encryption.
4. The host selects a specific save and clicks **Host**. Both save images must fit in 64 MiB each. A guest with no matching receipt needs a free manual slot from 0 to 9. Enter the address or invite code and the shared password, then click **Join**. Leave both launchers open. If needed, click **Start the game**.
5. Wait for **Shared world verified** and a fresh `session7 READY both loads verified` in both `Win64\ue4ss\UE4SS.log` files. Leave items alone for 20 seconds after both worlds load. Check a chest and the deck together. If the bridge pauses, wait for a fresh confirmation. Restarting either game requires a new session for both players.
6. Before leaving, put down items and lines, finish crafting and check the chest. Wait five seconds, then save manually in a separate slot as host. Stay connected until the host sees `profile6 guest checkpoint confirmed for slot N` for that save. Allow up to a minute. Keep the guest's `Win64\coop_profile6_*.txt` files. Next time, choose that exact save and check the guest log for `profile6 restored verified guest bag`. Compare the chest and backpacks before continuing.

## Changes and limits

- [World verification](docs/sync/st7-session.md) and [mooring](docs/sync/st7-cables.md) now handle more interrupted and overlapping actions. The exact cause of the original native save crash remains unknown.
- [Cargo](docs/sync/st7-cargo.md), [recyclers](docs/sync/st7-recycler.md) and [construction](docs/sync/st7-building.md) have two-process tests. Let the host operate the recycler menu. Avoid competing for the last crafting materials.
- [Experience](docs/sync/st7-experience.md) shares new supported rewards. Initial differences can persist. See the limits on [Night enemies and flashlights](docs/sync/st7-night.md), [phone calls](docs/sync/st7-phone.md) and [player animation](docs/sync/st7-avatar.md). If both phones report `daily paired` for the same index, one player can answer for both. Subtitles, story progression and drops can diverge.
- [Sea, weather and energy](docs/sync/st7-ship.md) have separate measurements. Waves can drift under load. Take turns at the helm. Compare power in kW and stored energy in kWh separately.

**Rollback.** Keep a new backup of the current state. Before the next **Join**, follow the [rollback notes](docs/sync/PLAY-RU.md) on both PCs. An older bridge may overwrite the guest's personal world.

[Tests](tests/README.md) · [History](CHANGELOG.md). For a useful issue, include versions, roles, actions, timestamps with time zones and each player's observations. Keep raw logs, save files, profiles and connection details private.
