package com.favlib.tv.ui.screens

import androidx.compose.ui.draw.clip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.StageKind
import com.favlib.tv.ui.components.StagePicture
import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.PlainCard
import com.favlib.tv.ui.components.ScrollRow
import com.favlib.tv.ui.components.FavChip
import kotlinx.coroutines.flow.collectLatest
import androidx.compose.runtime.snapshotFlow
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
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
import androidx.tv.material3.MaterialTheme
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
import com.favlib.tv.ui.components.returning
import com.favlib.tv.ui.watch.among
import com.favlib.tv.ui.watch.rememberAmong
import com.favlib.tv.ui.watch.rememberSteady
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.news.NewsRepo
import com.favlib.tv.ui.news.NewsRules
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius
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
    val newest = remember(base, who) { who?.let { id -> base.filter { s -> s.performers.any { it.id == id } } } ?: base }
    val people = remember(personal) {
        personal.flatMap { it.performers }.groupingBy { it.id }.eachCount().entries
            .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key }).take(20)
            .mapNotNull { e -> personal.firstNotNullOfOrNull { s -> s.performers.firstOrNull { it.id == e.key } }?.let { it to e.value } }
    }
    val mem = rememberFocusMemory()
    val among = rememberAmong(mine to who, start = mem.returning)
    val items = rememberSteady(newest, mine to who, among, mem, { it.id }).orEmpty()
    fun isRead(s: NewsRules.Story) = s.links.any { it in read }
    val unread = items.count { !isRead(it) }
    val scope = rememberCoroutineScope()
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
    // whoever the story is about, very soft behind it
    StagePicture(shown?.performers?.firstOrNull()?.let { p -> performers.firstOrNull { it.id == p.id }?.cover }.orEmpty(), StageKind.MOOD)

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(start = Dims.start, end = Dims.padH, top = Dims.padTop),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text("الأخبار", style = FavType.pageTitle, color = Fav.text, maxLines = 1)
                    if (unread > 0) Text("$unread جديد", style = FavType.meta, color = Fav.gold, modifier = Modifier.padding(start = 12.dp, bottom = 6.dp))
                }
                Text(
                    if (state.loading) "يحدّث…" else if (state.fetchedAt > 0) "آخر تحديث ${Fmt.ago(state.fetchedAt)}" else "من XBIZ وAVN وGoogle News وحساباتهن",
                    style = FavType.meta, color = Fav.muted, maxLines = 1,
                )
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
                modifier = Modifier.padding(start = Dims.start, top = 4.dp),
            )
        }
        if (fallback) {
            Text(
                "ما فيه أخبار عن ممثلاتك الحين، فهذي أخبار المجال.", style = FavType.meta, color = Fav.muted,
                modifier = Modifier.padding(start = Dims.start, end = Dims.padH, top = 8.dp), maxLines = 1,
            )
        }
        if (mine && people.isNotEmpty()) ScrollRow(Modifier.padding(top = 10.dp), spacing = 2.dp, start = Dims.words) {
            FavChip("الكل", who == null, { who = null }, dense = true)
            for ((p, n) in people) FavChip(p.name, who == p.id, { who = if (who == p.id) null else p.id }, secondary = "$n", dense = true)
        }
        Spacer(Modifier.height(12.dp))
        when {
            items.isEmpty() && (state.loading || !state.cacheRead || stories == null) && all.isEmpty() ->
                Column(Modifier.padding(start = Dims.start), verticalArrangement = Arrangement.spacedBy(22.dp)) {
                    repeat(5) { Box(Modifier.fillMaxWidth(0.5f).height(46.dp).background(Fav.surface, Radius.badge)) }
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
                    "نتابع XBIZ وAVN وأخبار Google بأسماء مفضلاتك، ومنشورات حساباتهن. الأعمال الجديدة مكانها «الأعمال».",
                    actionLabel = "اعرض كل أخبار المجال", onAction = { refreshFocus.tryFocus(); mine = false; who = null },
                )
            }
            else -> Row(Modifier.fillMaxSize()) {
                LazyColumn(
                    Modifier.weight(1f).fillMaxHeight().among(among),
                    contentPadding = PaddingValues(start = Dims.start - ROW_PAD, end = 8.dp, bottom = 40.dp, top = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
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
    val src = s.sources.take(2).joinToString("، ") + if (s.sources.size > 2) " +${s.sources.size - 2}" else ""
    return Fmt.meta(src, if (s.date > 0) Fmt.ago(s.date) else "")
}

private fun categoryName(s: NewsRules.Story) = NewsRules.categoryNames[s.category] ?: "خبر"

@Composable
private fun NewsRow(story: NewsRules.Story, unread: Boolean, modifier: Modifier, onClick: () -> Unit) {
    PlainCard(onClick, modifier.fillMaxWidth()) {
        Column(Modifier.padding(horizontal = ROW_PAD, vertical = 10.dp)) {
            Text(
                story.title, style = newsStyle(FavType.cardTitle),
                color = if (unread) Fav.text else Fav.text.copy(alpha = 0.72f), maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            Row(Modifier.padding(top = 3.dp), verticalAlignment = Alignment.CenterVertically) {
                if (unread) Box(Modifier.padding(end = 8.dp).size(7.dp).background(Fav.gold, CircleShape))
                val who = story.performers.take(2).joinToString("، ") { it.name }
                Text(who.ifEmpty { categoryName(story) }, style = FavType.meta, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Text(sourceLine(story), style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 16.dp))
            }
        }
    }
}

/** A line keeps this room beside its words for the focus. */
private val ROW_PAD = 14.dp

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
    Column(Modifier.width(410.dp).fillMaxHeight().padding(start = 28.dp, end = Dims.padH, top = 10.dp, bottom = 24.dp)) {
        // its own picture, else whoever it is about
        val picture = story.image.ifEmpty { story.performers.firstOrNull()?.cover.orEmpty() }
        if (picture.isNotEmpty()) {
            FavImage(picture, 334.dp, 124.dp, Modifier.fillMaxWidth().height(124.dp).clip(Radius.card), alignment = androidx.compose.ui.BiasAlignment(0f, -0.5f))
            Spacer(Modifier.height(10.dp))
        }
        Text(story.title, style = newsStyle(FavType.section), color = Fav.text, maxLines = if (picture.isEmpty()) 5 else 2, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(6.dp))
        val line = NewsRules.lineAr(story.category, story.performers.map { it.name })
        Text(story.summary.ifEmpty { line }, style = newsStyle(MaterialTheme.typography.bodyMedium), color = Fav.text.copy(alpha = 0.86f), maxLines = if (picture.isEmpty()) 6 else 2, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(4.dp))
        Text(Fmt.meta(categoryName(story), sourceLine(story)), style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.weight(1f))
        Row(verticalAlignment = Alignment.CenterVertically) {
            story.links.firstOrNull()?.let { QrCode(it, 88.dp); Spacer(Modifier.width(14.dp)) }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (p in story.performers.take(2)) FavButton("ملف ${p.name}", { nav.performer(p.id) }, icon = Icons.Filled.Person, dense = true)
                if (story.performers.size < 2) Text("صوّر الرمز وتقرا الخبر في جوالك", style = FavType.badge, color = Fav.muted)
            }
        }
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
            Modifier.panel(880.dp),
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    Fmt.meta(categoryName(story), if (story.date > 0) Fmt.ago(story.date) else "", if (story.social) "منشور من حسابها" else ""),
                    style = FavType.meta, color = Fav.muted,
                )
                Spacer(Modifier.height(6.dp))
                Text(story.title, style = newsStyle(FavType.pageTitle), color = Fav.text, maxLines = 4, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(10.dp))
                Text(NewsRules.lineAr(story.category, story.performers.map { it.name }), style = FavType.meta, color = Fav.text)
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
