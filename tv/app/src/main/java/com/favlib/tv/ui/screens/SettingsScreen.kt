@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.LocalChoices
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.BuildConfig
import com.favlib.tv.data.Graph
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.diagnostics
import com.favlib.tv.ui.siteHealth
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.QrCode
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.pairPayload
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.lock.PinSetupDialog
import com.favlib.tv.ui.lock.PinStore
import com.favlib.tv.ui.lock.PinVerifyDialog
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.settings.UpdateState
import com.favlib.tv.ui.settings.Updater
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.launch
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.runtime.key
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.focus.onFocusChanged
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.Icon
import androidx.tv.material3.Surface
import com.favlib.tv.player.Look
import com.favlib.tv.player.PlayPrefs
import com.favlib.tv.player.Zoom
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.ui.components.CardShape
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.PlainCard
import com.favlib.tv.ui.components.enterAtStart
import com.favlib.tv.ui.components.rememberRowStart
import com.favlib.tv.ui.components.rowStart
import com.favlib.tv.ui.menus.SetCat
import com.favlib.tv.ui.menus.SetOpt
import com.favlib.tv.watch.MyRows
import com.favlib.tv.watch.WatchLocalPrefs

private enum class PinFlow { None, Set, Change, Clear }

/**
 * «الإعدادات»: the categories beside the rail, the options of the one with the focus next to them. ◀ goes into the options at
 * the one he used last there, Back returns to the categories. What is in which category: [SetCat].
 */
