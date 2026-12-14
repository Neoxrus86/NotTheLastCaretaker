# Rapid transfers between shared chests

A guest can move an item again before the host answers the first request. The local inventory then shows a change that the host may still reject. This matters most when both players want the last few units of a material or a printer is using the same stock.

## How to check a transfer

1. Keep a separate backup of the world. Compare the starting slots on both screens, especially for a newly placed chest.
2. Agree who will take the last stack. Let the printer finish its withdrawal before moving the same material. Keep both chests loaded until the two views agree.
3. When moving items through the backpack, check that the other player sees the source quantity drop before depositing into the second chest. If a reply is late, wait before trying the move again.
4. If the counts differ, stop transferring and crafting from those chests. Reopen the inventory views in the same world. Compare both backpacks and both chests. For each item type, count each shared chest once using the host's view.
5. If a mismatch persists or the log reports `chest4 suspended`, leave the disputed items alone. Keep the last verified backup and record the sequence of actions, the affected slots and the time of the incident. Keep raw logs private. Reconnecting alone cannot establish which transfer the host accepted.

## Checks in two running games

These trials used separate game processes on one PC, copies of the same starting world and native `TransferSlot` calls in a controlled order. The local relay added 40 ms in each direction. We checked the starting slots before each trial. The measurements cover particular development builds, materials and timings. They do not establish a safe waiting time for players.

### Two quick actions

In game version 0.11.0.655540 we delayed traffic in one direction for 0.42–0.61 seconds while preserving the message order and contents.

| Guest action and host timing | Build `43470E7B` | Build `B3430890` |
|---|---|---|
| From a stack of three fabric, the guest took one and then two into separate backpack slots. The host accepted the first request and took the remaining two before the second request arrived. | The chest was empty. The host gained two and the guest gained three, for a total of five. | The host gained two and the guest gained one, for a total of three. |
| The guest repeated the two withdrawals. The host took all three before processing the first request. | Both players gained three, for a total of six. | The host gained three. The guest's two withdrawals were reversed. |
| The guest deposited one and then two from a stack of 12 fabric. The host placed glass in the same destination slot. | The guest had nine left and saw three in the chest. The host saw glass and one fabric, leaving only ten fabric accounted for. | Both saw glass and one fabric in adjacent slots. The guest had 11 left, accounting for all 12. |

The first two rows count only the gains from that stack. The last row counts the guest's original stack and the host's chest contents. In the earlier build the mismatch persisted when checked again more than 25 seconds later.

In the later build we returned the fabric to the first chest after each withdrawal trial. After the deposit trial we disconnected and reconnected both running worlds. The first chest still held three fabric and the second held glass and one fabric. Each backpack held 510 units across all items, down from 511 before the deposits. Both games stayed open throughout the reconnect.

### Three and four quick actions

A second series covered 13 sessions and one additional capture in a continuing session. The first chest started with three fabric, the second was empty and each backpack held 511 units across all items. We checked the other visible backpack slots by item, count, flags and reported payload size. The guest's rapid sequence took 0.60–0.91 seconds from the first move to the last. The host's decision time and the guest's receipt time can differ.

The table counts the change in both backpacks plus the fabric in the host's affected chests. Each row compares a control run with a run after the corresponding fix.

| Guest sequence | Host action | Earlier total | Later distribution of the three fabric |
|---|---|---:|---|
| Took one three times into three backpack slots | Took all three before the first decision | 6 | Host 3, guest 0 |
| Same sequence | Took two after accepting the first withdrawal | 5 | Host 2, guest 1 |
| Took one twice into the same backpack slot, then deposited both in the second chest | Took all three before the first decision | 5 | Host 3, both chests empty |
| Same sequence | Took two after accepting the first withdrawal | 4 | Host 2, second chest 1 |

For the first two rows we reread the source and both backpacks. The second chest had an initial reading and no edit requests. In the last two control runs the guest also saw one fabric in the empty source. Counting that local copy again would overstate the total.

In the continuation of the last corrected run, the guest took the remaining fabric from the second chest 15.67 seconds after the host accepted the deposit. Both views then showed an empty second chest. The host had gained two and the guest one. The first chest was last checked before this extra withdrawal.

