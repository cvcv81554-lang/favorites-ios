# المفضلة TV — sync protocol and shared contracts (v1)

The TV app (Android TV, Kotlin) and the iPhone app (Swift) talk **directly over the home Wi-Fi**. No PC, no cloud, no account.

## Roles
- **TV = server.** «المفضلة TV» runs an HTTP server on a free port and advertises it with DNS-SD (NSD) service type `_favsync._tcp`, instance name `FavoritesTV-<tvId6>`, TXT records `id=<tvId>`, `h=<current IPv4>`, `p=<port>` (so the phone can use the address straight from the TXT record without resolving).
- Server port: try 38551 first, then 38552…38560, then any free port.
- Lifetime: the HTTP server starts with the app process and **keeps running in the background** (until Android kills the process); the NSD advertisement is registered **only while the app is in the foreground** (unregistered in `onStop`). So with the TV app in the background the phone reaches it only through the last known `host:port`. The address (QR + TXT) is re-published on every network change.
- **iPhone = client.** When the iPhone app is in the foreground and has a paired TV, it browses `_favsync._tcp` (NWBrowser), finds the TV whose TXT `id` matches, and runs one sync round. It also falls back to the last known `host:port`. When a periodic hello to the known address fails (e.g. the TV got a new IP), the phone browses again before giving up.
- iOS Local Network permission: the phone starts a short-lived `NWBrowser` as soon as «ربط التلفزيون» opens so the permission prompt appears before the QR scan; if the first sync after pairing still fails with a network error it retries once after ~2 s.

## Pairing (once)
1. TV shows a QR code (and the same data as text) containing compact JSON:
   `{"app":"favtv","v":1,"id":"<tvId>","n":"<tv display name>","h":"<ipv4>","p":<port>,"k":"<base64 32-byte key>"}`
   - `tvId`: random 16 hex chars generated on first launch, stored.
   - `k`: random 32 bytes generated on first launch (regenerated only by «إلغاء الربط»), stored in app-private storage.
2. iPhone «ربط التلفزيون» scans the QR (AVCaptureMetadataOutput, type .qr), stores `{id, n, k, h, p}` in Keychain account `tv_pair_<id>`, then immediately syncs.

## Transport and crypto
- HTTP/1.1, `POST` only, path per endpoint below. Content-Type `application/octet-stream`.
- Every request and response body is **AES-256-GCM** sealed with key `k`:
  `body = nonce(12 bytes) || ciphertext || tag(16 bytes)`. (CryptoKit `AES.GCM.SealedBox.combined` uses exactly this layout; on Android use `Cipher("AES/GCM/NoPadding")` with a 12-byte random IV, 128-bit tag, and prepend the IV.)
- The plaintext is UTF-8 JSON, **gzip-compressed** before sealing (`Content-Encoding` header not used; both sides always gzip then seal / open then gunzip).
- Header `X-Fav-Tv: <tvId>` on requests so a TV can reject requests meant for another TV (401). A missing header is tolerated (GCM still authenticates).
- Status codes (every non-200 reply has an empty body):
  - `200` sealed JSON response.
  - `400` missing/invalid `Content-Length`, body > 64 MiB, truncated body, bad gzip, or JSON that does not decode.
  - `401` body that fails to open (wrong key — the TV shows «المفتاح ما يطابق») or `X-Fav-Tv` of another TV.
  - `404` wrong path or a method other than `POST`.
  - `500` unexpected error while handling a valid request.
  - `503` the TV has not loaded its key yet (just started) — retry later.
- Timeouts (phone): 20 s per request by default; `/v1/library` and `/v1/photos` 60 s; whole transfer 120 s; hello 8 s while connecting and 6 s on the periodic check; DNS-SD browse 3 s. TV: 30 s socket read timeout.

## Endpoints (TV side)
All bodies below are the plaintext JSON *before* gzip+seal.

### `POST /v1/hello`
Request `{ "phone": "<device name>", "appVersion": "3.0.x" }`
Response `{ "tvId", "name", "tvVersion": "1.0.N", "libraryRev": <Int64 or 0>, "photos": <count stored>, "pendingEdits": <count> }`
`phone` is the device name, or «آيفون»/«آيباد» when iOS only reports the generic model name (iOS 16+).
The phone also sends a *bare* hello every 60 s while open (to ask about pending edits/rev), so the TV only records `phone` on hello and does **not** switch to «جاري المزامنة»; `library`/`photos` set syncing and `state` ends the round.

### `POST /v1/library`  (phone → TV, full snapshot; sent when `libraryRev` differs from the phone's current rev)
```json
{
  "rev": 1765400000000,              // phone-chosen Int64; the phone uses a hash/ms timestamp of its library state
  "generatedAt": 1765400000000,
  "performers": [ {
      "id": "…", "name": "…", "aliases": "a, b", "rating": 4.5, "fav": true,
      "photos": ["https://…", "file:abc.jpg"],   // at most 8, cover first; "file:" refs must be fetched via /v1/photos
      "birth": "1999-04-02", "country": "CZ", "tags": ["…"], "lists": ["…"], "notes": "…",
      "height": 165, "added": 1700000000000, "stashId": "…", "pdbId": "…",
      "status": "active|retired|returned|unknown",  "statusLabel": "نشطة",
      "careerSrc": "معتزلة حسب StashDB (2019)",   // optional: where the status comes from ("" = from work dates)
      "flags": ["foreignPhoto", "careerSource"]   // optional: «مراجعة البيانات» issue kinds (display only; fixes are phone-only)
  } ],
  "works": [ {
      "key": "…",              // WorkGroup.key from the phone (stable)
      "t": "title", "s": "studio", "d": "2026-11-26", "y": "2026",
      "p": "poster ref (https or file:)", "u": "scene url", "ds": "description", "du": 1860,
      "r": 0, "seen": false, "wd": "", "q": false, "upc": false, "fav": false,
      "tg": ["tag"], "who": ["performerId", "…"],
      "tr": "https://… trailer"   // v2: trailer / preview URL (https only, "" = none) — the TV builds its trailer clips from it
  } ],
  "studios": ["followed studio", "…"],
  "lists": [ { "id": "…", "name": "…" } ]
}
```
`views` is **not** sent (it changes every time a profile is opened and would change `rev`, re-uploading the whole library); the TV's `views` defaults to 0.
TV replaces its library with this snapshot atomically, stores `rev`, then re-applies any of its own pending edits (see edits) on top so the UI does not flicker back.
Response `{ "ok": true, "missingPhotos": ["file:abc.jpg", …] }` — the `file:` refs referenced by the snapshot that the TV does not have yet (cover photo of every performer first, then work posters, then other photos).

