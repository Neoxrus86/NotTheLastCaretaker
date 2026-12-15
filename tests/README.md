# Save-transfer checks

Run the Lua import cases with Lua 5.4:

    lua tests/test_import.lua mod/ue4ss/Mods/LastCaretakerCoop/Scripts/save_import.lua

On Windows with Windows PowerShell and Python 3, run the ten loopback cases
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
The running-guest cases use a fixture process. An existing game with no
matching session must refuse the import, including when all slots are full.
The wider launcher check below covers a reconnect of the same live pair.
It also checks a new AutoSave_0 transfer and rejects a stale game.

Run the synchronization logic with Lua 5.4 through Lupa in Python 3.

    python -m pip install lupa
    python tests/sync/run.py

Use `--scripts PATH_TO_SCRIPTS --expect BUILD_PREFIX` for a packaged copy.
Each suite gets an isolated directory and a fresh Lua instance. The suites
substitute in-memory Unreal objects. The real-game native import and a
two-player gameplay session require separate game testing.
Never commit personal saves, credentials or runtime logs.

## Local diagnostics

Run from the repository root. The report uses the Python standard library.
The collector probe also needs the Windows .NET Framework toolchain.

    python -m unittest discover -s tests/sync -p "test_diag7_*.py"
    python tests/sync/test_diag7_collector.py
    python tools/analyze_diagnostics.py --help

The report tests cover malformed and truncated records, independent local
clocks, reconnections, ambiguous objects, missing confirmations and event
limits. The collector probe uses synthetic files and exercises the actual
launcher sources. Keep real journals and saves out of Git.

## Sync Test 7 candidate checks

Use Python 3 and Lua 5.4 through Lupa. From the repository root, the following
commands select the release and run individual regressions or the entire set.

    python tests/sync/run.py --expect DEC1DA35
    python tests/sync/run.py --suite startup_chest_spec.lua
    python tests/sync/run.py --suite cargo7_spec.lua
    python tests/sync/run.py --suite night_sparse_spec.lua
    python tests/sync/run.py --suite experience_spec.lua
    python tests/sync/run.py --suite night_recheck_spec.lua
    python tests/sync/run.py --suite profile_spec.lua
    python tests/sync/run.py --suite diag7_perf_spec.lua
    python tests/sync/run.py --suite cargo7_parent_gap_spec.lua
    python tests/sync/run.py --suite water_late_spec.lua
    python tests/sync/run.py --suite night_frame_spec.lua
    python tests/sync/run.py --suite night_frame_budget_spec.lua
    python tests/sync/run.py --suite rotation_reads_spec.lua
    python tests/sync/run.py --suite diag7_stages_spec.lua
    python tests/sync/run.py --suite world_session_spec.lua
    python tests/sync/test_diag7_minute.py
    python tests/sync/test_diag7_rounds.py
    python tests/sync/test_diag7_rounds_extra.py
    python tests/sync/test_diag7_checkpoint_rows.py
    python tests/sync/test_diag7_stages.py
    python tests/sync/test_diag7_perf.py

On Windows, run the packaging, save storage and read-only checker tests in a
clean checkout. The loopback test covers Windows PowerShell 5.1 and PowerShell 7.
Run the readiness fixtures with an engine that permits local scripts. This
machine completed those fixtures on PowerShell 7. Windows PowerShell 5.1
blocked Check-Coop.ps1 under its existing policy, which was left in place.

    python tests/sync/test_package.py
    python tests/sync/test_package_launcher.py
    python -I -B -X utf8 tests/sync/test_package_diagnostics.py
    python tests/sync/test_guest_slot.py
    python tests/sync/test_guest_slot.py --engine pwsh.exe
    python tests/sync/test_host_path.py
    python tests/sync/test_save_exit.py
    python tests/sync/test_launcher.py
    python tests/sync/loopback_smoke.py --loopback-test --wide --pwsh PATH_TO_PWSH_EXE --work EXISTING_PRIVATE_FOLDER
    python tests/sync/test_readiness.py --engine pwsh.exe
    python tests/sync/test_analyze_match.py
    python tests/sync/test_diag7_minute.py
    python tests/sync/test_diag7_hull_window.py
    python tests/sync/test_diag7_join.py
    python tests/sync/test_diag7_night_outcomes.py

To verify the main archive against the Git index, place the ZIP and its
`.sha256` file in a separate folder, then run these commands with your paths.

    python tools/package.py --out PATH_TO_ARCHIVES --expect DEC1DA35 --verify
    python tests/sync/run.py --scripts PATH_TO_EXTRACTED_SCRIPTS --expect DEC1DA35

To produce the single file for both players, use the approved launcher executable
and its full SHA-256. The packager rebuilds both inner ZIPs in memory from the
staged mod files and the supplied executable. It does not gather files from
the output folder. Repeat the command with `--verify` to compare the ZIP and
its checksum without writing.

    python tools/package_launcher.py --share --exe PATH_TO_EXE --sha256 EXE_SHA256 --expect DEC1DA35 --out PATH_TO_ARCHIVES

The wider check starts two hidden WPF windows and two loopback-only
bridge processes. Its Lua fixture uses a separate temporary home for each
player. The simulated game resolves only its synthetic save names with
Windows paths. Lua file reads still use the local runtime. To exercise
a non-ASCII profile, choose a private work folder whose name can be
represented exactly by the active Windows code page.

The stale-game case waits for the refusal and the following offline event,
then checks the final session file after the child exits. Only a transient
file sharing conflict allows a short retry. A wrong session or a missing
file fails immediately. A successful result does not cover real game
physics, public routing or separate PCs.

The [portable diagnostics test](sync/test_package_diagnostics.py) checks
the ZIP contents and deterministic output, compares the command with the
source scripts and exercises missing files and local names in Cyrillic.
See the [standalone report instructions](../docs/sync/diagnostics/portable-ru.md)
for reproducible builds.

Use a locally trusted build and its full SHA-256 to test the shipping EXE.

    python tests/sync/test_launcher.py --exe PATH_TO_EXE --sha256 EXE_SHA256
    python tests/sync/window_smoke.py --exe PATH_TO_EXE --sha256 EXE_SHA256

See [launcher tests](../docs/sync/launcher.md) and the
[release observations](../docs/sync/test-7.md). The published tests do not
automate Steam, change the player's save or spawn enemies.
