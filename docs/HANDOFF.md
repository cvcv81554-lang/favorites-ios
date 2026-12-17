# Handoff log

Every AI assistant appends a dated entry when it finishes something (newest at the bottom). Keep entries short.
Format: date · who · branch/PR · what changed · files · status / what's left.

---

- 2026-12-11 · Claude · main · TV app «المفضلة TV» 1.0 (pairing, sync, library, watch, player) + iPhone «ربط التلفزيون» (3.0.126). Reviewed (design, code, sync) and fixed.
- 2026-12-11 · Claude · main · TV v2: rich watch home, player upgrades, clips section, live two-way sync, «شغّل على التلفزيون» / «كمّل على الجوال» on iPhone (3.0.132).
- 2026-12-12 · Claude · main · TV: «من المواقع» (13 sites, web player), site rows per performer, in-app WireGuard VPN (LAN excluded), remote pointer + age-gate handling. TV 1.0.28. Site parsers not verified live — waiting for the owner's report.
- 2026-12-16 · Claude · main · Added `AGENTS.md` (shared brief) and this log for working with ChatGPT/Codex.

- 2026-12-16 · Codex · codex/reliability · AgeGate, TVSync, player and photo retries, local library recovery and checks, saved filter, TV controls and light mode. CI enabled on codex branches. Test both devices before merging. No release.

- 2026-12-17 · Codex · Shipped iOS 3.0.141 and TV 1.0.36 via #1 and #2. Next batch (not released): codex/clip-playback #3 (ClipsController, ReelsView), codex/watch-accuracy #4 (catalogs, sites, identity and career checks), codex/discovery-news #5 (source fallback, synced suggestions, personal news), codex/library-home (Home, Library and Works on both platforms). Check all four together and verify on TCL, including rapid clip switching and visible photo rotation. Real source results need device testing.

- 2026-12-17 · Codex · Integrated #3–6. codex/source-polish adds opt-in website title matching (WatchViews, WatchMatch), TV site diagnostics, Works sorting, TPDB profile checks for missing birthdays, retirement and news identity checks and TV news retention. Check Actions before release. Verify provider availability, real profile matches and rapid switching on TCL on device. No automatic edits to old photos.

- 2026-12-17 · Codex · codex/fit-discovery follows #8. Fit clips with TV overscan margin, preload library frames and fade only after success, ignore invalid career years and weigh recent activity, remove implicit discovery cutoff, de-duplicate candidates, notify TV after scoring. Also keep Works ordering, home selection and feed retry improvements. Device validation pending for external feeds, portrait rotation and TCL.

## 2026-12-17 — Claude (discover agent): «اكتشف» rebuilt on both apps (branch work/discover)
- FavCore: explicit taste model `buildTasteModel` (Recommend.swift) — per-trait weights −1…+1 from high vs low ratings,
  favourites, tiers, rated/seen works (studios, tags), finished vs skipped watches, liked clips; hair/ethnicity/eyes/breasts/
  country/tattoos/height/cup/age-at-scene bands. `discoverRank`/`discoverScore` score candidates with Gulf Arabic reasons
  («لأنك تحب…»، «اشتغلت مع…»، «تشبه…») and warnings; `discoverYoung` = full date + 18–21 only. New `StashDB.swift`:
  taste lanes for `queryPerformers` (hair/ethnicity/breast, liked studios via `studio_id`, 18–21 via literal `birthdate`,
  popular), page cursors, scene tag/studio summaries. Tests: `DiscoverTasteTests`.
- iOS: DiscoverView rewritten (ذوقك card, clear key/error/loading states + skeleton, «مقترحات لك», «من 18 إلى 21»,
  «اشتغلن مع مفضلاتك», «يشبهن مفضلاتك», paged «الكل» lists, add / لبعدين / مو ذوقي). Derived uses the new model. 12 h cache.
- Sync: suggestions carry reasons/match/facts; `taste` summary; `stashdbKey`/`tpdbKey` in /v1/state; TV edit kind
  `suggestion` (tv/SYNC.md «Discover»). TV: `discover/` package (keys, logic, StashDB photos, dialog, taste card).
- Note for the Sources.swift owner: `recPoolFull`'s 18–21 query declares `$d:String!` for a `Date!` field — StashDB
  rejects it, so it always falls back. The new lanes use a literal date instead.
- Unverified live: StashDB/TPDB queries (sandbox can't reach them), CI compile pending.
