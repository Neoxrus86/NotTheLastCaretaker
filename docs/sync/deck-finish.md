# Finishing a hand carry on the barge

The guest printed a parts box, picked it up by hand and released it. In a two-process trial the bridge carried 165 held samples, 90 loose release samples and 49 samples reporting the final vehicle attachment. The sender's local position stopped changing. The receiver continued to slide and eventually attached elsewhere, about 1.94 m away. An earlier trace on a steep surface also showed a box detaching again after a successful attachment.

We tested a direct correction on this single box in a disposable world. The first native teleport failed. One retry with collision disabled, followed by restoring collision and attaching to the hull, aligned the two copies through a readback a minute later. **The shipped path never authorizes a 1.94 m weld correction.** The manual experiment isolated an engine refusal.

## Guards in the mod

* Only a live hand carry of known loose cargo can finish this way. The final release carries pitch, yaw and roll in the vehicle frame. A snapshot, an expired grip and a plain position update cannot start the procedure.
* Two matching samples must be at least 60 ms apart. The receiver transforms the local pose through the unique barge mesh. Rotations are compared as orientations, including near vertical.
* The loose object must already be within 7 cm of the intended position. It must have physics and collision enabled and cannot carry another actor. The receiver tries a normal teleport first. If it fails and the checks still hold, it can retry once with collision disabled for the call. Collision must be restored before attachment.
* Success requires a readback of the parent actor, mesh, persistence, position and orientation. The mod never creates a replacement object as part of this operation. Unsupported frames still use the usual carry logic.

## Two actual games

Scripts `AE4E65E1`, two independent game processes, the same isolated save transferred through the native bridges, 40 ms added in each direction on one PC. These were separate drops of the same small box. The barge was afloat, with no sustained underway trial in this test.

In two ordinary guest drops the endpoints differed by about 0.46 and 0.27 cm in hull coordinates. One included a short interruption. Both games attached the box independently. These trials exercise ordinary settling and cannot establish whether the corrective path fired.

To exercise the new receiver path we then asked the game on the sender alone to attach the dropped box early. The test helper used the game's native attachment call after at least 0.32 s of free motion, or 0.70 s for the last trial. The receiving game ran the normal mod and received no test placement instruction.

| Sender | Time to receiver verification | Final separation in the hull frame |
|---|---:|---:|
| Guest | 332 ms | 0.01 cm |
| Host | 215 ms | about 0.014 cm |
| Guest | 222 ms | 0.01 cm |
| Guest, near floor | 212 ms | 0.01 cm |

Distances use readbacks rounded to 0.01 cm. They are observation precision, not a general accuracy bound. The last pair still agreed 22 s later. All four verifications succeeded on the first placement, so the collision retry in this build is covered by an offline fixture and the earlier isolated native experiment. The tests do not cover piled beams, a moving ship at speed, every cargo type or placement through an obstruction. See [the independent ship trial](ship-trial.md) for helm and wave results.

The regression suite includes [deck completion](../../tests/sync/deck_finish_spec.lua), malformed releases, competing actors and failed native calls. Use matching builds on both computers.
