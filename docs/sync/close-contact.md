# Night swarms at contact range

These measurements use two independent game processes with isolated save directories on one Windows PC. Each ran The Last Caretaker 0.11.0.655540 and the same mod. Two instances of the bridge exchanged the world and session data through a loopback relay with 40 ms added each way. Local lab scripts moved the players and created groups in the closed room. They recorded native attractors, health, positions and deaths. They are excluded from the release.

## Who decides what

- The host owns the identity and reference trajectory of each confirmed Night particle. A guest copy may follow that path at a distance. The host can target a peer avatar, which has no collision and cannot take local damage.
- Up close, both games run native movement and attacks. Forcing positions through the player's collision volume can prevent attacks. A guest hit must come from its own engine. The mod sends no damage amount or new health value.
- A guest contact report requires a one-use native damage record and the matching local death. The host verifies the same live particle, its recorded target and the specific peer. Reports for a generic loss, an expired copy or a lone receipt cannot remove a live host particle.
- A guest can step away while the hit is in flight. The exceptional check retains the original report only when the quoted frame still identifies an isolated attacker. It checks the intervening frames, the position history, the guest's acknowledgement and both target lists. A sustained pass across the player's feet needs consecutive supporting positions. After the step, the host must see the target released at a distance and selected again on two close observations. It expires the request on a new move, missing evidence, identity change, nearby rival or timeout. The wait is capped at 2.65 s and release must occur within 1.45 s.
- If a confirmed guest copy disappeared without a valid kill, a surviving host particle can be offered once more under a new ID away from the guest. Missing evidence in a crowded area can leave an unmatched survivor. A new offer does not guarantee creation.

## Release verification on 2C2F0FF7

The guest was closer than the host. We ran three stationary and two moving trials in the same session. In runs 3 and 5 the guest shifted 3.34 m and returned during the attack. The host's target lists assigned all 25 new attackers to the guest and none to the host. Guest health went from 109 to 49. Host health remained at 109.

| Run | Guest movement | Guest HP loss | Guest death reports | Accepted by host | Confirmed absent |
|---|---|---:|---:|---:|---:|
| 1 | Stationary | 12 | 5 | 5 | 5 |
| 2 | Stationary | 11 | 5 | 5 | 5 |
| 3 | Out and back | 12 | 5 | 5 | 5 |
| 4 | Stationary | 11 | 5 | 5 | 5 |
| 5 | Out and back | 14 | 5 | 5 | 5 |

The guest reports refer to enemy deaths. All 25 IDs matched exactly once between the guest event, host acceptance and host absence check. This is a separate run from the eight single attacks described below.

| Scenario | Paired positions | Median | Mean | 95th percentile | Maximum |
|---|---:|---:|---:|---:|---:|
| Stationary guest | 558 | 78.09 cm | 79.56 cm | 143.85 cm | 191.96 cm |
| Moving guest | 580 | 70.14 cm | 77.14 cm | 178.08 cm | 265.85 cm |
| Combined | 1,138 | 75.41 cm | 78.33 cm | 158.36 cm | 265.85 cm |

These samples use the interpolation and stopping rules described below. Using the nearest frame gave a mean of 78.78 cm. The two games can show enemies in different positions even when they agree on the target and the end of an attack.

## Five groups in build F970DDAB

Build `F970DDAB`. In three runs the guest stayed in place. In runs 3 and 5 the guest moved 3.34 m away and back. Five new Night particles started closer to the guest than to the host in each run.

| Run | Host target list for guest | Guest HP loss | Host HP loss | Guest contacts | Accepted by host | Absent on next host check |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 5 | 12 | 0 | 5 | 5 | 5 |
| 2 | 5 | 10 | 0 | 5 | 5 | 5 |
| 3 | 5 | 12 | 0 | 5 | 5 | 5 |
| 4 | 5 | 12 | 0 | 5 | 5 | 5 |
| 5 | 5 | 14 | 0 | 5 | 5 | 5 |

The host's own attractor did not select these 25 attackers. Each of the 25 enemy deaths reported by the guest had a corresponding host readback. An attacker can make several hits. Health loss and death counts measure different events.

| Scenario | Paired positions | Median | Mean | 95th percentile | Maximum |
|---|---:|---:|---:|---:|---:|
| Stationary guest | 587 | 76.84 cm | 88.84 cm | 211.01 cm | 284.55 cm |
| Moving guest | 586 | 76.54 cm | 92.73 cm | 214.07 cm | 328.94 cm |
| Combined | 1,173 | 76.78 cm | 90.79 cm | 213.98 cm | 328.94 cm |

The host position was interpolated at each guest observation between host samples at most 180 ms apart. Pairing ended at the first local death or absence on either side, before a slot could be reused. Matching the nearest host frame instead gave a mean of 91.27 cm. These figures include close native combat and differ from the [distant motion experiment](night-motion.md). They apply to this room, load and delay. Direct internet play and identical animations have not been verified.

## What failed during development

In `155907D0` the fifth trial with an immediate sidestep left a live host attacker. A geometric check alone and a longer timeout alone both failed on the same recording. A later set exposed an additional case where the two orbits had passed the player's feet at different times. In one trial the host offered the survivor again and the guest took further damage. In `3CD89F33` seven successive single-particle trials ended in confirmed absence with no new offer, including two delayed confirmations. Later checks tightened handling of competitors, stale pose updates and damaged target lists.

A private replay against `F970DDAB` used recorded positions and target observations, with simulated engine objects, lifetime and tick timing. Five contact cases passed and one unproven loss was rejected. The replay rejected 201 negative variants, 60 additional continuity challenges and five reflected positions. This is a deterministic regression check. The game runs are described separately above.

Two later trials exposed timing problems when the guest moved just after a native hit. One sent a position update before the death report. Another delivered the report first but still left a survivor. The latter cause could not be isolated from the recorded frames alone.

In `2C2F0FF7`, a validated guest event brings the next clean scan forward so its report can precede a later position update. The host also schedules an early check when the corresponding messages arrive. An isolated orbit near the player's feet can support a delayed check only with eight consecutive matching observations over 0.5–1.25 seconds and a close pass across the direction of the reported impact. A matching player, owner, lifetime and pose history are mandatory. A geometric match cannot kill an attacker on its own.

In eight consecutive single-attacker runs on this build the guest stepped 3.34 m away 25–105 ms after the local death event. The guest lost 21 HP in total, the host lost none. All eight reports were accepted exactly once. Each subsequent host scan confirmed absence. None required a new offer. These eight outcomes exercise the full path. They do not establish that every fallback branch ran in the game.

Public test cases use synthetic data. Run `python tests/sync/run.py` with Lua 5.4 through Lupa. See [packet order and close turns](../../tests/sync/night_sweep_spec.lua), [the stepped contact suite](../../tests/sync/night_recheck_spec.lua), [an orbit example](../../tests/sync/step_example_spec.lua), [pose guards](../../tests/sync/ghost_spec.lua) and [survivor handling](../../tests/sync/survivor_spec.lua).
