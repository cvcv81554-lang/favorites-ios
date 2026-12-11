package com.favlib.tv.data

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

/**
 * PhotoRepo: https/http refs as is; "file:" refs map to filesDir/photos/<sha256(ref)>.jpg once synced.
 */
class PhotoStore(filesDir: File) : PhotoRepo {

    val dir = File(filesDir, "photos")

    /** File names known to exist; null until [loadIndex] ran (then we fall back to File.exists). */
    @Volatile private var known: MutableSet<String>? = null

    private val _revision = MutableStateFlow(0)
    /**
     * Bumps whenever photos were added or removed. Not part of the PhotoRepo contract; UI code that
     * wants to re-resolve `model(ref)` after a sync can collect `(Graph.photos as? PhotoStore)?.revision`.
     */
    override val revision: StateFlow<Int> = _revision.asStateFlow()

    override fun model(ref: String): Any? {
        if (ref.isEmpty()) return null
        if (ref.startsWith("https://") || ref.startsWith("http://")) return ref
        if (!ref.startsWith("file:")) return null
        val f = fileFor(ref)
        val k = known
        val exists = if (k != null) k.contains(f.name) else f.exists()
        return if (exists) f else null
    }

    fun fileFor(ref: String): File = File(dir, nameFor(ref))

    fun has(ref: String): Boolean {
        val name = nameFor(ref)
        val k = known
        return if (k != null) k.contains(name) else File(dir, name).exists()
    }

    fun count(): Int = known?.size ?: (dir.list()?.count { it.endsWith(".jpg") } ?: 0)

    /** Lists the photo folder once (background thread). */
    fun loadIndex() {
        dir.mkdirs()
        val set: MutableSet<String> = ConcurrentHashMap.newKeySet()
        val names = dir.list() ?: emptyArray()
        for (name in names) {
            if (name.endsWith(".jpg")) {
                set.add(name)
            } else if (name.endsWith(".tmp")) {
                File(dir, name).delete()   // leftover of an interrupted write
            }
        }
        known = set
    }

    /** Stores one JPEG atomically. Returns false for an empty / non-JPEG payload or an I/O error. */
    fun store(ref: String, jpeg: ByteArray): Boolean {
        if (!ref.startsWith("file:") || jpeg.size < 4) return false
        // JPEG SOI marker FF D8
        if (jpeg[0] != 0xFF.toByte() || jpeg[1] != 0xD8.toByte()) return false
        return try {
            val f = fileFor(ref)
            JsonFile.writeAtomic(f, jpeg)
            known?.add(f.name)
            _revision.value = _revision.value + 1
            true
        } catch (t: Throwable) {
            FavLog.e("photo store failed", t)
            false
        }
    }

    /** Deletes stored photos no longer referenced by the library. */
    fun prune(referenced: Collection<String>) {
        val keep = referenced.mapTo(HashSet()) { nameFor(it) }
        var removed = 0
        dir.list()?.forEach { name ->
            if (name.endsWith(".jpg") && name !in keep) {
                if (File(dir, name).delete()) {
                    known?.remove(name)
                    removed++
                }
            }
        }
        if (removed > 0) {
            _revision.value = _revision.value + 1
            FavLog.i("pruned $removed photos")
        }
    }

    companion object {
        fun nameFor(ref: String): String = sha256Hex(ref) + ".jpg"

        fun sha256Hex(s: String): String {
            val d = MessageDigest.getInstance("SHA-256").digest(s.toByteArray(Charsets.UTF_8))
            val sb = StringBuilder(d.size * 2)
            for (b in d) {
                val v = b.toInt() and 0xFF
                sb.append("0123456789abcdef"[v ushr 4])
                sb.append("0123456789abcdef"[v and 0x0F])
            }
            return sb.toString()
        }
    }
}
