# Barge fabricator and shared material accounting

Each player can start a real job on their own machine. The peer sees activity on the matching machine. The remote effect must not queue another recipe, spend the peer's private supplies or produce a second output. The jobs are still local. Starting two jobs nearly simultaneously can produce two items. This is not a shared queue.

## Protecting shared materials

The guest follows the fabricator's live inventory list. Only registered, matching public chests in the current world qualify. Queue and cancel callbacks read the same inventory before and after the native call. An unchanged readback can release that call's temporary conflict guard. A missed callback, nested invocation or identity change keeps the conservative guard. These callbacks never write the bag. The normal revision protocol carries the changes to the host.

The guard matters when the game consumes a recipe containing materials from both private and public sources. An opposite quantity in the private bag alone cannot prove a normal withdrawal. The mod suspends ambiguous exchanges. It does not attempt to reverse crafting or fabricate compensation. Avoid concurrent orders that need the last units of a material.

## Two running games

These trials used two independent processes on one computer with a 40 ms delay in each direction between bridges, no manual inventory editing during the measurements and a separate test world. Counts below are read from game components. The reference recipe was one Logic Chip. The host started with 44 iron and 9 glass in the bag. The guest had 44 iron and 8 glass. The table follows one run of `96A7DBC5`.

| Point in the run | Shared aluminium / silicon on both PCs | Host iron / glass | Guest iron / glass | Loose chips on each PC |
|---|---|---|---|---|
| Start | 29 / 22 | 44 / 9 | 44 / 8 | 0 |
| Guest prints a chip | 27 / 20 | 44 / 9 | 43 / 7 | 1 |
| Guest prints a long iron beam | 27 / 20 | 44 / 9 | 41 / 7 | 1 |
| Both request a chip 20 ms apart | 23 / 16 | 43 / 8 | 40 / 6 | 3 |
| Guest pauses a new job | 21 / 14 | 43 / 8 | 39 / 5 | 3 |
| Guest cancels the job | 23 / 16 | 43 / 8 | 40 / 6 | 3 |

The guest also spent one copper on the beam. Two separate orders in `D4750FC3` were logged in the same millisecond. Both games went from 29 / 22 to 25 / 18 and showed two loose chips.

## Position and pickup

The game can weld an output to the machine, a neighbouring box, another output or the hull. A machine-relative observation requires the same network-created item, persistent identities, a single unmodified asset and an identifiable barge fabricator. The host reports a stable pose. The guest checks the world, current attachment, nearby players, active hands, item identity and motion before attempting a local fix. A failed native move gets a checked recovery attempt. Failure to restore an attachment is possible. A live pickup can unlock a verified printed child without lifting the machine.

In the first run both games placed the initial chip and beam within 0.01 cm of each other in the machine frame after settling. Both saw the guest lift the beam. The guest then lifted the top box while the two games had chosen different supporting boxes. The host detached the correct child. Its final position after dropping differed by about 7 cm. This led to checking a completed grip on both ends before making a new adjustment. An old automatic pose is insufficient.

In the second run a beam welded to the hull on the host and to the printer on the guest. Their centres were about 0.3 cm apart. The attempted adjustment failed and restored the previous mount. Near vertical, Euler yaw and roll each differed by over 7 degrees while the physical directions were almost equal. The regression compares quaternions for that case. A separate test recorded one box that settled on the guest's deck but slid 194 cm on the host. The native move initially reported failure at the deck surface. A controlled laboratory retry with collision briefly disabled, restored before attachment, put the host box at the measured guest transform. This manual experiment alone does not establish automatic recovery.

## Pause, resume and move the output

In a two-game trial on `F970DDAB` the guest paused a beam job for about seven seconds, then resumed it. The guest's iron fell from 44 to 42 and copper from 34 to 33. The host's corresponding quantities stayed unchanged. Both games produced one beam. The guest logged 17 running updates, nine paused updates and one completion. These events do not establish identical rendered animations.

After a pickup and drop across the tray the part had stopped on the guest but kept sliding on the host. The gap grew from 6.43 cm to 161.91 cm, with 49.49° of angular difference. This exceeded the 70 cm limit for direct correction after a grip. The guest lifted the part again and put it on a clear section of the hull. Both transforms matched to the recorded precision within four seconds. In a separate retry the two games chose different supporting actors but measured only 0.21 cm and 2.33° apart.

For a stuck output, let one player lift it and move it clear of the printer. Wait for it to stop on both screens before proceeding. Avoid having both players manipulate the same output.

These figures describe particular jobs and placements. They do not guarantee a free output tray, perfect stacking, identical animations, or that every asset and every machine is supported.
