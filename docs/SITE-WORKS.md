# Watched site videos are works (design)

**Problem.** A site video he watched left three traces (a `seen` mark, a play, a history entry), but no *work*: «الأعمال», her page, the statistics, the taste and the
rating all read `WorkGroup`s, and those are built only from the records of the performers.

**Where they live: `siteData`, two new maps.** Not a new kv and not the performers' records.
- `siteData` already is one stamped store on both devices, merged per key, synced with «what each TV lacks», in the backup of the phone. A kv of its own would need all of that again,
  and the TV has to show and change the same things while the phone is away.
- The performers' `works` are the official record: source refreshes, completeness, missing works, repeats and the TV snapshot read them. Nothing here is ever written there, except
  the seen date and the rating of a work that *is* in the library.
- `works["<page>"]` = what the video is (title, picture, length, performers), `at` = last watched, `also` = the same video on other pages, `wk` = the library work it is.
- `rated["<page>"]` = his stars, with their own stamp: rating on the phone and watching on the TV at the same time lose nothing.
- Seen stays where it was: `seen`. Watched = the newest `seen` mark of any of its pages is on, or a play is later than the mark that turned it off.

**From store to work** (`FavCore/SiteWorks.swift`, `tv/.../sites/SiteWorks.kt`; pure, same rules, same tests)
1. Pages that point at each other through `also` are one video; so are two with a performer in common, the same length (1 %) and nearly the same words. Rescue adds the new page to `also`.
2. Gate: a performer without a confirmed adult age, a title that names one, a hint of a minor, or nobody known + a hint of youth → not a work. Hidden → not a work. «مو هي» → without her.
   Performers are looked up again on every build: added later, she gets her videos; deleted (an id nobody knows any more has no confirmed age), they are hidden on both devices until
   she is back. Merged records: the id moves to the one that stays (`moveWho`).
3. It is a library work when `wk` says so, or when a whole title of hers matches (`HitRules.Works`) **and** `HitRules.certain` says yes: no compilation, no other part, about the same length, or the studio and three words. A badge may be wrong, a date and stars on his record may not; an unsure video stays a work of its own. Then there is no second work: the library work gets the
   date and the stars once (it keeps its own if it has them), `wk` + `wkAt` remember it
   (`wkAt` is never before the newest thing the video gave, so a TV clock that runs ahead can't write twice; after a restored backup it is forgotten and given again). A later rating or play of the video passes on again. An official record that comes in months later joins by itself.
4. Else: a `WorkGroup` / `Work` with key `site:<page>`, without a release date (the site doesn't know it) and without a studio.
- A rating without a watch is a work too («الأعلى تقييمًا»), until he removes the seen mark: then it leaves the lists, and the stars wait in `rated`.

**In the apps.** `AppModel.works` / `Graph.library.snapshot` stay official: matching, sources, search in sites, sync, suggestions read them and must not see site works.
`AppModel.allWorks` / `SiteWorks.full` = official + site works, for everything about *him* (seen, rated, statistics). A new screen is right by default and opts in.
The build runs in the background after a change of the marks, plays or library. An edit of a site work shows at once and is rebuilt behind it.

**Import.** `SiteData.harvest`: every page that is seen, played to 60 % or finished in the history and has a title somewhere gets its record with the time of that watch, stamp `ts: 1`, so any
real entry wins and a second run finds nothing to do. It runs after every change, so what an old TV reports (marks and plays only) becomes works too.

**Sizes.** 5000 `works` and 5000 `rated` (newest stay), about 300 bytes each; a peer gets only what changed.
