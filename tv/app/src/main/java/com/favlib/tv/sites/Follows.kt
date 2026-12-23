package com.favlib.tv.sites

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** «تابع»: channels and studios of the sites. Kept in [SiteMarks] (shared with the phone), looked at once a day by [SiteNews]. */
object Follows {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _said = MutableStateFlow("")
    /** What the last «تابع» came to. */
    val said: StateFlow<String> = _said
    fun clear() { _said.value = "" }

    private fun def(url: String): SiteDef? = Sites.byHost(Capture.host(if ("://" in url) url else "https://" + url.trim()))

    /** A pasted channel page of a site the app knows; null = [text] is something else. */
    fun parse(text: String): Pair<SiteDef, String>? {
        val d = def(text) ?: return null
        val u = Channels.clean(text) { h -> Sites.byHost(h)?.id == d.id } ?: return null
        return d to u
    }

    fun add(text: String) {
        val (d, u) = parse(text) ?: run { _said.value = "هذا مو رابط قناة. افتح صفحة القناة أو الاستديو في الموقع والصق رابطها"; return }
        if (SiteMarks.follows(d.id, u)) { _said.value = "تتابعها من قبل"; return }
        _said.value = "أفتح القناة…"
        scope.launch {
            val got = Sites.channelLimited(d, u)
            _said.value = when {
                got == null -> "ما قدرت أفتح ${d.name} الحين. تأكد إنه مفعّل وجرّب بعد شوي"
                got.first.isEmpty() -> "فتحت الصفحة بس ما لقيت فيها فيديوهات"
                else -> { SiteMarks.follow(d, SiteChannel(u, got.second.ifEmpty { Channels.slug(u) }), got.first.first().thumb); look(); "تابعتها، وجديدها يطلع لك" }
            }
        }
    }

    /** The channel of a video: known from its page, else the page is read. null = the page names none. */
    suspend fun of(h: SiteHit): SiteChannel? {
        SiteFacts.get(h.page)?.takeIf { it.v >= 1 }?.let { f -> return if (f.chan.isEmpty()) null else SiteChannel(f.chan, f.chanName) }
        val f = Sites.openPage(h)?.fact ?: return null
        return if (f.chan.isEmpty()) null else SiteChannel(f.chan, f.chanName)
    }

    /** From a card's menu. [say] is called on a background thread. */
    fun fromVideo(h: SiteHit, say: (String) -> Unit) {
        scope.launch {
            val c = of(h)
            when {
                c == null -> say("صفحة الفيديو ما تذكر قناة أو استديو")
                SiteMarks.follows(h.site.id, c.url) -> say("تتابع «${c.title}» من قبل")
                else -> { SiteMarks.follow(h.site, c, h.thumb); say("تابعت «${c.title}»، وجديدها يطلع لك"); look() }
            }
        }
    }

    fun remove(f: Follow) { Sites.byId(f.site)?.let { SiteMarks.follow(it, SiteChannel(f.page, f.title), on = false) } ?: SiteMarks.unfollow(f.key) }
    private suspend fun look() { SiteNews.channels(1) }
}
