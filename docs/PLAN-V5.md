# Plan v5 (owner, 2026-12-26: «سويها كلها مع اللي قبلها الا 20» + better rating of works)
Look: `docs/DESIGN-V3.md`. Order of menus: `docs/MENUS.md` (new rows go to their place there, update the table). A list he is in never moves by itself (AGENTS.md rule 9). Everything works by itself, no setting needed first. Phone and TV unless noted.

| Worker | Branch `work/v5-…` | Part |
|---|---|---|
| Q | `play` | 1 3 4 5 17 22 |
| S | `watch` | 2 6 13 14 15 16 18 |
| CP | `clips-ios` | phone: 7 8 9 10 12 19 21 23 24 |
| CT | `clips-tv` | TV: 7 8 9 10 11 12 19 21 23 24 |
| R | `rating` | R1–R3 |

**Q** 1 «شغّله بعده»: card-menu row after شغّل; one queue («التالي») shown and re-ordered in both players and in المشاهدة; the next one starts from the queue before any automatic pick; synced (`/v1/state` `queue`: `{"<key>": {"on","ts","pos","i"|"site page"}}`, newest `ts` wins,
`feat` `queue`), so he adds from the phone while the TV plays. 3 Pictures on the seek bar while dragging (phone; TV has some in sites/Story.kt: check, complete): only from what sites give (sprite / VTT) or frames already loaded, never a second full download. 4 Hold = 2× while
held (phone players: left/right hold; TV: hold ▶ if free), with a small mark. 5 «يبدأ من مكانك المعتاد»: learns per site and per studio how far he skips at the start (≥ 4 times, similar place), starts there, a quiet «من البداية» for 8 s; the existing «تخطي المقدمة»
(`watch_skip`) joins it. 17 «موعد الليلة»: on the phone choose one or more items for tonight; opening the TV shows them first, link prepared; gone after 12 h or when played (`tonight` in `/v1/state`). 22 a clip goes to the TV with a swipe up / menu row and continues there
with the clips after it (`/v1/play` kind `clip`, `feat` `playClip`; contract with CT: `{"kind":"clip","clip":<clip of /v1/clips>,"line":[…≤30]}`; Q writes both ends' protocol, CT the TV screen entry `ClipsScreen` start-with-line).
**S** 2 «على قد وقتك»: 20 / 40 / 60 / 90 min, builds a session that ends near the time from his taste and unseen, playable links first; plays through (uses Q's queue: `PlayQueue.fill(items)`, until merged behind a small interface). 6 closed within 2 min and < 10 %: one small
question at the next pause of the app, not over the video: الجودة / مو ذوقي / بعدين; result → source order, taste, «للمشاهدة»; at most 3 a day, never twice for one item, off after 5 dismissals in a row. 13 better copy: saved / rated / «للمشاهدة» / unfinished site videos below 1080
get checked now and then (site rules of rescue, `HitRules.certain`, same length), replaced with place, stars and marks kept, a quiet line «صار 1080»; one device does it, the other learns it by `also`. 14 «كمّلها لي»: items in «كمّل» untouched for 21 days: one card a week with
كمّله / من البداية / شيله; clears many at once. 15 «كل المصادر» shows a real frame of each copy side by side with quality and size, best first, loaded only when opened (≤ 8, small). 16 «أعمالها بالترتيب»: from her page, first to last by date, remembers the place, next from
the same line; a row in المشاهدة while one is running. 18 «محفوظاتي»: one page for للمشاهدة، القوائم، اللحظات (tabs, one filter); old entries open their tab.
**CP / CT** 7 «العمل كامل» on a clip: performers of the clip + words + picture hash + studio → works of the library, then sites (one search, gate 18+); sure → opens and plays, else the 3 nearest with pictures. 8 one feed: المقاطع = accounts + Stash + «لمحات» of site videos, source
switch on top (الكل / الحسابات / لمحات); the old «لمحات» entry opens that filter; its own store and rules stay. 9 his moments (`moments`) play as 20 s clips in the feed now and then, marked «من لحظاتك». 10 one taste: likes and skips of clips feed the watch taste (small weight)
and ratings of works feed the clip ranking; no double counting. 12 «جلسة»: performer or tag, plays on by itself, hands-free. 19 the same clip from several accounts shown once: picture hash of the thumbnail + length, best quality kept, others under «نسخ». 21 work page: shelf of
clips and trailers of her around the release date (± 45 days) or naming the title. 23 «محفوظاتي» of clips grouped by itself: ممثلة / وسم / مزاج; his own folders stay first. 24 «خلاصة الأسبوع»: Friday, ≤ 5 min of the best clips of his performers he missed; a card in the clips
page (a notification only if his clip notifications are on). CT also 11: vertical clips three beside each other, the focused one with sound and the only decoder besides stills if `Perf` is low; memory first (2 GB, 32 bit). The rule logic of 7 9 10 19 21 23 24 is the same in
both apps: CP writes FavCore + tests first, CT ports it with the same tests.
**R** R1 «شفته من زمان»: rating never sets a watched day. Marking or rating a work he has not marked asks once, small: اليوم / من زمان / سنة… (default from context: the player just played it → اليوم; elsewhere → من زمان is as near as اليوم). Old = seen without a day, optional
year (`wo`: "old" or "YYYY"): counts as شفتها and in totals of all time, not in month, streak, «آخر ما شفت», year story of this year, not as a play; shown «شفته من زمان» / «شفته 2019»; an existing day can be changed to old and back; bulk edit too.
R2 «خلّصت عليه»: his private yes / no with the rating, more than once with a date each (key `fx`, list of ms with removal stamps; union across phone / TV / site works); asked quietly in the after-watching card and rating sheet, one tap; count on the work page; list «خلّصت عليها» with
order (الأكثر، الأحدث، الأقوى), filter in الأعمال, numbers in statistics (count, month, performers, tags, studios, share of seen). Marking it for an old work does not make a new watch day.
R3 privacy of R2: hidden until he uses it once; list and numbers behind the app's lock (Face ID / PIN, if he has one) each time; never in notifications, widgets, shared or exported pictures, logs, the TV unless he turns it on there; in backups like other data. Neutral names in code.
One rating sheet for works (phone) and one dialog (TV): stars → خلّصت عليه → note; saves at once; same from every entry. More questions may follow later: build it as a list of small rows.

## R, part 2 (owner, 2026-12-26 19:45, about the ten rating ideas: «سويها كلها»)
All rows of the one rating sheet are optional, one tap each, never more than: stars, خلّصت عليه، يستاهل أعيده visible; the rest behind «أكثر» (remembers if he keeps it open). TV: the same in the dialog. All private data follows R3.
R4 «لحظة النهاية»: خلّصت عليه pressed in / right after a player keeps the second; it is a private mark (not among the shared moments), jump to it from the work page and the player panel. R5 «الأقوى عليك»: ranking of performers, tags, studios by it (count and share, enough data only),
inside the private page; feeds suggestions quietly with a small weight, the reason text never names it. R6 «يستاهل أعيده؟» yes / no: yes → suggested again after ≥ 45 days unseen, own shelf / filter; no → never in «أعد المشاهدة» suggestions. R7 session «قيّم القديم»: works seen without stars, one after the other:
picture, stars, خلّصت عليه, يستاهل أعيده, التالي / تخطّ; remembers the place; extend the existing quick rating for works, no second one. R8 two marks: the stars stay «التقييم»; a second one «كم يثيرك» (0–5, halves), private; sort and filter by it. R9 «وش عجبك؟»: هي، الأداء، القصة، التصوير، + up to 3 of the work's tags;
feeds taste. R10 «من اللي عجبتك فيه؟» when a work has 2+ performers: one of them; small plus for her in taste and in «الأقوى عليك», her own rating is never changed. R11 «لسا على رأيك؟»: a work rated ≥ 6 months ago and liked or disliked strongly: at most one question a week, from the common question budget (worker S),
keep / change, history of the rating kept. R12 «كم أخذ منك»: minutes really played until خلّصت عليه in that sitting (only when it comes from a player), averages in the private page.
