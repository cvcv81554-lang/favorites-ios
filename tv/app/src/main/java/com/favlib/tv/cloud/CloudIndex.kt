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
    val manual: String? = null, val retryAt: Long = 0L,
    val samples: List<Look> = emptyList(), val detailed: Boolean = false,
    /** OSHASH of the file ("" = not read yet, "-" = too small). Stays on the TV. */
    val oshash: String = ""
) {
    val url get() = "https://cloud.invalid/" + id + if (photo) ".jpg" else ".mp4"
    val content get() = if (fingerprint.length >= 20) "$size:$fingerprint" else id
}
@Serializable internal data class Account(val user: String, val key: String, val sid: String,
    val files: List<CloudFile>, val slot: Int = 0, val refreshed: Long = 0, val quotaUntil: Long = 0)

@Serializable internal data class Vault(val person: String = "", val studio: String = "", val alias: String = "",
    val accounts: List<Account> = emptyList(), val photoDate: String = "", val automatic: Boolean = false,
    val prints: Map<String,Long> = emptyMap(),
    val looks: Map<String,Look> = emptyMap(), val refs: Map<String,Reference> = emptyMap(),
    val fetched: Long = 0, val visited: Set<String> = emptySet())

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

@Serializable internal data class Look(val edges:Long, val colors:List<Int> = emptyList()) {
    // Scene layout and regional colour differences only. No identity or face inference.
    fun similarity(other:Look): Int {
        val edgesScore = 100 - (edges xor other.edges).countOneBits()*100/64
        if (colors.size!=12 || other.colors.size!=12) return edgesScore
        var difference=0
        for(i in colors.indices) for (shift in 0..16 step 8)
            difference+=abs(((colors[i] shr shift) and 255)-((other.colors[i] shr shift) and 255))
        val colorScore=(100-difference/36).coerceIn(0,100)
        return (edgesScore*6 + colorScore*4)/10
    }
}
internal data class Suggestion(val work: Work, val score: Int, val proof: Boolean, val reason: String,
    val picture:String="", val visual:Int?=null, val precise:Boolean=false, val exact:Boolean=false)

internal fun suggest(f: CloudFile, works: List<Work>, posters: Map<String,Long> = emptyMap(),
                     refs: Map<String,Reference> = emptyMap(), looks:Map<String,Look> = emptyMap()): List<Suggestion> {
    val names = listOf(f.name.substringBeforeLast('.'),f.title).map { normTitle(it) }
    val samples = f.samples + f.frames.filter { hash -> f.samples.none { it.edges==hash } }.map { Look(it) }
    return works.map { w ->
        val title = normTitle(w.t)
        val exact = title.length >= 9 && title.any { it.isLetter() } && title in names
        val ref=refs[w.key]
        val rounded = if (w.du > 600) w.du else w.minutes*60
        val original=ref?.seconds?.takeIf { it>0 && ref.conflict.not() && (rounded<=0 || abs(it-rounded)<=90) }
        val seconds=original ?: rounded
        val precise=original!=null || w.du>600
        val delta = abs(seconds-f.seconds)
        val timed = seconds > 0 && f.seconds > 0
        val close = timed && delta <= 60
        var best:Int?=null
        var picture=w.p
        val images=(listOf(w.p)+ref?.pictures.orEmpty()).distinct()
        for (url in images) {
            val look=looks[url] ?: (if(url==w.p) posters[w.key]?.let { Look(it) } else null) ?: continue
            for (sample in samples) {
                val value=sample.similarity(look)
                if (value>(best ?: -1)) { best=value; picture=url }
            }
        }
        if (picture.isBlank()) picture=ref?.pictures?.firstOrNull().orEmpty()
        val similarity=best ?: 0
        val proof = close && (exact || (similarity>=92 && delta <= if (precise) 12 else 45) ||
            (precise && delta<=2 && seconds%60!=0 && similarity>=81))
        val score = (if (exact) 110 else 0) + (similarity-68).coerceAtLeast(0)*3 +
            (if (timed) (50-delta/3).coerceAtLeast(0) else 0) +
            (if (timed && precise) (40-4*delta).coerceAtLeast(0) else 0)
        val reason = listOfNotNull(if (exact) "العنوان مطابق" else null,
            best?.let { "تشابه الصورة $it٪" },
            if (timed) (if (precise) "فرق المدة " else "فرق تقريبي ")+delta+" ث" else null).joinToString(" · ")
        Suggestion(w,score,proof,reason,picture,best,precise,exact)
    }.sortedByDescending { it.score }
}

