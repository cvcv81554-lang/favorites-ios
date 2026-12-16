# Favorites (iOS) — notes for Claude

- Native SwiftUI app (iOS 17+, Swift 5 mode, XcodeGen `project.yml`). Logic lives in `Packages/FavCore` (XCTest).
- No Mac in the agent sandbox: **GitHub Actions is the compiler.** Work on `work/upgrade`, push to `work/<topic>` for CI, release by pushing `work/upgrade:main` (CI publishes the unsigned IPA to release `latest` for AltStore).
- Before pushing, run a syntax check: `/root/.venvs/ts/bin/python /root/tools/swiftcheck.py App/*.swift Packages/FavCore/Sources/FavCore/*.swift` and compare with the baseline (3 files are known grammar false positives).
- Player engine is libmpv via MPVKit (`App/MPVEngine.swift`); the Watch section is `App/Watch*.swift`, Real-Debrid in `App/RealDebrid.swift`.
- Rules: never commit API keys or real user data; keep backups/settings keys compatible; 18+ gate stays as strict or stricter; video sites: official APIs preferred, reading public search pages allowed (owner, 2026-12-12), no torrent-indexer scraping; UI text is Gulf Arabic, RTL.

- Working with other assistants: `AGENTS.md` is the shared brief (keep it current when the project changes); `docs/HANDOFF.md` is the shared log — append an entry after each finished task. ChatGPT/Codex works on `codex/<topic>` branches with PRs into `work/upgrade`; review those PRs before merging.
- The TV app lives in `tv/` (Kotlin, CI `tv.yml`); its sync protocol is `tv/SYNC.md`; Kotlin syntax check: `/root/.venvs/ts/bin/python /root/tools/syncheck.py kotlin <files>`.