@Composable
fun SettingsScreen(nav: AppNav, at: String = "") {
    var cat by rememberSaveable { mutableStateOf(SetCat.of(at) ?: SetCat.entries.first()) }
    val mem = rememberFocusMemory()
    val catFocus = remember { FocusRequester() }
    var inside by remember { mutableStateOf(false) }
    val options = rememberRowStart()
    // the option each category is entered at again
    val last = remember { mutableMapOf<SetCat, SetOpt>() }
    var pinFlow by remember { mutableStateOf(PinFlow.None) }
    var confirmUnpair by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val app = LocalContext.current.applicationContext
    val pins = remember { PinStore(app) }
    var pinSet by remember { mutableStateOf(pins.isSet()) }
    InitialFocus(mem, catFocus)
    BackHandler(enabled = inside) { catFocus.tryFocus() }

    Row(Modifier.fillMaxSize()) {
        Column(Modifier.width(236.dp).fillMaxHeight().padding(start = Dims.start - 14.dp, top = Dims.padTop)) {
            Text("الإعدادات", style = FavType.pageTitle, color = Fav.text, maxLines = 1, modifier = Modifier.padding(start = 14.dp, bottom = 14.dp))
            val start = rememberRowStart()
            Column(Modifier.enterAtStart(start), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                for (c in SetCat.entries) CategoryRow(c.title, c == cat, inside, (if (c == cat) Modifier.focusRequester(catFocus).rowStart(start) else Modifier).focusKey(mem, "cat:" + c.id), choose = { cat = c }) { options.requester.tryFocus() }
            }
        }
        // a fresh column for each category: its scroll starts at the top
        key(cat) {
            val here = cat
            var enter by remember { mutableStateOf(last[here] ?: here.options.first()) }
            Column(
                Modifier.weight(1f).fillMaxHeight().onFocusChanged { inside = it.hasFocus }.enterAtStart(options).verticalScroll(rememberScrollState())
                    .padding(start = 20.dp, end = Dims.padH, top = Dims.padTop, bottom = 40.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                for (o in here.options) {
                    val m = (if (o == enter) Modifier.rowStart(options) else Modifier)
                        .onFocusChanged { if (it.isFocused) { last[here] = o } }.focusKey(mem, "opt:" + o.name)
                    Option(o, m, mem, nav, pinSet, onPin = { pinFlow = it }, onUnpair = { confirmUnpair = true }) { catFocus.tryFocus() }
                }
            }
            LaunchedEffect(inside) { if (!inside) enter = last[here] ?: here.options.first() }
        }
    }

    if (confirmUnpair) {
        ConfirmDialog(
            title = "إلغاء الربط؟",
            body = "الجوال الحالي يوقف يزامن، ولازم تصوّر الرمز الجديد من جديد. مكتبتك على التلفزيون تبقى.",
            confirm = "ألغِ الربط",
            onConfirm = {
                Graph.pairing.unpair(); confirmUnpair = false
                // the unpair line goes away: the focus goes to what stays
                scope.launch { withFrameNanos { }; catFocus.tryFocus() }
            },
            onDismiss = { confirmUnpair = false },
        )
    }
    when (pinFlow) {
        PinFlow.Set -> PinSetupDialog(onDismiss = { pinFlow = PinFlow.None }) { pin -> pins.set(pin); pinSet = true; pinFlow = PinFlow.None }
        PinFlow.Change -> PinVerifyDialog(pins, "دخّل الرمز الحالي", onDismiss = { pinFlow = PinFlow.None }) { pinFlow = PinFlow.Set }
        PinFlow.Clear -> PinVerifyDialog(pins, "دخّل الرمز عشان تشيل القفل", onDismiss = { pinFlow = PinFlow.None }) {
            pins.clear(); pinSet = false; pinFlow = PinFlow.None
            scope.launch { withFrameNanos { }; catFocus.tryFocus() }   // «شيل القفل» is gone
        }
        PinFlow.None -> Unit
    }
}

/** A category: the one with the focus shows its options at once. While he is in the options it stays marked. */
@Composable
private fun CategoryRow(title: String, on: Boolean, marked: Boolean, modifier: Modifier, choose: () -> Unit, open: () -> Unit) {
    Surface(
        onClick = open, modifier = modifier.onFocusChanged { if (it.isFocused) choose() }.fillMaxWidth(), shape = ClickableSurfaceDefaults.shape(CardShape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (on && marked) Fav.glass else androidx.compose.ui.graphics.Color.Transparent, contentColor = if (on) Fav.text else Fav.muted,
            focusedContainerColor = Fav.focus, focusedContentColor = Fav.onFocus, pressedContainerColor = Fav.focus, pressedContentColor = Fav.onFocus,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
    ) { Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) }
}

// ── one option ──────────────────────────────────────────────────────────────────────────────────────

@Composable
private fun Option(o: SetOpt, m: Modifier, mem: FocusMemory, nav: AppNav, pinSet: Boolean, onPin: (PinFlow) -> Unit, onUnpair: () -> Unit, toCategories: () -> Unit) {
    val app = LocalContext.current.applicationContext
    when (o) {
        SetOpt.LINK -> LinkCard(m)
        SetOpt.ARRIVED -> Arrived(m)
        SetOpt.UNLINK -> { val paired by Graph.pairing.paired.collectAsState(); if (paired) SetRow(o.title, m, note = "مكتبتك على التلفزيون تبقى", onClick = onUnpair) }

        SetOpt.ASK -> { val on by WatchLocalPrefs.askSource.collectAsState(); SetSwitch(o.title, on, m, "وإلا يشغّل أفضل مصدر على طول") { WatchLocalPrefs.setAskSource(it) } }
        SetOpt.PEEK -> { val on by WatchLocalPrefs.peek.collectAsState(); SetSwitch(o.title, on, m, "بطاقة الفيديو تتحرك بعد ثانيتين من الوقوف عليها") { WatchLocalPrefs.setPeek(it) } }
        SetOpt.TRAILER -> { val on by WatchLocalPrefs.trailerHero.collectAsState(); SetSwitch(o.title, on, m, "بدون صوت") { WatchLocalPrefs.setTrailerHero(it) } }
        SetOpt.CLOUD -> {
            var open by remember { mutableStateOf(false) }
            if (open) com.favlib.tv.cloud.CloudDialog { open = false }
            SetRow(o.title, m, note = "ملفاتك في MEGA. لربط ممثلة معيّنة افتح ملفها") { open = true }
        }
        SetOpt.HISTORY -> HistoryOption(m, mem)
        SetOpt.RULES -> LinkRules(m)

        SetOpt.SITES -> {
            val on by Sites.enabled.collectAsState()
            val chosen by Sites.chosen.collectAsState()
            var open by remember { mutableStateOf(false) }
            if (open) com.favlib.tv.ui.sites.SiteManager(chosen, { url, name -> open = false; nav.web(url, name) }) { open = false }
            SetRow(o.title, m, note = "اختر، رتّب، أضف، وافحص", value = "${on.size} شغّال") { open = true }
        }
        SetOpt.HEALTH -> {
            val on by Sites.enabled.collectAsState()
            val chosen by Sites.chosen.collectAsState()
            val stopped = (chosen - on).size
            SetRow(o.title, m, note = "وش ينفع منها ووش وقّفه التطبيق", value = if (stopped > 0) "$stopped موقوف" else "") { nav.siteHealth() }
        }
        SetOpt.FULL -> { val on by SourceChoice.full.collectAsState(); SetSwitch(o.title, on, m, "ما تطلع لك المقاطع القصيرة في أي مكان") { SourceChoice.save(SourceChoice.order.value, it) } }
        SetOpt.NATIVE -> { var on by remember { mutableStateOf(Sites.preferNative) }; SetSwitch(o.title, on, m, "وإلا يفتح صفحة الموقع نفسها") { on = it; Sites.preferNative = it } }
        SetOpt.UNHIDE -> {
            val marks by SiteMarks.state.collectAsState()
            val n = marks.hidden.size + marks.notHer.size
            SetRow(o.title, m, note = if (n == 0) "ما أخفيت شي" else "فيديوهات أخفيتها أو قلت «مو هي»", value = if (n > 0) "$n" else "") {
                if (n > 0) { SiteMarks.showHidden(); com.favlib.tv.ui.watch.rebuildSiteLists() }
            }
        }

        SetOpt.CAPTIONS -> SetSwitch(o.title, PlayPrefs.captions, m, if (com.favlib.tv.data.CaptionCloud.installed) "تسمع كلام الفيديو وتترجمه من هنا، بدون الجوال. " + com.favlib.tv.data.CaptionCloud.left() else "جوالك يسمع كلام الفيديو ويترجمه، وخل «المفضلة» مفتوح فيه", PlayPrefs::chooseCaptions)
        SetOpt.NIGHT -> SetSwitch(o.title, PlayPrefs.night, m, "يرفع الهمس ويخفّف الأصوات العالية", PlayPrefs::chooseNight)
        SetOpt.EVEN -> SetSwitch(o.title, PlayPrefs.even, m, "ما تحتاج ترفع وتنزّل مع كل فيديو", PlayPrefs::chooseEven)
        SetOpt.SOFT -> SetSwitch(o.title, PlayPrefs.soft, m, "يرتفع شوي شوي أول ما يشتغل", PlayPrefs::chooseSoft)
        SetOpt.SMOOTH -> SetSwitch(o.title, PlayPrefs.smooth, m, "الشاشة تمشي على سرعة الفيديو", PlayPrefs::chooseSmooth)
        SetOpt.LOOK -> SetChoice(o.title, Look.NAMED, PlayPrefs.look, m, mem, "look") { PlayPrefs.chooseLook(it) }
        SetOpt.ZOOM -> SetChoice(o.title, Zoom.STEPS.map { it.second to it.first }, Zoom.of(PlayPrefs.zooms, Zoom.ALL), m, mem, "zoom", "لكل الفيديوهات") { PlayPrefs.zoomForAll(it) }
        SetOpt.INFO -> SetSwitch(o.title, PlayPrefs.info, m, "سطر فوق الفيديو: الدقة والسرعة", PlayPrefs::chooseInfo)

        SetOpt.PALETTE -> SetBlock(o.title) { com.favlib.tv.ui.settings.LookPicker(mem, m) }
        SetOpt.ROWS -> {
            val rows by MyRows.rows.collectAsState()
            var open by remember { mutableStateOf(false) }
            if (open) RowsDialog { open = false }
            SetRow(o.title, m, note = "ثبّت ممثلة أو استديو أو قائمة كصف أول الرئيسية", value = if (rows.isEmpty()) "" else "${rows.size}") { open = true }
        }
        SetOpt.HOME_TIME -> { val on by WatchLocalPrefs.homeTime.collectAsState(); SetSwitch(o.title, on, m, "القصيرة آخر الليل والطويلة أيام راحتك") { WatchLocalPrefs.setHomeTime(it) } }
        SetOpt.IGNORED -> {
            val off by SiteMarks.state.collectAsState()
            var open by remember { mutableStateOf(false) }
            if (open) com.favlib.tv.ui.components.IgnoredDialog { open = false }
            SetRow(o.title, m, note = "ترجّع اللي قلت عنه «لا تقترح»", value = if (off.ignored.isEmpty()) "" else "${off.ignored.size}") { open = true }
        }
        SetOpt.PHOTOS -> {
            val prefs = remember { app.getSharedPreferences("display_options", 0) }
            var on by remember { mutableStateOf(prefs.getBoolean("library_photos", true)) }
            SetSwitch(o.title, on, m, "صور الممثلة تتبدّل في بطاقتها") { on = it; prefs.edit().putBoolean("library_photos", it).apply() }
        }
        SetOpt.SAVER -> SaverOption(m, mem)
        SetOpt.DREAM -> DreamOption(m, mem)

        SetOpt.LOCK -> SetBlock(o.title, if (pinSet) "رمز من 4 أرقام يطلبه كل ما فتحت التطبيق" else "بدون قفل الحين") {
            PillRow {
                // one button for set / change, so it stays under the focus when the PIN is set
                FavButton(if (pinSet) "غيّر الرمز" else "حط رمز", { onPin(if (pinSet) PinFlow.Change else PinFlow.Set) }, m, icon = Icons.Filled.Lock, dense = true)
                if (pinSet) FavButton("شيل القفل", { onPin(PinFlow.Clear) }, Modifier.focusKey(mem, "pinClear"), icon = Icons.Filled.LockOpen, dense = true)
            }
        }
        SetOpt.TV_HOME -> { val on by WatchLocalPrefs.tvHome.collectAsState(); SetSwitch(o.title, on, m, "اللي وقفته في نصه. مقفّل أحسن: أي أحد يفتح التلفزيون يشوفه") { WatchLocalPrefs.setTvHome(it) } }
        SetOpt.FX -> {
            val on by com.favlib.tv.data.Fx.on.collectAsState()
            // his phone's marks would come here: whoever holds the remote must know the PIN, if there is one
            var ask by remember { mutableStateOf(false) }
            SetSwitch(o.title, on, m, "علامتك الخاصة مع التقييم وقائمتها. مقفّل: ما تنعرض هنا ولا توصل من جوالك") { v -> if (v && pinSet) ask = true else com.favlib.tv.data.Fx.turn(v) }
            if (ask) PinVerifyDialog(remember { PinStore(app) }, "دخّل الرمز", onDismiss = { ask = false }) { ask = false; com.favlib.tv.data.Fx.turn(true) }
        }
        SetOpt.VPN -> SetRow(o.title, m, note = "لاتصال التطبيق بس") { nav.vpn() }

        SetOpt.UPDATE -> UpdateOption(m)
        SetOpt.AUTO_UPDATE -> { val on by WatchLocalPrefs.autoUpdate.collectAsState(); SetSwitch(o.title, on, m, "يشيّك مرة باليوم ويحمّل بهدوء، ويسألك قبل ما يثبّت") { WatchLocalPrefs.setAutoUpdate(it) } }
        SetOpt.PERF -> PerfOption(m, mem)
        SetOpt.DIAG -> SetRow(o.title, m, note = "كل تعليق أو طلعة مفاجئة، ترسلها لجوالك") { nav.diagnostics() }
        SetOpt.CRASH -> CrashOption(m, toCategories)
    }
}

/** A line to press: what it is, one sentence only where it is needed, what is set now, and that it opens something. */
@Composable
private fun SetRow(title: String, modifier: Modifier, note: String = "", value: String = "", onClick: () -> Unit) {
    PlainCard(onClick, modifier.fillMaxWidth()) {
        SetLine(title, note) {
            if (value.isNotEmpty()) Text(value, style = FavType.meta, color = Fav.muted, maxLines = 1)
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(22.dp))
        }
    }
}

