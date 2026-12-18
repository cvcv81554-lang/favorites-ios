package com.favlib.tv.player

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.os.SystemClock
import android.view.KeyEvent as AndroidKeyEvent
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CloudDownload
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Forward30
import androidx.compose.material.icons.filled.HourglassTop
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.material.icons.filled.Tune
import androidx.compose.foundation.BorderStroke
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.ProgressLine
import com.favlib.tv.ui.watch.Spinner
import com.favlib.tv.ui.watch.fmtTime
import com.favlib.tv.watch.httpsRef
import com.favlib.tv.watch.fmtBytes
import kotlinx.coroutines.delay

// Full-screen cards of the player: preparing, Real-Debrid waiting, failed, finished (rate + next), missing.

@Composable
internal fun BoxScope.CenterCard(content: @Composable ColumnScope.() -> Unit) {
    Box(Modifier.fillMaxSize().background(Color(0x99000000)))
    Column(
        Modifier
            .align(Alignment.Center)
            .width(680.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(Fav.surface)
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp),
        content = content,
    )
}

@Composable
internal fun BoxScope.PreparingCard(s: PlayerSession) {
    Column(Modifier.align(Alignment.Center).padding(48.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Spinner(48.dp)
        Spacer(Modifier.height(16.dp))
        Text(s.item?.title ?: "", style = MaterialTheme.typography.headlineSmall, color = Color.White, maxLines = 2, textAlign = TextAlign.Center)
        Spacer(Modifier.height(14.dp))
        Text(s.status, style = MaterialTheme.typography.titleMedium, color = Fav.gold, textAlign = TextAlign.Center)
        if (s.reasons.isNotEmpty()) {
            Spacer(Modifier.height(8.dp))
            Text(reasonLine(s.reasons), style = MaterialTheme.typography.bodyMedium, color = Fav.muted, textAlign = TextAlign.Center)
        }
    }
}

private fun reasonLine(r: Map<String, Int>): String =
    r.entries.sortedByDescending { it.value }.joinToString(" · ") { "${it.value} ${it.key}" }

@Composable
internal fun BoxScope.RdCard(s: PlayerSession, onBack: () -> Unit) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(40); fr.tryFocus() }
    CenterCard {
        Icon(Icons.Filled.CloudDownload, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(48.dp))
        Text("الديبريد ينزّل العمل الحين", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        ProgressLine((s.rdProgress / 100.0).toFloat(), Modifier.width(360.dp), height = 8.dp)
        val speed = if (s.rdSpeed > 0) " · " + fmtBytes(s.rdSpeed) + "/ث" else ""
        Text("${s.rdProgress.toInt()}%$speed", style = MaterialTheme.typography.titleMedium, color = Fav.text)
        Text(
            "ما لقيت رابط جاهز، فأرسلته للريل ديبريد. أول ما يخلص يشتغل هنا لحاله.",
            style = MaterialTheme.typography.bodyLarge, color = Fav.muted, textAlign = TextAlign.Center,
        )
        if (s.blocked > 0) Text("${s.blocked} رابط محجوب من الريل ديبريد", style = MaterialTheme.typography.bodyMedium, color = Fav.rose)
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            FavButton("جرّب الرابط التالي", { s.nextLink() }, modifier = Modifier.focusRequester(fr), icon = Icons.Filled.SkipNext, primary = true)
            FavButton("رجوع (يكمل التنزيل)", onBack)
        }
    }
}

