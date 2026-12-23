# Plan «work/next» (owner approved 2026-12-23)

Base branch: `work/next` (from the released `main`). Every worker has its own branch, listed below, and commits + pushes often
(small commits; a push starts CI for that branch). The lead merges into `work/next` and releases. Nobody pushes to `work/upgrade`,
`main` or another worker's branch.

NOT to be built (owner said no): downloads on the TV, chapters inside a video, voice commands in the player, system shortcuts
(Siri / Control Center / App Intents as a feature), interactive widget, guest mode.

The iPhone watch section is no longer frozen: the owner asked on 2026-12-23 to bring it to the level of the TV.

| Worker | Branch | Scope |
|---|---|---|
| A iPhone watch | `work/next-watch` | FavCore ports of the TV site logic + the iPhone watch section |
| B TV player | `work/next-tvplayer` | 1 recognise by picture, 2 frame rate, 3 faster start, 5 small rewind, 6 still watching, 7 night sound, 10 picture settings, 12 playback info |
| C TV app | `work/next-tvapp` | site health page, rows of his choice (9), automatic performance (11), screensaver (13), album (14), smart lists (26), not-suggest (27), age-then filter (29), smarter merge of repeats (30), TV side of all sync below |
| D iPhone app | `work/next-phone` | photo search by description (16), live activity (19), change watch (20), list statistics (21), history per item (22), phone as remote (23), notifications (24 + app update), one taste (25), not-suggest (27), age-then filter (29), repeats (30), phone side of the sync below |

File ownership (avoid conflicts): A = `App/Watch*`, `App/Sites*`, `App/MPVEngine.swift`, `App/RealDebrid.swift`, FavCore site / watch
files; D = every other `App/*` file and other FavCore files, `Widget/`. In `App/TVSync.swift` / `App/TVLive.swift` D owns everything except the
`siteData` field, which A adds (keep it to a few lines that call A's own file). B = `tv/.../player/`, `ui/sites/SiteVideoPlayer.kt`,
`ui/sites/WebPlayerScreen.kt`, `sites/Extract.kt`, `sites/Story.kt`; C = every other TV file. If you must touch another
worker's file, keep it to the smallest possible insertion and say so in your report.

## Sync additions (v3, all optional; unknown fields are ignored by older peers; see tv/SYNC.md for envelope and style)

### `siteData` in `/v1/state` request AND response — site videos he saved / saw / hid, and what was played
```json
{ "saved":  { "<page>": {"on": true, "ts": 0, "site":"eporner","title":"…","thumb":"…","dur":1800,"q":1080,"who":["pid"]} },
  "seen":   { "<page>": {"on": true, "ts": 0} },
  "hidden": { "<page>": {"on": true, "ts": 0, "title":"…"} },
  "notHer": { "<pid>|<page>": {"on": true, "ts": 0, "title":"…"} },
  "ignored":{ "w:<workKey>" | "p:<performerId>" | "s:<suggestionId>": {"on": true, "ts": 0} },
  "played": [ {"page":"…","title":"…","site":"…","watched":600,"dur":1800,"who":["pid"],"at":0} ] }
```
`ts`/`at` in ms. Merge on both sides, per key: larger `ts` wins, ties keep `on: true`; nothing is deleted, only turned `"on": false`
with a newer `ts` («رجّع المخفي» does that for every entry). `played`: union by `page` + the day of `at`, larger `watched` wins.
Caps on both sides with the same rule: newest by `ts`/`at`: saved 500, seen 6000, hidden 2000, notHer 2000, ignored 2000, played 1000.
To keep requests small the sender may send only entries changed since the last successful round; a full copy goes when the peer
answers `"siteDataEmpty": true` (its store is empty: a new install). `page` is the site's own page address, identical on both
(`SiteHit.page`). `ignored` = «لا تقترح لي هذا»: hidden from every suggestion / «لك» row / news row, never from the library or search.

### `tvBackup` — the TV's own settings kept on the phone
Response of `/v1/state` (TV → phone): `"tvBackup": {"updated": ms, "data": {"<name>": "<text>"}}` when it changed since the phone's copy
(request field `tvBackupHave`: ms of the phone's copy, 0 = none). Names: `userSites`, `siteOrder`, `siteEnabled`, `watchLocal`, `siteNews`, `rows`.
NEVER keys, the VPN config, the PIN or cookies. A TV whose own data is new (fresh install) sends `"tvBackupWant": true`; the phone then puts
its copy in the next request as `tvBackupRestore`, and the TV applies it once. The phone keeps it as a file and includes it in its backups.

### `smart` in `/v1/library` (phone → TV)
`"smart": [ {"id":"…","name":"…","kind":"works"|"performers","ids":["…"],"count":120} ]` — his smart / saved lists and hand-made lists, evaluated by
the phone, at most 40 lists and 400 ids each, only adults. Part of `rev`.

### `alerts` in the `/v1/state` response (TV → phone)
`"alerts": [ {"id":"<stable>","kind":"siteNew"|"found","pid":"…","workKey":"…","page":"…","title":"…","thumb":"…","at":ms} ]`, newest 60.
The phone remembers the ids it has handled and turns new ones into local notifications by the owner's settings.

### `POST /v1/remote` (phone → TV)
`{"cmd":"key","key":"up|down|left|right|ok|okLong|back|home|menu|playPause|next|rewind|forward"}`, `{"cmd":"text","text":"…"}` (into the focused text
field), `{"cmd":"seek","to":sec}`, `{"cmd":"blackout","on":true|false}`, `{"cmd":"open","route":"watch|library|search|home"}`.
Reply `{"ok":true}` or `{"ok":false,"reason":"background"|"locked"|"bad"}`. While the PIN lock is up only `locked` is answered. Keys go to the
app's own window with focus (dialogs too). `nowPlaying` gains `"blackout": bool`, `"canSeek": bool`. A TV without the endpoint answers 404
and the phone hides the remote. `/v1/hello` gains `"feat": ["remote","siteData","alerts","tvBackup","smart"]`.
