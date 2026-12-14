# Night movement after a new guest binding

Two separate game processes on the same machine recorded a host and a guest. The two final groups contained 41 and 37 Night particles. These measurements cover the newly replicated groups. They do not establish how enemies already in the save behave during loading, or how tracking performs over the internet.

## What the mod verified

Each group had one distinct guest binding per host identity. The guest created replicas after late offers (`j M`). The offers alone do not establish when the host particles first spawned. A reused local slot can identify an entirely different particle later in the same run. All 41 and all 37 had a corresponding host death message and a subsequent guest removal acknowledgement for the same binding. The first empty guest samples followed the first empty host samples by 340 and 327 ms. Accounting for sampling intervals, the transitions could have been 172–433 and 160–504 ms apart.

For an established link, the mod measures the distance from the local particle before correction to its latest received host position. That position may be old. This is the only distance statistic here backed directly by the mod's identity checks. It includes the period when the group was still growing. The means below weight each reporting interval by its sample count and inherit rounding to 0.1 cm.

| Group | Comparisons | Mean | Within 50 cm | Maximum | Near mean | Far mean |
|---|---:|---:|---:|---:|---:|---:|
| 41 | 26,628 | 24.5 cm | 95.1% | 389.8 cm | 18.3 cm | 29.1 cm |
| 37 | 27,414 | 24.9 cm | 95.1% | 369.4 cm | 17.5 cm | 30.7 cm |

The mod counts a comparison as near if either particle position is less than 10 m from either player in the guest's view.

## How closely the recorded paths agree

The position recorder stores a local particle key and coordinates. It never records which network identity owns that key. We inferred a single one-to-one mapping between whole tracks using the first third of the overlapping guest samples. We kept it fixed for the remaining samples. A separate fit on that remaining interval picked the same 41 of 41 and 37 of 37 pairs. This supports the inference, but exact per-particle identity would require a trace linking both local keys to the same network identity and generation.

| Group | Shared stable interval | Held-out comparisons | Median | Mean | 95th percentile | Within 50 cm | Maximum |
|---|---:|---:|---:|---:|---:|---:|---:|
| 41 | 8.20 s | 1,394 | 10.5 cm | 12.5 cm | 25.7 cm | 99.4% | 222.2 cm |
| 37 | 81.49 s | 12,950 | 10.6 cm | 14.1 cm | 32.9 cm | 98.1% | 361.2 cm |

These values use matching wall-clock times. The 41-particle recording only captured the last few seconds of the full group. Rare errors above 2 m occurred in both recordings. Individual observations overlap in time and should not be treated as independent trials.

Reassigning all pairs separately at every frame gave almost the same mean distances. That set comparison changed 6 of 1,394 and 82 of 12,950 assignments. It permits tracks to exchange partners and can hide an individual outlier.

| Guest delay applied | 41 mean | 37 mean |
|---|---:|---:|
| −100 ms | 32.8 cm | 33.2 cm |
| 0 ms | 12.5 cm | 14.1 cm |
| Delay chosen on the first third | 12.6 cm at +20 ms | 14.1 cm at 0 ms |
| +100 ms | 28.1 cm | 27.4 cm |

A positive delay compares a guest observation to an earlier host position. The fitted delays did not improve the held-out mean. Sampling was typically about 170 ms apart, so sub-frame estimates should not be interpreted as measured network latency.

| Group | Distance band | Comparisons | Median distance | 95th percentile | Median direction error | 95th percentile direction error |
|---|---|---:|---:|---:|---:|---:|
| 41 | Near | 638 | 12.0 cm | 28.8 cm | 3.9° | 13.6° |
| 41 | Far | 756 | 9.5 cm | 20.4 cm | 2.3° | 7.7° |
| 37 | Near | 5,480 | 12.4 cm | 39.1 cm | 3.9° | 14.9° |
| 37 | Far | 7,470 | 9.4 cm | 26.4 cm | 2.9° | 11.7° |

Here the distance band uses the interpolated host position at the original guest timestamp and a 10 m radius around either recorded player. It stays fixed across all tested offsets. Direction compares displacement vectors ending at the first sample at least 0.5 s later. Both particles must have moved at least 50 cm. Near and far direction statistics require both endpoints to be in that band. Across all qualifying windows the median angular differences were 2.7° and 3.1°.

## Repeat the measurement

Use Python 3.11 or later with NumPy. Each local input folder needs paired UE4SS captures named `H.log` and `C.log` plus the corresponding outgoing packet tables `H.tsv` and `C.tsv`. These recordings used the laboratory's `cohort6` and 28-field `endo6` observations on the same wall clock. Keep raw recordings private. The script prints aggregates and does not modify the recordings.

```sh
python -B tools/night_trajectories.py first_recording second_recording
```

With no folders, the script checks the assignment solver against exhaustive permutations and verifies recovery of known synthetic delays. The recorded runs use the following procedure.

1. Check guest `R bound` and `R removed` pairs by epoch, host identity and birth sequence, plus host `D` by epoch and identity. Use one encounter per input folder. The script expects all bound Night particles to belong to the terminal group.
2. Select the final uninterrupted run of identical local key sets before each group disappears. Earlier groups with the same count can contain a mixture of old and new particles. Reject missing coordinates, duplicate keys, different counts and sampling gaps over 350 ms.
3. Use guest observations with full host coverage for every candidate delay. Linearly interpolate host positions between adjacent samples. Search from −250 to +250 ms in 10 ms steps. For each delay, minimize mean Euclidean distance over the calibration frames with one Hungarian assignment of host to guest tracks.
4. Score the remaining frames with that single assignment, using zero delay, the calibrated delay and fixed ±100 ms controls. Fit a separate permutation over the held-out data only to report mapping agreement. Calculate a per-frame minimum assignment separately as a set comparison.

The analysis assumes stable local keys while the full group is present. A silent same-key replacement between samples would escape that check. For a direct identity audit, collect each side's session-scoped network ID beside its sampled position while the same local generation is verified. Avoid recording engine addresses, account details or connection information.