Five further runs used two distinct backpack slots. In three runs the guest deposited twice into one destination slot. The destination ended with zero, one or two fabric when the host took three, two or none respectively. In the other two runs the guest used two destination slots. The host accepted the first withdrawal and took the remaining two. Reversing the deposit order moved the accepted fabric from the first destination slot to the second.

All nine corrected runs in this series accounted for the three original units. The four controls accounted for six, five, five and four. These results cover real inventories with scripted moves. Manual input across two remote PCs and recovery after a full game restart remain separate checks.

## How the guest reconciles quick moves

**One public slot.** The guest starts with a local backpack snapshot at most 0.6 seconds old. It compares opposite changes in one shared slot and one private slot, including item type, flags, payload and inventory identity. Successive moves can use different private slots. The snapshot stays on the guest.

The guest tracks at most eight observed moves in a three-second window within one session. A receipt does not extend the window. Series of three or more moves must keep the same direction. Several clicks can fall between two polls, so two changed private slots alone cannot establish the order of the moves.

**Rejected withdrawals and deposits.** The guest can reverse the proven sequence if the first request failed. After a partial acceptance it can reverse only the unpaid remainder. It checks the chest and backpack again before writing. If the host put a first deposit beside an occupied slot, the guest cannot assume where a second deposit belongs.

**Through the backpack.** Both chests need confirmed starting contents. A pending withdrawal delays a matching deposit. For several source slots the guest checks the net decrease for each combination of item, flags and payload. Linking the moves requires intermediate observations and the original backpack layout after the deposit. If a later deposit fails, a proven paid amount can return to its original private slots.

**Two destination slots.** The guest needs to observe both withdrawals into separate private slots and both subsequent deposits. It can hold a positive receipt for up to 0.42 seconds after observing the first deposit and process it on the next poll. A proven partial acceptance allows correction of one unpaid destination slot. A single combined observation, an early receipt or a rejection of both withdrawals can leave too little information for that correction.

## Printer and chest overlap in offline Lua tests

The following checks ran the real guest and host Lua protocol with simulated inventories, time and message delivery. The fixture also runs the printer and chest removal callbacks from the game adapter. The three- and four-chest results below still need confirmation in running games.

### Three chests

The printer took two units from A while the guest moved two from B to C. Starting counts were A6, B3 and C3. If the host accepted the transfer, both sides finished at **A4, B1, C5**. If the host took all three from B before processing the transfer, both sides finished at **A4, B0, C3**. In the second case the host's withdrawal accounts for the other three units.

In the original failure the printer reply was still in transit when B disappeared. In six of 12 checks, C received two units on its own and ended at five after the host had emptied B. The revised guest reserves both sides before either can issue an independent edit. All 12 checks passed across the six chest iteration orders and both ways of losing the source, unload and failed read.

There is also a gap before the first inventory poll. The guest normally polls at intervals of at least 160 ms. An actor can leave the world in between. The removal callback now checks for a matching change while both records still exist. It sends no network request and performs no inventory write. If one side cannot be read, the guest can reserve a possible match but must see both complete changes before sending a transfer. An unchanged unrelated chest can leave without holding up other transfers.

A separate 96-case comparison varied the six iteration orders, which side disappeared, unload or read failure, printer activity and host acceptance or conflict. The earlier behavior produced 36 excesses and 12 losses. With the revised checks, all 96 returned to the expected counts after the original inventories became available again. Additional cases cover a dying actor, a read exception, replacement objects, a different host world and independent backpack moves.

### Four chests

A fourth chest D started with four units and had a pending withdrawal of one or two. A confirmed printer change in A must never let a transfer bypass the unresolved withdrawal in D. In a separate expanded replay we varied all 24 chest orders, both amounts, whether D stayed loaded, four reply patterns, host acceptance or conflict, and whether the printer withdrawal started one poll earlier. The reply patterns delivered A first, delivered D first, dropped the replies or reconnected the same worlds. All **1,536** runs produced one B-to-C request, settled D at three or two units and reached the expected counts without an extra credit. An unloaded D returned before final reconciliation.

