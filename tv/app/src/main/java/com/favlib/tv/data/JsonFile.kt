package com.favlib.tv.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.KSerializer
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/** A JSON file in app-private storage, written atomically (temp file + rename). */
class JsonFile<T>(val file: File, private val serializer: KSerializer<T>) {

    /** The decoded file, or null when it is missing or unreadable (logged, never thrown). */
    fun read(): T? {
        if (!file.exists()) return null
        return try {
            DataJson.json.decodeFromString(serializer, file.readText(Charsets.UTF_8))
        } catch (t: Throwable) {
            FavLog.e("read failed: ${file.name}", t)
            null
        }
    }

    fun write(value: T) {
        val bytes = DataJson.json.encodeToString(serializer, value).toByteArray(Charsets.UTF_8)
        writeAtomic(file, bytes)
    }

    companion object {
        /** Writes [bytes] to a temp file next to [target], syncs it, then renames it over [target]. */
        fun writeAtomic(target: File, bytes: ByteArray) {
            target.parentFile?.mkdirs()
            val tmp = File(target.parentFile, target.name + ".tmp")
            FileOutputStream(tmp).use { out ->
                out.write(bytes)
                out.flush()
                out.fd.sync()
            }
            try {
                Files.move(
                    tmp.toPath(), target.toPath(),
                    StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE,
                )
            } catch (t: Throwable) {
                // Same directory, so a plain rename is still atomic on POSIX file systems.
                if (!tmp.renameTo(target)) {
                    tmp.delete()
                    throw t
                }
            }
        }
    }
}

/**
 * Coalesces many "something changed" signals into one background write after [delayMs].
 * [write] runs on the scope's dispatcher (IO) and must read the current state itself.
 */
class DebouncedSaver(
    private val scope: CoroutineScope,
    private val delayMs: Long,
    private val name: String,
    private val write: () -> Unit,
) {
    private val lock = Any()
    private val writeLock = Any()
    private var job: Job? = null
    @Volatile private var dirty = false

    fun schedule() {
        synchronized(lock) {
            dirty = true
            job?.cancel()
            job = scope.launch {
                delay(delayMs)
                runWrite()
            }
        }
    }

    /** Writes now on the calling thread if anything is pending (call from a background thread). */
    fun flush() {
        synchronized(lock) {
            job?.cancel()
            job = null
        }
        runWrite()
    }

    private fun runWrite() {
        synchronized(writeLock) {
            if (!dirty) return
            dirty = false
            try {
                write()
            } catch (t: Throwable) {
                dirty = true
                FavLog.e("save failed: $name", t)
            }
        }
    }
}
