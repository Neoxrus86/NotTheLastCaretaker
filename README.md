# Not the Last Caretaker · Sync Test 6

[Downloads and checksums](https://github.com/Neoxrus86/NotTheLastCaretaker/releases/tag/sync-test-6-2c2f0ff7) · [По-русски](docs/sync/README.md) · [Earlier builds](docs/sync/archive/README.md)

Unofficial Windows co-op for **one host and one guest**. Each player needs a copy of The Last Caretaker. Tested on **0.11.0.655540** (Steam build **27024100**). Based on [MrSkelee’s mod](https://github.com/MrSkelee/NotTheLastCaretaker) · [Original README](docs/sync/upstream.md) · [MIT](LICENSE)

**Use a copy of your world.** Sync Test 6 can restore the guest’s backpack from a local profile tied to the exact host save. On first import or if verification fails, the guest may get the host’s items.

**If you are still playing together on Sync Test 5**, move the guest’s valuables into a shared chest. Have the host open it, verify the contents, wait five seconds and save manually in a separate slot.

## Release files and SHA-256

- **Required on both PCs** · `NTLC-Sync-Test-6-2C2F0FF7.zip`<br>
  `15d5ef4a23b420926eb871f0e659ec118e4d3b474e9892f6f16f3b6795f6101a`
- **Optional launcher** · `NTLC-Sync-Test-6-Launcher-2C2F0FF7-01517104.zip`<br>
  `149848011733d76d0833fc8333cc0d5b3f30f59176392babfafb880eb7eda343`

Compare each ZIP’s SHA-256 with its `.zip.sha256` and the value above. Extract into separate empty folders outside the game. Each ZIP has its own `SHA256SUMS`.

## Manual update on both PCs

1. Close the game, launcher and bridge. Wait for Steam to sync. Back up `%LOCALAPPDATA%\Voyage\Saved`, the mod, launcher, bridge and `Win64\coop_*` outside the game and cloud storage. Verify the copies. Resolve [unfinished imports](docs/sync/save-guard.md) first.
2. Upgrade directly from Test 5. Fresh installs require [UE4SS and the original mod](docs/sync/upstream.md) (tested with `v0.3.1-beta` and launcher `1.0.1`). Use matching game builds.
3. In `Voyage\Binaries\Win64`, replace the entire `ue4ss\Mods\LastCaretakerCoop\Scripts` folder with `Scripts` from the main ZIP. Keep `enabled.txt`. Replace the stock `CoopBridge.ps1` with the bundled file if their hashes differ. [Check the installed files](docs/sync/CHECK-RU.md) against `SHA256SUMS`. The short code covers Lua only.
4. **Skip Update and Update now** in the original launcher. They can overwrite the patch. For the [optional unsigned launcher](docs/sync/launcher.md) `1.0.1-sync6`, rename the extracted EXE to `NotTheLastCaretaker-Sync6.exe` before copying it beside the original in `Win64\Launcher`.

## Check the guest’s backpack

**First join.** Use a manual save up to 64 MiB. The guest needs one free slot (0–9) on first import or after Test 5. With both games closed, open one launcher per PC and keep it open. Use a trusted network and a password just for this game. The save travels unencrypted. Select the save and click **Host**. Enter the host’s address or invite code on the guest PC and click **Join**.

Once both games load, leave inventories alone for at least 20 seconds. Wait for your partner to appear and check the same chest together. The guest takes and keeps one inexpensive item from a shared chest. Choose an item the host isn’t carrying.

**Save.** Finish printing and trading. Check the shared chest together. Record counts for the chest and each bag. Stay connected and leave items alone for five seconds. The host saves manually. Wait at least five more seconds. Look for a new `profile6 guest checkpoint confirmed for slot N` in the host’s `Win64\ue4ss\UE4SS.log` for that slot. Allow up to a minute for larger worlds. If confirmation is missing, pause and save again while still connected.

**Second join.** On both PCs, exit the game and close the launcher. After Steam syncs, back up the host’s world and the guest’s `Win64\coop_profile6_*.txt`. Reopen both launchers and use **Host** and **Join** to restart both games with **the exact same save**. After loading, leave inventories alone for at least 20 seconds. Wait for your partner to appear and check the same chest together. Check the guest’s log for `profile6 restored verified guest bag` and compare all three counts. If anything differs, stop transfers and keep the last good backup.

## Local results

[Sync Test 6 verification](docs/sync/test-6.md) · [Concurrent transfers](docs/sync/chest-races.md) · [Enemy targets and guest hits](docs/sync/close-contact.md) · [Weather and time](docs/sync/weather.md)

Two instances of the game ran as host and guest on **one PC** across several builds. Internet play on two PCs remains unverified.

| Area | Observations and limits |
| --- | --- |
| [Backpacks](docs/sync/guest-profile.md) and [chests](docs/sync/reconnect.md) | Totals held across four loads and five disconnect scenarios. Crashes can still cause item loss. Equipment and quests can differ. |
| [Printing](docs/sync/fabricator.md) and [cargo](docs/sync/deck-finish.md) | Both saw printed parts. Queues run separately. Avoid competing for the last materials. |
| [Ship and waves](docs/sync/ship-trial.md) | Take turns steering and sharing a recycler. Ship position and wave timing can drift. |
| [Night swarms](docs/sync/saved-night.md) and [sharks](docs/sync/shark-health.md) | Both games matched 92 saved swarm records. Shark health converged after a simulated delay. |

**Rollback.** Close both games, launchers and bridges. Wait for Steam, back up current progress and restore the previous scripts and bridge on both PCs. Before joining with an older bridge lacking receipt checks, move the guest’s `coop_native_slot.txt` and `coop_slot.txt` to backup if present and leave a free slot. Restore the world and matching guest profile separately.

[Offline tests](tests/README.md) · [Package builder](tools/package.py) · [Two-session guide in Russian](docs/sync/PLAY-RU.md). Report versions, roles and steps to reproduce. Keep saves, profiles, logs and connection details private.
