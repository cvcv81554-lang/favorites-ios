package com.favlib.tv.data

import android.util.Log
import kotlinx.serialization.json.Json

/** The one JSON configuration used for files on disk and for the sync wire format (tv/SYNC.md). */
object DataJson {
    val json: Json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = false
    }
}

/**
 * Logging for the data/sync layer (tag "FavSync").
 * Never pass keys, rdKey or library contents here.
 * Falls back to stdout so pure classes also work in JVM unit tests (android.util.Log is a stub there).
 */
internal object FavLog {
    private const val TAG = "FavSync"

    fun i(msg: String) {
        try {
            Log.i(TAG, msg)
        } catch (ignored: Throwable) {
            println("I/$TAG: $msg")
        }
    }

    fun w(msg: String, t: Throwable? = null) {
        try {
            Log.w(TAG, msg, t)
        } catch (ignored: Throwable) {
            println("W/$TAG: $msg ${t?.javaClass?.simpleName ?: ""}")
        }
    }

    fun e(msg: String, t: Throwable? = null) {
        try {
            Log.e(TAG, msg, t)
        } catch (ignored: Throwable) {
            println("E/$TAG: $msg ${t?.javaClass?.simpleName ?: ""}")
        }
    }
}
