package com.favlib.tv.cloud

import com.favlib.tv.data.*
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.sites.CreatorCatalog
import com.favlib.tv.sites.Match
import com.favlib.tv.watch.normTitle
import com.favlib.tv.ui.minutes
import kotlinx.serialization.Serializable
import java.time.LocalDate
import kotlin.math.abs

@Serializable internal data class CloudFile(
    val node: String, val secret: String, val name: String, val size: Long, val photo: Boolean = false,
    val fingerprint: String = "", val id: String = "", val seconds: Int = 0, val height: Int = 0,
    val title: String = "", val frames: List<Long> = emptyList(), val checked: Boolean = false,
    val manual: String? = null, val retryAt: Long = 0L
) {
    val url get() = "https://cloud.invalid/" + id + if (photo) ".jpg" else ".mp4"
    val content get() = if (fingerprint.length >= 20) "$size:$fingerprint" else id
}
@Serializable internal data class Account(val user: String, val key: String, val sid: String,
    val files: List<CloudFile>, val slot: Int = 0, val refreshed: Long = 0, val quotaUntil: Long = 0)

@Serializable internal data class Vault(val person: String = "", val studio: String = "", val alias: String = "",
    val accounts: List<Account> = emptyList(), val photoDate: String = "", val automatic: Boolean = false,
    val prints: Map<String,Long> = emptyMap())

internal fun allowedWorks(v: Vault, lib: LibrarySnapshot, today: LocalDate = LocalDate.now()): List<Work> {
    if (v.person.isBlank()) return emptyList()
    val people = lib.performers.associateBy { it.id }
    return lib.works.filter { w ->
        if (w.upc || v.person !in w.who || w.key.isBlank() || Match.isExcluded(w.t+" "+w.s)) return@filter false
        val date = ClipFeed.parseDate(w.date) ?: return@filter false
        date <= today && w.who.all { id -> people[id]?.let { CreatorCatalog.eligible(it,date) } == true }
    }
}
private fun studioKey(value: String) = normTitle(value.trim().lowercase().removeSuffix(".com")).replace(" ","")
internal fun sameStudio(a: String,b: String) =
    studioKey(a).let { it.isNotEmpty() && it == studioKey(b) }

internal data class Suggestion(val work: Work, val score: Int, val proof: Boolean, val reason: String)
internal fun suggest(f: CloudFile, works: List<Work>, posters: Map<String,Long> = emptyMap()): List<Suggestion> {
    val names = listOf(f.name.substringBeforeLast('.'),f.title).map { normTitle(it) }
    return works.map { w ->
        val title = normTitle(w.t)
        val exact = title.length >= 9 && title.any { it.isLetter() } && title in names
        val seconds = if (w.du > 600) w.du else w.minutes*60
        val delta = abs(seconds-f.seconds)
        val timed = seconds > 0 && f.seconds > 0
        val close = timed && delta <= 60
        val distance = posters[w.key]?.let { p -> f.frames.minOfOrNull { (it xor p).countOneBits() } } ?: 65
        val visual = distance <= 10
        val proof = close && (exact || (distance <= 5 && delta <= if (w.du > 600) 12 else 45))
        val score = (if (exact) 110 else 0) + (if (visual) 84-distance*4 else 0) +
            (if (timed) (50-delta/3).coerceAtLeast(0) else 0)
        val reason = listOfNotNull(if (exact) "العنوان مطابق" else null,
            if (visual) "لقطة تشبه الغلاف" else null,
            if (timed) "فرق المدة $delta ث" else null).joinToString(" · ")
        Suggestion(w,score,proof,reason)
    }.sortedByDescending { it.score }
}

// A shared cover, a close runner-up or duration alone is insufficient for an automatic link.
internal fun confident(ranked: List<Suggestion>): Work? {
    val best = ranked.firstOrNull() ?: return null
    if (!best.proof || ranked.drop(1).any { it.proof || best.score-it.score < 20 }) return null
    return best.work
}

internal data class ScanPlan(val total: Int, val done: Int, val next: Pair<Account,CloudFile>?,
    val retry: Long, val limited: Boolean)

