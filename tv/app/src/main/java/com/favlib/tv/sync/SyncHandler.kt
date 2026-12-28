package com.favlib.tv.sync

import com.favlib.tv.clips.ClipMarks
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.ClipRepo
import com.favlib.tv.data.DataJson
import com.favlib.tv.data.FavLog
import com.favlib.tv.data.Graph
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.LibraryStore
import com.favlib.tv.data.PhotoStore
import com.favlib.tv.data.RemoteBus
import com.favlib.tv.data.RemotePlay
import com.favlib.tv.data.WatchStore
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.SerializationException
import java.io.File
import java.util.Base64

/**
 * The protocol of tv/SYNC.md, independent of the HTTP library: sealed bytes in, sealed bytes out.
 * Requests are handled one at a time (the phone runs one round at a time anyway), except `/v1/wait`,
 * which blocks only its own server thread (at most [LiveWait.MAX_WAITERS] at once) and never the lock.
 */
class SyncHandler(
    private val library: LibraryStore,
    private val watch: WatchStore,
    private val photos: PhotoStore,
    private val pairing: PairingStore,
    private val tvVersion: String,
    /** True while the TV app is in the foreground (`/v1/play` only works then). */
    private val isForeground: () -> Boolean = { true },
    /** App-private dir for the clips rev; null = keep it in memory only. */
    dir: File? = null,
    /** v3 `/v1/remote`: does the command, "" = done, else the reason (ui/RemoteHands.kt). */
    private val remote: (RemoteCommand) -> String = { "background" },
) {
    class Reply(val status: Int, val body: ByteArray = ByteArray(0))

    private val lock = Any()
    private val waits = WaitGate(LiveWait.MAX_WAITERS)

    private val clipsRevFile: File? = dir?.let { File(it, "clips_rev.txt") }
    @Volatile private var clipsRevLoaded = false
    @Volatile private var clipsRev: String = ""

    /** file: refs the last snapshot needs that we do not have yet (for status.photosPending). */
    private var missing: LinkedHashSet<String> = LinkedHashSet()

    fun handle(path: String, tvHeader: String?, body: ByteArray): Reply {
        if (path !in PATHS) return Reply(404)
        // The long-poll must not hold the lock: other requests (the state round it triggers) run meanwhile.
        if (path == PATH_WAIT) return process(path, tvHeader, body) { waitIn(it) }
        // a button must not wait behind a library that is being read
        if (path == PATH_REMOTE) return process(path, tvHeader, body) { remoteIn(it) }
        return synchronized(lock) { process(path, tvHeader, body) { handleLocked(path, it) } }
    }

    /** Checks the key / header, opens the body, runs [block] and seals its JSON; maps errors to status codes. */
    private inline fun process(path: String, tvHeader: String?, body: ByteArray, block: (ByteArray) -> String?): Reply {
        val key = pairing.keyBytes()
        if (key.size != Crypto.KEY_SIZE) return Reply(503)
        // Requests meant for another TV are rejected; a missing header is tolerated (GCM still authenticates).
        if (tvHeader != null && tvHeader.isNotEmpty() && tvHeader != pairing.tvId) return Reply(401)

        val plain = try {
            Crypto.unpack(key, body)
        } catch (e: CryptoException) {
            FavLog.w("sync $path: body did not open")
            if (tvHeader == pairing.tvId) pairing.onAuthFailed()
            return Reply(401)
        } catch (e: Exception) {
            FavLog.w("sync $path: bad gzip", e)
            return Reply(400)
        }

        return try {
            val json = block(plain) ?: return Reply(404)
            Reply(200, Crypto.pack(key, json.toByteArray(Charsets.UTF_8)))
        } catch (e: SerializationException) {
            // Class name only: the message quotes the JSON input (rdKey, add-on tokens, Stash apikey…).
            FavLog.w("sync $path: bad JSON (${e.javaClass.simpleName})")
            Reply(400)
        } catch (e: IllegalArgumentException) {
            // kotlinx.serialization reports some decoding errors as IllegalArgumentException (same rule: no message)
            FavLog.w("sync $path: bad request (${e.javaClass.simpleName})")
            Reply(400)
        } catch (t: Throwable) {
            FavLog.e("sync $path failed", t)
            pairing.onError("صار خطأ أثناء المزامنة")
            Reply(500)
        }
    }

    /** null = unknown path (404). */
    private fun handleLocked(path: String, plain: ByteArray): String? = when (path) {
        "/v1/hello" -> hello(plain)
        "/v1/library" -> libraryIn(plain)
        "/v1/photos" -> photosIn(plain)
        "/v1/state" -> state(plain)
        PATH_CLIPS -> clipsIn(plain)
        PATH_PLAY -> play(plain)
        PATH_CAPTIONS -> encode(com.favlib.tv.data.CaptionsResponse.serializer(), com.favlib.tv.data.Captions.receive(decode(com.favlib.tv.data.CaptionsRequest.serializer(), plain)))
        else -> null
    }

    private fun <T> decode(ser: KSerializer<T>, plain: ByteArray): T =
        DataJson.json.decodeFromString(ser, String(plain, Charsets.UTF_8))

    private fun <T> encode(ser: KSerializer<T>, value: T): String = DataJson.json.encodeToString(ser, value)

    private fun hello(plain: ByteArray): String {
        val req = decode(HelloRequest.serializer(), plain)
        FavLog.i("hello from phone app ${req.appVersion}")
        pairing.onHello(req.phone)
        return encode(
            HelloResponse.serializer(),
            HelloResponse(
                tvId = pairing.tvId,
                name = PairingStore.TV_NAME,
                tvVersion = tvVersion,
                libraryRev = library.rev,
                photos = photos.count(),
                pendingEdits = library.pendingCount(),
                clipsRev = currentClipsRev(),
                feat = HelloResponse.features(com.favlib.tv.data.Fx.on.value),
            ),
        )
    }

    private fun libraryIn(plain: ByteArray): String {
        val snap = decode(LibrarySnapshot.serializer(), plain)
        library.replaceSnapshot(snap)
        val refs = Merge.photoRefsInOrder(snap)
        // Drop photos the library no longer references (before computing what is missing).
        photos.prune(refs)
        val need = refs.filterNot { photos.has(it) }
        missing = LinkedHashSet(need)
        FavLog.i("library rev=${snap.rev} performers=${snap.performers.size} works=${snap.works.size} missingPhotos=${need.size}")
        pairing.onLibrary(need.size)
        return encode(LibraryResponse.serializer(), LibraryResponse(ok = true, missingPhotos = need))
    }

    private fun photosIn(plain: ByteArray): String {
        val req = decode(PhotosRequest.serializer(), plain)
        var stored = 0
        val decoder = Base64.getMimeDecoder()
        for (ph in req.photos) {
            val bytes = try {
                decoder.decode(ph.jpeg)
            } catch (e: IllegalArgumentException) {
                null
            }
            if (bytes != null && photos.store(ph.ref, bytes)) {
                stored++
                missing.remove(ph.ref)
            }
        }
        pairing.onPhotos(missing.size)
        return encode(PhotosResponse.serializer(), PhotosResponse(ok = true, stored = stored))
    }

    private fun state(plain: ByteArray): String {
        // Read first: a TV change made while this round merges then stays ahead of the phone's `since`,
        // so its next /v1/wait wakes at once instead of missing it.
        val change = RemoteBus.changed.value
        val req = decode(StateRequest.serializer(), plain)
        library.acknowledge(req.appliedEdits)
        com.favlib.tv.discover.DiscoverKeys.fromPhone(req.stashdbKey, req.tpdbKey)
        com.favlib.tv.data.CaptionCloud.fromPhone(req.cfAccount, req.cfToken, req.cfModel, req.cfReview)
        val merged = watch.mergeFromPhone(
            addons = req.addons,
            rdKey = req.rdKey,
            prefs = req.watchPrefs,
            history = req.history,
            queue = req.queue,
            fixes = req.fixes,
            prefsUpdated = req.prefsUpdated,
            addonsUpdated = req.addonsUpdated,
        )
        // v2 marks: only for a phone that sent them (a v1 phone gets the v1 reply). Only what the phone
        // lacks or holds an older copy of goes back (not the whole merged map).
        val phoneMarks = req.clipMarks
        val marks: Map<String, ClipMark>? =
            if (phoneMarks == null) null else clipsOrNull()?.mergeMarks(phoneMarks)?.let { ClipMarks.newerThan(it, phoneMarks) }
        val site = quiet("siteData") {
            com.favlib.tv.sites.SiteMarks.exchange(
                req.siteData?.let { DataJson.json.decodeFromJsonElement(com.favlib.tv.sites.SiteData.serializer(), it) }, req.siteDataEmpty, change)
        }
        val backup = quiet("tvBackup") {
            TvBackup.round(req.tvBackupHave, req.tvBackupRestore?.let { DataJson.json.decodeFromJsonElement(TvBackupData.serializer(), it) })
        }
        val resp = StateResponse(
            history = merged.history,
            queue = merged.queue,
            fixes = merged.fixes,
            edits = library.pendingEdits(),
            clipMarks = marks,
            prefs = merged.prefs,
            prefsUpdated = merged.prefsUpdated,
            addons = merged.addons,
            addonsUpdated = merged.addonsUpdated,
            nowPlaying = RemoteBus.nowPlaying.value?.copy(blackout = com.favlib.tv.player.Blackout.on),
            captions = com.favlib.tv.data.Captions.want,
            captionsMade = com.favlib.tv.data.Captions.madeHere(),
            change = change,
            siteData = site?.siteData,
            siteDataEmpty = site?.empty,
            tvBackup = backup?.first,
            tvBackupWant = backup?.second?.takeIf { it },
            moments = quiet("moments") {
                com.favlib.tv.data.Moments.exchange(req.moments?.let { DataJson.json.decodeFromJsonElement(MapSerializer(String.serializer(), com.favlib.tv.data.MomentItem.serializer()), it) })
            },
            plays = quiet("plays") {
                com.favlib.tv.data.Moments.exchangePlays(req.plays?.let { DataJson.json.decodeFromJsonElement(MapSerializer(String.serializer(), ListSerializer(Long.serializer())), it) })
            },
            playQueue = quiet("playQueue") { com.favlib.tv.data.PlayQueue.exchange(lineOf(req.playQueue)) },
            tonight = quiet("tonight") { com.favlib.tv.data.Tonight.exchange(lineOf(req.tonight)) },
            runs = quiet("runs") {
                com.favlib.tv.data.SeriesRuns.exchange(req.runs?.let { DataJson.json.decodeFromJsonElement(MapSerializer(String.serializer(), com.favlib.tv.watch.SeriesRun.serializer()), it) })
            },
            fx = quiet("marks") {
                com.favlib.tv.data.Fx.exchange(req.fx?.let { DataJson.json.decodeFromJsonElement(MapSerializer(String.serializer(), MapSerializer(String.serializer(), Long.serializer())), it) })
            },
            takes = quiet("takes") { com.favlib.tv.data.Takes.exchange(req.takes) },
            alerts = quiet("alerts") { Alerts.current(library.snapshot.value) }?.ifEmpty { null },
        )
        pairing.onStateDone()
        return encode(StateResponse.serializer(), resp)
    }

    /** One entry that can't be read is skipped, not the list. */
    private fun lineOf(j: kotlinx.serialization.json.JsonElement?): Map<String, com.favlib.tv.data.LineEntry>? =
        (j as? kotlinx.serialization.json.JsonObject)?.mapNotNull { (k, v) ->
            try { k to DataJson.json.decodeFromJsonElement(com.favlib.tv.data.LineEntry.serializer(), v) } catch (e: IllegalArgumentException) { null }
        }?.toMap()

    /** The v3 parts are extras: one that fails is left out, the round goes on. */
    private fun <T> quiet(name: String, block: () -> T): T? = try { block() } catch (e: Exception) {
        FavLog.w("sync $name: ${e.javaClass.simpleName}")
        null
    }

    private fun remoteIn(plain: ByteArray): String {
        val req = decode(RemoteCommand.serializer(), plain)
        val reason = RemoteRules.refuse(req, isForeground(), RemoteBus.locked.value) ?: remote(req)
        return encode(PlayResponse.serializer(), PlayResponse(ok = reason.isEmpty() || reason == RemoteRules.NO_PIN, reason = reason))
    }

    // ---- v2 ----

    /** Long-poll: returns when RemoteBus.changed moves past `since`, or after 25 s. Runs outside [lock]. */
    private fun waitIn(plain: ByteArray): String {
        val req = decode(WaitRequest.serializer(), plain)
        com.favlib.tv.sites.SiteMarks.confirmed(req.since)
        val change = if (waits.tryEnter()) {
            try {
                LiveWait.await(RemoteBus.changed, req.since, LiveWait.MAX_WAIT_MS)
            } finally {
                waits.exit()
            }
        } else {
            RemoteBus.changed.value   // too many open waits: answer at once (the phone backs off)
        }
        return encode(WaitResponse.serializer(), WaitResponse(change = change, pending = LiveWait.pending(req.since, change)))
    }

    private fun clipsIn(plain: ByteArray): String {
        val req = decode(ClipsRequest.serializer(), plain)
        val clips = req.clips
            .filter { it.id.isNotBlank() && it.url.startsWith("https://") }
            .distinctBy { it.id }
            .take(MAX_CLIPS)
        val repo = clipsOrNull() ?: return encode(ClipsResponse.serializer(), ClipsResponse(ok = false, stored = 0))
        repo.replaceFromPhone(clips)
        setClipsRev(req.rev.take(128))
        FavLog.i("clips from phone: ${clips.size}")
        return encode(ClipsResponse.serializer(), ClipsResponse(ok = true, stored = clips.size))
    }

    /** «شغّل على التلفزيون»: handed to the UI shell through RemoteBus.play, only while the app is on screen. */
    private fun play(plain: ByteArray): String {
        val req = decode(RemotePlay.serializer(), plain)
        val control = req.kind == "resumeCurrent" || req.kind == "pauseCurrent"
        val valid = when (req.kind) {
            "resumeCurrent", "pauseCurrent" -> !req.workKey.isNullOrBlank() && req.workKey == RemoteBus.nowPlaying.value?.item?.key
            "item" -> req.item?.key?.isNotEmpty() == true
            "work" -> req.workKey?.isNotEmpty() == true
            "clip" -> req.clip?.url?.startsWith("https://") == true
            "site" -> RemoteRules.site(req) { id -> library.performer(id)?.birth }
            else -> false
        }
        val reply = when {
            !valid -> PlayResponse(ok = false, reason = "bad")
            !isForeground() || RemoteBus.play.subscriptionCount.value == 0 -> PlayResponse(ok = false, reason = "background")
            RemoteBus.locked.value -> PlayResponse(ok = false, reason = "locked")
            control -> if (RemoteBus.controls.subscriptionCount.value > 0 && RemoteBus.controls.tryEmit(req))
                PlayResponse(ok = true) else PlayResponse(ok = false, reason = "busy")
            RemoteBus.play.tryEmit(req) -> PlayResponse(ok = true)
            else -> PlayResponse(ok = false, reason = "busy")
        }
        FavLog.i("play request kind=${req.kind} ok=${reply.ok} ${reply.reason}")
        return encode(PlayResponse.serializer(), reply)
    }

    private fun clipsOrNull(): ClipRepo? = try {
        Graph.clips
    } catch (e: UninitializedPropertyAccessException) {
        null
    }

    /** The stored rev, or "" while we hold no phone clips (so the phone sends them again). */
    private fun currentClipsRev(): String {
        loadClipsRev()
        val repo = clipsOrNull() ?: return ""
        return if (repo.phoneClips.value.isEmpty()) "" else clipsRev
    }

    private fun loadClipsRev() {
        if (clipsRevLoaded) return
        clipsRevLoaded = true
        val f = clipsRevFile ?: return
        clipsRev = try {
            if (f.exists()) f.readText(Charsets.UTF_8).trim() else ""
        } catch (t: Throwable) {
            FavLog.w("clips rev unreadable", t)
            ""
        }
    }

    private fun setClipsRev(rev: String) {
        clipsRevLoaded = true
        clipsRev = rev
        val f = clipsRevFile ?: return
        try {
            JsonFile.writeAtomic(f, rev.toByteArray(Charsets.UTF_8))
        } catch (t: Throwable) {
            FavLog.w("clips rev not saved", t)
        }
    }

    companion object {
        const val PATH_WAIT = "/v1/wait"
        const val PATH_CLIPS = "/v1/clips"
        const val PATH_PLAY = "/v1/play"
        const val PATH_REMOTE = "/v1/remote"
        const val PATH_CAPTIONS = "/v1/captions"
        val PATHS = setOf("/v1/hello", "/v1/library", "/v1/photos", "/v1/state", PATH_WAIT, PATH_CLIPS, PATH_PLAY, PATH_REMOTE, PATH_CAPTIONS)
        private const val MAX_CLIPS = 400
    }
}
