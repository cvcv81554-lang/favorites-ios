@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.screens

import kotlinx.coroutines.flow.collectLatest
import androidx.compose.runtime.snapshotFlow
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.DoneAll
import androidx.compose.material.icons.filled.Newspaper
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.clips.Clips
import com.favlib.tv.data.Graph
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.QrCode
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.news.NewsRepo
import com.favlib.tv.ui.news.NewsRules
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun NewsScreen(nav: AppNav) {
    val context = LocalContext.current.applicationContext
    val state by NewsRepo.state.collectAsState()
    val read by NewsRepo.read.collectAsState()
    val clips by remember { Clips.repo(context).phoneClips }.collectAsState()
    val snap by rememberSnapshot()
    // «ممثلاتي فقط» هو الافتراضي.
    var mine by rememberSaveable { mutableStateOf(true) }
    var who by rememberSaveable { mutableStateOf<String?>(null) }
    // أخبار حقيقية فقط (مقابلات، جوائز، اعتزال/عودة، عقود…) — إعلانات الأعمال مكانها «الأعمال». نفس قواعد الجوال.
    val off = com.favlib.tv.sites.SiteMarks.state.collectAsState().value.ignored
    val stories by rememberDerived(snap, state.items, clips, off) { x ->
        val his = x.snap.performers.filter { "p:" + it.id !in off }
        val since = System.currentTimeMillis() - 60L * 86_400_000
        NewsRules.dedupe(NewsRules.stories(state.items, his) + NewsRules.socialStories(clips, his, since))
    }
    val all = stories ?: emptyList()
    val personal = remember(all) { all.filter { it.performers.isNotEmpty() } }
    // ما فيه أخبار عن ممثلاته لكن فيه أخبار عامة: نعرض أخبار المجال مع سطر يوضح، بدل شاشة فاضية.
    val fallback = mine && who == null && personal.isEmpty() && all.isNotEmpty()
    val base = if (mine && !fallback) personal else all
    val items = remember(base, who) { who?.let { id -> base.filter { s -> s.performers.any { it.id == id } } } ?: base }
    val people = remember(personal) {
        personal.flatMap { it.performers }.groupingBy { it.id }.eachCount().entries
            .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key }).take(20)
            .mapNotNull { e -> personal.firstNotNullOfOrNull { s -> s.performers.firstOrNull { it.id == e.key } }?.let { it to e.value } }
    }
    fun isRead(s: NewsRules.Story) = s.links.any { it in read }
    val unread = items.count { !isRead(it) }
    val scope = rememberCoroutineScope()
    val mem = rememberFocusMemory()
    val firstFocus = remember { FocusRequester() }
    val refreshFocus = remember { FocusRequester() }
    var focusedId by rememberSaveable { mutableStateOf("") }
    var shownId by remember { mutableStateOf(focusedId) }
    // الخبر المفتوح بـ OK (نافذة القراءة)؛ بالمعرّف حتى لا يعلق خبر قديم بعد التحديث.
    var readingId by remember { mutableStateOf<String?>(null) }
    val performers = snap.performers
    fun refresh(force: Boolean) = scope.launch { NewsRepo.load(context, performers, force) }

    // يحمّل (المحفوظ أولًا) ثم يحدّث كل 30 دقيقة طول ما الشاشة مفتوحة.
    LaunchedEffect(Unit) {
        while (true) {
            NewsRepo.load(context, Graph.library.snapshot.value.performers)
            delay(NewsRepo.TTL_MS)
        }
    }
    // تأخير بسيط للوحة التفاصيل حتى لا يُبنى رمز QR لكل صف أثناء التمرير السريع.
    // snapshotFlow: moving down the list must not recompose the whole screen on every step.
    LaunchedEffect(Unit) { snapshotFlow { focusedId }.collectLatest { delay(180); shownId = it } }
    InitialFocus(mem, if (items.isEmpty()) refreshFocus else firstFocus, ready = state.cacheRead && stories != null)

    val shown = items.firstOrNull { it.id == shownId } ?: items.firstOrNull()

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(start = Dims.padH, end = Dims.padH, top = Dims.padTop),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    if (unread > 0) "الأخبار · $unread جديد" else "الأخبار",
                    style = com.favlib.tv.ui.theme.FavType.pageTitle, color = Fav.text, maxLines = 1,
                )
                // RLM أول السطر: يبدأ بلاتيني لكنه يُقرأ من اليمين.
                val sub = when {
                    state.loading -> "يحدّث…"
                    state.fetchedAt > 0 -> "\u200FXBIZ و AVN و Google News وحساباتهن · آخر تحديث ${Fmt.ago(state.fetchedAt)}"
                    else -> "\u200FXBIZ و AVN و Google News وحساباتهن"
                }
                Text(sub, style = MaterialTheme.typography.bodySmall, color = Fav.muted)
            }
            // نفس الإجراء ما يتكرر: الحالة الفاضية تحت فيها زرها، وفي «fallback» إحنا أصلًا على أخبار المجال.
            if (!fallback && items.isNotEmpty()) {
                FavButton(if (mine) "كل أخبار المجال" else "ممثلاتي فقط", { refreshFocus.tryFocus(); mine = !mine; who = null })
            }
            if (unread > 0) {
                FavButton("علّم الكل مقروء", { refreshFocus.tryFocus(); scope.launch { NewsRepo.markRead(context, items.flatMap { it.links }) } }, icon = Icons.Filled.DoneAll)
            }
            FavButton(
                "حدّث", { refresh(true) },
                Modifier.focusRequester(refreshFocus), icon = Icons.Filled.Refresh, enabled = !state.loading,
            )
        }
        if (state.error != null && items.isNotEmpty()) {
            Text(
                state.error ?: "", style = MaterialTheme.typography.bodySmall, color = Fav.rose,
                modifier = Modifier.padding(start = Dims.padH, top = 4.dp),
            )
        }
        if (fallback) {
            Text(
                "ما فيه أخبار عن ممثلاتك الحين — هذي أخبار المجال", style = MaterialTheme.typography.bodyMedium, color = Fav.gold,
                modifier = Modifier.padding(start = Dims.padH, end = Dims.padH, top = 8.dp), maxLines = 1,
            )
        }
        if (mine && people.isNotEmpty()) {
            LazyRow(
                Modifier.fillMaxWidth().padding(top = 10.dp),
                contentPadding = PaddingValues(horizontal = Dims.padH),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                item(key = "all") { FavButton("الكل", { who = null }, primary = who == null) }
                items(people, key = { it.first.id }) { (p, n) ->
                    FavButton("${p.name} ($n)", { who = if (who == p.id) null else p.id }, primary = who == p.id)
                }
            }
        }
        Spacer(Modifier.height(12.dp))
        when {
            items.isEmpty() && (state.loading || !state.cacheRead || stories == null) && all.isEmpty() ->
                Column(Modifier.padding(horizontal = Dims.padH), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    repeat(5) { Box(Modifier.fillMaxWidth(0.6f).height(64.dp).background(Fav.surface, RoundedCornerShape(10.dp))) }
                }
            items.isEmpty() && all.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(
                    Icons.Filled.CloudOff, "ما وصلت أخبار بعد",
                    // زر «حدّث» فوق بنفس السطر وعليه التركيز، فما نكرره هنا.
                    state.error ?: "تأكد من الإنترنت واضغط «حدّث» فوق. لو مصدر محجوب على شبكتك نكمل من الباقي.",
                )
            }
            items.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(
                    Icons.Filled.Newspaper,
                    if (who == null) "ما فيه أخبار عن ممثلاتك الحين" else "ما فيه أخبار عنها الحين",
                    "نتابع XBIZ وAVN وأخبار Google بأسماء مفضلاتك، ومنشورات حساباتهن. إعلانات الأعمال الجديدة ما تنعرض هنا — مكانها «الأعمال».",
                    actionLabel = "اعرض كل أخبار المجال", onAction = { refreshFocus.tryFocus(); mine = false; who = null },
                )
            }
            else -> Row(Modifier.fillMaxSize()) {
                LazyColumn(
                    Modifier.weight(1f).fillMaxHeight(),
                    contentPadding = PaddingValues(start = Dims.padH, end = 16.dp, bottom = 40.dp, top = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(items.take(150), key = { it.id }) { story ->
                        NewsRow(
                            story, unread = !isRead(story),
                            modifier = (if (story === items.first()) Modifier.focusRequester(firstFocus) else Modifier)
                                .focusKey(mem, story.id)
                                .onFocusChanged { if (it.isFocused) focusedId = story.id },
                            onClick = { readingId = story.id; scope.launch { NewsRepo.markRead(context, story.links) } },
                        )
                    }
                }
                if (shown != null) NewsDetail(shown, nav)
            }
        }
    }

    val reading = readingId?.let { id -> items.firstOrNull { it.id == id } ?: all.firstOrNull { it.id == id } }
    if (reading != null) {
        NewsReader(
            reading,
            onPerformer = { id -> readingId = null; nav.performer(id) },
            onDismiss = { readingId = null },
        )
    }
}

