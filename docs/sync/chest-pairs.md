# Moving one stack between two chests

Two players may open a supported chest at the same time. The host owns revisions and receipts. Each player keeps a private bag. A bag edit and the contents of a shared chest are different operations. The peer never receives the full bag.

## Why a pair needs one reply

An earlier test removed two units from one shared chest and credited them to a second while the host was emptying the first. A printer also used a third inventory in the same interval. Treating the changes as two independent edits let the host reject the withdrawal but accept the deposit. The resulting excess was two units. The offline replay in `tests/sync/atomic_pair_spec.lua` now leaves zero excess.

A candidate must match exactly one source slot and one destination slot in the same guest poll. Asset path, flags, payload, quantity, public identity and host instance must all agree. Pending, ambiguous, multi-slot and recipe edits are ineligible. Separate edits outside this narrow case still use the ordinary reconciliation path. The recognizer cannot prove the player's intent.

- The guest sends both revisions, slot numbers, amount, sequence and session in a single `c T` request. The host derives the item from its own chest.
- The host validates both sources and existing quantities, debits first, verifies both inventories, then credits the destination. A receipt for the pair covers both keys. The guest accepts only a matching `c R` reply.
- On a clean denial the guest reverses only the two exact local changes and asks for fresh contents. On uncertain writes, failed reads or an intervening edit the mod can suspend reconciliation. It does not reconstruct a bag or overwrite arbitrary intervening edits.
- A reconnect between the two still-running worlds reuses the transfer sequence. The host can return the stored result without spending again. A new host world or a game restart is a different boundary.

These are guarded sequential engine calls. The game offers no crash-safe transaction spanning two inventories. A power failure, another mod or a continual read failure between writes may require returning to a known good save. If a chest stops responding, stop transfers and check both views before saving.

## Two-process verification

Build `4CE5E3CD` ran in two separate game processes on one Windows PC. The native bridges used a local relay with 40 ms added in each direction. The isolated copy of the world contained two small player boxes on the barge. Box A held three fabric in slot 0. B was empty. Each bag contained 511 units by sum of item counts. Native `TransferSlot` moved one fabric directly between inventories. A separate native `ChangeSlot` changed the host's slot without consuming any fabric.

| Trial | What happened | Final state on both sides |
|---|---|---|
| One transfer and its return | The host accepted both requests | A2 + B1, then A3 + B0 |
| Intervening host edit | The host shifted all three units to slot 1 about 53 ms before the guest transferred one from the old slot. The host rejected the stale pair. | A3 in slot 1, B0. Moving it back restored the start. |
| Replies delayed twice | Two pauses of about 3.82 s produced three copies of each request. Only the first copy changed the host inventories. | A2 + B1, then A3 + B0 |
| Two lost replies | The host committed, but the old connection closed with the reply still queued. Both games continued. A fresh connection returned the original receipt. | A2 + B1, then A3 + B0 |
| Two lost requests | The guest edited its copy, then its outgoing connection closed before the request reached the host. The host applied it once on the next connection. | A2 + B1, then A3 + B0 |

For each interruption we compared the sender's byte stream with the prefix actually received by the other side. The missing tail contained the relevant request or reply. We checked both inventory components and the protocol after each reconnect. All final states contained three fabric in total. Both bags remained at 511 units. These checks cover two boxes and one stackable material, without two human-operated UI windows or an internet connection.

## A second click between the receipt and the next snapshot

In the offline replay the first transfer had succeeded. The guest started a second before both chests received their next snapshots. While one chest was awaiting a reply the matcher skipped it. Two independent edits went out and a concurrent host withdrawal left six units from a starting total of four. This could also happen after a reconnect. A chest waiting for a refresh can now participate using its unchanged acknowledged base, provided its world and load state still match. The host checks both original revisions. The paired test matrix went from 42 to 56 passes out of 56.