@Composable
private fun SetSwitch(title: String, on: Boolean, modifier: Modifier, note: String = "", set: (Boolean) -> Unit) {
    PlainCard({ set(!on) }, modifier.fillMaxWidth()) {
        SetLine(title, note) {
            Text(if (on) "شغّال" else "مقفّل", style = FavType.meta, color = if (on) Fav.text else Fav.muted, maxLines = 1)
            // the knob stands on the free side when it is on
            Box(Modifier.size(42.dp, 24.dp).background(if (on) Fav.gold else Fav.glass, RoundedCornerShape(50)).padding(3.dp), contentAlignment = if (on) Alignment.CenterEnd else Alignment.CenterStart) {
                Box(Modifier.size(18.dp).background(if (on) Fav.onFocus else Fav.text, RoundedCornerShape(50)))
            }
        }
    }
}

@Composable
private fun SetLine(title: String, note: String, end: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f)) {
            Text(title, style = FavType.cardTitle, color = Fav.text)
            if (note.isNotEmpty()) Text(note, style = FavType.meta, color = Fav.muted, maxLines = 2)
        }
        end()
    }
}

/** An option with controls of its own under its name. */
@Composable
private fun SetBlock(title: String, note: String = "", content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 9.dp)) {
        Text(title, style = FavType.cardTitle, color = Fav.text)
        if (note.isNotEmpty()) Text(note, style = FavType.meta, color = Fav.muted, maxLines = 2)
        Spacer(Modifier.height(8.dp))
        content()
    }
}

