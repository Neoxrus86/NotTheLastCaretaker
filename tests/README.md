# Save-transfer checks

Run the Lua import cases with Lua 5.4:

    lua tests/test_import.lua mod/ue4ss/Mods/LastCaretakerCoop/Scripts/save_import.lua

On Windows with Windows PowerShell and Python 3, run the nine loopback cases
without any game data. The two envelopes contain synthetic bytes that the game
cannot load. These test the bridge framing, negotiation and staging only.

    python tests/test_bridge.py --synthetic

Repeat the checks with a **copy** of an Oodle save and a mixed, framed save:

    python tests/test_bridge.py --oodle-save PATH_TO_OODLE_COPY --mixed-save PATH_TO_MIXED_COPY

The fixture saves remain unchanged. Output and guest staging are written under `test-results/`.
No actual game is launched. The fixture extracts the actual embedded C# and restricts its listener to
IPv4 loopback. It fails if the listener cannot be identified. It supplies
test-only names, versions and a test process for the running-game guard.
RemoteSigned applies only to the child Windows PowerShell process.
A failed case must contain the expected reason. Process failure or a timeout
alone cannot pass as a valid rejection. Checks include all existing slot bytes,
the single incoming file, version mismatches and malformed data.
The running-guest cases use the fixture's own PowerShell process to exercise that
guard. They verify both peers return ONLINE, no import/autoload/backup is created,
and a gameplay message is forwarded after the skipped save negotiation. Normal
transfers and real transfer/storage failures remain covered by the other cases.

Run the synchronization logic with Lua 5.4 through Lupa in Python 3.

    python -m pip install lupa
    python tests/sync/run.py

Use `--scripts PATH_TO_SCRIPTS --expect BUILD_PREFIX` for a packaged copy.
Each suite gets an isolated directory and a fresh Lua instance. The suites
substitute in-memory Unreal objects. The real-game native import and a
two-player gameplay session require separate game testing.
Never commit personal saves, credentials or runtime logs.

## Sync Test 6 release checks

Use Python 3 and Lua 5.4 through Lupa. From the repository root, the following
commands select the release and run individual regressions or the entire set.

    python tests/sync/run.py --expect 2C2F0FF7
    python tests/sync/run.py --suite startup_chest_spec.lua
    python tests/sync/run.py --suite night_sweep_spec.lua
    python tests/sync/run.py --suite night_recheck_spec.lua
    python tests/sync/run.py --suite profile_spec.lua

On Windows, run the packaging, save storage and read-only checker tests in a
clean checkout. The last command requires PowerShell 7.

    python tests/sync/test_package.py
    python tests/sync/test_package_launcher.py
    python tests/sync/test_guest_slot.py
    python tests/sync/test_readiness.py --engine pwsh.exe

To verify the main archive against the Git index, place the ZIP and its
`.sha256` file in a separate folder, then run these commands with your paths.

    python tools/package.py --out PATH_TO_ARCHIVES --expect 2C2F0FF7 --verify
    python tests/sync/run.py --scripts PATH_TO_EXTRACTED_SCRIPTS --expect 2C2F0FF7

The optional launcher checks also require a locally trusted EXE and its full
SHA-256. See [launcher tests](../docs/sync/launcher.md) and the
[release observations](../docs/sync/test-6.md). The published tests do not
automate Steam, change the player's save or spawn enemies.
