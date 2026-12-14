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
