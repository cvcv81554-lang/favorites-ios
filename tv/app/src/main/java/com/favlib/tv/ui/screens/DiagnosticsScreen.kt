@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.BugReport
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.HourglassTop
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Memory
import androidx.compose.material.icons.filled.PowerSettingsNew
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.diag.Diag
import com.favlib.tv.diag.DiagEvent
import com.favlib.tv.diag.DiagRules
import com.favlib.tv.diag.DiagWeb
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.QrCode
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** One list line: a stable key (position in the whole log) + the event. */
private data class DiagRow(val key: String, val e: DiagEvent)

/**
 * «الأداء والأعطال» — like the iPhone's: last-7-days tiles, the longest freeze, filters, the events
 * (focused line opens a short preview, OK reads the whole text in the side panel), send to the phone, clear.
 * The log is read on a background dispatcher; the panel follows focus after a short pause (cheap on a weak TV).
 */
@Composable
fun DiagnosticsScreen(@Suppress("UNUSED_PARAMETER") nav: AppNav) {
    val rev by Diag.rev.collectAsState()
    var events by remember { mutableStateOf<List<DiagRow>?>(null) }
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(rev) {
        if (events != null) delay(300)   // a burst of new events = one reload
        val list = withContext(Dispatchers.IO) {
            Diag.all().sortedByDescending { it.at }.mapIndexed { i, e -> DiagRow("${e.at}:$i", e) }
        }
        now = System.currentTimeMillis()
        events = list
    }
    var filter by rememberSaveable { mutableStateOf(DiagRules.Filter.ALL) }
    val all = events.orEmpty()
    val summary = remember(events) { DiagRules.summary(all.map { it.e }, now) }
    val counts = remember(events) { DiagRules.Filter.entries.associateWith { f -> all.count { f.matches(it.e.kind) } } }
    val shown = remember(events, filter) { all.filter { filter.matches(it.e.kind) }.take(200) }

    val scope = rememberCoroutineScope()
    val chipFocus = remember { FocusRequester() }
    val panelFocus = remember { FocusRequester() }
    val rowReturn = remember { FocusRequester() }
    val worstFocus = remember { FocusRequester() }
    var lastRowKey by remember { mutableStateOf<String?>(null) }
    var focusedRow by remember { mutableStateOf<DiagRow?>(null) }
    var panel by remember { mutableStateOf<DiagEvent?>(null) }
    var panelFocused by remember { mutableStateOf(false) }
    var backTo by remember { mutableStateOf<FocusRequester?>(null) }
    var showShare by remember { mutableStateOf(false) }
    var confirmClear by remember { mutableStateOf(false) }

    // The panel follows the focused line once focus rests (a held D-pad does not re-lay out long text each step).
    LaunchedEffect(focusedRow) {
        val r = focusedRow ?: return@LaunchedEffect
        delay(160)
        panel = r.e
    }
    LaunchedEffect(events != null) {
        if (events == null) return@LaunchedEffect
        withFrameNanos { }
        chipFocus.tryFocus()
    }
    // The phone link lives only while this screen is open (or 10 minutes).
    DisposableEffect(Unit) { onDispose { DiagWeb.close() } }
    BackHandler(enabled = panelFocused) { (backTo ?: chipFocus).let { if (!it.tryFocus()) chipFocus.tryFocus() } }

    Column(Modifier.fillMaxSize().background(Fav.bg)) {
        Row(Modifier.fillMaxWidth().padding(end = Dims.padH), verticalAlignment = Alignment.Bottom) {
            ScreenTitle("الأداء والأعطال", Modifier.weight(1f), subtitle = "آخر 7 أيام · محفوظ في التلفزيون بس")
            FavButton("أرسل السجل للجوال", { showShare = true }, icon = Icons.Filled.Smartphone, primary = true)
            Spacer(Modifier.width(12.dp))
            FavButton("امسح", { confirmClear = true }, icon = Icons.Filled.Delete, enabled = all.isNotEmpty())
        }
        Spacer(Modifier.height(14.dp))

        // Summary tiles + the longest freeze of the week.
        Row(Modifier.fillMaxWidth().padding(horizontal = Dims.padH).height(78.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Tile("${summary.crashes}", "انهيار وخروج", if (summary.crashes > 0) Fav.rose else Fav.ok, Modifier.weight(1f))
            Tile("${summary.freezes}", "تجمّد", if (summary.freezes > 0) Fav.gold else Fav.ok, Modifier.weight(1f))
            Tile("${summary.memory}", "ذاكرة قليلة", if (summary.memory > 0) Fav.gold else Fav.ok, Modifier.weight(1f))
            Tile(summary.avgLaunchMs?.let { DiagRules.secs(it) } ?: "—", "متوسط الفتح", Fav.gold, Modifier.weight(1f))
            val worst = summary.worstFreeze
            if (worst != null) {
                Surface(
                    onClick = { panel = worst; backTo = worstFocus; panelFocus.tryFocus() },
                    modifier = Modifier.weight(1.7f).fillMaxHeight().focusRequester(worstFocus),
                    shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(12.dp)),
                    colors = ClickableSurfaceDefaults.colors(
                        containerColor = Fav.surface, contentColor = Fav.text,
                        focusedContainerColor = Fav.surface2, focusedContentColor = Fav.text,
                    ),
                    border = ClickableSurfaceDefaults.border(focusedBorder = Border(BorderStroke(2.dp, Fav.gold), shape = RoundedCornerShape(12.dp))),
                    scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
                ) {
                    Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 8.dp), verticalArrangement = Arrangement.Center) {
                        Text("أطول تجمّد هذا الأسبوع", style = MaterialTheme.typography.labelMedium, color = Fav.muted)
                        Text(
                            "\u200F" + DiagRules.secs(worst.ms) + " \u200F·\u200F " + worst.screen.ifEmpty { "—" },
                            style = MaterialTheme.typography.titleMedium, color = Fav.gold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                        Text(DiagRules.whenLabel(worst.at, now), style = MaterialTheme.typography.labelMedium, color = Fav.muted, maxLines = 1)
                    }
                }
            } else {
                Column(
                    Modifier.weight(1.7f).fillMaxHeight().background(Fav.surface, RoundedCornerShape(12.dp)).padding(horizontal = 14.dp),
                    verticalArrangement = Arrangement.Center,
                ) {
                    Text("أطول تجمّد هذا الأسبوع", style = MaterialTheme.typography.labelMedium, color = Fav.muted)
                    Text("ما صار تجمّد", style = MaterialTheme.typography.titleMedium, color = Fav.ok)
                }
            }
        }
        Spacer(Modifier.height(12.dp))

        LazyRow(
            contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(DiagRules.Filter.entries, key = { it.name }) { f ->
                FavChip(
                    f.label, selected = f == filter,
                    onClick = { filter = f; lastRowKey = null },
                    modifier = if (f == filter) Modifier.focusRequester(chipFocus) else Modifier,
                    secondary = "${counts[f] ?: 0}", dense = true,
                )
            }
        }
        Spacer(Modifier.height(8.dp))

        Row(Modifier.fillMaxWidth().weight(1f).padding(start = Dims.padH, end = Dims.padH, bottom = 20.dp)) {
            Box(Modifier.width(470.dp).fillMaxHeight()) {
                when {
                    events == null -> Text("يقرأ السجل…", style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.padding(8.dp))
                    shown.isEmpty() -> Text(
                        if (all.isEmpty()) "ما فيه شي مسجّل للحين." else "ما فيه شي من هالنوع.",
                        style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.padding(8.dp),
                    )
                    else -> LazyColumn(
                        Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(vertical = 4.dp, horizontal = 4.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        items(shown, key = { it.key }) { r ->
                            EventRow(
                                r.e, now,
                                modifier = (if (r.key == lastRowKey) Modifier.focusRequester(rowReturn) else Modifier)
                                    .onFocusChanged { if (it.isFocused) { focusedRow = r; lastRowKey = r.key } },
                                onClick = { panel = r.e; backTo = rowReturn; lastRowKey = r.key; panelFocus.tryFocus() },
                            )
                        }
                    }
                }
            }
            Spacer(Modifier.width(16.dp))
            DetailPanel(
                panel, now, panelFocused,
                Modifier.weight(1f).fillMaxHeight()
                    .focusRequester(panelFocus)
                    .onFocusChanged { panelFocused = it.isFocused },
            )
        }
    }

    if (showShare) ShareDialog(onDismiss = { showShare = false })
    if (confirmClear) {
        ClearDialog(
            onConfirm = {
                confirmClear = false
                panel = null; focusedRow = null; lastRowKey = null
                scope.launch {
                    withContext(Dispatchers.IO) { Diag.clear() }
                    withFrameNanos { }
                    chipFocus.tryFocus()
                }
            },
            onDismiss = { confirmClear = false },
        )
    }
}

