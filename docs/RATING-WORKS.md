# Rating a work: «شفته من زمان», «خلّصت عليه», one sheet (v5, worker R)

## Rules
- **Rating never sets a watched day.** The stars, the note and `fx` write only themselves. «متى شفته؟» is a line of its own: اليوم / من زمان / سنة….
- **Old watch** = seen without a day: `w = 1`, no `wd`, `wo` = `"old"` or `"YYYY"` in the work record (`FavCore/OldWatch.swift`, `tv/data/OldWatch.kt`, same tests). When there is a `wd` it decides and `wo` only says «he knew it before».
  A record with `w` and neither (from before v5) is as it was: «شفته», undated. Nothing is migrated.
- A real watch in a player of an old work gives it its day (it counts today), `wo` stays. «اليوم» chosen by hand clears `wo`. «ما شفته» clears all three.
- **`fx`** = his private mark, more than once, each with its time (`FavCore/Fx.swift`, `tv/data/Fx.kt`, same tests). A store of its own (kv `fx`; TV `files/fx.json`), keyed like `plays`, **not** in the performers' records: so a source refresh, a merge of performers, a work with
  several performers, the change log and the library snapshot never touch it. "When" = ms, or `1` (nobody knows when), or a year. Marked on an old work for the first time: its year or `1`, never now.

## Every place that sets or reads a seen day

| Place | An old watch |
|---|---|
| Card menu «علّمه شفته», swipe, work page, «في مكتبتك», bulk «شفتها» (phone); card menu, work page, item page (TV) | asks اليوم / من زمان / سنة… |
| Rating sheet / dialog | the line «متى شفته؟», also changes an existing day to old and back, «تراجع» gives the day back |
| Players at 90 % (add-ons), 60 % / end (sites) | today; an old work gets this day |
| «خلصته» card after watching | stars and `fx` only: the player has marked it today |
| `WatchLink.addNew` (item that is not in the library) | written into the new record |
| TV edit `{"seen":true}` | today of the edit; TV edit `{"wo":"old"}` old. `{"seen":false}` clears `wo` |
| `siteData.works` | `wo` + `woAt`; play or `at` later than `woAt` has its day, earlier ones have none |
| Join of a site video with a library work (`SiteWorkOutput.Join.old`) | the work becomes old, if it was not seen; a work with a day keeps it |
| Rescue (another page takes the place) | moves along (the record is copied) |
| Source refresh (`mergeWorks`), `safeWorks`, import | kept; a value that is neither `old` nor a year is dropped |
| Merge of performers / of two works | the known day wins; of two `wo` the year, then the earlier |
| Backup, restore | in the record, in `site_data`, kv `fx` (merged as a union) |
| Change log («سجل التغييرات») | «شفته» yes / no as before; the day and `wo` are not logged (the day never was); `fx` never |
| شفتها، «ما شفتها»، counts of the library, performer, studio, lists, achievements «مشاهد», share of seen, TV statistics | **counts** |
| Suggestions, «لك», channel, alerts, evening, taste (`seen`, stars) | **seen**: not suggested as new, its stars teach the taste |
| بانتظار تقييمي | is there, after those with a day |
| Order «آخر ما شفت» and its groups | after the days: years, then «من زمان»; group «من زمان» |
| Month review, recap, monthly goal, calendar / heat map, streaks, weekly challenges, records of days | **does not count** |
| «أول مرة لها» of a month, «اكتشاف السنة» | she is known already («من زمان», or a year before) |
| سنتك قصة, السنة, best of the year, studio years, taste by year watched | **does not count**, also not in the story of 2019 for «شفته 2019» |
| مثل هذا اليوم | not (no day) |
| «كم مرة» / أكثر شي تعيده (`plays`) | not a play; the label says «شفته من زمان» |
| Watch history, «آخر ما شفت», «كمّل», watch time | not written; an entry there that is half way, or was finished by a mark of his hand, is taken out (`OldWatch.closes`); one that ended in a player is a real watch with its day and stays. «أعمالها بالترتيب» goes on past it |
| «أعد المشاهدة» (home rows), last watched per performer | no day, so it says nothing about lately |

