# AGENTS.md — Favorites («المفضلة») for iPhone + «المفضلة TV» for Android TV

Read this first. It is the shared brief for every AI assistant working on this repo (ChatGPT / Codex and Claude).
`CLAUDE.md` holds the same rules for Claude; `docs/HANDOFF.md` is the running log — read it, and append to it.

## The owner and the product
- Owner: Mohammed (Saudi, Jeddah). Writes Gulf Arabic. **All UI text is Gulf Arabic, RTL.** Talk to him in Gulf Arabic, simply.
- A private, single-user, **adults-only (18+)** library app: performers, works (scenes/films), studios, ratings, favourites, lists,
  news, stats, a "Watch" section that plays works through the owner's own Stremio-style add-ons + Real-Debrid, a TikTok-style
  clips section, and (TV) playback from video sites.
- He wants: an excellent, advanced but **simple and clean** experience; content-focused ideas; **a plan first and his approval
  before big changes**; never lose his data or existing features.
- Distribution: iPhone via **AltStore** (unsigned IPA), TV via sideloaded **APK** (in-app updater).

## Repo map
- `App/` — iOS SwiftUI app (iOS 17+, Swift 5 mode). Watch section `App/Watch*.swift`, player = libmpv via MPVKit
  (`App/MPVEngine.swift`), Real-Debrid `App/RealDebrid.swift`, clips `App/Reels*.swift`, social sources `App/Social*.swift`,
  TV pairing/sync `App/TVSync.swift`, `App/TVLive.swift`, `App/TVPairView.swift`.
- `Packages/FavCore/` — iOS logic package with XCTest (`Tests/FavCoreTests`). Add-on stream ranking `Addons.swift`, strict
  performer matching `WatchMatch.swift`, age gate `AgeGate.swift`, reels ranking `Reels.swift`, backups `Backup.swift`.
