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

- 2026-12-17 · Claude · work/data · «مراجعة البيانات» (Tools + link in «اكتمال مكتبتك»): photos checked against her own StashDB/TPDB records (photoSrc/photoCheck), wrong linked records, shared photos, on-device face odd-ones; identity review (auto-added from suggestions, no-source, name clash) — never auto-deletes; career from provider (`career`) + manual override (`careerManual`) that beats work dates; weekly in-app + BG pass, «صلّح الكل» for safe fixes only (never the primary or an owner-linked record), undo. New optional performer fields only. TV: `careerSrc`/`flags` (optional, SYNC.md), status chip source, read-only counts in Stats. Fixed StashDB `$d:Date!` in recPoolFull. Files: FavCore DataReview.swift (+tests), Content/Library/Sources.swift, App DataReview/DataHealth/EditPerformerView/FacesView/LibraryTools/TVSync/Privacy/FavoritesApp/AppSections, tv Models/StatsScreen/PerformerScreen (+ReviewCountsTest). Status: syntax-checked, CI not run.
