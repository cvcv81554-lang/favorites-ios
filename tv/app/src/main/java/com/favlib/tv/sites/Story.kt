package com.favlib.tv.sites

/** Small pictures of the video along its length, as the site's own seek bar shows them. [w] = 0: the whole image, else a cell of a sheet. */
data class StoryFrame(val from: Double, val url: String, val x: Int = 0, val y: Int = 0, val w: Int = 0, val h: Int = 0)

/** Finds them in a video's page. Pure except [Story.read] (StoryTest). */
object Story {
    private fun value(html: String, key: String): String? =
        Regex("""["']?$key["']?\s*[:=]\s*["']?([^"',\s}]{1,400})""").find(html)?.groupValues?.get(1)?.replace("\\/", "/")

    /** Kernel Video Sharing: one picture every few seconds, «…/{time}.jpg», counted from 1. */
    internal fun kvs(html: String): List<StoryFrame> {
        val url = Regex("""timeline_screens_url["']?\s*[:=]\s*["']([^"']+)""").find(html)?.groupValues?.get(1)?.replace("\\/", "/")?.takeIf { "{time}" in it } ?: return emptyList()
        val every = value(html, "timeline_screens_interval")?.toDoubleOrNull()?.takeIf { it > 0 } ?: return emptyList()
        val n = value(html, "timeline_screens_count")?.toIntOrNull()?.coerceIn(1, 3000) ?: return emptyList()
        return (0 until n).map { StoryFrame(it * every, url.replace("{time}", (it + 1).toString())) }
    }

    /** Pornhub and its sister sites: sheets of 5×5, «…S{12}.jpg» = 0…12. */
    internal fun ph(html: String): List<StoryFrame> {
        val at = html.indexOf("\"samplingFrequency\"").takeIf { it >= 0 } ?: return emptyList()
        val part = html.substring((at - 300).coerceAtLeast(0), (at + 1500).coerceAtMost(html.length))
        val every = value(part, "samplingFrequency")?.toDoubleOrNull()?.takeIf { it > 0 } ?: return emptyList()
        val url = Regex(""""urlPattern"\s*:\s*"([^"]+)"""").find(part)?.groupValues?.get(1)?.replace("\\/", "/") ?: return emptyList()
        val m = Regex("""\{(\d+)\}""").find(url) ?: return emptyList()
        val w = value(part, "thumbWidth")?.toIntOrNull() ?: 160
        val h = value(part, "thumbHeight")?.toIntOrNull() ?: 90
        val last = m.groupValues[1].toInt().coerceAtMost(400)
        return (0..last).flatMap { s -> (0 until 25).map { c -> StoryFrame((s * 25 + c) * every, url.replace(m.value, s.toString()), (c % 5) * w, (c / 5) * h, w, h) } }
    }

    private val VTT = Regex("""["'=]((?:https?:)?(?:\\?/){1,2}[^"'\s<>]{3,300}\.vtt[^"'\s<>]{0,200}|/vttSprite\?[^"'\s<>]{5,500})""")
    internal fun vttUrl(html: String, page: String): String? = VTT.findAll(html).map { it.groupValues[1].replace("\\/", "/").replace("&amp;", "&") }
        .firstOrNull { u -> Regex("(?i)thumb|sprite|preview|timeline|story|scrub|seek|webvtt").containsMatchIn(u) }?.let { Extract.absolute(it, page) }

    private val CUE = Regex("""((?:\d+:)?\d{1,2}:\d{2}(?:[.,]\d+)?)\s*-->\s*\S+[^\n]*\n\s*(\S+)""")
    private fun sec(s: String): Double { var t = 0.0; for (p in s.replace(',', '.').split(':')) t = t * 60 + (p.toDoubleOrNull() ?: 0.0); return t }

    /** WebVTT: «00:10.000 --> 00:20.000 \n sheet.jpg#xywh=160,0,160,90». */
    internal fun vtt(text: String, base: String): List<StoryFrame> = CUE.findAll(text.replace("\r", "")).take(3000).mapNotNull { m ->
        val target = m.groupValues[2]
        val box = Regex("""xywh=(?:pixel:)?(\d+),(\d+),(\d+),(\d+)""").find(target)?.groupValues?.drop(1)?.map { it.toInt() }
        val file = target.substringBefore('#')
        if (!Regex("(?i)\\.(?:jpe?g|webp|png)").containsMatchIn(file)) return@mapNotNull null
        val url = if (file.startsWith("http") || file.startsWith("/")) Extract.absolute(file, base) else base.substringBefore('?').substringBeforeLast('/') + "/" + file
        if (box == null) StoryFrame(sec(m.groupValues[1]), url) else StoryFrame(sec(m.groupValues[1]), url, box[0], box[1], box[2], box[3])
    }.toList()

    suspend fun read(html: String, page: String): List<StoryFrame> {
        kvs(html).ifEmpty { ph(html) }.let { if (it.size >= 5) return it.map { f -> f.copy(url = Extract.absolute(f.url, page)) } }
        val u = vttUrl(html, page) ?: return emptyList()
        return try { vtt(Sites.fetchRaw(u, referer = page, maxBytes = 512L * 1024).body, u) }
            catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { emptyList() }
    }

    fun at(l: List<StoryFrame>, t: Double): StoryFrame? {
        if (l.isEmpty()) return null
        var lo = 0; var hi = l.size - 1
        while (lo < hi) { val m = (lo + hi + 1) / 2; if (l[m].from <= t) lo = m else hi = m - 1 }
        return l[lo]
    }
}

/** What a card can show of a video before it is opened: the site's own short clip, else its still pictures. */
object Peek {
    private val CLIP = Regex("""(?i)\bdata-[a-z_-]*(?:preview|mediabook|trailer|rollover|video|vid|webm|mp4|clip)[a-z_-]*\s*=\s*["']((?:https?:)?//[^"'\s]{8,500}|/[^"'\s]{8,500})["']""")
    internal fun clip(card: String): String = CLIP.findAll(card).map { it.groupValues[1].replace("&amp;", "&") }
        .firstOrNull { u -> Regex("(?i)\\.(?:mp4|webm)(?:[/?]|$)").containsMatchIn(u) }.orEmpty()