@Composable
private fun Tile(value: String, label: String, color: Color, modifier: Modifier) {
    Column(
        modifier.fillMaxHeight().background(Fav.surface, RoundedCornerShape(12.dp)).padding(horizontal = 12.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(value, style = MaterialTheme.typography.headlineSmall, color = color, maxLines = 1)
        Text(label, style = MaterialTheme.typography.labelMedium, color = Fav.muted, maxLines = 1)
    }
}

private fun kindIcon(kind: String): Pair<ImageVector, Color> = when (kind) {
    "crash" -> Icons.Filled.ErrorOutline to Fav.rose
    "native" -> Icons.Filled.BugReport to Fav.rose
    "exit" -> Icons.Filled.PowerSettingsNew to Fav.rose
    "anr" -> Icons.Filled.HourglassTop to Fav.rose
    "freeze" -> Icons.Filled.HourglassTop to Fav.gold
    "memory" -> Icons.Filled.Memory to Fav.gold
    "site" -> Icons.Filled.Language to Fav.gold
    "search" -> Icons.Filled.Search to Fav.muted
    "launch" -> Icons.Filled.Bolt to Fav.ok
    else -> Icons.Filled.Info to Fav.muted
}

private fun metaLine(e: DiagEvent, now: Long): String {
    val parts = listOf(DiagRules.whenLabel(e.at, now), DiagRules.kindLabel(e.kind), e.screen.takeIf { it.isNotEmpty() && it != "—" }.orEmpty())
    return "\u200F" + parts.filter { it.isNotEmpty() }.joinToString(" \u200F·\u200F ")
}

@Composable
private fun EventRow(e: DiagEvent, now: Long, modifier: Modifier, onClick: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    val (icon, tint) = kindIcon(e.kind)
    Surface(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(10.dp)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Fav.surface, contentColor = Fav.text,
            focusedContainerColor = Fav.surface2, focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2, pressedContentColor = Fav.text,
        ),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(BorderStroke(2.dp, Fav.gold), shape = RoundedCornerShape(10.dp))),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.02f),
        interactionSource = interaction,
    ) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.Top) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.padding(top = 2.dp).size(22.dp))
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(e.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(metaLine(e, now), style = MaterialTheme.typography.labelMedium, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                // Focused line opens: the first lines of its details (OK shows everything on the side).
                if (focused && e.detail.isNotBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        e.detail.lineSequence().filter { it.isNotBlank() }.take(3).joinToString("\n"),
                        style = MaterialTheme.typography.labelMedium.copy(textDirection = TextDirection.Content),
                        color = LocalContentColor.current.copy(alpha = 0.75f), maxLines = 3, overflow = TextOverflow.Ellipsis,
                    )
                    Text("OK للتفاصيل كاملة", style = MaterialTheme.typography.labelSmall, color = Fav.gold)
                }
            }
            if (e.ms > 0 && (e.kind == "freeze" || e.kind == "launch")) {
                Spacer(Modifier.width(10.dp))
                Text(
                    DiagRules.secs(e.ms), style = MaterialTheme.typography.labelMedium, color = tint,
                    modifier = Modifier.background(Fav.bg, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 2.dp),
                )
            }
        }
    }
}