private fun sourceLine(s: NewsRules.Story): String {
    val src = s.sources.take(2).joinToString(" · ") + if (s.sources.size > 2) " +${s.sources.size - 2}" else ""
    return Fmt.meta(src, if (s.date > 0) Fmt.ago(s.date) else "")
}

private fun categoryName(s: NewsRules.Story) = NewsRules.categoryNames[s.category] ?: "خبر"

@Composable
private fun NewsRow(story: NewsRules.Story, unread: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val highlighted = story.performers.isNotEmpty()
    Surface(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(10.dp)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Fav.surface,   // wine means «selected» everywhere; her name on the row says whose news it is
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2,
            pressedContentColor = Fav.text,
        ),
        border = ClickableSurfaceDefaults.border(
            focusedBorder = Border(BorderStroke(3.dp, Fav.gold), shape = RoundedCornerShape(10.dp)),
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.03f),
    ) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (unread) {
                    Box(Modifier.size(10.dp).background(Fav.gold, CircleShape))
                    Spacer(Modifier.width(8.dp))
                }
                Text(
                    categoryName(story), style = MaterialTheme.typography.labelMedium, color = Fav.gold,
                    modifier = Modifier.background(Fav.gold.copy(alpha = 0.16f), RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 2.dp),
                )
                if (highlighted) {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        story.performers.take(2).joinToString("، ") { it.name },
                        style = MaterialTheme.typography.labelLarge, color = Fav.gold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Spacer(Modifier.height(4.dp))
            Text(
                story.title, style = newsStyle(MaterialTheme.typography.titleMedium),
                color = if (unread) Fav.text else Fav.text.copy(alpha = 0.78f), maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(3.dp))
            Text(sourceLine(story), style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * News comes in English or Arabic. The paragraph direction follows the text itself (an English summary is laid
 * out LTR, so a sentence never ends with ".word" at the line start), while every line keeps the screen's
 * start edge (right in the RTL app) so the column stays aligned.
 */
@Composable
private fun newsStyle(base: TextStyle): TextStyle {
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    return base.copy(textDirection = TextDirection.Content, textAlign = if (rtl) TextAlign.Right else TextAlign.Left)
}

/** اللوحة الجانبية: الخبر المحدد، سطر عربي يوضح نوعه، ورمز QR لفتحه في الجوال. */
@Composable
private fun NewsDetail(story: NewsRules.Story, nav: AppNav) {
    Column(
        Modifier.width(300.dp).fillMaxHeight().padding(end = Dims.padH, bottom = 24.dp)
            .background(Fav.surface, RoundedCornerShape(14.dp)).padding(18.dp),
    ) {
        Text(categoryName(story), style = MaterialTheme.typography.labelLarge, color = Fav.gold)
        Spacer(Modifier.height(2.dp))
        Text(NewsRules.lineAr(story.category, story.performers.map { it.name }), style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 2)
        Spacer(Modifier.height(6.dp))
        Text(story.title, style = newsStyle(MaterialTheme.typography.titleSmall), color = Fav.text.copy(alpha = 0.9f), maxLines = 3, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(4.dp))
        Text(sourceLine(story), style = MaterialTheme.typography.labelMedium, color = Fav.muted, maxLines = 1)
        Spacer(Modifier.height(12.dp))
        val link = story.links.firstOrNull()
        if (link != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                QrCode(link, 116.dp)
                Spacer(Modifier.width(12.dp))
                Text("صوّر الرمز وافتح الخبر في جوالك", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
            }
        }
        for (p in story.performers.take(2)) {
            Spacer(Modifier.height(10.dp))
            FavButton("ملف ${p.name}", { nav.performer(p.id) }, icon = Icons.Filled.Person)
        }
        Spacer(Modifier.size(1.dp))
    }
}

/** الخبر كامل بـ OK: النوع والعنوان والنبذة، رمز QR كبير لكل مصدر (تنقل بينها)، وملفها في المكتبة. */
@Composable
private fun NewsReader(story: NewsRules.Story, onPerformer: (String) -> Unit, onDismiss: () -> Unit) {
    val back = remember { FocusRequester() }
    var src by remember(story.id) { mutableStateOf(0) }
    val link = story.links.getOrNull(src) ?: story.links.firstOrNull() ?: ""
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Row(
            Modifier.width(860.dp).background(Fav.surface, RoundedCornerShape(16.dp)).padding(28.dp),
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    Fmt.meta(categoryName(story), if (story.date > 0) Fmt.ago(story.date) else "", if (story.social) "منشور من حسابها" else ""),
                    style = MaterialTheme.typography.bodyMedium, color = Fav.gold,
                )
                Spacer(Modifier.height(4.dp))
                Text(NewsRules.lineAr(story.category, story.performers.map { it.name }), style = MaterialTheme.typography.titleMedium, color = Fav.text)
                Spacer(Modifier.height(8.dp))
                Text(story.title, style = newsStyle(MaterialTheme.typography.headlineSmall), color = Fav.text, maxLines = 4, overflow = TextOverflow.Ellipsis)
                if (story.summary.isNotEmpty()) {
                    Spacer(Modifier.height(12.dp))
                    Text(story.summary, style = newsStyle(MaterialTheme.typography.bodyMedium), color = Fav.text.copy(alpha = 0.88f), maxLines = 8, overflow = TextOverflow.Ellipsis)
                }
                Spacer(Modifier.height(18.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    FavButton("رجوع", onDismiss, Modifier.focusRequester(back), icon = Icons.AutoMirrored.Filled.ArrowBack)
                    for (p in story.performers.take(2)) {
                        FavButton("ملف ${p.name}", { onPerformer(p.id) }, icon = Icons.Filled.Person, primary = true)
                    }
                }
                if (story.links.size > 1) {
                    Spacer(Modifier.height(12.dp))
                    Text("نفس الخبر من ${story.links.size} مصادر:", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                    Spacer(Modifier.height(6.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        story.links.take(4).forEachIndexed { i, _ ->
                            FavButton(story.sources.getOrNull(i) ?: "مصدر ${i + 1}", { src = i }, primary = i == src)
                        }
                    }
                }
            }
            Spacer(Modifier.width(24.dp))
            Column(Modifier.width(220.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                if (link.isNotEmpty()) QrCode(link, 220.dp)
                Spacer(Modifier.height(10.dp))
                Text(
                    "صوّر الرمز وافتح الخبر في جوالك" + (story.sources.getOrNull(src)?.let { "\n\u200F$it" } ?: ""),
                    style = MaterialTheme.typography.bodySmall, color = Fav.muted, textAlign = TextAlign.Center,
                )
            }
        }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; back.tryFocus() }
}
