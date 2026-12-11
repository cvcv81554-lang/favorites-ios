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
      "status": "active|retired|returned|unknown",  "statusLabel": "نشطة"
  } ],
  "works": [ {
      "key": "…",              // WorkGroup.key from the phone (stable)
      "t": "title", "s": "studio", "d": "2026-11-26", "y": "2026",
      "p": "poster ref (https or file:)", "u": "scene url", "ds": "description", "du": 1860,
      "r": 0, "seen": false, "wd": "", "q": false, "upc": false, "fav": false,
      "tg": ["tag"], "who": ["performerId", "…"]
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
- `history`: union by `item.key`; for a key on both sides keep the one with the larger `updated`. Both sides then keep only the **newest 250 entries by `updated`** (the phone always did; without the same cap on the TV the trimmed entries would ping-pong).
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
The phone applies edits in `ts` order to every record of the work group (same as its quick-edit path), saves, and reports their ids in the next `/v1/state` call (`appliedEdits`). It then sends a fresh `/v1/library` because its rev changed.

## Shared JSON shapes (must match iOS Codable)
`WMeta`: `{ "id","type","name","poster","background","releaseInfo","posterShape","description","cast":[…] }` (all strings except cast)
`WatchItem`: `{ "key","title","date","poster","performerIds":[…],"metas":[WMeta…],"workKey": string|null,"studio" }`
`WatchProgress`: `{ "item": WatchItem, "pos": Double, "len": Double, "updated": Double(seconds since 1970), "done": Bool, "streamURL": "", "headers": {} }`
Note: iOS encodes `Double` timestamps in **seconds**; edits/rev use **milliseconds** Int64.

## One sync round (phone)
1. `hello` → 2. if `libraryRev != myRev` → `library`, then photos loop → 3. `state` (merge response into local history/queue/fixes, apply `edits`, remember their ids) → 4. if edits were applied → `library` again (new rev) and next round sends `appliedEdits`.
The round runs at app foreground, after pairing, from «زامن الحين», and at most every 60 s while the phone app stays open (only if anything changed or the TV has pending edits).

## Versioning
Every body has implicit v1. Unknown fields must be ignored on both sides. A breaking change bumps the path to `/v2/…`.