private val monoStyle = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 19.sp, textDirection = TextDirection.Content)

/** The full text of one event; focused (OK on a line), the D-pad up/down scrolls it and Back returns to the list. */
@Composable
private fun DetailPanel(e: DiagEvent?, now: Long, focused: Boolean, modifier: Modifier) {
    val scroll = rememberScrollState()
    val scope = rememberCoroutineScope()
    LaunchedEffect(e) { scroll.scrollTo(0) }
    val shape = RoundedCornerShape(12.dp)
    Box(
        modifier
            .background(Fav.surface, shape)
            .border(2.dp, if (focused) Fav.gold else Color.Transparent, shape)
            .onPreviewKeyEvent { ev ->
                if (ev.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (ev.key) {
                    Key.DirectionDown -> { scope.launch { scroll.animateScrollBy(240f) }; true }
                    Key.DirectionUp -> if (scroll.value > 0) { scope.launch { scroll.animateScrollBy(-240f) }; true } else false
                    else -> false
                }
            }
            .focusable()
            .padding(horizontal = 18.dp, vertical = 14.dp),
    ) {
        Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
            if (e == null) {
                Text("وش ينسجل هنا؟", style = MaterialTheme.typography.titleMedium, color = Fav.text)
                Spacer(Modifier.height(6.dp))
                Text(
                    "كل مرة يطيح التطبيق، أو يقفله النظام لأن الذاكرة خلصت، أو تعلّق الواجهة أكثر من ثانية، أو يفتح ببطء — ينسجل هنا لحاله مع الشاشة اللي كنت فيها.\n\n" +
                        "وقّف على أي سطر تشوف ملخصه، واضغط OK تقرأ التفاصيل كاملة هنا.\n\n" +
                        "عشان ترسله: «أرسل السجل للجوال» وصوّر الرمز بجوالك (نفس الواي فاي). ما فيه مفاتيح ولا روابط إضافات في السجل.",
                    style = MaterialTheme.typography.bodyMedium, color = Fav.muted,
                )
            } else {
                val (icon, tint) = kindIcon(e.kind)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
                    Spacer(Modifier.width(10.dp))
                    Text(e.title, style = MaterialTheme.typography.titleMedium, color = Fav.text)
                }
                Text(metaLine(e, now), style = MaterialTheme.typography.labelMedium, color = Fav.muted)
                Spacer(Modifier.height(10.dp))
                Text(e.detail.ifBlank { "ما فيه تفاصيل زيادة." }, style = monoStyle, color = Fav.text.copy(alpha = 0.88f))
                if (focused) {
                    Spacer(Modifier.height(10.dp))
                    Text("فوق/تحت يمرّر · رجوع يرجعك للقائمة", style = MaterialTheme.typography.labelSmall, color = Fav.gold)
                }
            }
        }
    }
}

