package com.favlib.tv.sync

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.FavLog
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.LibraryStore
import com.favlib.tv.data.PhotoStore
import com.favlib.tv.data.WatchStore
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import java.util.Base64

/**
 * The protocol of tv/SYNC.md, independent of the HTTP library: sealed bytes in, sealed bytes out.
 * Requests are handled one at a time (the phone runs one round at a time anyway).
 */
class SyncHandler(
    private val library: LibraryStore,
    private val watch: WatchStore,
    private val photos: PhotoStore,
    private val pairing: PairingStore,
    private val tvVersion: String,
) {
    class Reply(val status: Int, val body: ByteArray = ByteArray(0))

    private val lock = Any()

    /** file: refs the last snapshot needs that we do not have yet (for status.photosPending). */
    private var missing: LinkedHashSet<String> = LinkedHashSet()

    fun handle(path: String, tvHeader: String?, body: ByteArray): Reply =
        synchronized(lock) { handleLocked(path, tvHeader, body) }

    private fun handleLocked(path: String, tvHeader: String?, body: ByteArray): Reply {
        if (path !in PATHS) return Reply(404)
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
            val json = when (path) {
                "/v1/hello" -> hello(plain)
                "/v1/library" -> libraryIn(plain)
                "/v1/photos" -> photosIn(plain)
                "/v1/state" -> state(plain)
                else -> return Reply(404)
            }
            Reply(200, Crypto.pack(key, json.toByteArray(Charsets.UTF_8)))
        } catch (e: SerializationException) {
            FavLog.w("sync $path: bad JSON", e)
            Reply(400)
        } catch (e: IllegalArgumentException) {
            // kotlinx.serialization reports some decoding errors as IllegalArgumentException
            FavLog.w("sync $path: bad request", e)
            Reply(400)
        } catch (t: Throwable) {
            FavLog.e("sync $path failed", t)
            pairing.onError("صار خطأ أثناء المزامنة")
            Reply(500)
        }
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
        val req = decode(StateRequest.serializer(), plain)
        library.acknowledge(req.appliedEdits)
        val merged = watch.mergeFromPhone(
            addons = req.addons,
            rdKey = req.rdKey,
            prefs = req.watchPrefs,
            history = req.history,
            queue = req.queue,
            fixes = req.fixes,
        )
        val resp = StateResponse(
            history = merged.history,
            queue = merged.queue,
            fixes = merged.fixes,
            edits = library.pendingEdits(),
        )
        pairing.onStateDone()
        return encode(StateResponse.serializer(), resp)
    }

    companion object {
        val PATHS = setOf("/v1/hello", "/v1/library", "/v1/photos", "/v1/state")
    }
}