internal fun plan(v: Vault, now: Long): ScanPlan {
    var done = 0
    var total = 0
    var retry = Long.MAX_VALUE
    var limited = false
    var next: Pair<Account,CloudFile>? = null
    for (a in v.accounts) for (f in a.files) {
        if (f.photo) continue
        total++
        if (f.checked) { done++; continue }
        val due = maxOf(f.retryAt,a.quotaUntil)
        if (due <= now) {
            if (next == null) next = a to f
        } else {
            retry = minOf(retry,due)
            if (a.quotaUntil > now) limited = true
        }
    }
    return ScanPlan(total,done,next,retry,limited)
}

internal data class CloudIndex(val person: String = "", val alias: String = "", val studio: String = "",
    val works: Map<String,List<CloudFile>> = emptyMap(), val photos: List<String> = emptyList(),
    val clips: List<Clip> = emptyList(), val pending: List<Pair<Int,CloudFile>> = emptyList(),
    val review: Map<String,List<Suggestion>> = emptyMap(), val slots: Map<Int,Int> = emptyMap(),
    val reasons: Map<String,String> = emptyMap())

internal fun makeIndex(v: Vault, lib: LibrarySnapshot, posters: Map<String, Long> = emptyMap(),
                       today: LocalDate = LocalDate.now()): CloudIndex {
    val slots = v.accounts.associate { it.slot to it.files.size }
    val p = lib.performers.singleOrNull { it.id == v.person && CreatorCatalog.eligible(it,today) }
        ?: return CloudIndex(slots=slots)
    val works = allowedWorks(v,lib,today)
    val studioWorks = works.filter { sameStudio(it.s,v.studio) }
    val reasons = mutableMapOf<String,String>()
    val selections = mutableMapOf<String,MutableList<CloudFile>>()
    val photos = mutableListOf<String>()
    val pending = mutableListOf<Pair<Int,CloudFile>>()
    val review = mutableMapOf<String,List<Suggestion>>()
    val photoOK = ClipFeed.parseDate(v.photoDate)?.let { it <= today && CreatorCatalog.eligible(p,it) } == true
    val seen = HashSet<String>()
    val all = v.accounts.flatMap { a -> a.files.map { a.slot to it } }.sortedByDescending { it.second.manual != null }
    for ((slot,f) in all) {
        if (f.id.isBlank() || Match.isExcluded(f.name+" "+f.title) || !seen.add(f.content)) continue
        if (f.photo) {
            if (slot == 5 && photoOK) photos.add(f.url)
            continue
        }
        val candidates = if (slot==5) works else studioWorks
        val ranked = if ((f.seconds<=0 && f.frames.isEmpty()) || !f.manual.isNullOrBlank()) emptyList()
            else suggest(f,candidates,posters)
        val found = if (f.manual != null) candidates.singleOrNull { it.key == f.manual }
            else confident(ranked)
        if (found == null) {
            pending.add(slot to f)
            val hints = ranked.take(3).filter { it.score > 0 }
            review[f.id] = hints
            reasons[f.id] = when {
                f.manual != null -> "راجع الربط اليدوي"
                candidates.isEmpty() -> if (slot==5) "ما فيه أعمال مؤهلة" else "راجع اسم الاستوديو وتواريخ الأعمال"
                !f.checked -> if (f.retryAt>0) "تعذّر الفحص، بنعيده لاحقًا" else "بانتظار الفحص"
                hints.isEmpty() -> "ما فيه تطابق كافي"
                hints.first().proof -> "فيه أكثر من احتمال"
                f.frames.isEmpty() -> "ما قدرنا نقرأ لقطات"
                else -> "التشابه مو كافي للربط التلقائي"
            }
        } else selections.getOrPut(found.key) { mutableListOf() }.add(f)
    }
    val ordered = selections.mapValues { it.value.sortedWith(compareByDescending<CloudFile> { f -> f.height }.thenByDescending { f -> f.size }) }
    val clips = works.mapNotNull { w ->
        val f = ordered[w.key]?.firstOrNull() ?: return@mapNotNull null
        Clip("local:"+f.id,f.url,w.p,w.t,"MEGA",w.who,w.key,h=f.height,dur=f.seconds.toDouble(),date=w.date)
    }
    return CloudIndex(p.id,v.alias,v.studio,ordered,photos,clips,pending,review,slots,reasons)
}