@Composable
private fun ShareDialog(onDismiss: () -> Unit) {
    val info by Graph.pairing.pairInfo.collectAsState()
    val done = remember { FocusRequester() }
    val token = remember { DiagWeb.open() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Row(Modifier.width(720.dp).background(Fav.surface, RoundedCornerShape(16.dp)).padding(28.dp), verticalAlignment = Alignment.CenterVertically) {
            val pi = info
            if (pi != null && pi.p > 0) {
                val url = "http://${pi.h}:${pi.p}/diag/$token"
                QrCode(url, 240.dp)
                Spacer(Modifier.width(26.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("أرسل السجل للجوال", style = MaterialTheme.typography.titleLarge, color = Fav.text)
                    Text(
                        "صوّر الرمز بكاميرا جوالك وهو على نفس الواي فاي. تنفتح صفحة فيها السجل: «انسخ النص» أو «نزّله كملف» وأرسله.",
                        style = MaterialTheme.typography.bodyMedium, color = Fav.muted,
                    )
                    Text(
                        url, style = MaterialTheme.typography.labelMedium.copy(textDirection = TextDirection.Ltr), color = Fav.text,
                        modifier = Modifier.background(Fav.surface2, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                    Text("الرابط يشتغل ما دامت هالصفحة مفتوحة (أقصى شي 10 دقايق).", style = MaterialTheme.typography.labelMedium, color = Fav.muted)
                    Spacer(Modifier.height(4.dp))
                    FavButton("تم", onDismiss, Modifier.focusRequester(done))
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("الشبكة مو جاهزة", style = MaterialTheme.typography.titleLarge, color = Fav.text)
                    Text("تأكد إن التلفزيون متصل بالواي فاي وارجع جرّب.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                    FavButton("تم", onDismiss, Modifier.focusRequester(done))
                }
            }
        }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; done.tryFocus() }
}

@Composable
private fun ClearDialog(onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val back = remember { FocusRequester() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.width(440.dp).background(Fav.surface, RoundedCornerShape(16.dp)).padding(28.dp)) {
            Text("تمسح كل السجل؟", style = MaterialTheme.typography.titleLarge, color = Fav.text)
            Spacer(Modifier.height(8.dp))
            Text("ينمسح كل اللي هنا ويبدأ من جديد. آخر خطأ في الإعدادات يبقى.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FavButton("رجوع", onDismiss, Modifier.focusRequester(back))
                FavButton("امسح", onConfirm, icon = Icons.Filled.Delete)
            }
        }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; back.tryFocus() }
}
