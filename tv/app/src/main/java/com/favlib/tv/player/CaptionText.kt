package com.favlib.tv.player

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.Player
import androidx.tv.material3.Text
import com.favlib.tv.data.CaptionCloud
import com.favlib.tv.data.CaptionWant
import com.favlib.tv.data.Captions
import com.favlib.tv.data.RemoteBus
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The Arabic captions over the video, in both players. [hidden] = the panel is up: no text, but the phone goes on. [link] = what plays now (address and headers), "" while nothing does. */
@Composable
internal fun BoxScope.CaptionText(key: String, home: String, player: Player, lifted: Boolean, hidden: Boolean = false, women: Int = 0, item: com.favlib.tv.data.WatchItem? = null, client: () -> okhttp3.OkHttpClient, link: () -> Pair<String, Map<String, String>>) {
    val ctx = LocalContext.current
    var line by remember { mutableStateOf<String?>(null) }
    var waiting by remember { mutableStateOf(false) }
    val on = PlayPrefs.captions
    LaunchedEffect(key, on, player) {
        line = null
        waiting = false
        if (!on || key.isEmpty()) return@LaunchedEffect
        Captions.attach(ctx)
        var len = 0.0
        var maker: kotlinx.coroutines.Job? = null
        var madeFor = ""
        // the ear must never cost him the picture
        var lastPos = 0.0
        var movedAt = 0L
        var stalledAt = 0L
        var stalls = 0
        val here = java.util.concurrent.atomic.AtomicReference(0.0)
        val fine = java.util.concurrent.atomic.AtomicBoolean(true)
        while (true) {
            val d = player.duration
            val (url, headers) = link()
            if (d > 30_000 && url.startsWith("http")) {
                val l = d / 1000.0
                if (kotlin.math.abs(l - len) > 3) {   // another copy, or the first time
                    len = l
                    Captions.open(withContext(Dispatchers.IO) { Captions.read(key, l) })
                    Captions.want = null
                }
                val pos = player.currentPosition / 1000.0
                val t = Captions.track
                val whole = t != null && t.heard.any { it.size == 2 && it[0] <= 1 && it[1] >= len - 3 }
                val now = android.os.SystemClock.elapsedRealtime()
                if (kotlin.math.abs(pos - lastPos) > 3) movedAt = now
                lastPos = pos
                here.set(pos)
                if (player.playbackState == Player.STATE_BUFFERING && player.playWhenReady && now - movedAt > 8_000 && now - stalledAt > 8_000) { stalledAt = now; if (maker?.isActive == true) stalls++ }
                fine.set(now - stalledAt > 20_000 && (player.totalBufferedDuration > 6_000 || pos > l - 15))
                // made here with his Cloudflare key: no phone. Else (no key, no credit, this TV cannot) the phone is asked
                val self = CaptionCloud.ready && stalls < 4
                if (self && (!whole || t?.src?.any { it.c == 0 } == true || (t != null && t.about.isEmpty() && t.src.size >= 8)) && madeFor != url + l) {
                    maker?.cancel()
                    madeFor = url + l
                    Captions.begin(key, l)
                    val m = CaptionMaker(ctx, client(), url, headers, l, Captions, women, { here.get() }, { fine.get() }, item = item, story = { CaptionStory.of(item) })
                    maker = launch(Dispatchers.Default) { m.run() }
                } else if (stalls >= 4 && maker?.isActive == true) { maker?.cancel(); Captions.say("وقفت عشان الفيديو ما يقطع") }
                val had = Captions.want
                Captions.want = if (whole || maker?.isActive == true) null else CaptionWant(key, url, headers, len, pos, home)
                if (had == null && Captions.want != null) RemoteBus.touch()   // the phone's long wait comes back and sees it
                line = t?.line(pos - PlayPrefs.captionShift)
                line?.let { Captions.lastAt = pos - PlayPrefs.captionShift; if (Captions.lastLine != it) { Captions.lastLine = it; CaptionFix.clear() } }
                Captions.women = women
                waiting = !whole && t?.heardAt(pos) != true
            } else line = null
            delay(200)
        }
    }
    DisposableEffect(player) { val s = { t: Double -> player.seekTo((maxOf(0.0, t) * 1000).toLong()) }; Captions.seek = s; onDispose { if (Captions.seek === s) Captions.seek = null } }
    DisposableEffect(Unit) { Captions.playing++; onDispose { Captions.playing-- } }
    DisposableEffect(key, on) { onDispose { Captions.close(); RemoteBus.touch() } }
    if (hidden) return
    val text = line
    if (on && text != null) {
        Text(
            text, color = Color.White, fontSize = listOf(20.sp, 26.sp, 34.sp)[PlayPrefs.captionSize.coerceIn(0, 2)], fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 4,
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = if (lifted) 150.dp else 36.dp).widthIn(max = 760.dp)
                .background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(10.dp)).padding(horizontal = 16.dp, vertical = 6.dp),
        )
    } else if (on && waiting && lifted) {
        Text("الترجمة: " + captionState(), color = Color.White, fontSize = 15.sp,
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 150.dp).background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(50)).padding(horizontal = 14.dp, vertical = 5.dp))
    }
}

