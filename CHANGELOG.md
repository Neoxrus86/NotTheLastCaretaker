# Changelog

## Sync Test 7 · DEC1DA35

- Add a single optional For-Two bundle with the two original packages and Russian setup guides. The main ZIP now clarifies the single-save check. Its updated checksum is listed in the [README](README.md). Game files are unchanged by this guide revision.
- Preserve unambiguous paths for Lua when importing a save from a Cyrillic profile under PowerShell 7. The launcher still uses Windows PowerShell.
- Distinguish a closed mooring request window from a failed repair. The guest log says whether the original length matched.
- Add a bounded comparison of roll and water clocks to [local diagnostics](docs/sync/diagnostics/README.md). The summary uses one complete host interval and omits ambiguous evidence.
- Build both report modes into one [portable Python application](docs/sync/diagnostics/portable-ru.md). Raw logs and save files stay outside the package.
- Test profile import and slot reuse on both PowerShell engines. Wait for final offline state in the simulated reconnect test.

## Sync Test 7 · 8207205C

- Trace night creature positions on the next frame and measure replies that arrived too late for the initial water clock sample. These observations do not change enemy movement or water timing.
- Identify the leading sources of work inside the object and end-of-tick updates. Skip rotation reads for stationary floating objects when no pose is due and for distant actors outside the pose range that do not need a shark sample.
- Match actions across reconnects only within a shared, confirmed interval. Show which slot and guest profile each acknowledged save belongs to. Retain separate observations when an acknowledgement crosses a connection boundary.
- Filter the [minute index](docs/sync/diagnostics/README.md) by topic and page through every matching event. Withdraw affected timing summaries on conflicting records.

## Sync Test 7 · E6FE824B

- Report early cargo drift relative to a deck, the first and latest settled XP readings, and time spent in the frame and timer callbacks. The new observations use local data and add no network messages.
- Preserve up to 4 MiB of the latest diagnostic run per launcher snapshot. The scan stops at the start of that run or a time or size limit. Three snapshots are retained per role.
- [Read the diagnostic fields](docs/sync/diagnostics/README.md) and [check timing coverage](docs/sync/diagnostics/frame-timing.md).

## Sync Test 7 · BBA09860

- Recheck the first building offer when a newly placed module settles onto a deck after registration. Cover both callback orders and reject conflicting attachments.
- Distinguish a guest's observations after a death report from the host's removal request. Record local hand-crafting effects, selected slots and later host save changes without adding packets.
- Find an incident by one local minute. Check for contradictory save sequences, retries and partial files before reporting a confirmed restore. [Diagnostic guide in Russian](docs/sync/diagnostics/README.md).

## Sync Test 7 · CC24A6E2

- Measure the separation and angular difference of independently attached cargo in deck space. Preserve the refusal to move a conflicting native attachment. Distinguish the receiver's disagreement from a missing acknowledgement in older traces.
- Record which reference sample supplied the comparison even if another packet woke the reader. A time query asks for the exact record when a deck check and a grab overlap.
- Break down suppressed night observations by cause and keep local event references separate from aggregate peaks. The event limits and network packets are unchanged.
- [Read the results of the paired trials](docs/sync/test-7.md). The alternate enemy velocity used during testing is excluded from the build.

## Sync Test 7 · 3CE42813

- Capture bounded local diagnostics for both players. Inspect actions by local time or record number, including incomplete and mismatched sessions. The launcher retains up to three recent diagnostic files per role. Keep full logs private.
- Relate pickup attempts, machine intake, observed material output and receipts. Keep unproven links separate. Report ambiguous experience awards without changing balances.
- Track load and save verification, chest contents, visible construction, power demand, device readings, weather, waves, enemy identity, movement, light, quests and calls. Report unsupported display formats separately.
- Apply the first replicated lamp direction before lighting. Process a queued session end during disconnect and show a confirmed end in the launcher.
- [Read the measurements and limitations](docs/sync/test-7.md). The game tests used isolated processes on one Windows PC. Internet play on separate PCs is still pending.

## Sync Test 7 · C523951E (15 December 2026)

Windows test build for one host and one guest. Use matching Lua and the updated bridge on both PCs. The new launcher is recommended. Start with copies of the world and both local profiles.

- Verify the selected host save, guest import, live game processes and both loaded worlds. Pause on a broken link. End the old session after a game restart. Show readiness in the launcher and omit passwords from invitations.
- Preserve the first hand-carried item during startup, track competing claims separately and check the resting position of cargo. Let the host process physical recycler inputs and account for each output once.
- Match construction on the moving hull, record local angles and protect generator output from unrelated resource updates. Check time, hull motion and battery charge separately.
- Recover lost guest water time on slower connections using recent host confirmations, local timing evidence and a limit of eight small steps per minute. Reject stale timing evidence after a shared slowdown.
- Share supported experience awards, including simultaneous hand crafting. Relay flashlight effects and smooth remote movement during crafting. Forward the early phone signal and verify one daily journal entry when both handsets agree. Dialogue and later story events can still differ.
- Add regression tests, private-log collection checks and a [two-process test report](docs/sync/test-7.md). Native save-crash causality, some drops and story progress, wave drift and two-PC play remain open.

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