### `POST /v1/photos`  (phone → TV, batches of ≤ 20)
Request `{ "photos": [ { "ref": "file:abc.jpg", "jpeg": "<base64 JPEG, long side ≤ 900 px, quality 0.8>" } ] }`
Response `{ "ok": true, "stored": 20 }`. The TV saves each as a file named by a SHA-256 of the ref and serves it to its own UI. The phone keeps calling `/v1/photos` with the next batch of `missingPhotos` until done (while the app stays in the foreground; it resumes next time).

### `POST /v1/state`  (both directions in one call — always sent, every sync)
Request (phone's state):
```json
{
  "addons": [ { "url": "https://…/manifest.json", "on": true } ],   // phone is the source of truth
  "rdKey": "…",                                                        // "" if none; phone is the source of truth
  "watchPrefs": { "maxres": 2160, "maxgb": 0, "cached": true, "autonext": true },
  "history": [ WatchProgress … ],          // all entries
  "queue":   { "updated": <ms>, "items": [ WatchItem … ] },
  "fixes":   { "<metaId>": { "add": ["pid"], "exclude": ["pid"], "work": "workKey", "hidden": false, "updated": <ms> } },
  "appliedEdits": ["<edit id>", …]          // ids of TV edits the phone applied in the previous round
}
```
Response (TV's state after merging):
```json
{
  "history": [ WatchProgress … ],          // merged result (all entries)
  "queue":   { "updated": <ms>, "items": [ … ] },
  "fixes":   { … },
  "edits":   [ Edit … ]                    // TV-made library edits not yet acknowledged
}
```
Merge rules (same on both sides):
- `history`: union by `item.key`; for a key on both sides keep the one with the larger `updated`. Both sides then keep only the **newest 250 entries by `updated`** (the phone always did; without the same cap on the TV the trimmed entries would ping-pong). The TV's limit can be raised locally in Settings «حد سجل المشاهدة» (250 default / 500 / 1000 / 2000 / none, TV file `watch/history_cap.json`, never sent): the TV then answers with more entries and the phone trims them to its own 250 as before — wire format unchanged.
- `queue`: whole list from the side with the larger `queue.updated`.
- `fixes`: union by meta id; larger `updated` wins.
- `addons`, `rdKey`, `watchPrefs`: the phone always wins; the TV stores them (rdKey in EncryptedSharedPreferences or app-private file).
- TV removes edits whose ids are in `appliedEdits`.
- `history` and `fixes` **only merge — nothing is ever deleted by sync.** A key missing on one side is simply added back from the other. To remove something, write a *newer cleared entry* instead of deleting it: «شيله من أكمل المشاهدة» sets `pos = 0` with a fresh `updated` (hidden because «أكمل المشاهدة» needs `pos ≥ 20`); a cleared fix is `{ "updated": <now> }` with no add/exclude/work and `hidden: false`.

### Edit (TV → phone library change)
`{ "id": "<uuid>", "ts": <ms>, "kind": "work"|"performer", "key": "<work key or performer id>", "set": { … } }`
Allowed `set` fields:
- work: `"seen": true|false` (phone sets `w=1, wd=today, q=nil` or removes `w`/`wd`), `"q": true|false`, `"r": 0…5` (0 = remove)
- performer: `"fav": true|false`, `"rating": 0…5 (step 0.5, 0 = remove)`
  - Phone (Rating 2.0, Dec 2026): a `rating` edit whose `ts` is older than the performer's `ratingUpdated` on the phone is acknowledged and ignored, so an old TV edit can't overwrite a newer phone rating. Accepted TV ratings go into the phone's rating history (source `tv`). Wire format unchanged; old TVs keep working.
An edit `ts` that cannot be right (before 2020, or later than the phone's clock) is read by the phone as "now".
An edit for a record the phone does not have stays pending on the TV and is retried when the phone's library changes.
When edits are acknowledged the TV shows the last phone snapshot with only its still-pending edits on top, so an
ignored edit never stays on screen. TV changes to history, queue and fixes always get an `updated` later than the
entry they replace, even when the TV clock runs behind the phone's.
The phone applies edits in `ts` order to every record of the work group (same as its quick-edit path), saves, and reports their ids in the next `/v1/state` call (`appliedEdits`). It then sends a fresh `/v1/library` because its rev changed.

## Shared JSON shapes (must match iOS Codable)
`WMeta`: `{ "id","type","name","poster","background","releaseInfo","posterShape","description","cast":[…] }` (all strings except cast)
`WatchItem`: `{ "key","title","date","poster","performerIds":[…],"metas":[WMeta…],"workKey": string|null,"studio" }`
`WatchProgress`: `{ "item": WatchItem, "pos": Double, "len": Double, "updated": Double(seconds since 1970), "done": Bool, "streamURL": "", "headers": {} }`
The phone always sends `streamURL: ""` and `headers: {}` (its links carry the Stash API key / personal Real-Debrid
links). When a phone entry with an empty `streamURL` wins the merge, the TV keeps its own last link and headers for
that key (the phone does the same with the TV's entries).
Note: iOS encodes `Double` timestamps in **seconds**; edits/rev use **milliseconds** Int64.

## One sync round (phone)
1. `hello` → 2. if `libraryRev != myRev` → `library`, then photos loop → 3. `state` (merge response into local history/queue/fixes, apply `edits`, remember their ids) → 4. if edits were applied → `library` again (new rev) and next round sends `appliedEdits`.
The round runs at app foreground, after pairing, from «زامن الحين», and at most every 60 s while the phone app stays open (only if anything changed or the TV has pending edits).

## Versioning
Every body has implicit v1. Unknown fields must be ignored on both sides. A breaking change bumps the path to `/v2/…`.


## v2 — live sync, clips, remote play

All v2 endpoints use the same envelope/crypto. Older peers ignore unknown fields; a v1 TV answers 404 to the new
endpoints and the phone falls back to v1 behaviour.

### `POST /v1/wait`  (phone → TV long-poll; makes sync feel instant)
Request `{"since": <long>}` — the `change` counter from the last `/v1/state` reply or non-pending `/v1/wait` reply
(0 at first).
The TV replies as soon as its `RemoteBus.changed` counter differs from `since`, or after 25 s:
`{"change": <long>, "pending": true|false}`. The counter starts at the TV process's start time in ms and only goes up
(`changed.update { it + 1 }`), so after a TV restart it never equals a `since` the phone kept from before (the phone
resyncs). When `pending` is true the phone runs a sync round at once (hello → library/photos/clips only if their revs
differ → state) and does **not** take `since` from the wait reply: only the round's `/v1/state` reply sets it. If the
round fails (or was folded into a round already running) `since` stays as it was, so the next wait wakes again; the
phone then backs off (2 s, 5 s, 15 s, 60 s; ~2 s when folded into a running round) instead of looping.
- TV: the wait parks only its own NanoHTTPD thread (never the handler lock), at most **2 waits at once**; a third
  is answered immediately with the current counter. The phone sleeps 5 s before waiting again when a non-pending
  reply came back in < 3 s.
- `401` on `/v1/wait` (key mismatch): the phone stops the long-poll for that TV until it is paired again (or a full
  round with it succeeds), so the TV does not show «المفتاح ما يطابق» again every minute.
- TV bumps the counter (`RemoteBus.touch()`) for TV-local changes only: library edits queued, history
  (`saveProgress` at most every 20 s per item while that item plays, at once when not playing / on done / remove,
  plus a trailing bump 20 s after the last throttled save), queue, fixes, prefs, add-ons, clip marks, and
  playback start / pause / stop / item switch (`nowPlaying`). Changes merged from the phone do **not** bump it.
- Phone: one long-poll while the app is in the foreground (to the most recently heard v2 TV, at its last known
  address); on error it backs off 2 s, 5 s, 15 s, then retries every 60 s (the 60 s tick keeps running).
  404 = v1 TV: no long-poll. HTTP read timeout on the phone: 35 s.
- The phone also runs a round ~1.5 s (debounced) after any local change the TV should receive: history
  (at most every 20 s per item while playing; at once on pause/close/done/remove), queue and fixes post a
  notification; library, likes/saves, add-ons, prefs and rdKey are caught by a cheap signature check every 5 s.
  Rounds requested while one runs are coalesced into one more round. The signatures a round compares against are
  taken at the **start** of the round, so a phone change made while it runs triggers another round (a round that
  merged TV changes into the phone costs one extra, cheap round).
- The same 5 s check also **stamps** prefs, add-ons and clip marks (whether or not a TV is reachable), so their
  `updated` is the time of the user's change, not the time of the next round.

### `POST /v1/clips`  (phone → TV, social + Stash clips the phone already fetched)
`{"rev": "<hash>", "clips": [Clip…]}` — at most 400, newest first; sent when `rev` differs from the TV's
`clipsRev` (returned in `/v1/hello` as `"clipsRev"`). Clip JSON = `Clip` in Models.kt
(`id,url,thumb,title,src,who,workKey,w,h,dur,date,headers,handle`). Trailers are NOT sent here — the TV builds
them from `Work.tr` in the library snapshot. Only https URLs; the phone excludes anything its 18+ gate hides.
Response `{"ok": true, "stored": n}`.
- The TV keeps the received rev in one place (`clips_rev.txt`, SyncHandler); `clips.json` holds only the clips.
- `/v1/hello` **always** carries `clipsRev` on a v2 TV (`""` while it holds no phone clips) — its presence is how
  the phone knows the TV speaks v2. The phone's rev for an empty list is `""`, so neither side resends nothing.
- Ids: social clips use the phone's clip key (`soc:x:…`, `soc:ig:…`, `soc:rg:…`, `soc:bsky:…`), Stash scenes
  `stash:<id>`; trailers are `tr:<workKey>`. `src`: `x|instagram|redgifs|bluesky|stash|trailer`.
- Headers: what the phone's player sends — RedGIFs `User-Agent` only; other hosts `User-Agent` + `Referer`
  (`<scheme>://<host>/`). Stash URLs carry the Stash key as `?apikey=` (Stash's own scheme) and no headers.
- 18+ gate on the phone: clips of a performer with `isMinor` (owner account, handle or face match), hidden clips /
  accounts, muted words, disabled platforms and blocked hosts are never sent. Stash: only https stream URLs,
  refreshed at most every 6 h.
- 18+ gate on the TV (clips feed): a clip is hidden when any of its performers is under 18 today or at the clip's
  date, and — like the library gate (`isMinorBirth`) — when a non-empty birth date cannot be read.

### `/v1/state` additions
Request (phone → TV) adds:
- `clipMarks`: `{ "<clipId>": ClipMark }` — like/save/seen, merged by larger `updated` (ms) on both sides.
- `prefsUpdated` (ms) and `addonsUpdated` (ms): watch prefs and the add-on list now merge both ways —
  the side with the larger stamp wins, ties keep the TV's (was: phone always wins). A stamp of 0 / missing = a v1
  phone, which still always wins. rdKey still comes only from the phone.
  The phone stamps a value when its SHA-256 fingerprint changes (checked every 5 s and at each round); a value never stamped before gets 1 (wins over a
  TV that never edited it, loses to any TV edit). The TV stamps on its own edits (`Graph.watch.setWatchPrefs`,
  `setAddons`, `setAddonOn`, `removeAddon`) and stores stamps in `watch_stamps.json`.
- `clipMarks` ids: `tr:<workKey>` for trailers, the clip id otherwise. The phone maps them to its reel signals
  (like `l`, save `s`, seen `v` in seconds ×1000) and keeps a local mirror to know when a mark changed;
  only liked/saved marks plus the newest ~600 seen enter it. A v1 phone (no `clipMarks`) gets no `clipMarks`.
  Both sides cap marks at **1500** with the same rule (liked/saved always kept, then the most recently updated),
  so neither keeps re-sending what the other prunes.
  When the phone's mirror file is missing (first run, or after restoring a backup — the mirror is not in backups)
  while `reels_sig` has marks, those marks are stamped `1`, not "now", so restored phone data never overrides a
  newer TV unlike.
Response (TV → phone) adds:
- `clipMarks`: only the merged marks the phone lacks — ids it did not send, or where the TV's copy has a larger
  `updated` than the one it sent (not the whole merged map); `prefs` + `prefsUpdated`, `addons` + `addonsUpdated`
  (when the TV's stamp is newer),
- `nowPlaying`: `NowPlaying` or null — what the TV is playing (phone shows «كمّل على الجوال» while it is
  fresh: `updated` < 10 min old and received < 10 min ago; the phone re-checks this every 5 s so the banner goes
  away without a new reply). `playing` is the player's `playWhenReady` (a rebuffer is not a pause).
- `change`: the TV's change counter, read when the TV **starts** handling the request (a TV change made while it
  merges then stays ahead of the phone's `since` and wakes its next `/v1/wait`).

### `POST /v1/play`  (phone → TV: «شغّل على التلفزيون»)
Body `RemotePlay` (`kind` = `item` | `work` | `clip`, with `item` / `workKey` / `clip`, `startAt` seconds or -1).
The TV brings itself to the player (if the app is in the foreground; otherwise it posts nothing and answers
`{"ok": false, "reason": "background"}`) and replies `{"ok": true}`. The 18+ / PIN lock still applies on the TV.
Other reasons: `"bad"` (missing item/workKey, or a clip without an https url), `"busy"` (event buffer full),
`"locked"` (the PIN lock screen is up — nothing is queued; the phone shows «افتح القفل على التلفزيون»).
With no UI collecting `RemoteBus.play` the TV also answers `"background"`. A queued phone request that the shell
reaches more than ~2 min later is dropped. Phone timeout 8 s; on a network error it browses DNS-SD once and retries.
The phone refuses works/clips linked to a minor before sending, and only offers / sends `/v1/play` to TVs that
answered hello as v2 (a v1 TV has no `/v1/play`).

### Compatible v2 controls and delivery receipts
- POST /v1/play also accepts kind pauseCurrent or resumeCurrent with workKey equal to nowPlaying.item.key.
  Only the foreground, unlocked active player for that key can handle these commands. They never start a new item.
  Old TVs reply bad. Success means queued, not confirmation of playback.
- The phone only acknowledges applied edits. Seen dates use the event timestamp in milliseconds.
- A partial /v1/photos receipt keeps the batch pending until the next round. Files are idempotent by ref.

### Optional suggestions on the library snapshot
The phone sends up to 60 ranked suggestions with id, name, birth, image, why and young. Absent means empty.
These candidates are separate from saved library records. The TV checks age again, and the 18–21 shelf
requires a full birth date, the phone flag and a current age in range. Images use public HTTPS URLs without query parameters.

Recommendation changes trigger a debounced library update after ranking completes. The cache stamp covers the whole transmitted suggestion list, including age verification, images and explanations. The wire format is unchanged.

## Discover («اكتشف») — additive, Dec 2026

**Design: the phone computes, the TV shows.** The taste model and the candidate fetching (StashDB GraphQL + ThePornDB)
run on the phone (FavCore `buildTasteModel` / `discoverRank`); the TV gets the ranked, explained result in the library
snapshot and re-checks age itself. One engine, no second Kotlin port to drift. The keys are synced so the TV can fetch
extra photos for a suggestion and knows whether a source is set up.

- `/v1/library` `suggestions[]` gains optional fields: `reasons` [String] (Gulf Arabic, first = headline such as
  «لأنك تحب الشقراوات وتقيّم أعمال Studio X عالي»), `warn` [String], `match` Int 0…100 (-1 = not enough evidence),
  `country`, `src` ("StashDB"|"ThePornDB"), `facts` [String], `lane` ("costar"|""). `id/name/birth/image/why/young` unchanged.
- `/v1/library` gains optional `taste`: `{likes:[{label,w}], dislikes:[{label,w}], performers, works, sufficient,
  hasKeys, updated(ms), errors:[String]}` — `w` is −100…100. Labels only; no other personal data.
- `/v1/state` request gains `stashdbKey` and `tpdbKey` (String; "" = none/removed; absent = keep). The TV stores them in
  `SecretStore` (`stashdb_key`, `tpdb_key`); never logged, never in a URL (StashDB uses the `ApiKey` header).
- New TV edit kind: `{"kind":"suggestion","key":"<suggestion id>","set":{"act":"add"|"dismiss"}}`. The TV hides it at once
  (EditLogic removes it from `suggestions` while pending). The phone acknowledges it always; `dismiss` = «مو ذوقي»
  (hidden + negative learning), `add` = adds the candidate to the library (18+ gate first) and fetches her records.
  A candidate the phone no longer has is acknowledged and ignored. Older phones ignore the kind (edit stays pending).
- Age on the TV: every suggestion must pass `isMinorBirth` (unknown/unreadable birth = hidden). «من 18 إلى 21» needs a
  full `yyyy-mm-dd` birth, the phone's `young` flag and an age of 18–21 today (`DiscoverLogic`). Japanese names/JP hidden.


## v3 — site marks, the TV's settings, lists, alerts, remote (Dec 2026)

All fields are optional; an older peer ignores them. The TV says what it understands in `/v1/hello`:
`"feat": ["remote","siteData","alerts","tvBackup","smart"]` (v4 adds more, see below). A mistake inside one v3 field never fails the round: that part is skipped.

### `siteData` in `/v1/state`, request and response
```json
{ "saved":  { "<page>": {"on": true, "ts": 0, "site":"eporner","title":"…","thumb":"…","dur":1800,"q":1080,"who":["pid"]} },
  "seen":   { "<page>": {"on": true, "ts": 0} },
  "hidden": { "<page>": {"on": true, "ts": 0, "title":"…"} },
  "notHer": { "<pid>|<page>": {"on": true, "ts": 0, "title":"…"} },
  "ignored":{ "w:<workKey>" | "p:<performerId>" | "s:<suggestionId>": {"on": true, "ts": 0} },
  "played": [ {"page":"…","title":"…","site":"…","watched":600,"dur":1800,"who":["pid"],"at":0} ],
  "follows":{ "<siteId>|<channel page>": {"on": true, "ts": 0, "title":"…","site":"…","thumb":"…"} } }
```
- `ts` / `at` in ms, integers. Merge per key: larger `ts` wins, a tie keeps `on: true`. Nothing is deleted, only turned `"on": false` with a newer
  `ts` (always later than the entry it replaces, even when the clock is behind). `title` is left out when unknown.
- `played`: one per `page` and **UTC day** of `at` (`at / 86400000`); the larger `watched` wins, then the later `at`.
- Caps (newest by `ts` / `at`, turned-off entries included; equal stamps: smaller key first): saved 500, seen 6000, hidden 2000, notHer 2000,
  ignored 2000, played 1000, follows 200.
- `follows` (v4): a channel, studio or uploader he follows. The key's page is `https://host/path` without a query, a trailing `/` or `/videos`; `site` is the
  site's name for showing only. Each device looks at them itself (once a day); what is new comes as `alerts` `siteNew`, whose `pid` is `""` when the video
  names nobody of the library. A side that doesn't know `follows` ignores it; it is left out while empty.
- `saved` entries may carry `"was":"<old page>"` (v4): the video at `<old page>` was gone from its site (looked at on two different days) and this one is the
  same video elsewhere. In one step the old entry is turned `on:false` (new `ts`) and the new one gets the **old entry's `ts`**, so it keeps its place in the
  list; `seen` of the old page is set for the new one too. A side replaces only when no entry that is on already has that `was`. When both sides replaced the
  same page before they met, both entries stay in the data and only the one with the smaller page is shown.
- What the TV sends: everything until one of its replies is confirmed (per process), then only entries changed on the TV since, plus the TV's
  copy of any entry the phone sent an older version of. A reply is confirmed when the phone's next `/v1/wait` carries its `change`.
- `"siteDataEmpty": true` in the response: the TV held nothing before this round → the phone sends everything next time. The same field in the
  request asks the TV for everything. A phone that never sent `siteData` / `siteDataEmpty` gets no `siteData`.
- Entries from before v3 have no time: they carry `ts` 1, 2, 3… (their order), so any stamped entry wins over them.
- `ignored` («لا تقترح لي هذا»): out of every suggestion, «لك», discover, alert and personal news row; never out of the library, search or his own
  lists. `p:` also drops works in which **every** performer is ignored. The TV also writes `w:<item key>` for an add-on card without a library work and
  `w:site:<page>` for a site card; the phone keeps keys it doesn't know.

### `tvBackup` — the TV's own settings kept on the phone
- Request `tvBackupHave`: ms of the phone's copy, 0 = none (missing = a phone that keeps none: the TV sends nothing).
- Response `tvBackup`: `{"updated": ms, "data": {"<name>": "<text>"}}` only when newer than `tvBackupHave`. Names: `userSites`, `siteOrder`, `siteEnabled`,
  `watchLocal`, `siteNews`, `rows`, `look` (the palette), `glimpse` (what «لمحات» already showed; v4) (texts are the TV's own; the phone doesn't read them). Changes in `siteNews` / `glimpse` alone count at most every 12 h.
- A TV that never had a library (new install) answers `"tvBackupWant": true` and sends no copy while `tvBackupHave` > 0; the phone puts its copy, same
  shape, in the next request as `tvBackupRestore`. The TV applies it once and only in that state; otherwise it is ignored.
- Never in it: keys, add-on addresses, the VPN, the PIN, cookies.

### `smart` in `/v1/library` (phone → TV)
`"smart": [ {"id","name","kind":"works"|"performers","ids":[…],"count":120} ]` — at most 40 lists of 400 ids, in the phone's order. The TV drops ids it doesn't
have and anyone who is not a confirmed adult. Without it the TV shows the hand-made lists from `lists` + `performers[].lists`.

### `alerts` in the `/v1/state` response (TV → phone)
`[ {"id","kind":"siteNew"|"found","pid","workKey","page","title","thumb","at"} ]`, newest 60, in every reply while there are any. `siteNew` is only a work its studio released in the last 60 days, `id` `siteNew:<work>` (the library key, or `stash:<scene>`), so both devices tell of it once; before 2027-01-01 it was `siteNew:<page>`. The other `id` is
`found:<workKey>`; `workKey` with `found`, and with `siteNew` when it is in the library. Seen, hidden and ignored ones are left out. A new one bumps `change`.

### `POST /v1/remote` (phone → TV)
`{"cmd":"key","key":"up|down|left|right|ok|okLong|back|home|menu|playPause|next|rewind|forward"}` · `{"cmd":"text","text":"…"}` (≤ 200 characters, no control
characters) · `{"cmd":"seek","to":sec}` · `{"cmd":"blackout","on":true|false}` · `{"cmd":"open","route":"watch|library|search|home"}`.
Reply `{"ok":true,"reason":""}` or `{"ok":false,"reason":"locked"|"background"|"bad"}`. `locked` is checked before anything else.
- Handled beside the other endpoints: a key never waits for a library or a state round. `ok` means the button is queued, not that something moved.
- Keys go into the window of the app with the focus, dialogs included; `home` opens the app's first page. More than 8 waiting keys are dropped.
- `text`: replaces what is on the app's on-screen keyboard while one is shown, else is typed at the cursor of the focused text field; no field = `bad`.
- `seek`: `bad` when no video is open.
- `nowPlaying` gains `"blackout": bool` and `"canSeek": bool`. A site video is in it too, with `"page"` = its page and `item.key` = `site:<page>` (`page` is "" for everything else); `/v1/play` pauseCurrent / resumeCurrent and `seek` work on it. It is never written to the watch history.


## v4 — moments, plays, lock, a site video on the TV (Dec 2026)

Everything is optional; an older peer ignores it. New words in `feat` of `/v1/hello`: `"playSite"`, `"lock"`, `"moments"`, `"plays"`. A mistake inside `moments` or
`plays` never fails the round: that part is skipped. (The additions to `siteData` are described with it.)

### `POST /v1/play`, kind `"site"`
`{"kind":"site","page":"https://…","title":"…","thumb":"https://…","site":"eporner","who":["pid"],"startAt":-1}`
- `page`: https and a host with a dot. `who`: his performers in it; every id must be in the TV's library with a birth date that says adult, else `bad`. An empty `who` is allowed.
- `site`: the TV's id of the site, may be "" (the page's host decides). `title`, `thumb` are shown when the TV doesn't know the video.
- `startAt` seconds: -1 = where the TV stopped in it, 0 = from the start. Same reasons as for the other kinds. A site he turned off in the TV's search still opens: he asked for it.

### `POST /v1/remote`, cmd `"lock"`
`{"cmd":"lock"}`: the player stops (its place is saved), the screen goes black, and the PIN lock is behind the black (the first button only lifts the black).
Without a PIN: the player closes, the app's first page, black screen, reply `{"ok":true,"reason":"noPin"}`. While already locked: `ok`. In the background: `ok`, the PIN is asked at the next opening.

### `moments` in `/v1/state`, request and response
`{"<item key | site:<page>>": {"i": WatchItem, "m": {"<whole second>": {"on": true, "ts": 0, "t": "label"}}}}`
- `ts` in ms. Per second: larger `ts` wins, a tie keeps `on: true`. Nothing is deleted, only turned `"on": false` with a newer `ts`. Keys of `m` that are no whole number ≥ 0 are skipped.
- Caps after a merge: 60 seconds per item (newest `ts`, then the smaller second), 400 items (newest `ts` inside, then the smaller key); turned-off ones count.
- `i`: enough to show and play it. No stream address or header is in it. The side whose `i` has a title and a poster keeps its own.
- The phone sends all it has (`{}` when it has none); a phone that leaves the field out gets nothing. The TV answers with the seconds the phone lacks or holds another copy of, and leaves the
  field out when there are none. Both merge what they get, so a lost reply only means it comes again.
- Shown on the TV only when every id in `i.performerIds` is a confirmed adult of the library.

### `plays` in `/v1/state`, request and response
`{"<workKey | item key | site:<page>>": [ms, …]}`: when something was really watched: 60 % of its length, or its end after at least two minutes (or 30 % of a shorter one) of watching.
- One key per play: the library work when it is known, else the item, else `site:<page>`.
- Merge: union in time order; a time less than 6 h after the last kept one is the same play. Newest 50 per key, 3000 keys (latest play first, then the smaller key). Sent and answered like `moments`.

### `facts` of a performer in `/v1/library` (phone → TV, optional)
`"facts": {"hair_color":"BLONDE","eye_color":"BLUE","ethnicity":"CAUCASIAN","breast_type":"NATURAL","tattoos":"yes"}`: the phone's own keys and values (FavCore `Features`), only those it is sure of. The TV's
search by a sentence reads them; without them it goes by her tags and the tags of the works she is alone in.

### `tvBackup`
New name `games` (the two games' numbers). `watchLocal` holds more settings (same loudness, soft start, zoom by site, home by the hour, updates by themselves).


## v5 — watched site videos are works (Dec 2026)

Two more maps in `siteData` (docs/SITE-WORKS.md), optional like the rest; an older peer ignores them and they are left out while empty. No new endpoint, no `feat` word: a side that
finds none simply works them out from `seen`, `played`, `plays` and the history, as before the update.
```json
{ "works": { "<page>": {"on":true,"ts":0,"title":"…","site":"eporner","thumb":"…","dur":1800,"who":["pid"],"at":0,"also":["<page>"],"wk":"<workKey>","wkAt":0} },
  "rated": { "<page>": {"on":true,"ts":0,"r":4.5} } }
```
- `works`: a site video he watched or rated. `at` ms = last watched. `also` = the same video on other pages. `on:false` = another page took its place (rescue; the new entry has the old
  page in `also`). `wk` = the library work it is, `wkAt` = when the **phone** gave that work the seen date and the stars (never before the newest `at` / `rated.ts` it gave). The TV may set `wk` (never `wkAt`); it then also sends the usual
  `work` edits for that key.
- `rated`: his stars, 0.5 … 5; `on:false` = no rating.
- Merge: per key by `ts`, as everywhere in `siteData`. For `works` the winner also takes what only the other one had: empty `title`, `site`, `thumb`, `dur`, `who`; the union of `also`; the
  later `at`; `wk` / `wkAt` when it has none. Caps: 5000 each, newest `ts`.
- **Seen** stays in `seen`. A video is watched when the newest `seen` mark of any of its pages (key + `also`) is on, or when a play (`plays["site:<page>"]`) or `at` is later than the mark
  that turned it off. The day shown is the last play / `at` in the time zone of the device.
- Entries made from older data have `ts: 1`: any real entry wins over them. Both sides may make the same one.
- A rating for a video whose `wk` is in the library belongs to the library work: the TV sends a `work` edit, the phone passes a later `rated` on to the work.
- The snapshot (`/v1/library`) never holds site works: `works`, her official number, `smart` lists and `suggestions` are as before.
- The TV shows a site work only when every id in `who` is in its library (confirmed adults only) and the title passes the rule for results nobody asked a name for.
- Only on the phone and never sent: favourite, note, lists and the criteria of a site work (`mine` in its own file).


## v5 — old watches and the private mark (Dec 2026)
Optional like the rest; docs/RATING-WORKS.md has the meaning.
- `/v1/library` `works[]` gains `"wo": "old"|"YYYY"`: seen long ago, no day (`seen` true, `wd` ""). Left out otherwise. A TV that doesn't know it shows «شفته».
- `work` edit gains the field `wo` with the same values: seen, without a day. It is always **alone** in its edit, never beside `seen`: a phone that doesn't know it leaves the edit pending instead of writing today, and applies it after its update.
  On the TV a new `seen` or `wo` edit of a work takes the place of the pending ones of both kinds. `seen: false` also clears `wo`.
- `siteData.works` entries gain `"wo"` and `"woAt"` (ms, when he said so). Watched later than `woAt` (`at`, `plays`) = that day; otherwise seen without a day. Merge: the pair with the larger `woAt`, whichever entry wins (an older app sends the entry back without them);
  taken back = no `wo` and a larger `woAt`. The `seen` mark of a page that had none gets `ts: 1`, so an older app says «seen, nobody knows when».
- `fx` in `/v1/state`, request and response: `{"<work key | item key | site:<page>>": {"<when>": stamp}}`. `when`: ms, or `1` = nobody knows when, or a year 1950…2200. `stamp`: ms, positive = there, negative = taken away. Merge per `when`: larger absolute stamp, a tie keeps the positive one. Nothing is deleted.
  Two times within 10 minutes are shown as one. Caps: 100 per key, 5000 keys (largest stamp stays, then the smaller `when` / key).
  The TV has `"fx"` in `feat` only while he turned it on there; without it the phone sends nothing. The TV answers with the keys the phone lacks or holds another copy of. Never logged.
- `takes` in `/v1/state`, request and response: `{"<work key | site:<page> | ask>": {"<field>": ["<value>", stamp]}}`; fields in docs/RATING-WORKS.md, part 2. Per field the larger stamp wins, a tie by the larger value; an empty value = taken back. The TV has `"takes"` in `feat`.
  The private fields (`heat`, `at:…`, `min:…`) go only while `"fx"` is in `feat` too: the phone leaves them out, the TV ignores and doesn't send them. The TV answers with what the phone lacks or holds another copy of. Caps: 5000 keys, 400 characters a value. Never logged.

## v6 — «التالي», tonight, a clip with its line (Dec 2026)

Everything is optional; an older peer ignores it. New words in `feat` of `/v1/hello`: `"queue"` (both lists below) and `"playClip"`. A mistake inside a list never fails the round: that part (or that entry) is skipped.

### `playQueue` and `tonight` in `/v1/state`, request and response
`playQueue` is «التالي»: what he chose to play after the current video. (`queue` is and stays the older «للمشاهدة» list of v1, a different thing.) `tonight` is «موعد الليلة». Same shape:
```json
{ "<key>": {"on": true, "ts": 0, "pos": 1.0, "i": WatchItem, "from": "على قد وقتك"} }
```
- `<key>`: the item key of an add-on item, `site:<page>` for a site video, `work:<workKey>` for a library work whose link is looked for when its turn comes. No clips. `i` has no stream address or header.
- Order: smaller `pos` first (then the smaller key). Moving one changes only that one; when no room is left between two, all are numbered again.
- Every entry has its own `ts` (ms, always later than the entry it replaces). Merge per key: larger `ts` wins, a tie keeps `on: true`, then the smaller `pos`. So both sides can edit at once.
- Taken out = `"on": false` with a newer `ts` and without `i`. An item leaves `playQueue` when it **starts** playing on either side (with every entry of the same `workKey`), or when it doesn't play. It leaves `tonight` once it was watched (the rule of `plays`) or finished, and is not shown any more 12 h after its `ts`.
- `from`: the name of the session that filled the list, left out for what he added himself. A new session replaces the entries of the old one and goes before his own.
- Caps after a merge: 100 that are on, 200 that are off, newest `ts` first (then the smaller key).
- The phone sends both lists whole to a TV with `feat` `queue`; the TV answers with the entries the phone lacks or holds another copy of, and leaves the field out when there are none.
- 18+: each side shows and plays only entries that pass its own gate (TV: every id in `performerIds` a confirmed adult of its library; phone: nobody unverified, and the title of a site video passes `SiteGate`). An entry that doesn't pass stays in the data, unseen.
- Order after a video, both apps, both players: `playQueue` → what was running before it (list of site results, channel) → the app's own pick. The sleep timer («نهاية الفيديو») and «لسا تتفرج؟» come before all of them.

### `POST /v1/play`, kind `"clip"` with `line`
`{"kind":"clip","clip":Clip,"startAt":12.5,"line":[Clip, …]}`: the clips after it on the phone, in order, at most 30; sent only to a TV with `feat` `playClip`. The TV plays `clip` from `startAt`, then `line`, then its own feed. Each clip of `line` passes the TV's gate for clips
by itself; one that doesn't is left out. The clips screen takes it from `ClipSession.takeLine(id)`.

## v6 — her works in order, better copies (Dec 2026)

Optional like the rest. New words in `feat` of `/v1/hello`: `"runs"`, `"upgrade"`.

### `runs` in `/v1/state`, request and response
`{"<performer id>": {"on": true, "ts": 0, "k": "<work key>", "o": "2020-05-01"}}`: «أعمالها بالترتيب», how far he is with her.
- `k` = the last work before the one he is at, `o` = its place (day, else `YYYY-MM-99`, `YYYY-99`, `9999` without a date), so the place is found when that work is gone. Both are left out at the first work.
- What he plays or marks as seen after `ts` moves the place on; each side works that out from `plays` and the works, it is not sent.
- Merge per performer: larger `ts`, a tie keeps `on: true`, then the larger `k`. At most 100, newest first. Sent and answered like `moments`; a phone that leaves the field out gets nothing.

### `up` in `siteData.saved` and `siteData.works`
- `up` > 0 with `was` (now also on `works`): this page took the place of `was` because it is the same video in a better picture; `up` = its height. Unlike a rescue the old page still works. The old entry is turned off, the new one has
  the old page in `also` and the old entry's place, stars and marks.
- `up: -1`: he took the old one back. Neither side replaces it again. A side that doesn't know `up` drops it and shows the video as usual.
- One device looks: the phone leaves it to a paired TV with `upgrade` in its `feat` that it synced with in the last three days. Which videos were looked at, and when, stays on the device.
- Taste: the titles of `ignored` entries `w:…` («لا تقترح لي هذا», and «مو ذوقي» after a video closed at once) now count as half a dislike each, on both sides.

## v7 — Arabic captions made by the phone (Dec 2026)

The phone hears the video's words on the device (iOS 26 SpeechTranscriber), translates them on the device, and the TV shows the lines. `feat` has `captions`.

### `captions` in the `/v1/state` response (TV → phone)
`{"key": "<item key | site:page>", "url": "…", "headers": {…}, "len": 1500.0, "pos": 12.0, "home": "<studio | site id>"}`, only while a player is up, «ترجمة عربية» is on there and the video is not whole yet. The TV wakes the long wait when it appears or goes. The address is never logged or stored by the phone.

### `POST /v1/captions` (phone → TV)
Request `{"key", "len", "cues": [{"s": 1.0, "e": 2.5, "t": "…"}], "heard": [[0.0, 240.0]], "status": "…", "done": false}`: always the whole list so far. `heard` = the parts of the video that were heard (a part without cues has no words).
Reply `{"want": {…}}` = the same object with the position now, or nothing when the TV needs no more: the phone stops.
- The phone sends when something new is there, and at least every 6 s, to learn the position. It starts at the position and goes to the end, then the part before it. A video its own player is captioning comes first.
- Both sides keep the lines per `key`; they fit a video whose length differs by at most 3 s. A list with less heard than the TV has is not taken.
- A finished list (`done: true`) for a video the TV did not ask for is kept: the phone made it ahead («جهّز ترجمته»), and the TV shows it later without the phone.

### v8 — the TV makes captions itself (Dec 2026)
`/v1/state` request: `cfAccount`, `cfToken`, `cfModel` (Cloudflare Workers AI): null = not sent, "" = removed on the phone; kept in SecretStore, never logged. With them the TV hears (Whisper) and translates by itself and sends `captions` only when it cannot (no key, no credit, the picture stalled four times).

### v9 — captions made on the TV reach the phone (Dec 2026)
`/v1/state` request: `cfReview` (the model that checks). Response: `captionsMade: [{"key","len","n"}]`, the last 40 videos the TV captioned; `n` grows when the lines get better. `POST /v1/captions {"get": "<key>"}` → `{"track": {"key","len","cues","heard"}}`.
The `track` of that answer also has `about` («نبذة», two lines about the story; "" = none).

### v10 — where her face is (Jan 2027)
A performer may have `face: [x, y, h, r]`: the middle of her face on the first photo and its height (0–1 of the picture), and the picture's width ÷ height. Left out when not known. The TV draws round pictures with it.