We reproduced the timing in two games with `467B1FD7`. After the first positive receipt we observed both guest queries and held host output for about half a second. Before the responses reached the guest a second native transfer moved one more unit from A to B.

* With no intervening change the host accepted both moves. Both games read A1 + B2.
* In two more trials the host moved the remaining two units from slot 0 to slot 1 in A before the guest's second transfer. The host rejected the second pair as a unit. Both games read A2 in slot 1 and B1 in slot 0. No separate edit was sent for either chest.
* Each time we returned to A3 + B0 with further native actions. Both bags stayed at 511. The first diagnostic helper did not recognize the new combination of slots. We checked the individual slots and used an updated observer in the repeat.

These trials concern actions **after** a receipt. Changes made while that receipt is still in flight require separate validation.

## Вторая операция и только что поставленный ящик

Проверка сборки `DA0EADF2` в двух запущенных экземплярах игры на одном компьютере. У каждого свой каталог и рюкзак с 511 единицами. В исходном ящике три единицы ткани, второй пуст. Транспорт работает через локальный сетевой мост с добавленными 40 мс на направление.

- Гость перенёс по одной единице дважды. Ответ хоста на первую операцию задержали до второго действия. Обе операции подтвердились по отдельности. У обоих игроков остались одна единица в первом и две во втором.
- В другом прогоне между запросами хост переставил остаток в соседнюю ячейку. Второй перенос был отклонён. Один предмет остался во втором ящике, два в новой ячейке первого. Такой же итог получился при задержке снимка уже после первого ответа.
- Гость создал небольшой ящик на палубе. Через 0,20 с после создания положил туда две единицы из первого ящика. У каждого появился один новый объект, прошла одна парная операция. Повторное чтение показало по две единицы в новом ящике и по одной в исходном. В другом прогоне при одновременной перестановке хостом исходного стека обе копии вернулись к трём единицам в соседней ячейке и пустому новому ящику.
- Связь остановили через 0,38 с после отправки локальной команды создания. Гость уже перенёс две единицы, хост ещё не получил даже описание объекта. После соединения с тем же открытым миром примерно через 10 с хост принял одно описание и один перенос. На обеих сторонах остались 1, 0 и 2 единицы в трёх ящиках. Между запусками моста обе игры продолжали работать. Вспомогательная проверка прервала отслеживание при смене соединения. Количество проверено отдельным чтением обоих миров и сообщений после восстановления.

В опыте с постройкой создавался игровой объект штатной функцией `SpawnRuntimeActorFromClass`, предметы переносились через `TransferSlot`. Рецепт и расход материалов при строительстве здесь не проверялись. В одном из прогонов у скользящего по палубе ящика после закрепления разница координат составляла 1,84 м при одинаковом содержимом. После обрыва связи фиксировали расхождение более 4 м. Совпадение содержимого ящика не гарантирует одинаковую физику.

Для публикации гостевой постройки мод ждёт подтверждённый номер загруженного мира хоста и проверяет первоначальную пустоту хранилища. Подтверждение сравнивается с исходным объектом и его компонентом. Неизвестное начальное содержимое, смена мира, подмена хранилища или истечение 75 с останавливают предложение. Не продолжайте обмен с таким ящиком до сверки. Обычный перенос через личный рюкзак, несколько разных слотов за раз, вмешательство третьего ящика до ответа и удаление во время обмена остаются за пределами гарантии. При неоднозначности мод может заблокировать обмен и запись контрольной точки профиля.

Повторяемые тесты находятся в [atomic_pair_spec.lua](../../tests/sync/atomic_pair_spec.lua), [build_resume_spec.lua](../../tests/sync/build_resume_spec.lua), [saved_chest_spec.lua](../../tests/sync/saved_chest_spec.lua) и [saved_item_spec.lua](../../tests/sync/saved_item_spec.lua). Они воспроизводят порядок сообщений и проверки сохранённых идентификаторов через Lua с заменой функций движка.