@Composable
internal fun BoxScope.FailCard(s: PlayerSession, onBack: () -> Unit) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(40); fr.tryFocus() }
    CenterCard {
        Icon(if (s.caching) Icons.Filled.HourglassTop else Icons.Filled.ErrorOutline, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(48.dp))
        val title = when {
            s.caching -> "العمل يتجهز على الديبريد"
            s.blocked > 0 -> "الريل ديبريد حاجب الملف"
            else -> "ما اشتغل الرابط"
        }
        Text(title, style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        val n = s.tried.coerceAtLeast(1)
        Text(
            if (s.caching) "جرّبت $n رابط وكلها مو جاهزة. الديبريد ينزّلها الحين — عادة دقيقة لين كم دقيقة."
            else "جرّبت $n رابط وما اشتغل منها شي. جرّب الرابط التالي أو ارجع بعد شوي.",
            style = MaterialTheme.typography.bodyLarge, color = Fav.muted, textAlign = TextAlign.Center,
        )
        if (s.reasons.isNotEmpty()) Text(reasonLine(s.reasons), style = MaterialTheme.typography.bodyMedium, color = Fav.gold, textAlign = TextAlign.Center)
        if (s.retryIn > 0) Text("بعيد المحاولة لحالي بعد ${s.retryIn} ث", style = MaterialTheme.typography.titleSmall, color = Fav.gold)
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            FavButton("جرّب الرابط التالي", { s.nextLink() }, modifier = Modifier.focusRequester(fr), icon = Icons.Filled.SkipNext, primary = true)
            FavButton("جرّب الحين", { s.refetch() }, icon = Icons.Filled.Refresh)
            FavButton("رجوع", onBack)
        }
    }
}

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
internal fun StarButton(on: Boolean, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        shape = ClickableSurfaceDefaults.shape(shape = RoundedCornerShape(50)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Color.Transparent,
            contentColor = Fav.gold,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.gold,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.2f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(2.dp, Fav.gold), shape = RoundedCornerShape(50))),
    ) {
        Icon(if (on) Icons.Filled.Star else Icons.Filled.StarBorder, contentDescription = null, modifier = Modifier.padding(8.dp).size(40.dp))
    }
}

@Composable
internal fun BoxScope.RateCard(s: PlayerSession, onClose: () -> Unit) {
    val fr = remember { FocusRequester() }
    val next = s.next
    LaunchedEffect(next != null) { delay(40); fr.tryFocus() }
    val w = s.item
    CenterCard {
        Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = Fav.ok, modifier = Modifier.size(52.dp))
        Text(
            if (w?.workKey != null) "خلصته! انسجّل «شاهدته» في مكتبتك" else "خلصته!",
            style = MaterialTheme.typography.headlineSmall, color = Fav.text, textAlign = TextAlign.Center,
        )
        Text(w?.title ?: "", style = MaterialTheme.typography.bodyLarge, color = Fav.muted, maxLines = 2, textAlign = TextAlign.Center)
        if (w?.workKey != null) {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (i in 1..5) StarButton(on = i <= s.stars) { s.rate(i) }
                }
            }
        }
        if (next != null) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                FavImage(httpsRef(next.poster), 128.dp, 72.dp, Modifier.width(128.dp).height(72.dp).clip(RoundedCornerShape(10.dp)))
                Column(Modifier.width(380.dp)) {
                    Text(if (s.countdown > 0) "التالي بعد ${s.countdown}" else "التالي", style = MaterialTheme.typography.labelLarge, color = Fav.gold)
                    Text(next.title, style = MaterialTheme.typography.titleMedium, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            if (next != null) {
                FavButton("شغّل التالي", { s.playNext(next) }, modifier = Modifier.focusRequester(fr), icon = Icons.Filled.SkipNext, primary = true)
                FavButton("إغلاق", { s.cancelCountdown(); onClose() })
            } else {
                FavButton("تم", onClose, modifier = Modifier.focusRequester(fr), primary = true)
            }
        }
    }
}

@Composable
internal fun BoxScope.MissingCard(onBack: () -> Unit) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(40); fr.tryFocus() }
    CenterCard {
        Icon(Icons.Filled.ErrorOutline, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(48.dp))
        Text("ما لقيت هذا العمل", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        Text("ارجع وافتحه من صفحة المشاهدة مرة ثانية.", style = MaterialTheme.typography.bodyLarge, color = Fav.muted, textAlign = TextAlign.Center)
        FavButton("رجوع", onBack, modifier = Modifier.focusRequester(fr), primary = true)
    }
}
