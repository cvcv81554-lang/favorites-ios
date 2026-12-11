package com.favlib.tv.tvhome

import android.net.Uri

/**
 * `favtv://watch/<url-encoded item key>` links used by the Android TV «Play Next» row.
 * The key is one encoded path segment ("/" becomes %2F), so `Uri.decode(uri.encodedPath.trim('/'))`
 * — what MainActivity does — gives the item key back.
 */
object DeepLinks {
    const val SCHEME = "favtv"
    const val HOST = "watch"

    fun uriFor(itemKey: String): Uri = Uri.Builder().scheme(SCHEME).authority(HOST).appendPath(itemKey).build()

    /** The item key of a favtv://watch/… link, else null. */
    fun itemKey(uri: Uri?): String? {
        if (uri == null || !SCHEME.equals(uri.scheme, ignoreCase = true) || !HOST.equals(uri.host, ignoreCase = true)) return null
        return uri.pathSegments.firstOrNull()?.takeIf { it.isNotBlank() }
    }
}