- `Share/` (share extension), `Widget/`, `UITests/`, `Support/` (Info.plist), `project.yml` (XcodeGen).
- `tv/` — Android TV app «المفضلة TV»: Kotlin 2.1, Compose for TV (tv-material 1.0.0), Media3 1.5.1, OkHttp, NanoHTTPD,
  WireGuard tunnel. Package `com.favlib.tv`, applicationId `com.favlib.favoritestv`, minSdk 26. Target device: **TCL Android TV 11,
  ~2 GB RAM, remote only (D-pad/OK/Back, mic)** — keep memory low, everything reachable with the D-pad.
  - `data/` stores + models (`Models.kt`, `Repos.kt` = contracts, `Graph` locator, `RemoteBus` events)
  - `sync/` local-network sync server (see `tv/SYNC.md`), `watch/` add-ons/RD/feed/matching, `player/` Media3 player,
    `clips/` + `ui/clips/` clips section, `sites/` + `ui/sites/` video-site search and the remote-driven web player,
    `vpn/` in-app WireGuard VPN (this app's traffic only, LAN excluded), `tvhome/` Android TV "Play Next" row, `ui/` screens.
- `tv/SYNC.md` — **the iPhone⇄TV protocol spec (v1 + v2). Both sides must match it exactly.**

## How code gets built (no Mac / no local Android SDK needed)
- **GitHub Actions is the compiler.** Never assume code compiles until CI says so.
- `.github/workflows/build.yml` (iOS): FavCore tests → app build → launch check → UI tests; on `main` it publishes the IPA to
  release **`latest`** (AltStore source). Ignores `tv/**`.
- `.github/workflows/tv.yml` (TV): unit tests (`testReleaseUnitTest`) → `assembleRelease` → emulator screenshots of every
  screen (prerelease **`tv-ci`**, `tv-shots.zip` + logcat) → on `main` publishes **`tv-latest`** (`FavoritesTV.apk`).
- Versions come from the CI run number. Commits with `[skip ci]` in the message build nothing (use it for docs-only commits).

## Branches and how we work together
- `main` = released. **Only the owner decides a release** (Claude pushes `work/upgrade:main` when he approves).
- `work/upgrade` = integration branch. Claude works here and on `work/<topic>` branches for CI runs.
- **ChatGPT/Codex: work on `codex/<topic>` branches and open a PR into `work/upgrade`.** Don't push to `main` or `work/upgrade`
  directly. Keep PRs small and focused; describe what changed and how you checked it. CI must be green.
- Never edit the same files another agent has an open branch on — check open PRs/branches and `docs/HANDOFF.md` first.
- After finishing, append a dated entry to `docs/HANDOFF.md` (what, files, status, anything left).
- Menus: the order of every list, menu, filter row and settings page is `docs/MENUS.md` (rules in `docs/PLAN-V4.md`). iPhone: a new section gets one place in `SectionMap`, a new card action a place in `CardAction`.

## Hard rules
1. **Never commit secrets or real user data.** The owner's Real-Debrid key, TPDB key, add-on URLs (they contain keys), Stash API
   keys, WireGuard configs live only on his devices (Keychain / Android SecretStore). Never log them, never put them in URLs,
   screenshots, test fixtures or issues. Sync already blanks stream URLs/headers before sending history to the TV.
2. **18+ only:** the age gate stays as strict or stricter; minors (birth date → age < 18, unknown/unparseable birth counts as
   blocked) are excluded from every feed, clip, row and search result.
3. **No Japanese content or sources** (house rule; filters exist in matching/sites).
4. **Keep data compatible:** backup format, UserDefaults/SharedPreferences keys, sync JSON fields. Add fields, don't rename/remove.
5. **Don't break what works.** Read the connected code before changing it; keep diffs minimal.
6. Video sites: official APIs are preferred (Eporner v2, Pornhub-network webmaster APIs); reading public search pages is allowed
   (owner's decision, 2026-12-12). Playback happens **inside the app's own player** (owner, 2026-12-18): the page loads in an
   invisible WebView that captures the media link its player loads (headless capture), then the native player plays it with the
   page's Referer/UA/cookies. The site's page opens only when the user picks «افتح صفحة الموقع». No torrent-indexer scraping.
7. Don't use StremThru. Don't log into the owner's accounts; passwords are typed by him.
8. UI: Gulf Arabic copy, RTL, the app's own components and theme (dark palettes on TV: `ui/theme/Theme.kt`,
   `ui/components/*`; on iOS the existing DesignKit/Components). No emoji as icons. On TV: the focus is light (`Fav.focus`), the accent only marks what is chosen; five palettes (docs/DESIGN-V3.md); readable at 3 m.
9. **A list he is in never moves by itself.** Results that arrive in waves go through `ListHold` / `Steady` (FavCore and tv/watch, same rule and tests): what he has seen keeps its place, new cards come
   after it, a new order only by his own action. Nothing empties a list on screen. Sites the app turns on or stops by itself: screens follow `SitesPrefs.asked` / `Sites.asked`, never `signature` / `enabled`.

## What exists today (Dec 2026)
iPhone 3.0.13x: library, performers/works/studios, ratings, lists, news, stats, smart home, watch section (add-ons + Real-Debrid,
mpv player, continue watching, queue, downloads), reels/clips (trailers, Stash, X/Instagram/RedGIFs/Bluesky), widgets, app-icon
quick actions, «ربط التلفزيون» (QR pairing), «شغّل على التلفزيون», «كمّل على الجوال» banner.

TV 1.0.2x: QR pairing + encrypted LAN sync with live two-way updates (long-poll), library screens, rich watch home (categories,
performer/studio/duo/suggestion rows, blurred backdrop), Media3 player (seek, tracks, speed, sleep, resume prompt, auto-next,
link memory, instant start), clips section, play choice «ريل ديبريد» or «من المواقع» (13 sites, ranked match, web player with
remote pointer + age-gate handling), «فلانة من المواقع» rows, in-app VPN (WireGuard config pasted from the phone via a
token page), PIN lock, Android TV home "Play Next", in-app updater.

### Rating 2.0 (phone only, Dec 2026)
- One write path: `FavCore.rate()` (Rating.swift) via `AppModel.applyRating` (App/RatingActions.swift). Never write `rating`/`criteria`/`bodyD` directly. New optional keys: `ratingUpdated`, `rhist`, `cnotes`, `rmanual`, `rmedia`, `eras`, `eraPin`; kv `rt_cmp`, `rt_sessions`, `rt_settings`, `rt_block`, `rt_review_dismissed` (backed up), `rt_seen`, `rt_resume` (local).
- Media for rating galleries: FavCore/RatingMedia.swift (selection, age-at-capture, feedback) + App/RatingMediaEngine.swift (collect, Vision analysis, cache). Work stills/trailers are off by default; no face recognition, no beauty scores.
- Insights (confidence, Bradley-Terry compare, eras, works analytics, review, sessions, stats): FavCore/RatingInsights.swift. Screens: App/RatingStudio.swift, App/RatingHub.swift.
- The TV only shows the overall rating; nothing new is synced to it.

### v3 additions on the phone (Dec 2026)
- New owner data in kv (all in backups): `plays`, `reminders`, `covers_cfg`; `watch_moments` gained `x` (stamps, names). Edit them only through `PlayStore`, `ReminderCenter`, `CoverEngine`, `MomentStore`.
- Whoever changes a performer's cover by the owner's hand sets `coverBy: "me"`, or «أفضل غلاف» may change it again.
- Links from outside go through `LinkInbox` (App/AddLink.swift) and `SharedLink` (FavCore); nothing opens behind the PIN.

## Known gaps / good places to help
- TV site parsers and the web player are **unverified against the live sites** (our sandbox can't reach them): selectors may
  need fixing per site; the owner reports results.
- TV not ported yet: downloads, moments, skip-intro; adding new works from the TV.
- «من المواقع» exists on both apps (TV `sites/` + `ui/sites/`, iPhone `FavCore/Sites.swift` + `App/Sites*.swift`, same logic —
  change both; TV-only since 2026-12-18: extractor gets a 4.5 s head start then races the WebView, unreachable site = no WebView, `Capture.verdict` reasons): per-site extractor or headless capture (TV `ui/sites/HeadlessCapture.kt`, iOS `App/SitesCapture.swift`,
  ranking in TV `sites/Capture.kt` / FavCore `SiteCapture`) → app player; a failed result moves to the same work on the next site
  (up to 3); clear Gulf-Arabic reasons (blocked/VPN, no video, verification). Per-site status chips.
- TV APK is signed with a public dev key (`tv/app/debug.keystore`) — owner said it's fine.
- Since 2026-12-24 the iPhone has the TV's site rules too (FavCore `HitRules`, `AliasGuard`, `SiteTaste`, `SiteFinder`, `SiteNews`, `SiteChoice`, `SiteStory`; app `App/Sites*.swift`,
  `App/WatchSites.swift`): same tests on both sides, change both together. `SiteData` is the shared store of saved / seen / hidden site videos.
- «المشاهدة» is a browser (tabs + grid + filters + saved views + one-tap best source) on both apps; its rules live in
  FavCore `WatchBrowse.swift` and TV `watch/Browse.kt` (same tests) — change both together.
- Reviews welcome: correctness, memory on a 2 GB TV, focus/Back traps, sync edge cases vs `tv/SYNC.md`, RTL text.

## Checks before a PR
- iOS: CI `build.yml` green (FavCore tests + build + launch + UI tests).
- TV: CI `tv.yml` green; open the `tv-ci` screenshots and check the screens you touched; logcat has no crashes.
- Sync changes: update `tv/SYNC.md` and both sides in the same PR; stay backwards compatible (v1 peers).
