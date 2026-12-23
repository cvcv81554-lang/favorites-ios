# Plan «work/v3» (owner approved 2026-12-23 23:19)

Base: `work/v3` (from the released `main`, TV 1.0.203 / iPhone 3.0.282). Phase 1 = features (three workers at once), phase 2 = the new look over
everything (docs/DESIGN-V3.md, written by the lead during phase 1). The lead merges, reviews and releases.

NOT to be built (owner said no): light around the video, most-replayed moment, TV sound in the phone's headphones, flip the phone to lock — and still:
downloads on the TV, automatic chapters, voice commands in the player, system shortcuts, interactive widget, guest mode.

**In phase 1 nobody edits the look:** `App/Theme.swift`, `App/Components.swift`, `App/DesignKit*.swift`, `tv/.../ui/theme/*`, `tv/.../ui/components/{Cards,CardParts,Buttons,Chips}*.kt`
and the TV shell's rail belong to the lead. Build new screens only from the existing components, so that phase 2 restyles them for free. Never hard-code colours.

| Worker | Branch | Scope (numbers = the list the owner chose from) |
|---|---|---|
| T TV | `work/v3-tv` | 1 same loudness for every video · 2 soft start of the sound · 3 «قناتك» · 4 pause screen · 5 repeat a part · 6 zoom remembered per site · 9 his moments (TV side) · 11 updates by itself · 12 lock from the phone (TV side) · 13 search by a sentence · 15 games with the remote · 16 home that follows the time of day · 17 a site video sent from the phone (TV side) · TV side of `plays` |
| P iPhone | `work/v3-ios` | 9 moments (phone side, and for site videos too) · 12 lock button · 17 «شغّله على التلفزيون» for site videos · 23 best cover · 24 the year as a story · 26 how many times · 27 her look over the years · 28 map of who worked with whom · 29 remind me · 30 share from Safari |
| S sites, both apps | `work/v3-sites` | new ready sites · 18 rescue of saved videos · 19 more like this · 20 follow a channel/studio of a site · 21 filter by tags · 22 «لمحات» feed |

Ownership: S = `tv/.../sites/`, `tv/.../ui/sites/SiteRows.kt`, `SourceChoice.kt`, manager/add-site screens, `App/Sites*.swift` (not `SitesPlayer.swift`), `App/WatchSites.swift`, FavCore `Site*`/`HitRules`/
`AliasGuard`. T = every other TV file, and `SiteVideoPlayer.kt` / `WebPlayerScreen.kt`. P = every other phone file, and `SitesPlayer.swift`. In `WatchBrowse*` (both apps) S may add the tag filter and the menu
rows. Touch another worker's file only with the smallest insertion, and report it.

Automatic by default: the owner wants things to happen by themselves, with a switch to turn them off. Privacy: nothing about his library on the TV's own home, in notifications (private text) or in logs.

## Contract additions (v4 of tv/SYNC.md; everything optional, older peers ignore it; `feat` in `/v1/hello` names what is understood)
- `/v1/play` kind `"site"`: `{"kind":"site","page":"https://…","title":"…","thumb":"…","site":"eporner","who":["pid"],"startAt":-1}`. `feat` `"playSite"`. The TV opens it in its site player (page must be https; the 18+
  rule for `who`: every id known and adult, else `bad`). Same reasons as today. The phone also uses it for «كمّل على التلفزيون» with a start time.
- `/v1/remote` cmd `"lock"`: the player stops, the screen goes black and the PIN lock comes up; without a PIN: stop + home + blackout, reply `{"ok":true,"reason":"noPin"}`. `feat` `"lock"`. Allowed while already locked (ok).
- `/v1/state` both ways `"moments"`: `{"<item key | site:<page>>": {"i": WatchItem, "m": {"<whole second>": {"on": true, "ts": ms, "t": "label"}}}}`. Per second: larger `ts` wins, ties keep on. Cap 400 items, 60 per item.
  Stream addresses and headers in `i` are blank. The phone keeps its old store `watch_moments` readable (list of seconds) and backed up. `feat` `"moments"`.
- `/v1/state` both ways `"plays"`: `{"<workKey | item key | site:<page>>": [ms, …]}` = times it was really watched (60 % or finished; at most one per 6 h per key). Union, a time within 6 h of a kept one is the same
  play; newest 50 per key, 3000 keys. `feat` `"plays"`. The phone shows them, the TV only records and syncs.
- `siteData` gains `"follows"`: `{"<siteId>|<channel page>": {"on":true,"ts":ms,"title":"…","site":"…","thumb":"…"}}` (cap 200) and `saved` entries may carry `"was":"<old page>"` when a dead video was replaced
  (the old entry is turned `on:false`). `tvBackup` may gain names for new TV settings.
S writes the `siteData` part of SYNC.md, T the rest; P implements the phone side exactly as written here.
