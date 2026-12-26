# Plan v4 (owner, 2026-12-26)
His words: «احتاج منك تعيد ترتيب النسختين القوائم في كل الاقسام احس انه غير مرتب وبنفس الوقت فوضوي عيد ترتيب كل الاقسام وحسنهم» — «ليش الاعمال اللي اشوفها من المواقع ماتجي في الاعمال اللي شفتها ولا اقدر
اقيمها او حتى تكون موجودة في الاحصائيات» — «لمن اروح قسم المشاهدة من المواقع كل ما انزل تحت شوي يرجع يتحدث ويرفعني ثاني حل المشكلة ذي».

| Worker | Branch / worktree | Part |
|---|---|---|
| J | `work/v4-jump` `/home/claude/wt/v4-jump` | lists that move by themselves, both apps; then the home hang under accessibility |
| W | `work/v4-works` `/home/claude/wt/v4-works` | watched site videos are works: seen, rated, counted; both apps, sync |
| MP | `work/v4-menus-ios` `/home/claude/wt/v4-menus-ios` | order of every menu on the iPhone |
| MT | `work/v4-menus-tv` `/home/claude/wt/v4-menus-tv` | order of every menu on the TV |

## Order rules (MP, MT; same names and same order in both apps)
1. One place for each thing. The same thing is not offered twice on one screen. Shortcuts only in: pinned, «آخر ما فتحت», search, home.
2. A list or menu has at most 6 rows before a divider / heading, sorted by how often he needs it: play → keep → rate → about her / it → change → remove (red, last, alone).
3. Rows of chips never mix kinds. Row 1 = where am I (tabs). Row 2 = what do I see here (filter, order: at most 4 controls; the rest inside «فلترة»). Places to go (قناتك، لمحات، لحظاتي، قوائمي، صفوفي…) are not chips among filters: they are one
   quiet shelf «أماكن» or a single «المزيد» button at the end.
4. Names: a noun he would say, two or three words, no brackets, no English when there is a Gulf word, the same thing has the same name everywhere. Old names stay as search words.
5. Every long-press menu, «⋯» menu, player panel, filter sheet and settings page follows the same order in both apps. Write the table in `docs/MENUS.md` (MP writes the phone part, MT the TV part; the shared card menu below is fixed).
6. Nothing disappears: every section, option and setting of today is still reachable; list it in the table (old place → new place). Stored ids and keys stay (section ids, pins, tab ids, block ids, his own order of home blocks and tabs is never changed).
7. A screen opens on its content: titles, tabs and filters together take at most a third of the height.

Card menu (works and site videos), fixed: شغّل، كل المصادر، شغّله على التلفزيون (phone) ‖ أضفه للمشاهدة، علّمه شفته، قيّمه ‖ مثل هذا، ممثلاته، الاستديو / القناة، ذكّرني ‖ لا تقترح لي هذا، مو هي، أخفه.

Main places
- Watch tabs, both: لك، كمّل، من المواقع، للمشاهدة، ممثلاتي، استديوهات، ثنائيات. Then فلترة، الترتيب, and the state switches (ما شفته، جاهز). Places in one shelf: قناتك (TV)، لمحات، لحظاتي، القنوات، قوائمي، صفوفي.
- TV rail: الرئيسية، المشاهدة، المكتبة، الأعمال، اكتشف، المقاطع، الأخبار، الإحصائيات، الإعدادات. TV settings: categories in one column (التلفزيون والجوال، المشاهدة، المواقع، الصوت والصورة، الشكل والرئيسية، الخصوصية والقفل، التطبيق), the chosen one's
  options beside it; at most 7 options each, with one line of explanation only where needed.
- Phone «المزيد»: search, pinned, last opened, then at most 8 rows, each a page of its own with headings: المشاهدة والمقاطع، يومياتك وإحصائياتك، التقييم والألعاب، قوائمك وصورك، التلفزيون، المظهر والتنبيهات، الخصوصية والبيانات، الصيانة. The «أقسام» buttons
  in المكتبة / الأعمال / اكتشف keep only what belongs to that tab, in groups of at most 6. `SectionMap` stays the single source.

## Watched site videos are works (W)
- A site video counts as watched by the same rule as today (60 % really watched, or «شفته», on either device). From then on it is a work everywhere: «ما شفتها» / «شفتها» in الأعمال, her page, يومياتي, أكثر شي تعيده, التقييم, statistics, records, year story, taste, TV
  statistics and works. It can be rated right after watching (the existing after-watching card), from its card menu and its page, on both devices. A small quiet mark says it is from a site; a filter «المصدر: مكتبتك / المواقع» exists in الأعمال.
- If it is the same work as one in the library (existing matching), the library work gets the seen date / rating; no second record. The same video on several sites = one record. A confirmed adult performer is needed as today; a video whose performer is unknown
  is recorded without one and never suggested; anyone unconfirmed or minor = not recorded.
- Everything he watched before this version comes in too, with its true dates (seen marks, plays, history).
- It must not pretend to be official: her «عدد الأعمال», missing works, releases, completeness and source updates don't count it. A source refresh of a performer never deletes it. Removing the seen mark takes it out of the lists, his rating stays until he removes it.
- Backup and sync only grow (`siteWorks` or what fits best; describe in `tv/SYNC.md`, old phone / old TV keep working).
