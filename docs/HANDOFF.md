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

- 2026-12-17 · Claude · work/home · Home + Library on both apps. iOS: new `App/HomeLibraryKit.swift` (`LivePortrait`: crossfades a performer's photos ~1 s, on-screen only, pauses while scrolling on iOS 18+, with Reduce Motion or in background, preloads the next photo; `HomeSpotlight` «اختيار اليوم» replaces Codex's HomeShortlist). Home: curated block order by relevance, quiet blocks hidden by default only until the owner saves a layout (`home_hidden` absent), work shelves de-duplicated (and never repeat the pick), upcoming as a card shelf, minors filtered from every shelf, hero photo rotates every 4 s. Library: own card with live photos, sort chip (+ reverse), country menu, «امسح» for active filters, faster «لها جديد قادم», saved filter keeps the new fields (optional, old saves decode). TV: `RotatingPortrait` rewritten (two-layer fade, preload, max 18 cycling cards, pause while the grid scrolls via `LocalPortraitPaused`), Library filters (unseen/active) + sort chip saved in `display_options.library_sort` with context subtitles, Home rows by relevance with de-dup, birthdays (14 days, 18+ only), recently added, quick actions fixed (Codex sent invalid works tabs 5/6). Rotating portraits always start from the cover. Sync unchanged: the TV already gets up to 8 photos per performer. Needs CI + device check (TCL scroll smoothness, memory).
