package com.favlib.tv.watch

import android.content.Context
import com.favlib.tv.data.JsonFile
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import java.io.File

// «اشتغل معك قبل»: which links really played (≥ 2 min) and which failed, per link, per add-on + release group
// and per add-on + quality. Ranks streams (prefer what worked). Stored in filesDir/watch/links.json.
// Add-on URLs can hold secrets, so only short hashes of them are stored — never the URL itself.

/** What a stream is remembered by. All parts are hashes or plain labels (no URLs). */
data class LinkSig(val id: String, val addon: String, val quality: Int, val group: String) {
    companion object {
        fun of(s: AddonStream): LinkSig = LinkSig(
            id = s.id,
            addon = shortHash(s.addon),
            quality = s.resolution,
            group = releaseGroup(s.filename, s.title, s.name),
        )
    }
}

@Serializable
data class LinkStat(val ok: Int = 0, val fail: Int = 0, val lastOk: Long = 0, val lastFail: Long = 0) {
    val last: Long get() = maxOf(lastOk, lastFail)
}

@Serializable
data class LinkBookData(
    val v: Int = 1,
    val links: Map<String, LinkStat> = emptyMap(),
    val groups: Map<String, LinkStat> = emptyMap(),
    val quality: Map<String, LinkStat> = emptyMap(),
)

private val RE_GROUP_TAIL = Regex("-([A-Za-z0-9]{2,15})(?:\\.(?:mkv|mp4|avi|m4v|ts|webm|mov|wmv))?\\s*$", RegexOption.IGNORE_CASE)
private val RE_GROUP_HEAD = Regex("^\\[([A-Za-z0-9 ._-]{2,20})]")
private val NOT_GROUPS = setOf(
    "dl", "rip", "web", "webrip", "webdl", "x264", "x265", "h264", "h265", "hevc", "avc", "1080p", "720p", "2160p",
    "480p", "4k", "uhd", "hdr", "sdr", "aac", "ac3", "dts", "mp4", "mkv", "xxx", "hd", "fhd", "sd", "split", "scenes",
)

/** Release group from a file name / stream text: «…x264-GROUP.mkv» or «[GROUP] …». "" when unknown. */
fun releaseGroup(vararg texts: String): String {
    for (t in texts) {
        for (line in t.lineSequence()) {
            val s = line.trim()
            if (s.isEmpty()) continue
            val tail = RE_GROUP_TAIL.find(s)?.groupValues?.get(1)?.lowercase()
            if (tail != null && tail !in NOT_GROUPS && !tail.all { it.isDigit() }) return tail
            val head = RE_GROUP_HEAD.find(s)?.groupValues?.get(1)?.trim()?.lowercase()
            if (head != null && head !in NOT_GROUPS && !head.all { it.isDigit() }) return head
        }
    }
    return ""
}

/** Pure link memory (unit-tested). Not thread-safe by itself: [LinkMemory] guards it. */
class LinkBook(data: LinkBookData = LinkBookData()) {
    private val links = HashMap(data.links)
    private val groups = HashMap(data.groups)
    private val quality = HashMap(data.quality)

    private fun gk(s: LinkSig) = s.addon + "|" + s.group
    private fun qk(s: LinkSig) = s.addon + "|" + s.quality

    fun ok(s: LinkSig, now: Long) {
        bump(links, s.id, true, now)
        if (s.group.isNotEmpty()) bump(groups, gk(s), true, now)
        bump(quality, qk(s), true, now)
    }

    fun fail(s: LinkSig, now: Long) {
        bump(links, s.id, false, now)
        if (s.group.isNotEmpty()) bump(groups, gk(s), false, now)
        bump(quality, qk(s), false, now)
    }

    private fun bump(m: HashMap<String, LinkStat>, k: String, ok: Boolean, now: Long) {
        val c = m[k] ?: LinkStat()
        m[k] = if (ok) c.copy(ok = c.ok + 1, lastOk = now) else c.copy(fail = c.fail + 1, lastFail = now)
    }