// A shared cover, a close runner-up or duration alone is insufficient for an automatic link.
internal fun confident(ranked: List<Suggestion>): Work? {
    val best = ranked.firstOrNull() ?: return null
    if (!best.proof || ranked.drop(1).any { it.proof || best.score-it.score < 20 }) return null
    // Without the exact title the picture must single this work out. One studio's sets and light make all
    // its scenes look a bit alike, and the best of ~70 frame/picture pairs is inflated: a file that is not in
    // the library would otherwise attach to any work whose length happens to be within two seconds.
    if (!best.exact) {
        val rival = ranked.drop(1).mapNotNull { it.visual }.maxOrNull()
        if (rival != null && (best.visual ?: 0) - rival < DISTINCT_LOOK) return null
    }
    return best.work
}
internal const val DISTINCT_LOOK = 6

/** What [confident] and the review hints read: the top three, every other proof and the closest rival look. */
internal fun shortlist(ranked: List<Suggestion>): List<Suggestion> {
    if (ranked.size <= 3) return ranked
    val rest = ranked.drop(3)
    val look = rest.filter { it.visual != null }.maxByOrNull { it.visual!! }
    return (ranked.take(3) + rest.filter { it.proof } + listOfNotNull(look)).distinct().sortedByDescending { it.score }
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

/** Files whose fingerprint is still to be read: 128 KB each, so before the slow frame scan. Only when there is something to compare with. */
internal fun unhashed(v: Vault): List<Pair<Account,CloudFile>> =
    if (v.refs.values.none { it.hashes.isNotEmpty() }) emptyList()
    else v.accounts.flatMap { a -> a.files.filter { !it.photo && it.oshash.isEmpty() && it.manual==null }.map { a to it } }

/** The works each known fingerprint belongs to. */
internal fun fingerprints(refs: Map<String,Reference>): Map<String,Set<String>> {
    val out = HashMap<String,MutableSet<String>>()
    for ((key,ref) in refs) for (h in ref.hashes) out.getOrPut(h) { HashSet() }.add(key)
    return out
}

/** OpenSubtitles hash: size + the sum of the first and last 64 KB read as little-endian 64-bit numbers. */
internal fun oshash(size: Long, head: ByteArray, tail: ByteArray): String {
    require(head.size==65536 && tail.size==65536)
    var sum = size
    for (part in listOf(head,tail)) {
        val b = java.nio.ByteBuffer.wrap(part).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        while (b.hasRemaining()) sum += b.long
    }
    return java.lang.Long.toHexString(sum).padStart(16,'0')
}

internal data class CloudIndex(val person: String = "", val alias: String = "", val studio: String = "",
    val works: Map<String,List<CloudFile>> = emptyMap(), val photos: List<String> = emptyList(),
    val clips: List<Clip> = emptyList(), val pending: List<Pair<Int,CloudFile>> = emptyList(),
    val review: Map<String,List<Suggestion>> = emptyMap(), val slots: Map<Int,Int> = emptyMap(),
    val reasons: Map<String,String> = emptyMap(), val hashed: Int = 0)

// Only revisit unresolved videos with actual reference imagery, once, reusing all old samples.
internal fun deeper(v:Vault,index:CloudIndex,now:Long): List<Pair<Account,CloudFile>> {
    val bySlot=v.accounts.associateBy { it.slot }
    return index.pending.mapNotNull { (slot,f) ->
        val a=bySlot[slot] ?: return@mapNotNull null
        if (!f.checked || f.manual!=null || f.detailed || f.photo) return@mapNotNull null
        val useful=index.review[f.id].orEmpty().any { hint ->
            hint.visual!=null || hint.work.p in v.looks || hint.work.p in v.prints ||
                v.refs[hint.work.key]?.pictures.orEmpty().any { it in v.looks }
        }
        if (useful) a to f else null
    }.sortedBy { (a,f) -> maxOf(a.quotaUntil,f.retryAt)>now }
}

internal fun makeIndex(v: Vault, lib: LibrarySnapshot, posters: Map<String, Long> = emptyMap(),
                       today: LocalDate = LocalDate.now(),
                       rank: (CloudFile, List<Work>) -> List<Suggestion> = { f, c -> shortlist(suggest(f,c,posters,v.refs,v.looks)) }
): CloudIndex {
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
    val prints = fingerprints(v.refs)
    var hashed = 0
    val all = v.accounts.flatMap { a -> a.files.map { a.slot to it } }.sortedByDescending { it.second.manual != null }
    for ((slot,f) in all) {
        if (f.id.isBlank() || Match.isExcluded(f.name+" "+f.title) || !seen.add(f.content)) continue
        if (f.photo) {
            if (slot == 5 && photoOK) photos.add(f.url)
            continue
        }
        val candidates = if (slot==5) works else studioWorks
        // the same bytes someone already filed under one scene: surer than any title, length or picture
        val same = if (f.manual==null) prints[f.oshash]?.singleOrNull()?.let { k -> candidates.singleOrNull { it.key==k } } else null
        val ranked = if (same!=null || (f.seconds<=0 && f.frames.isEmpty()) || !f.manual.isNullOrBlank()) emptyList()
            else rank(f,candidates)
        val found = if (f.manual != null) candidates.singleOrNull { it.key == f.manual }
            else same ?: confident(ranked)
        if (same!=null) hashed++
        if (found == null) {
            pending.add(slot to f)
            val hints = ranked.take(3).filter { it.score > 0 }
            review[f.id] = hints
            reasons[f.id] = when {
                f.manual == "" -> "الربط اليدوي مفصول"
                f.manual != null -> "العمل المربوط ما عاد متاح"
                candidates.isEmpty() -> if (slot==5) "ما فيه أعمال مؤهلة" else "راجع اسم الاستوديو وتواريخ الأعمال"
                !f.checked -> if (f.retryAt>0) "تعذّر الفحص، بنعيده لاحقًا" else "بانتظار الفحص"
                hints.isEmpty() -> "ما فيه تطابق كافي"
                hints.first().proof -> "فيه أكثر من احتمال"
                f.frames.isEmpty() -> "ما قدرنا نقرأ لقطات"
                hints.all { it.visual==null } -> "صور المقارنة غير متاحة"
                hints.none { it.precise } -> "المدة بالدقائق فقط · راجع الصور"
                else -> "التشابه مو كافي للربط التلقائي"
            }
        } else selections.getOrPut(found.key) { mutableListOf() }.add(f)
    }
    val ordered = selections.mapValues { it.value.sortedWith(compareByDescending<CloudFile> { f -> f.height }.thenByDescending { f -> f.size }) }
    val clips = works.mapNotNull { w ->
        val f = ordered[w.key]?.firstOrNull() ?: return@mapNotNull null
        Clip("local:"+f.id,f.url,w.p,w.t,"MEGA",w.who,w.key,h=f.height,dur=f.seconds.toDouble(),date=w.date)
    }
    return CloudIndex(p.id,v.alias,v.studio,ordered,photos,clips,pending,review,slots,reasons,hashed)
}
