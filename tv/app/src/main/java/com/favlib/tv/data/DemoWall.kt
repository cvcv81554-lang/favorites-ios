package com.favlib.tv.data

import java.io.IOException
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Demo mode (CI screenshots, `--ez demo true`) never asks a real site. The wall sits in the one HTTP client every other client
 * is made from ([com.favlib.tv.watch.AddonClient.http]: sites, players, pictures, previews) and in front of the WebViews; only
 * the test machine and the placeholder pictures / clips of [DemoData] pass. Invented answers: `DemoSites`.
 */
object DemoWall : Interceptor {
    private val open = setOf("127.0.0.1", "localhost", "10.0.2.2", "picsum.photos", "interactive-examples.mdn.mozilla.net", "www.w3schools.com", "samplelib.com")

    fun allows(url: String, demo: Boolean = DemoLaunch.active): Boolean {
        if (!demo || url.startsWith("file:") || url == "about:blank") return true
        val h = url.toHttpUrlOrNull()?.host ?: return false
        return h in open || h.endsWith(".picsum.photos")
    }

    override fun intercept(chain: Interceptor.Chain): Response {
        if (!allows(chain.request().url.toString())) throw IOException("demo: no network")
        return chain.proceed(chain.request())
    }
}
