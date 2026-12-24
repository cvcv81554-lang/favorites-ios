@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.LocalChoices
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.VpnKey
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.NotInterested
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.SystemUpdate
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
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.bringIntoViewOnFocus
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

private enum class PinFlow { None, Set, Change, Clear }

@Composable
fun SettingsScreen(nav: AppNav) {
    var cloud by remember { mutableStateOf(false) }
    if (cloud) com.favlib.tv.cloud.CloudDialog { cloud=false }
    val context = LocalContext.current
    val app = context.applicationContext
    var rowsOpen by remember { mutableStateOf(false) }
    if (rowsOpen) RowsDialog { rowsOpen = false }
    var ignoredOpen by remember { mutableStateOf(false) }
    if (ignoredOpen) com.favlib.tv.ui.components.IgnoredDialog { ignoredOpen = false }
    val info by Graph.pairing.pairInfo.collectAsState()
    val paired by Graph.pairing.paired.collectAsState()
    val status by Graph.pairing.status.collectAsState()
    val prefs by Graph.watch.prefs.collectAsState()
    val addons by Graph.watch.addons.collectAsState()
    val rdKey by Graph.watch.rdKey.collectAsState()
    val snap by rememberSnapshot()
    val update by Updater.state.collectAsState()
    val pins = remember { PinStore(app) }
    var pinSet by remember { mutableStateOf(pins.isSet()) }
    var pinFlow by remember { mutableStateOf(PinFlow.None) }
    var confirmUnpair by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val mem = rememberFocusMemory()
    // First focus goes to «تحقق من تحديث» (always shown, never destructive), never to «إلغاء الربط».
    val first = remember { FocusRequester() }
    val pinFocus = remember { FocusRequester() }
    InitialFocus(mem, first)

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        item(key = "title") { ScreenTitle("الإعدادات") }

        // First: its update button is the screen's first focus, so the page opens at its top, title and pairing code in view.
        item(key = "app") {
            Section("التطبيق") {
                Fact("الإصدار", BuildConfig.VERSION_NAME)
                Spacer(Modifier.height(8.dp))
                UpdateRow(update, Modifier.focusRequester(first).focusKey(mem, "update"),
                    onCheck = { scope.launch { Updater.check() } },
                    onDownload = { v, url -> scope.launch { Updater.download(app, v, url) } },
                    onInstall = { Updater.install(context, it) },
                )
                Spacer(Modifier.height(12.dp))
                val auto by com.favlib.tv.watch.WatchLocalPrefs.autoUpdate.collectAsState()
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    com.favlib.tv.ui.components.FavChip("تحديث لحاله", auto, { com.favlib.tv.watch.WatchLocalPrefs.setAutoUpdate(!auto) }, Modifier.focusKey(mem, "autoUpdate"))
                    Text("يشيّك مرة باليوم ويحمّل بهدوء، ويسألك قبل ما يثبّت.", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                }
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    FavButton("VPN للتطبيق", { nav.vpn() }, Modifier.focusKey(mem, "vpn"), icon = Icons.Filled.VpnKey)
                    // Crashes, freezes, low-memory kills and slow starts, with a log to send from the phone.
                    FavButton("الأداء والأعطال", { nav.diagnostics() }, Modifier.focusKey(mem, "diag"), icon = Icons.Filled.Speed)
                }
                // Last crash (if any): shown so the owner can photograph it for a fix.
                val crashFile = remember { java.io.File(context.filesDir, "last_crash.txt") }
                var crash by remember { mutableStateOf(runCatching { if (crashFile.exists()) crashFile.readText() else "" }.getOrDefault("")) }
                if (crash.isNotEmpty()) {
                    Spacer(Modifier.height(12.dp))
                    Text("آخر خطأ صار في التطبيق (صوّره وأرسله):", style = MaterialTheme.typography.titleSmall, color = Fav.rose)
                    Text(crash.take(900), style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 14)
                    FavButton("امسحه", { first.tryFocus(); runCatching { crashFile.delete() }; crash = "" }, Modifier.focusKey(mem, "crash"))
                }
            }
        }

        item(key = "look") { Section("الشكل", note = "يتغيّر على طول") { com.favlib.tv.ui.settings.LookPicker(mem) } }

        item(key = "pair") {
            Section("الربط بالجوال") {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    val i = info
                    if (i != null) QrCode(pairPayload(i), 150.dp)
                    else Box(Modifier.size(150.dp).background(Fav.surface2, RoundedCornerShape(14.dp)))
                    Spacer(Modifier.width(22.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            if (paired) "مربوط${if (status.phoneName.isNotEmpty()) " بـ ${Fmt.iso(status.phoneName)}" else ""}" else "مو مربوط",
                            style = MaterialTheme.typography.titleLarge, color = Fav.text,
                        )
                        Text("آخر مزامنة: ${Fmt.ago(status.lastSync)}", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                        if (i != null) {
                            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                                Text("${i.n}   ${i.h}:${i.p}", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                            }
                        }
                        Spacer(Modifier.height(8.dp))
                        SyncLine(status)
                        Spacer(Modifier.height(8.dp))
                        Text("للربط من جوال ثاني: المزيد ← ربط التلفزيون ← صوّر الرمز.", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                        if (paired) {
                            Spacer(Modifier.height(12.dp))
                            FavButton(
                                "إلغاء الربط", { confirmUnpair = true },
                                Modifier.focusKey(mem, "unpair"),
                                icon = Icons.Filled.LinkOff,
                            )
                        }
                    }
                }
            }
        }

        item(key = "tvwatch") {
            val tvHome by com.favlib.tv.watch.WatchLocalPrefs.tvHome.collectAsState()
            val peek by com.favlib.tv.watch.WatchLocalPrefs.peek.collectAsState()
            Section("الخصوصية والمعاينة", note = "على التلفزيون بس") {
                Text("اللي وقفته في نصه يطلع في شاشة التلفزيون الرئيسية؟ مقفّل أحسن: أي أحد يفتح التلفزيون يشوفه. داخل التطبيق تلقاه في «كمّل» دايم.",
                    style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    com.favlib.tv.ui.components.FavChip("ما يطلع", selected = !tvHome, onClick = { com.favlib.tv.watch.WatchLocalPrefs.setTvHome(false) }, modifier = Modifier.focusKey(mem, "tvhome:off"))
                    com.favlib.tv.ui.components.FavChip("يطلع", selected = tvHome, onClick = { com.favlib.tv.watch.WatchLocalPrefs.setTvHome(true) }, modifier = Modifier.focusKey(mem, "tvhome:on"))
                    com.favlib.tv.ui.components.FavChip("معاينة على البطاقات", selected = peek, onClick = { com.favlib.tv.watch.WatchLocalPrefs.setPeek(!peek) }, modifier = Modifier.focusKey(mem, "peek"))
                }
            }
        }

        item(key = "cloud") {
            Section("التخزين السحابي") {
                Text("ملفاتك في MEGA. لربط ممثلة معيّنة افتح صفحتها من المكتبة.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                Spacer(Modifier.height(10.dp))
                FavButton("ربط التخزين السحابي", { cloud = true }, Modifier.focusKey(mem, "cloud"), icon = Icons.Filled.Cloud)
            }
        }
        item(key = "sites") {
            val on by com.favlib.tv.sites.Sites.enabled.collectAsState()
            val chosen by com.favlib.tv.sites.Sites.chosen.collectAsState()
            Section("المواقع") {
                val stopped = (chosen - on).size
                Text("${on.size} موقع ينسأل في البحث" + if (stopped > 0) "، و$stopped أوقفها التطبيق لأنها ما تنفع" else "", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                Spacer(Modifier.height(10.dp))
                FavButton("صحة المواقع", { nav.siteHealth() }, Modifier.focusKey(mem, "siteHealth"), icon = Icons.Filled.MonitorHeart)
            }
        }
        item(key = "rows") {
            val rows by com.favlib.tv.watch.MyRows.rows.collectAsState()
            val off = com.favlib.tv.sites.SiteMarks.state.collectAsState().value.ignored
            Section("الرئيسية والاقتراحات") {
                Text("ثبّت ممثلة أو استديو أو وسم أو قائمة أو عرض محفوظ كصف يطلع لك أول شي." + if (rows.isEmpty()) "" else " عندك ${rows.size}.",
                    style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    FavButton("صفوفي", { rowsOpen = true }, Modifier.focusKey(mem, "rows"), icon = Icons.Filled.PushPin)
                    FavButton("ما تبغاه يُقترح (${off.size})", { ignoredOpen = true }, Modifier.focusKey(mem, "ignored"), icon = Icons.Filled.NotInterested)
                }
                Spacer(Modifier.height(10.dp))
                val byTime by com.favlib.tv.watch.WatchLocalPrefs.homeTime.collectAsState()
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    com.favlib.tv.ui.components.FavChip("الرئيسية تتبع الوقت", byTime, { com.favlib.tv.watch.WatchLocalPrefs.setHomeTime(!byTime) }, Modifier.focusKey(mem, "homeTime"))
                    Text("القصيرة آخر الليل والطويلة أيام راحتك، على حسب متى تتفرج.", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                }
            }
        }
        item(key = "saver") {
            val minutes by com.favlib.tv.watch.WatchLocalPrefs.saverMinutes.collectAsState()
            val names by com.favlib.tv.watch.WatchLocalPrefs.saverNames.collectAsState()
            var dream by remember { mutableStateOf(com.favlib.tv.ui.saver.Saver.dreamOn(app)) }
            Section("شاشة التوقف", note = "صور مفضلاتك") {
                Text("لو تركت التطبيق مفتوح بدون ما تلمس الريموت، تطلع صور مفضلاتك بهدوء. ما تطلع أبد والتطبيق مقفول برمز.",
                    style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (m in listOf(0, 5, 10, 20)) com.favlib.tv.ui.components.FavChip(if (m == 0) "مطفية" else "بعد $m ${if (m > 10) "دقيقة" else "دقايق"}", minutes == m,
                        { com.favlib.tv.watch.WatchLocalPrefs.setSaverMinutes(m) }, Modifier.focusKey(mem, "saver:$m"))
                    com.favlib.tv.ui.components.FavChip("مع الأسماء", names, { com.favlib.tv.watch.WatchLocalPrefs.setSaverNames(!names) }, Modifier.focusKey(mem, "saver:names"))
                }
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    com.favlib.tv.ui.components.FavChip("شاشة توقف للتلفزيون كله", dream, {
                        dream = !dream
                        runCatching { com.favlib.tv.ui.saver.Saver.setDream(app, dream) }
                    }, Modifier.focusKey(mem, "saver:dream"))
                    if (dream) FavButton("إعدادات التلفزيون", {
                        runCatching { context.startActivity(android.content.Intent(android.provider.Settings.ACTION_DREAM_SETTINGS)) }.onFailure {
                            android.widget.Toast.makeText(app, "افتح إعدادات التلفزيون ← شاشة التوقف واختر «صور هادئة»", android.widget.Toast.LENGTH_LONG).show()
                        }
                    }, Modifier.focusKey(mem, "saver:open"), dense = true)
                }
                Text("تطلع حتى وأنت برا التطبيق، واللي في المجلس يشوفها. بعد ما تشغّلها اختر «صور هادئة» من شاشة التوقف في إعدادات التلفزيون.",
                    style = MaterialTheme.typography.bodySmall, color = Fav.muted)
            }
        }
        item(key = "performance") {
            val fixed by com.favlib.tv.watch.WatchLocalPrefs.perfFixed.collectAsState()
            val level = com.favlib.tv.diag.Perf.level
            Section("الأداء") {
                Text("المستوى الحين: ${level.title}" + if (fixed < 0) "، ويتغيّر من نفسه حسب سرعة التلفزيون" else "، ومثبّت", style = FavType.cardTitle, color = Fav.text)
                Text(level.note, style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    fun fix(v: Int) { com.favlib.tv.watch.WatchLocalPrefs.setPerfFixed(v); com.favlib.tv.diag.Perf.apply() }
                    com.favlib.tv.ui.components.FavChip("تلقائي", fixed < 0, { fix(-1) }, Modifier.focusKey(mem, "perf:auto"))
                    for (l in com.favlib.tv.diag.PerfLevel.entries) com.favlib.tv.ui.components.FavChip(l.title, fixed == l.ordinal, { fix(l.ordinal) }, Modifier.focusKey(mem, "perf:${l.ordinal}"))
                }
                Spacer(Modifier.height(8.dp))
                val runtime = Runtime.getRuntime()
                Fact("ذاكرة التطبيق وقت فتح الصفحة", "${(runtime.totalMemory() - runtime.freeMemory()) / 1048576} ميجابايت")
                Fact("حد ذاكرة جافا", "${runtime.maxMemory() / 1048576} ميجابايت")
            }
        }

        item(key = "library") {
            Section("المكتبة") {
                Fact("الممثلات", "${snap.performers.size}")
                Fact("الأعمال", "${snap.works.size}")
                Fact("استديوهات تتابعها", "${snap.studios.size}")
                Fact("نسخة المكتبة", if (snap.generatedAt > 0) Fmt.ago(snap.generatedAt) else "ما وصلت")
                Fact("صور باقية", if (status.photosPending > 0) "${status.photosPending}" else "ولا وحدة")
                Spacer(Modifier.height(6.dp))
                Text("التعديلات هنا (مفضلة، تقييم، شفته) توصل للجوال في المزامنة الجاية.", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
            }
        }

        item(key = "watch") {
            Section("المشاهدة", note = "تتغير من الجوال") {
                Fact("أعلى جودة", when { prefs.maxres >= 2160 -> "4K"; prefs.maxres > 0 -> "${prefs.maxres}p"; else -> "بلا حد" })
                Fact("أقصى حجم", if (prefs.maxgb > 0) "${prefs.maxgb} GB" else "بلا حد")
                Fact("المخزّن فقط", if (prefs.cached) "نعم" else "لا")
                Fact("التالي تلقائيًا", if (prefs.autonext) "نعم" else "لا")
                Fact("الإضافات", "${addons.count { it.on }} مفعّلة من ${addons.size}")
                Fact("Real-Debrid", if (rdKey.isNotEmpty()) "مضبوط" else "مو مضبوط")
            }
        }

        // TV only (not synced): how much «كمّل المشاهدة» / history the TV keeps
        item(key = "history") {
            val store = Graph.watch as? com.favlib.tv.data.WatchStore
            if (store != null) {
                val cap by store.historyCap.collectAsState()
                val history by Graph.watch.history.collectAsState()
                Section("حد سجل المشاهدة", note = "على التلفزيون بس") {
                    Text(
                        "كم عمل يحفظ التلفزيون في سجل المشاهدة (الأحدث أول). الحين محفوظ ${history.size}.",
                        style = MaterialTheme.typography.bodyMedium, color = Fav.muted,
                    )
                    Spacer(Modifier.height(10.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        for (v in com.favlib.tv.data.HistoryCap.OPTIONS) {
                            com.favlib.tv.ui.components.FavChip(
                                com.favlib.tv.data.HistoryCap.label(v), selected = cap == v,
                                onClick = { store.setHistoryCap(v) },
                                modifier = Modifier.focusKey(mem, "hcap:$v"),
                            )
                        }
                    }
                    if (cap != com.favlib.tv.data.HistoryCap.UNLIMITED && history.size >= cap) {
                        Spacer(Modifier.height(6.dp))
                        Text("وصل للحد: الأقدم ينشال أول بأول.", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                    }
                    Text("لو صغّرت الحد، الأقدم ينشال من التلفزيون على طول.", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                }
            }
        }

        item(key = "lock") {
            Section("قفل التطبيق") {
                Text(
                    if (pinSet) "مقفل برمز من 4 أرقام. يطلبه كل ما فتحت التطبيق." else "بدون قفل. تقدر تحط رمز يطلبه كل ما فتحت التطبيق.",
                    style = MaterialTheme.typography.bodyMedium, color = Fav.muted,
                )
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    // one button for set / change, so it stays under the focus when the PIN is set
                    FavButton(if (pinSet) "غيّر الرمز" else "حط رمز", { pinFlow = if (pinSet) PinFlow.Change else PinFlow.Set },
                        Modifier.focusRequester(pinFocus).focusKey(mem, "pinChange"), icon = Icons.Filled.Lock)
                    if (pinSet) FavButton("شيل القفل", { pinFlow = PinFlow.Clear }, Modifier.focusKey(mem, "pinClear"), icon = Icons.Filled.LockOpen)
                }
            }
        }
    }

    if (confirmUnpair) {
        ConfirmDialog(
            title = "إلغاء الربط؟",
            body = "الجوال الحالي يوقف يزامن، ولازم تصوّر الرمز الجديد من جديد. مكتبتك على التلفزيون تبقى.",
            confirm = "ألغِ الربط",
            onConfirm = {
                Graph.pairing.unpair(); confirmUnpair = false
                // The unpair button goes away: hand focus to a control that stays.
                scope.launch { withFrameNanos { }; first.tryFocus() }
            },
            onDismiss = { confirmUnpair = false },
        )
    }
    when (pinFlow) {
        PinFlow.Set -> PinSetupDialog(onDismiss = { pinFlow = PinFlow.None }) { pin -> pins.set(pin); pinSet = true; pinFlow = PinFlow.None }
        PinFlow.Change -> PinVerifyDialog(pins, "دخّل الرمز الحالي", onDismiss = { pinFlow = PinFlow.None }) { pinFlow = PinFlow.Set }
        PinFlow.Clear -> PinVerifyDialog(pins, "دخّل الرمز عشان تشيل القفل", onDismiss = { pinFlow = PinFlow.None }) {
            pins.clear(); pinSet = false; pinFlow = PinFlow.None
            scope.launch { withFrameNanos { }; pinFocus.tryFocus() }   // «شيل القفل» is gone
        }
        PinFlow.None -> Unit
    }
}

@Composable
private fun UpdateRow(
    state: UpdateState,
    modifier: Modifier,
    onCheck: () -> Unit,
    onDownload: (Int, String) -> Unit,
    onInstall: (UpdateState.Ready) -> Unit,
) {
    val (line, color) = when (state) {
        UpdateState.Idle -> "" to Fav.muted
        UpdateState.Checking -> "يتحقق…" to Fav.muted
        UpdateState.UpToDate -> "عندك آخر إصدار" to Fav.ok
        is UpdateState.Available -> "فيه إصدار جديد 1.0.${state.version}" + (if (state.size > 0) "، ${state.size / (1024 * 1024)} MB" else "") to Fav.text
        is UpdateState.Downloading -> "يحمّل… ${(state.progress * 100).toInt()}%" to Fav.text
        is UpdateState.Ready -> if (state.note.isEmpty()) "جاهز للتثبيت: 1.0.${state.version}" to Fav.text else state.note to Fav.rose
        is UpdateState.Error -> state.message to Fav.rose
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        // One button for every state: a button per state was replaced the moment OK was pressed, and the focus went with it.
        FavButton(
            when (state) { is UpdateState.Available -> "حمّل وثبّت"; is UpdateState.Ready -> "ثبّت"; else -> "تحقق من تحديث" },
            {
                when (state) {
                    is UpdateState.Available -> onDownload(state.version, state.url)
                    is UpdateState.Ready -> onInstall(state)
                    is UpdateState.Downloading, UpdateState.Checking -> Unit
                    else -> onCheck()
                }
            },
            modifier, icon = Icons.Filled.SystemUpdate,
            primary = state is UpdateState.Available || state is UpdateState.Ready,
            enabled = state !is UpdateState.Downloading && state != UpdateState.Checking,
        )
        if (line.isNotEmpty()) {
            Spacer(Modifier.width(14.dp))
            Text(line, style = MaterialTheme.typography.bodyMedium, color = color)
        }
    }
    if (state is UpdateState.Downloading) {
        Spacer(Modifier.height(8.dp))
        Box(Modifier.width(320.dp).height(6.dp).background(Fav.surface2, RoundedCornerShape(3.dp))) {
            Box(Modifier.fillMaxWidth(state.progress.coerceIn(0.02f, 1f)).height(6.dp).background(Fav.text.copy(alpha = 0.8f), RoundedCornerShape(3.dp)))
        }
    }
}

/** A titled settings block (read-only info is not focusable; the list scrolls with the buttons around it). */
@Composable
private fun Section(
    title: String,
    modifier: Modifier = Modifier,
    note: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    // one calm column: what it is about on the reading side, its controls beside it, a thin line between two of them
    Column(Modifier.bringIntoViewOnFocus().padding(start = Dims.start, end = Dims.padH)) {
        Box(Modifier.padding(vertical = 18.dp).fillMaxWidth().height(1.dp).background(Fav.line))
        Row {
            Column(Modifier.width(196.dp).padding(end = 20.dp)) {
                Text(title, style = FavType.section, color = Fav.text)
                if (note != null) Text(note, style = FavType.meta, color = Fav.muted)
            }
            CompositionLocalProvider(LocalChoices provides true) { Column(modifier.weight(1f).padding(top = 3.dp), content = content) }
        }
    }
}

@Composable
private fun Fact(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.width(180.dp))
        Text(value, style = MaterialTheme.typography.bodyMedium, color = Fav.text)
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