## The sheet
One component each: `WorkRateRows` (phone: sheet `WorkRater.open`, work page, both players' cards) and `RateLines` (TV: `RateDialog`, both players' cards). The lines and their order: `RateRow` in FavCore/RateRows.swift and tv ui/menus/RateRows.kt. A new question is one entry there and one `case`.
Every press is saved at once; «تراجع» in the sheet. `SheetHost.present` shows a sheet above anything (long-press menu, full-screen player).

## Privacy of `fx` (R3)
- Nothing of it is shown before the first mark (`used`): no section, filter, number. The question itself is always in the sheet.
- Phone: the page, its numbers, the count of a work and the filter in الأعمال are behind `FxGate` (the app's PIN / Face ID, if he has one) each time they open and after the app was in the background. With a PIN the sheet and the work page don't say how often. The app switcher is covered while they are open, also when the cover is off in the settings (`Privacy.held`).
- Not in: widget, notifications, year story and its picture, `DiagLog` (the route is only «section»), «آخر ما فتحت», the library snapshot, `smart` lists. The backup has it like everything else.
- TV: off until الإعدادات، الخصوصية والقفل، «خلّصت عليه، هنا بعد» (asks the PIN, if there is one). Off = not asked, not shown, not in `feat`, so the phone doesn't send it. Turning it off hides what is there and keeps it on the disk of the app.
- Pictures of CI: invented works and marks only.

# Part 2: what he thinks beside the stars (R4-R12)
All optional, one press each. Lines of the sheet, in order: stars، متى شفته؟، خلّصت عليه؟، يستاهل أعيده؟ ‖ «أكثر» (stays open if he leaves it open): كم يثيرك، وش عجبك؟، من اللي عجبتك فيه؟، [phone, sheet: note].

One store on both devices, `takes` (FavCore/Takes.swift = tv data/Takes.kt, same tests): work key → field → [value, stamp], per field the newer stamp wins.

| Field | Meaning | Who uses it |
|---|---|---|
| `redo` "1"/"0" | يستاهل أعيده؟ | yes: shelf «يستاهل تعيدها» in المشاهدة after 45 days unseen, filter in الأعمال. no: never in the shelves of works to watch again |
| `heat` 0.5…5 | كم يثيرك — **private** | order and filter «4 وفوق» of the private page, filter in الأعمال behind the lock |
| `like` | هي، الأداء، القصة، التصوير، up to 3 tags | small plus in the taste |
| `her` | the one he liked, with 2+ performers | small plus for her; her own rating is never touched |
| `hist` | every rating with its time (12) | «لسا على رأيك؟» |
| `keep` | when he was asked; key `ask` = the last question of all | at most one question in 7 days on both devices together |
| `skip` | skipped in «قيّم القديم» | goes to the end of the line |
| `at:<when>` "sec\|key" — **private** | second of the mark `when` and what was playing | «لحظة النهاية»: work page, private page, panel of the players |
| `min:<when>` — **private** | minutes really played in that sitting until then | «كم أخذ منك» in the private page; only from a player |

- «الأقوى عليك»: share of the works he saw that have the mark, pulled to his own share while there is little; at least 3 seen and 2 marks. Only in the private page. It gives the suggestions a small lean; the reason on the screen never says so.
- The lean (`TakeRules.bonus`) is capped: 0.3 a key, 0.4 with «الأقوى عليك». On the TV it counts only while the private mark is on there.
- «لسا على رأيك؟»: rated 6 months ago or more, 4.5+ or 2 and less, one line over الأعمال. Rated before the times were kept: the day he watched it stands for it. Permission: `DoubtAsk.take` (both apps), to be connected to the shared budget `AskCenter.shared.take()` / `Asks.take()`.
- «قيّم القديم»: seen, no stars. Phone: تقييم سريع has two tabs; TV: الأعمال، المزيد، بانتظار تقييمي، «قيّمها وحدة وحدة».
- The words after a video from the add-ons (كيمياء، إثارة، إضاءة…) are in «وش عجبك؟» of the player's card now, and are still written to `wt`.