private fun captionState() = when {
    !Captions.answered && CaptionCloud.ready -> "تبدأ أول ما يحمّل الفيديو شوي"
    !Captions.answered && CaptionCloud.installed && CaptionCloud.trouble.isNotEmpty() -> CaptionCloud.trouble + ". افتح «المفضلة» في جوالك تكمل منه"
    !Captions.answered -> "افتح «المفضلة» في جوالك وخلّه مفتوح"
    else -> Captions.status.ifEmpty { "جوالك يترجم" }
}

/** «ترجمة عربية» in the panel of both players. */
internal fun LazyListScope.captionRows(close: () -> Unit = {}) {
    item(key = "h-cap") { PanelHeader("ترجمة عربية") }
    item(key = "cap") {
        PanelRow("ترجمة عربية", PlayPrefs.captions, onClick = { PlayPrefs.chooseCaptions(!PlayPrefs.captions) }, icon = if (PlayPrefs.captions) null else Icons.Filled.ClosedCaption,
            sub = when {
                !PlayPrefs.captions -> if (CaptionCloud.installed) "تسمع الكلام وتترجمه من هنا، بدون الجوال" else "جوالك يسمع الكلام ويترجمه، والأسطر تطلع هنا"
                Captions.track?.whole == true && Captions.status.isEmpty() -> "جاهزة لكل الفيديو"
                else -> captionState()
            })
    }
    if (PlayPrefs.captions && Captions.lastLine.isNotEmpty()) item(key = "cap-back") {
        PanelRow("أعد آخر جملة", false, onClick = {
            Captions.track?.sentence(Captions.lastAt + 0.2)?.let { Captions.seek?.invoke(it + PlayPrefs.captionShift - 0.4) }
            close()
        })
    }
    if (PlayPrefs.captions && Captions.lastLine.isNotEmpty()) item(key = "cap-wrong") {
        PanelRow("هذا السطر غلط", false, onClick = { CaptionFix.line(Captions.women) }, sub = CaptionFix.note.ifEmpty { "«${Captions.lastLine}»" })
    }
    val story = Captions.track?.about.orEmpty()
    if (story.isNotEmpty()) item(key = "cap-about") { PanelRow("نبذة", false, onClick = {}, sub = story) }
    if (PlayPrefs.captions && CaptionCloud.installed) item(key = "cap-credit") { PanelHeader(CaptionCloud.left()) }
    if (PlayPrefs.captions) {
        item(key = "cap-size") { PanelChips(listOf("خط صغير" to 0, "وسط" to 1, "كبير" to 2), PlayPrefs.captionSize) { PlayPrefs.chooseCaptionSize(it) } }
        item(key = "cap-later") { PanelRow("أخّر الترجمة نص ثانية", false, onClick = { PlayPrefs.shiftCaptions(0.5) }, sub = if (PlayPrefs.captionShift == 0.0) null else "الحين ${PlayPrefs.captionShift} ث") }
        item(key = "cap-sooner") { PanelRow("قدّم الترجمة نص ثانية", false, onClick = { PlayPrefs.shiftCaptions(-0.5) }) }
    }
}