    /**
     * How much to trust a link: + this exact link played (and did not fail since), + same add-on and release
     * group played more than failed, + same add-on and quality; minus for repeated failures.
     */
    fun score(s: LinkSig): Int {
        var sc = 0
        val l = links[s.id]
        if (l != null) {
            if (l.ok > 0 && l.lastOk >= l.lastFail) {
                sc += 4
            } else if (l.fail > 0) {
                sc -= if (l.fail >= 2) 4 else 3
            }
        }
        val g = if (s.group.isNotEmpty()) groups[gk(s)] else null
        if (g != null) {
            if (g.ok > 0 && g.ok >= g.fail) {
                sc += 2
            } else if (g.fail >= 2 && g.fail > g.ok) {
                sc -= 2
            }
        }
        val q = quality[qk(s)]
        if (q != null) {
            if (q.ok > q.fail) {
                sc += 1
            } else if (q.fail >= 3 && q.fail > 2 * q.ok) {
                sc -= 1
            }
        }
        return sc
    }

    /** Shown as «اشتغل معك قبل»: this link, or this add-on + group, really played before. */
    fun workedBefore(s: LinkSig): Boolean {
        val l = links[s.id]
        if (l != null && l.ok > 0 && l.lastOk >= l.lastFail) return true
        if (s.group.isEmpty()) return false
        val g = groups[gk(s)] ?: return false
        return g.ok > 0 && g.ok >= g.fail && (l == null || l.lastOk >= l.lastFail)
    }

    /** Old entries go (120 days), then the least recent ones beyond the caps. */
    fun snapshot(now: Long): LinkBookData {
        val cutoff = now - 120L * 24 * 3600 * 1000
        fun trim(m: Map<String, LinkStat>, cap: Int): Map<String, LinkStat> =
            m.entries.filter { it.value.last >= cutoff }.sortedByDescending { it.value.last }.take(cap).associate { it.key to it.value }
        return LinkBookData(links = trim(links, 500), groups = trim(groups, 250), quality = trim(quality, 120))
    }

    companion object {
        /** 2 = trusted, 1 = unknown, 0 = failed before (used as one sort key). */
        fun tier(score: Int): Int = when {
            score >= 2 -> 2
            score <= -2 -> 0
            else -> 1
        }
    }
}

/** App-wide link memory, persisted in filesDir/watch/links.json (debounced writes, off the main thread). */
object LinkMemory {
    /** Counts as «played» after this much real playback of one link. */
    const val PLAYED_MS = 120_000L

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()
    @Volatile private var book = LinkBook()
    @Volatile private var file: File? = null
    private var saveJob: Job? = null

    fun attach(ctx: Context) {
        if (file != null) return
        val f = File(File(ctx.applicationContext.filesDir, "watch"), "links.json")
        synchronized(lock) {
            if (file != null) return
            file = f
        }
        scope.launch {
            val data = try {
                if (f.exists()) AddonClient.jsonFmt.decodeFromString(LinkBookData.serializer(), f.readText()) else null
            } catch (e: Exception) { null }
            if (data != null) {
                synchronized(lock) {
                    // anything recorded before loading finished wins (rare: a link played within the first second)
                    val mine = book.snapshot(System.currentTimeMillis())
                    if (mine.links.isEmpty() && mine.quality.isEmpty()) {
                        book = LinkBook(data)
                    }
                    Unit
                }
            }
        }
    }

    fun score(s: AddonStream): Int = score(LinkSig.of(s))
    fun score(sig: LinkSig): Int = synchronized(lock) { book.score(sig) }
    fun workedBefore(s: AddonStream): Boolean {
        val sig = LinkSig.of(s)
        return synchronized(lock) { book.workedBefore(sig) }
    }

    fun ok(sig: LinkSig?) {
        if (sig == null) return
        synchronized(lock) { book.ok(sig, System.currentTimeMillis()) }
        save()
    }

    fun fail(sig: LinkSig?) {
        if (sig == null) return
        synchronized(lock) { book.fail(sig, System.currentTimeMillis()) }
        save()
    }

    private fun save() {
        val f = file ?: return
        synchronized(lock) {
            saveJob?.cancel()
            saveJob = scope.launch {
                delay(2_000)
                val data = synchronized(lock) { book.snapshot(System.currentTimeMillis()) }
                try {
                    JsonFile.writeAtomic(f, AddonClient.jsonFmt.encodeToString(LinkBookData.serializer(), data).toByteArray(Charsets.UTF_8))
                } catch (e: Exception) { }
            }
        }
    }
}