### When the guest must wait

The guest checks the original handles, actors, inventory components, host identity, revisions and slot contents before submitting a delayed transfer. A temporary read failure can clear when the same objects become readable. A replacement with identical quantities can still represent a different inventory. A missing side can keep both chests reserved and delay the guest's backpack checkpoint. A changed object, an ambiguous edit or a failed write can suspend reconciliation. A suspended case can still show a disputed item on the guest.

The checks rely on at least one observable change and confirmed starting inventories. Simultaneously missing evidence, arbitrary multi-slot edits, other mods and a crash between native writes remain outside the tested recovery path. The checks do not cover equipment, machine inventories or paint.

## Transfers during startup

The first full scan starts around ten seconds after the game begins ticking. In an earlier build (`F970DDAB`), the guest took two individual units of fabric out of chest A at about 9.2 and 9.5 seconds after profile restoration and put them into two slots of B. The host took two units out of A while replies to the guest were delayed by about 1.18 seconds. Only the deposit in B reached the host. The final count was five units from a starting stack of three. Later starts after the first inventory exchange conserved all three units in separate runs.

In `2C2F0FF7`, a connected guest starts looking for nearby player chests two seconds into warmup when profile restoration is clear. It records up to 32 initial states within 16 m. If a guest move has **never been submitted**, one confirmed withdrawal from one slot can balance one or two matching increases. The guest discards the provisional deposit against the host's unchanged destination before refreshing the source. It verifies the same objects, session, backpack and quantities. Ambiguous evidence can suspend the transfer.

In two running games the guest recorded nine chests, began the early transfer around 9.2 seconds after profile restoration and cancelled it during the first exchange. The host kept two units, one remained in A and B was empty. There was no change to the guest's bag. The guest then moved the remaining unit into B. Later, the host deposited one in B and the guest withdrew another from B about 48 ms apart. The final distribution was one more for each player, one in B and none in A. [Restarting both games](guest-profile.md) preserved that distribution.

A separate run reversed the order of the two early deposits. It again conserved three units and cancelled the unsubmitted guest transfer. Once the inventories agreed, the guest successfully moved the remaining unit from A to B. Another run started after two completed inventory exchanges and delayed replies by 1.19 seconds. This time the host accepted the first guest withdrawal and refused the second. Two units went to the host, one into B and none remained in A or in the guest's bag from this transfer.

### Two people using one slot

We continued the reversed-order run with the last unit in B. Both native games reported a successful withdrawal 17 ms apart. The host denied the competing request. The guest reversed the provisional gain 309 ms after its local action. The only copy was in the host's bag.

Both players then deposited one unit each into the same empty destination slot, again 17 ms apart. Both observed two separate slots with one unit in each. Taking opposite slots 65 ms apart restored every recorded backpack entry and left both chests empty. These tests used ordinary fabric with no unique metadata. Recheck both screens before spending a disputed item.

The startup suite includes 32 cases with opposite reply orders, ordinary transfers and refusal checks. A separate deterministic comparison covered 672 timing variants. None of these can establish what was in a chest before its first readable state. **Wait at least 20 seconds after both games load**, wait for your partner to appear and compare the chest contents before using it.

## Repeatable checks

Run these commands from the repository root with Python and Lupa's Lua 5.4 runtime available.

```text
python tests/sync/run.py --suite startup_chest_spec.lua
python tests/sync/run.py --suite chest_slots_spec.lua
python tests/sync/run.py --suite atomic_pair_spec.lua
python tests/sync/run.py --suite material_races_spec.lua
python tests/sync/run.py
```

The [slot tests](../../tests/sync/chest_slots_spec.lua) cover the backpack and inventory adapter. The [pair tests](../../tests/sync/atomic_pair_spec.lua) include the six three-chest orders, representative fourth-chest cases and checks that unsafe operations stop. The [material tests](../../tests/sync/material_races_spec.lua) cover printer withdrawals. The expanded four-chest replay was a separate development check. See [Moving one stack between two chests](chest-pairs.md) for request, receipt and retry behavior.