    private val KVS = Regex("""/(\d{2,4}x\d{2,4})/(\d{1,2})\.(jpe?g|webp)""")
    private val EPORNER = Regex("""/(\d{1,2})_(\d{3})\.jpg""")
    private val MP4 = Regex("""\.mp4-(\d{1,2})\.jpg""")
    private val XV = Regex("""_(\d{1,2})_t\.jpg""")

    /** Pictures from other moments of the same video, worked out from its cover's address (or listed by the site's API). */
    fun stills(h: SiteHit): List<String> {
        if (h.stills.isNotEmpty()) return h.stills
        val t = h.thumb
        KVS.find(t)?.let { m -> return (1..8).map { t.replaceRange(m.range, "/${m.groupValues[1]}/$it.${m.groupValues[3]}") } }
        if (h.site.id == "eporner") EPORNER.find(t)?.let { m -> return (1..15 step 2).map { t.replaceRange(m.range, "/${it}_${m.groupValues[2]}.jpg") } }
        if (h.site.id == "xvideos" || h.site.id == "xnxx") XV.find(t)?.let { m -> return (2..30 step 4).map { t.replaceRange(m.range, "_${it}_t.jpg") } }
        if (h.site.id == "hqporner" && "_main.jpg" in t) return (1..9 step 2).map { t.replace("_main.jpg", "_$it.jpg") }
        MP4.find(t)?.let { m -> return (1..8).map { t.replaceRange(m.range, ".mp4-$it.jpg") } }
        return emptyList()
    }
    fun has(h: SiteHit) = h.clip.isNotEmpty() || stills(h).size >= 3
}