@Composable
private fun PillRow(content: @Composable () -> Unit) = Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { content() }

/** One of a few: pills, entered at the one in use. */
@Composable
private fun <T> SetChoice(title: String, options: List<Pair<String, T>>, now: T, modifier: Modifier, mem: FocusMemory, id: String, note: String = "", choose: (T) -> Unit) {
    val start = rememberRowStart()
    val at = options.indexOfFirst { it.second == now }.coerceAtLeast(0)
    SetBlock(title, note) {
        CompositionLocalProvider(LocalChoices provides true) {
            Row(Modifier.enterAtStart(start), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                options.forEachIndexed { i, (label, v) ->
                    FavChip(label, v == now, { choose(v) }, if (i == at) modifier.rowStart(start) else Modifier.focusKey(mem, "$id:$i"), dense = true)
                }
            }
        }
    }
}

/** Facts: takes the focus only so that the remote can scroll to them. */
@Composable
private fun SetFacts(title: String, note: String, modifier: Modifier, facts: List<Pair<String, String>>) {
    PlainCard({ }, modifier.fillMaxWidth()) {
        Column(Modifier.padding(horizontal = 14.dp, vertical = 9.dp)) {
            Text(title, style = FavType.cardTitle, color = Fav.text)
            if (note.isNotEmpty()) Text(note, style = FavType.meta, color = Fav.muted, maxLines = 2)
            Spacer(Modifier.height(4.dp))
            for (pair in facts.chunked(2)) Row(Modifier.fillMaxWidth()) {
                for ((k, v) in pair) Row(Modifier.weight(1f).padding(vertical = 2.dp)) {
                    Text(k, style = FavType.meta, color = Fav.muted, modifier = Modifier.width(118.dp), maxLines = 1)
                    Text(v, style = FavType.meta, color = Fav.text, maxLines = 1)
                }
                if (pair.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

// ── the options that are more than a line ───────────────────────────────────────────────────────────

@Composable
private fun LinkCard(m: Modifier) {
    val info by Graph.pairing.pairInfo.collectAsState()
    val paired by Graph.pairing.paired.collectAsState()
    val status by Graph.pairing.status.collectAsState()
    PlainCard({ }, m.fillMaxWidth()) {
        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            val i = info
            if (i != null) QrCode(pairPayload(i), 150.dp) else Box(Modifier.size(150.dp).background(Fav.surface2, RoundedCornerShape(14.dp)))
            Spacer(Modifier.width(22.dp))
            Column(Modifier.weight(1f)) {
                Text(if (paired) "مربوط${if (status.phoneName.isNotEmpty()) " بـ ${Fmt.iso(status.phoneName)}" else ""}" else "مو مربوط", style = FavType.section, color = Fav.text)
                Text("آخر مزامنة: ${Fmt.ago(status.lastSync)}", style = FavType.meta, color = Fav.muted)
                if (i != null) CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) { Text("${i.n}   ${i.h}:${i.p}", style = FavType.meta, color = Fav.muted) }
                Spacer(Modifier.height(8.dp))
                SyncLine(status)
                Spacer(Modifier.height(8.dp))
                Text("للربط من جوال ثاني: المزيد، ثم التلفزيون، ثم ربط التلفزيون.", style = FavType.meta, color = Fav.muted)
            }
        }
    }
}

@Composable
private fun Arrived(m: Modifier) {
    val snap by rememberSnapshot()
    val status by Graph.pairing.status.collectAsState()
    SetFacts(SetOpt.ARRIVED.title, "تعديلاتك هنا توصل للجوال في المزامنة الجاية", m, listOf(
        "الممثلات" to "${snap.performers.size}", "الأعمال" to "${snap.works.size}", "استديوهات تتابعها" to "${snap.studios.size}",
        "نسخة المكتبة" to if (snap.generatedAt > 0) Fmt.ago(snap.generatedAt) else "ما وصلت", "صور باقية" to if (status.photosPending > 0) "${status.photosPending}" else "ولا وحدة",
    ))
}

@Composable
private fun LinkRules(m: Modifier) {
    val prefs by Graph.watch.prefs.collectAsState()
    val addons by Graph.watch.addons.collectAsState()
    val rdKey by Graph.watch.rdKey.collectAsState()
    SetFacts(SetOpt.RULES.title, "تتغير من الجوال", m, listOf(
        "أعلى جودة" to when { prefs.maxres >= 2160 -> "4K"; prefs.maxres > 0 -> "${prefs.maxres}p"; else -> "بلا حد" },
        "أقصى حجم" to if (prefs.maxgb > 0) "${prefs.maxgb} GB" else "بلا حد",
        "المخزّن بس" to if (prefs.cached) "نعم" else "لا", "التالي لحاله" to if (prefs.autonext) "نعم" else "لا",
        "الإضافات" to "${addons.count { it.on }} من ${addons.size}", "ريل ديبريد" to if (rdKey.isNotEmpty()) "مضبوط" else "مو مضبوط",
    ))
}

/** TV only (not synced): how much «كمّل» and the history keep. */
@Composable
private fun HistoryOption(m: Modifier, mem: FocusMemory) {
    val store = Graph.watch as? com.favlib.tv.data.WatchStore ?: return
    val cap by store.historyCap.collectAsState()
    val history by Graph.watch.history.collectAsState()
    SetChoice(
        SetOpt.HISTORY.title, com.favlib.tv.data.HistoryCap.OPTIONS.map { com.favlib.tv.data.HistoryCap.label(it) to it }, cap, m, mem, "hcap",
        "الحين محفوظ ${history.size}. لو صغّرته ينشال الأقدم على طول",
    ) { store.setHistoryCap(it) }
}

@Composable
private fun SaverOption(m: Modifier, mem: FocusMemory) {
    val minutes by WatchLocalPrefs.saverMinutes.collectAsState()
    val names by WatchLocalPrefs.saverNames.collectAsState()
    val start = rememberRowStart()
    val all = listOf(0 to "مطفية", 5 to "5 دقايق", 10 to "10 دقايق", 20 to "20 دقيقة")
    val at = all.indexOfFirst { it.first == minutes }.coerceAtLeast(0)
    SetBlock(SetOpt.SAVER.title, "صور مفضلاتك لو تركت الريموت. ما تطلع والتطبيق مقفول") {
        CompositionLocalProvider(LocalChoices provides true) {
            Row(Modifier.enterAtStart(start), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                all.forEachIndexed { i, (v, t) -> FavChip(t, v == minutes, { WatchLocalPrefs.setSaverMinutes(v) }, if (i == at) m.rowStart(start) else Modifier.focusKey(mem, "saver:$v"), dense = true) }
                FavChip("مع الأسماء", names, { WatchLocalPrefs.setSaverNames(!names) }, Modifier.focusKey(mem, "saver:names"), dense = true)
            }
        }
    }
}

@Composable
private fun DreamOption(m: Modifier, mem: FocusMemory) {
    val context = LocalContext.current
    val app = context.applicationContext
    var dream by remember { mutableStateOf(com.favlib.tv.ui.saver.Saver.dreamOn(app)) }
    SetSwitch(SetOpt.DREAM.title, dream, m, "تطلع حتى وأنت برا التطبيق، واللي في المجلس يشوفها") {
        dream = it
        runCatching { com.favlib.tv.ui.saver.Saver.setDream(app, it) }
    }
    if (dream) SetRow("اخترها من إعدادات التلفزيون", Modifier.focusKey(mem, "saver:open"), note = "من شاشة التوقف اختر «صور هادئة»") {
        runCatching { context.startActivity(android.content.Intent(android.provider.Settings.ACTION_DREAM_SETTINGS)) }.onFailure {
            android.widget.Toast.makeText(app, "افتح إعدادات التلفزيون، ثم شاشة التوقف، واختر «صور هادئة»", android.widget.Toast.LENGTH_LONG).show()
        }
    }
}

@Composable
private fun PerfOption(m: Modifier, mem: FocusMemory) {
    val fixed by WatchLocalPrefs.perfFixed.collectAsState()
    val level = com.favlib.tv.diag.Perf.level
    val runtime = Runtime.getRuntime()
    val used = remember { (runtime.totalMemory() - runtime.freeMemory()) / 1048576 }
    SetChoice(
        SetOpt.PERF.title, listOf("تلقائي" to -1) + com.favlib.tv.diag.PerfLevel.entries.map { it.title to it.ordinal }, fixed, m, mem, "perf",
        "الحين ${level.title}: ${level.note}. الذاكرة $used من ${runtime.maxMemory() / 1048576} ميجابايت",
    ) { WatchLocalPrefs.setPerfFixed(it); com.favlib.tv.diag.Perf.apply() }
}

/** The last crash, if any: shown so that he can photograph it for a fix. */
@Composable
private fun CrashOption(m: Modifier, gone: () -> Unit) {
    val context = LocalContext.current
    val file = remember { java.io.File(context.filesDir, "last_crash.txt") }
    var crash by remember { mutableStateOf(runCatching { if (file.exists()) file.readText() else "" }.getOrDefault("")) }
    if (crash.isEmpty()) return
    SetBlock(SetOpt.CRASH.title, "صوّره وأرسله") {
        Text(crash.take(900), style = FavType.badge, color = Fav.muted, maxLines = 12)
        Spacer(Modifier.height(8.dp))
        FavButton("امسحه", { gone(); runCatching { file.delete() }; crash = "" }, m, dense = true)
    }
}

/** One line for every state of an update: a button per state was replaced the moment OK was pressed, and the focus went with it. */
@Composable
private fun UpdateOption(m: Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by Updater.state.collectAsState()
    val line = when (val s = state) {
        UpdateState.Idle -> "اضغط عشان تتحقق من تحديث"
        UpdateState.Checking -> "يتحقق…"
        UpdateState.UpToDate -> "عندك آخر إصدار"
        is UpdateState.Available -> "فيه إصدار جديد 1.0.${s.version}" + (if (s.size > 0) "، ${s.size / (1024 * 1024)} MB" else "") + ". اضغط تحمّله"
        is UpdateState.Downloading -> "يحمّل… ${(s.progress * 100).toInt()}%"
        is UpdateState.Ready -> s.note.ifEmpty { "1.0.${s.version} جاهز. اضغط تثبّته" }
        is UpdateState.Error -> s.message
    }
    SetRow(SetOpt.UPDATE.title, m, note = line, value = BuildConfig.VERSION_NAME) {
        when (val s = state) {
            is UpdateState.Available -> scope.launch { Updater.download(context.applicationContext, s.version, s.url) }
            is UpdateState.Ready -> Updater.install(context, s)
            is UpdateState.Downloading, UpdateState.Checking -> Unit
            else -> scope.launch { Updater.check() }
        }
    }
}

@Composable
private fun ConfirmDialog(title: String, body: String, confirm: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val back = remember { FocusRequester() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.panel(460.dp)) {
            Text(title, style = FavType.section, color = Fav.text)
            Spacer(Modifier.height(8.dp))
            Text(body, style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                // Safe choice gets focus first.
                FavButton("رجوع", onDismiss, Modifier.focusRequester(back))
                FavButton(confirm, onConfirm)
            }
        }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; back.tryFocus() }
}
