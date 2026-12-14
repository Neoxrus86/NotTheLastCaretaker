# Ship position, weather and wave timing

Two copies of The Last Caretaker 0.11.0.655540 ran on one Windows computer. A local relay added 40 ms of delay in each direction between the two mod bridges. The ship positions agreed more closely in the `F5E3E670` trial than in `9DBC8304` with either player at the helm. Short interruptions also produced smaller local weather differences. The guest's water clock could still run ahead for several minutes.

## What we measured

The baseline covered one hour and 9,991 paired readings. The second trial covered 608 seconds and 3,521 pairs. Each trial included one successful throttle run per driver. The runs differed in speed, duration and sea conditions. These are observations from two local sessions. Internet latency, other ships and long sessions with the newer build need separate testing.

We interpolated the host's engine readings to the guest's timestamps on the same computer. We skipped gaps over three seconds and required gaps of at most 350 ms for water heights. Angles and the 3,600-second water clock wrap at their respective boundaries. Each pair has equal weight despite changes in sampling frequency. The 95th percentile uses the nearest rank. The samples are consecutive readings from the same runs.

## Ship movement

Horizontal separation is the distance between the two ship positions in the horizontal plane. The moving subset includes readings during throttle input when both copies reached 0.5 m/s, using displacement from one second before to one second after each reading. Median speed refers to the driver's copy.

| Build | Driver | Moving pairs | Median speed | Mean separation | 95th percentile | Maximum |
|---|---|---|---|---|---|---|
| 9DBC8304 | Host | 25 | 0.95 m/s | 9.20 cm | 12.04 cm | 12.07 cm |
| F5E3E670 | Host | 18 | 0.78 m/s | 1.01 cm | 2.35 cm | 2.35 cm |
| 9DBC8304 | Guest | 79 | 1.92 m/s | 16.10 cm | 27.32 cm | 28.34 cm |
| F5E3E670 | Guest | 75 | 1.73 m/s | 1.50 cm | 4.74 cm | 5.63 cm |

The newer host run included only 18 moving samples. Its 95th percentile is the largest reading. Restricting the guest runs to driver speeds below 1.4 m/s left 25 and 27 moving pairs. Mean separation was 8.83 and 0.81 cm respectively.

Across the full throttle windows, including slow starts, mean separation fell from 14.85 to 3.32 cm for the host and from 16.75 to 2.02 cm for the guest. Host input lasted 8.37 and 16.74 seconds respectively. Guest input lasted about 16.7 seconds in each trial. An additional 8.38-second host attempt at the pier in the second trial produced only 11 cm of net host displacement. We kept it separate.

From 55 to 85 seconds after the guest released the throttle, mean separation was 20.83 cm across 71 baseline pairs and 4.13 cm across 174 newer pairs. The signed Y difference crossed both +10 and −10 cm in 12 complete cycles in the baseline window and none in the newer window. Smaller motion persisted. During the newer reconnect and the following two seconds, separation peaked at 36.70 cm. The next 20 seconds had a 95th percentile of 9.07 cm.

## Interrupted updates

The tests paused traffic in one direction while both simulations continued. We sampled weather at each ship and water heights at four fixed locations shared by both worlds. The table gives maximum absolute differences during each pause. The last column reports the largest difference at any one of the four points.

| Build | Sender | Pause | Height pairs | Temperature | Wind speed | Water height |
|---|---|---|---|---|---|---|
| 9DBC8304 | Host | 2.924 s | 5 | 6.36 °C | 21.15 km/h | 139.91 cm |
| F5E3E670 | Host | 2.919 s | 17 | 0.18 °C | 0.12 km/h | 2.97 cm |
| 9DBC8304 | Host | 3.860 s | 22 | 4.29 °C | 6.10 km/h | 61.82 cm |
| F5E3E670 | Host | 3.864 s | 22 | 0.15 °C | 0.09 km/h | 1.55 cm |
| F5E3E670 | Guest | 2.724 s | 16 | 0.03 °C | 0.04 km/h | 1.64 cm |

The guest retained the last complete weather field during both newer host pauses. A full disconnect restored local weather. These tests cover brief interruptions and a single reconnect per trial. The results depend on local conditions and sampling density.

## Water clock limits

During the newer moving runs, the guest's water clock led by a median 160 ms with the host driving and 180 ms with the guest driving. The mean absolute differences in world time were 184 and 205 ms. The mean absolute water height differences across the four points were 2.99 and 3.16 cm. One point differed by as much as 11.06 cm during guest control. Matching the recorded heights by water phase reduced both means to about 0.10 cm in offline analysis. Players still experienced the original timing difference.

We separately advanced the host clock by 390 ms on the test rig. The guest had been about 99 ms ahead, leaving it roughly 291 ms behind after the change. The readings show six forward adjustments of about 45 ms each by 26.3 seconds and a further 32 ms by 51.2 seconds. From 52 seconds through the end of the run, 803 paired readings showed a mean absolute water clock difference of 13 ms and a mean height difference of 0.62 cm. This tests catch-up when the guest falls behind. The mod avoids winding level time backwards, so an existing guest lead can persist. The separate world clock used for daylight may correct a large, confirmed error in either direction.

[Subsequent water recovery trials and limitations (Russian)](wave-recovery.md)
