package com.favlib.tv

import androidx.test.core.app.ApplicationProvider
import com.favlib.tv.data.*
import com.favlib.tv.sites.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [30], application = android.app.Application::class)
class LiveSitesTest {
    private val names = listOf("Mia Malkova", "Angela White", "Abella Danger")
    private fun setup() {
        val snap = MutableStateFlow(LibrarySnapshot(performers = listOf(Performer("a", names[0], birth = "1992-07-01", fav = true, rating = 5.0))))
        Graph.library = java.lang.reflect.Proxy.newProxyInstance(javaClass.classLoader, arrayOf(LibraryRepo::class.java)) { _, m, _ ->
            if (m.name == "getSnapshot") snap else null } as LibraryRepo
        Sites.init(ApplicationProvider.getApplicationContext())
    }
    private fun say(s: String) = println("LIVE $s")
    private val extra = java.util.Collections.synchronizedList(ArrayList<SiteDef>())
    private fun register(d: SiteDef) = synchronized(extra) { extra += d; Sites.setExtra(extra.toList()) }

    /** Only the site, counts and ok/failed are ever printed: the repo and its logs are public. */
    private suspend fun numbers(tag: String, d: SiteDef) {
        for ((i, n) in names.withIndex()) {
            val hits = withTimeoutOrNull(40_000) { runCatching { Sites.searchForTest(d, n) }.getOrNull() } ?: emptyList()
            val slug = n.lowercase()
            val right = hits.filter { h -> slug in h.title.lowercase() || h.names.any { it.equals(n, true) } || slug.replace(' ', '-') in h.page.lowercase() }
            var ok = 0; var tried = 0; var sec = 0
            if (i == 1) for (h in right.sortedByDescending { it.durSec }.take(2)) {
                tried++
                if ((withTimeoutOrNull(30_000) { SiteFacts.read(h) }?.d ?: 0) > 0) sec++
                val m = withTimeoutOrNull(30_000) { runCatching { Extract.quick(h.page) }.getOrNull() }?.media ?: continue
                val good = withTimeoutOrNull(20_000) { runCatching {
                    m.client().newCall(okhttp3.Request.Builder().url(m.url).apply { m.headers.forEach { (k, v) -> header(k, v) } }.header("Range", "bytes=0-1000").build()).execute()
                        .use { it.isSuccessful && !it.header("Content-Type").orEmpty().startsWith("text/html") }
                }.getOrDefault(false) } ?: false
                if (good) ok++
            }
            say("$tag try=${i + 1} n=${hits.size} right=${right.size} length=${hits.count { it.durSec > 0 }} whole=${right.count { it.durSec >= 1080 }} hd=${hits.count { it.q >= 720 }}" + if (i == 1) " pageLength=$sec/$tried plays=$ok/$tried" else "")
        }
    }

    @Test fun hosts() = runBlocking(Dispatchers.IO) {
        setup()
        val gate = Semaphore(6)
        (UserSites.READY.takeLast(21)).map { h -> async { gate.withPermit {
            val r = withTimeoutOrNull(110_000) { runCatching { UserSites.examine(h, names) }.getOrNull() }
            say("$h ${r?.test ?: "TIMEOUT"}")
            r?.def()?.let { d -> register(d); numbers(h, d) }
            Unit
        } } }.awaitAll()
        for (id in listOf("xozilla", "tube8")) numbers("=$id", Sites.builtin.first { it.id == id })
    }
}
