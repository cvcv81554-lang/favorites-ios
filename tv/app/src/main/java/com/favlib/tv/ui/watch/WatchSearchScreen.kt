package com.favlib.tv.ui.watch

import com.favlib.tv.watch.httpsRef
import com.favlib.tv.ui.components.field
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay
import com.favlib.tv.ui.components.returning
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.speech.RecognizerIntent
import android.view.KeyEvent as AndroidKeyEvent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardVoice
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Search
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.coroutines.cancellation.CancellationException

/** Text search across all add-ons. Shows your performers' results first, with a switch to everything. */
@Composable
fun WatchSearchScreen(query: String, nav: AppNav) {
    val ctx = LocalContext.current
    val initial = query.trim()
    // saveable: coming back from an item keeps the query, the results tab and (via the cache) the results
    var text by rememberSaveable { mutableStateOf(initial) }
    var submitted by rememberSaveable { mutableStateOf(initial) }
    var result by remember { mutableStateOf<WatchFeed.SearchResult?>(null) }
    var searching by remember { mutableStateOf(false) }
    var showAll by rememberSaveable { mutableStateOf(false) }
    // «الإضافات / المكتبة / المواقع»: one search across all three
    var src by rememberSaveable { mutableStateOf("addons") }
    var libHits by remember { mutableStateOf<List<com.favlib.tv.watch.BrowseEntry>>(emptyList()) }
    var siteHits by remember { mutableStateOf<List<com.favlib.tv.watch.BrowseEntry>?>(null) }
    val lib by Graph.library.snapshot.collectAsState()
    val smart = rememberSmartPlay(nav)
    SmartPlayDialogs(smart) { it.queued }
    val history by Graph.watch.history.collectAsState()
    val addons by Graph.watch.addons.collectAsState()
    val hasAddons = addons.any { it.on }
    LaunchedEffect(hasAddons) { if (!hasAddons && src == "addons") src = "library" }
    val fieldFocus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val mem = rememberFocusMemory()
    val stage = remember { StageFocus() }
    StageFollower(stage)

    // a sentence («شقراء أطول من نص ساعة ما شفتها») is answered from the library; what the add-ons and the sites can be asked of it is [look]
    var ask by remember { mutableStateOf<com.favlib.tv.watch.Ask?>(null) }
    var dropped by rememberSaveable(submitted) { mutableStateOf("") }
    var look by remember { mutableStateOf("") }
    var movedFor by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(submitted, lib, dropped) {
        val (a, hits) = if (submitted.isBlank()) null to emptyList<com.favlib.tv.watch.BrowseEntry>() else withContext(Dispatchers.Default) {
            val a = com.favlib.tv.ui.askOf(submitted, dropped, lib)
            val plain = if (a == null || a.text.isNotEmpty()) searchLibrary(lib, submitted) else emptyList()
            // plain words that are in a title stay plain words
            if (a == null || plain.isNotEmpty()) null to plain else a to com.favlib.tv.ui.askSearch(lib).works(a).map(::libraryEntry)
        }
        ask = a; libHits = hits
        look = if (a == null) submitted else a.plain { id -> lib.performers.firstOrNull { it.id == id }?.name }
        if (a != null && movedFor != submitted) { movedFor = submitted; src = "library" }
    }
    // per-site state of this search (from the sites' health notes made since it started); «أعد المحاولة» re-runs it
    var siteRetry by remember { mutableStateOf(0) }
    var siteStart by remember { mutableStateOf(0L) }
    val health by com.favlib.tv.sites.Sites.health.collectAsState()
    val enabled by com.favlib.tv.sites.Sites.asked.collectAsState()
    var siteId by rememberSaveable { mutableStateOf("") }
    // a sync that only changes ratings / seen marks must not restart the site searches (only names, aliases, ages)
    val namesKey = remember(lib.performers) { com.favlib.tv.ui.sites.siteNamesKey(lib.performers) }
    LaunchedEffect(look, siteRetry, enabled, siteId, namesKey) {
        siteHits = null
        siteStart = System.currentTimeMillis()
        if (look.isBlank() || siteId in enabled) return@LaunchedEffect
        searchSites(lib, look) { siteHits = it }
    }
    // «المواقع» → one chosen site: free text, page by page («المزيد»); "" = every site (the search above)
    val siteOrder = remember(enabled) { com.favlib.tv.sites.Sites.all.filter { it.id in enabled } }
    val siteDef = siteOrder.firstOrNull { it.id == siteId }
    val manualScope = rememberCoroutineScope()
    val manual = remember { ManualSiteSearch(manualScope) }
    LaunchedEffect(look, siteId, enabled, namesKey) {
        val d = siteDef
        if (d == null && siteId.isNotBlank()) siteId = ""
        if (d == null || look.isBlank()) manual.clear() else manual.start(d, look, lib)
    }
    // shown once a site failed on this search, and kept (a chip that vanished while focused left the remote with nothing)
    var hadFail by remember(look) { mutableStateOf(false) }
    fun siteState(id: String): String {
        if (siteDef != null && id == siteDef.id) return when {
            manual.busy -> "…"
            manual.hits.isNotEmpty() -> manual.hits.size.toString()
            manual.failed -> "تعذّر"
            else -> ""
        }
        val h = health[id]
        return when {
            h != null && h.at >= siteStart -> when (h.state) {
                com.favlib.tv.sites.SiteState.OK -> h.count.toString()
                com.favlib.tv.sites.SiteState.EMPTY -> "0"
                com.favlib.tv.sites.SiteState.BLOCKED -> "ما يفتح"
                else -> "تعذّر"
            }
            siteHits == null && look.isNotBlank() -> "…"
            else -> ""
        }
    }
    LaunchedEffect(health, manual.failed, siteStart) {
        if (manual.failed || health.values.any { it.failed && it.at >= siteStart }) hadFail = true
    }
    LaunchedEffect(look) {
        WatchFeed.attach(ctx)
        result = null
        if (look.isNotBlank() && hasAddons) {
            searching = true
            try {
                // results as they come (the slowest add-on does not hold the screen)
                result = WatchFeed.search(look) { part ->
                    withContext(Dispatchers.Main) { if (searching && (result?.all?.size ?: 0) < part.all.size) result = part }
                }
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                result = WatchFeed.SearchResult(emptyList(), emptyList())
            } finally {
                searching = false
            }
        }
    }
    // Once per visit, when the results are there: back on the card you opened, else the field.
    // The keyboard only comes up when nothing was searched yet.
    // Never waits for the add-ons (a slow one left the remote with nothing focused for seconds).
    LaunchedEffect(Unit) {
        withFrameNanos { }
        if (mem.returning) repeat(15) {
            if (mem.restore()) return@LaunchedEffect
            delay(100)
        }
        fieldFocus.tryFocus()
        if (submitted.isBlank()) keyboard?.show()
    }

    fun submit() {
        val q = text.trim()
        if (q.isNotEmpty()) { submitted = q; showAll = false }
        keyboard?.hide()
    }

    // voice search: the system recognizer (ar-SA, English when Arabic gives nothing); no recognizer = no button
    val canVoice = remember { hasRecognizer(ctx) }
    var voiceRetryEn by remember { mutableStateOf(false) }
    var voiceLang by remember { mutableStateOf(VOICE_AR) }
    val voice = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { res ->
        val heard = res.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull { it.isNotBlank() }?.trim()
        when {
            res.resultCode == Activity.RESULT_OK && heard != null -> {
                text = heard
                submitted = heard
                showAll = false
            }
            res.resultCode != Activity.RESULT_CANCELED && voiceLang == VOICE_AR -> voiceRetryEn = true
            else -> { }
        }
    }
    fun listen(lang: String) {
        voiceLang = lang
        keyboard?.hide()
        runCatching { voice.launch(voiceIntent(lang)) }
    }
    LaunchedEffect(voiceRetryEn) {
        if (voiceRetryEn) {
            voiceRetryEn = false
            listen(VOICE_EN)
        }
    }

    val r = result
    val shown = remember(r, showAll) {
        when {
            r == null -> emptyList()
            showAll || r.mine.isEmpty() -> r.all
            else -> r.mine
        }.distinctBy { it.key }
    }
    // what he has seen stays in its place while the sites and the add-ons go on answering
    val listKey = submitted + "\n" + src + "\n" + siteId + "\n" + showAll + "\n" + siteRetry + "\n" + dropped
    val among = rememberAmong(listKey, start = mem.restoreKey?.startsWith("e:") == true)
    val found = remember(libHits, manual.hits, siteHits, src, siteDef, ask) {
        val l = when {
            src == "library" -> libHits
            src == "addons" -> emptyList()
            siteDef != null -> manual.hits
            else -> siteHits.orEmpty()
        }
        // lazy grids crash on a repeated key
        (ask?.takeIf { src != "library" }?.let { l.filter(it::fits) } ?: l).distinctBy { it.id }
    }
    val heldHits = rememberHeld(found, listKey, among, mem)
    val heldItems = rememberSteady(shown, listKey, among, mem, { it.key }).orEmpty()
    val status = when {
        submitted.isBlank() -> "اكتب اسم، أو وصف مثل «شقراء أطول من نص ساعة ما شفتها»، واضغط «ابحث»"
        ask != null && src != "library" && look.isBlank() -> "الوصف أدوّره في مكتبتك. في الإضافات والمواقع لازم اسم"
        src == "library" -> if (libHits.isEmpty()) "ما لقيت شي في مكتبتك" else "${libHits.size} من مكتبتك"
        src == "sites" && siteDef != null -> when {
            manual.hits.isEmpty() && manual.busy -> "أدوّر في ${siteDef.name}…"
            manual.hits.isEmpty() && manual.note.isNotEmpty() -> manual.note
            manual.hits.isEmpty() -> "ما لقيت شي في ${siteDef.name}"
            else -> "${manual.hits.size} من ${siteDef.name}" + if (manual.busy) "، أجيب المزيد…" else ""
        }
        src == "sites" && enabled.isEmpty() -> "كل المواقع مقفّلة. تفتحها من المشاهدة، «من المواقع»، «إدارة المواقع»"
        src == "sites" -> when (val sh = siteHits) { null -> "أدوّر في المواقع…"; else -> if (sh.isEmpty()) "ما لقيت شي. لازم اسم ممثلة من مكتبتك، أو اختر موقع وابحث فيه بحرية" else "${sh.size} من المواقع" }
        !hasAddons -> "أضف إضافاتك من جوالك وزامن"
        searching -> "أدوّر في كل إضافاتك…"
        r == null -> ""
        r.all.isEmpty() -> "ما فيه نتائج لـ«$submitted»"
        r.mine.isEmpty() -> "ما لقيت ممثلاتك فيها، فهذي كل النتائج"
        else -> "${shown.size} نتيجة"
    }

    Column(
        Modifier
            .fillMaxSize()
            .padding(top = 27.dp)
            .onPreviewKeyEvent { ev ->
                // the remote's search / voice key starts listening here
                val code = ev.nativeKeyEvent.keyCode
                if (canVoice && ev.type == KeyEventType.KeyDown &&
                    (code == AndroidKeyEvent.KEYCODE_SEARCH || code == AndroidKeyEvent.KEYCODE_VOICE_ASSIST)
                ) { listen(VOICE_AR); true } else false
            },
    ) {
        Row(Modifier.padding(horizontal = Dims.padH), verticalAlignment = Alignment.CenterVertically) {
            SearchField(
                value = text,
                onChange = { text = it },
                onSearch = { submit() },
                modifier = Modifier.weight(1f).focusRequester(fieldFocus),
            )
            Spacer(Modifier.width(14.dp))
            FavButton("ابحث", { submit() }, Modifier.focusKey(mem, "go"), icon = Icons.Filled.Search, primary = true)
            if (canVoice) {
                Spacer(Modifier.width(10.dp))
                FavButton("تكلّم", { listen(VOICE_AR) }, Modifier.focusKey(mem, "mic"), icon = Icons.Filled.Mic)
                Spacer(Modifier.width(10.dp))
                FavButton("English", { listen(VOICE_EN) }, Modifier.focusKey(mem, "micEn"), icon = Icons.Filled.KeyboardVoice)
            }
        }
        Spacer(Modifier.height(12.dp))
        Row(Modifier.padding(start = Dims.start - 13.dp, end = Dims.padH), verticalAlignment = Alignment.CenterVertically) {
            if (submitted.isNotBlank()) {
                FavChip("الإضافات", selected = src == "addons", onClick = { src = "addons" }, modifier = Modifier.focusKey(mem, "src:addons"), tab = true, secondary = r?.all?.size?.toString())
                FavChip("المكتبة", selected = src == "library", onClick = { src = "library" }, modifier = Modifier.focusKey(mem, "src:library"), tab = true, secondary = libHits.size.toString())
                FavChip("المواقع", selected = src == "sites", onClick = { src = "sites" }, modifier = Modifier.focusKey(mem, "src:sites"), tab = true, secondary = if (siteDef != null) manual.hits.size.toString() else siteHits?.size?.toString() ?: "…")
            }
            if (src == "addons" && r != null && r.mine.isNotEmpty() && r.all.size > r.mine.size) {
                Spacer(Modifier.width(28.dp))
                FavChip("ممثلاتي", selected = !showAll, onClick = { showAll = false }, modifier = Modifier.focusKey(mem, "tab:mine"), secondary = "${r.mine.size}", dense = true)
                FavChip("كل النتائج", selected = showAll, onClick = { showAll = true }, modifier = Modifier.focusKey(mem, "tab:all"), secondary = "${r.all.size}", dense = true)
            }
        }
        ask?.let { a -> com.favlib.tv.ui.AskChips(a) { k -> dropped += k + "\n" } }
        if (src == "sites" && look.isNotBlank()) {
            // the site picker: «كل المواقع» or one site to search freely; each chip shows its state on this search
            LazyRow(
                contentPadding = PaddingValues(start = Dims.words, end = Dims.padH, top = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                item(key = "site:all") {
                    FavChip("كل المواقع", selected = siteDef == null, onClick = { siteId = "" }, modifier = Modifier.focusKey(mem, "pick:all"), dense = true)
                }
                if (hadFail) item(key = "site:retry") {
                    FavChip("أعد المحاولة", selected = false, onClick = { if (siteDef != null) manual.retry() else siteRetry += 1 },
                        modifier = Modifier.focusKey(mem, "pick:retry"), icon = Icons.Filled.Refresh, dense = true)
                }
                items(siteOrder, key = { "site:" + it.id }) { d ->
                    FavChip(d.name, selected = d.id == siteId, onClick = { siteId = d.id }, modifier = Modifier.focusKey(mem, "pick:" + d.id),
                        secondary = siteState(d.id).ifEmpty { null }, dense = true)
                }
            }
        }
        if (status.isNotEmpty()) {
            Text(status, style = FavType.meta, color = Fav.muted, maxLines = 1,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = Dims.padH, end = Dims.padH, top = 8.dp))
        }
        val emptyNow = submitted.isNotBlank() && (look.isNotBlank() || src == "library") && when {
            src == "library" -> libHits.isEmpty()
            src == "sites" && siteDef != null -> manual.hits.isEmpty() && !manual.busy
            src == "sites" -> siteHits?.isEmpty() == true
            else -> hasAddons && !searching && r != null && r.all.isEmpty()
        }
        if (emptyNow) {
            Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                val d = siteDef
                if (src == "sites" && d != null && !manual.refused) {
                    // the site's own search page, in the web player (same text the free search used)
                    EmptyState(
                        Icons.Filled.Language, "ما لقيت شي في ${d.name}", "جرّب بحث الموقع نفسه، تتصفّح وتختار بنفسك.",
                        actionLabel = "افتح بحث الموقع",
                        onAction = { nav.web(d.browseUrl(com.favlib.tv.watch.manualSiteText(look)), d.name) },
                        modifier = Modifier.focusKey(mem, "openSite"),
                    )
                } else EmptyState(Icons.Filled.Search, "ما فيه نتائج لـ«$submitted»", when (src) {
                    "sites" -> "اختر موقع من فوق وابحث فيه بحرية."
                    "library" -> if (ask != null) "شيل واحد من اللي فهمته فوق، أو قلها بطريقة ثانية. لون الشعر والعيون ينعرف من الوسوم." else "جرّب «الإضافات» أو «المواقع»."
                    else -> "جرّب اسم ثاني أو «المكتبة» و«المواقع»."
                })
            }
        } else if (when { src == "library" -> libHits.isEmpty(); src != "addons" && siteDef != null -> manual.hits.isEmpty(); src != "addons" -> siteHits.isNullOrEmpty(); else -> shown.isEmpty() }) {
            // nothing yet: an empty grid would forget the scroll place it comes back to
            Spacer(Modifier.weight(1f))
        } else
        LazyVerticalGrid(
            columns = GridCells.Fixed(4),
            modifier = Modifier.fillMaxWidth().weight(1f).among(among),
            contentPadding = Dims.cards(12.dp, 48.dp),
            horizontalArrangement = Arrangement.spacedBy(Dims.gap),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (src != "addons") {
                val oneSite = src == "sites" && siteDef != null
                // lazy grids crash on a repeated key
                items(heldHits, key = { it.id }) { e ->
                    BrowseCard(e, onClick = { smart.play(e) }, onMenu = { smart.menu = e }, busy = smart.busy == e.id, modifier = Modifier.focusKey(mem, "e:" + e.id).follow(stage, httpsRef(e.poster)))
                }
                // stays once there are results (a button that vanished while focused left the remote with nothing)
                if (oneSite && heldHits.isNotEmpty()) {
                    item(key = "more", span = { GridItemSpan(maxLineSpan) }) {
                        Row {
                            FavButton(
                                when {
                                    manual.busy -> "أجيب الصفحة الجاية…"
                                    manual.hasMore -> "المزيد"
                                    else -> "ما فيه أكثر"
                                },
                                { manual.more() },
                                Modifier.focusKey(mem, "more"),
                                icon = Icons.Filled.Search,
                                sub = if (!manual.busy && !manual.hasMore && manual.note.isNotEmpty()) manual.note else null,
                            )
                        }
                    }
                }
            } else items(heldItems, key = { it.key }) { item ->
                WatchCard(
                    item = item,
                    modifier = Modifier.focusKey(mem, item.key).follow(stage, httpsRef(item.poster)),
                    width = null,
                    onClick = { WatchCache.put(item); nav.watchItem(item.key) },
                    seen = isSeen(item, history),
                    progress = history[item.key],
                )
            }
        }
    }
}

/**
 * Free search on one site, one request at a time (the next page only after the last one answered; a new query or site
 * cancels it). The last result set is kept for the session, so coming back from the player does not search again.
 */
private class ManualSiteSearch(private val scope: kotlinx.coroutines.CoroutineScope) {
    var hits by mutableStateOf<List<com.favlib.tv.watch.BrowseEntry>>(emptyList())
        private set
    var hasMore by mutableStateOf(false)
        private set
    var busy by mutableStateOf(false)
        private set
    var note by mutableStateOf("")
        private set
    /** The last request failed (network / blocked / unreadable). */
    var failed by mutableStateOf(false)
        private set
    /** 18+: the text names a performer whose age is not confirmed (no search, no site page either). */
    var refused by mutableStateOf(false)
        private set
    private var page = 0
    private var def: com.favlib.tv.sites.SiteDef? = null
    private var text = ""
    private var lib: com.favlib.tv.data.LibrarySnapshot? = null
    private var matcher: com.favlib.tv.watch.PerformerMatcher? = null
    private var job: kotlinx.coroutines.Job? = null
    private var gen = 0

    private class Saved(val full: Boolean, val version: Long, val key: String, val hits: List<com.favlib.tv.watch.BrowseEntry>, val page: Int, val hasMore: Boolean, val note: String)

    companion object {
        @Volatile private var last: Saved? = null
    }

    fun clear() {
        job?.cancel()
        gen++
        hits = emptyList(); hasMore = false; busy = false; note = ""; page = 0; def = null; failed = false; refused = false
    }

    /** «أعد المحاولة»: the same site and text again, past the saved result. */
    fun retry() {
        val d = def ?: return
        val l = lib ?: return
        val q = text
        clear()
        def = d; text = q; lib = l
        if (q.isNotEmpty()) load(1)
    }

    fun start(d: com.favlib.tv.sites.SiteDef, query: String, library: com.favlib.tv.data.LibrarySnapshot) {
        val t = com.favlib.tv.watch.manualSiteText(query)
        clear()
        if (t.isEmpty()) return
        def = d; text = t; lib = library; matcher = null
        val saved = last
        if (saved != null && saved.full == com.favlib.tv.sites.SourceChoice.full.value &&
            saved.version == com.favlib.tv.ui.sites.siteNamesKey(library.performers).toLong() && saved.key == d.id + "|" + t) {
            hits = saved.hits; page = saved.page; hasMore = saved.hasMore; note = saved.note
            return
        }
        load(1)
    }

    fun more() {
        if (busy || !hasMore || def == null) return
        load(page + 1)
    }

    private fun load(pg: Int) {
        val d = def ?: return
        val library = lib ?: return
        val g = ++gen
        busy = true
        job = scope.launch {
            try {
                val m = matcher ?: withContext(Dispatchers.Default) {
                    com.favlib.tv.watch.PerformerMatcher(library.performers)
                }.also { matcher = it }
                // 18+: no search for a text that names a library performer who is not a confirmed adult
                if (pg == 1 && !withContext(Dispatchers.Default) { com.favlib.tv.watch.manualSiteAllowed(text, library.performers, matcher = m) }) {
                    note = "ما أدوّر: النص فيه اسم ممثلة عمرها مو مؤكد"
                    refused = true
                    return@launch
                }
                // parsing a result page is not light: off the main thread (the shared IO pool, no new threads)
                val got = withContext(Dispatchers.IO) {
                    val named = com.favlib.tv.watch.performersNamedIn(text, library.performers, m).singleOrNull()
                    val queries = named?.let { com.favlib.tv.ui.sites.safeSiteNames(it.name, it.aliases, library.performers) }
                        ?.takeIf { names -> names.any { it.equals(text, ignoreCase = true) } } ?: listOf(text)
                    val found = ArrayList<com.favlib.tv.sites.SiteHit>()
                    val strict = named?.let { com.favlib.tv.ui.sites.SiteFeed.herMatcher(it.name, it.aliases) }
                    val exactPerson = named != null && queries.any { it.equals(named.name, true) }
                    for (query in queries) {
                        if (d.id !in com.favlib.tv.sites.Sites.enabled.value) break
                        if (query != text && !com.favlib.tv.watch.manualSiteAllowed(query, library.performers, matcher = m)) continue
                        try {
                            val rows = com.favlib.tv.sites.Sites.searchLimited(d, query, page = pg)
                            found += if (exactPerson && strict != null) rows.filter { com.favlib.tv.ui.sites.SiteFeed.isHers(strict, it) } else rows
                        }
                        catch (e: CancellationException) { throw e }
                        catch (e: Exception) {
                            if (com.favlib.tv.sites.Sites.shortWhy(e) == "404" && query != queries.last()) continue
                            if (found.isEmpty()) throw e else break
                        }
                    }
                    found
                }
                val today = java.time.LocalDate.now()
                val entries = withContext(Dispatchers.Default) {
                    val valid = got.filter {
                        com.favlib.tv.watch.manualHitPerformers(it.title, it.names + it.weak, library.performers, m, today) != null &&
                            !com.favlib.tv.sites.Match.isExcluded(it.title)
                    }
                    com.favlib.tv.sites.SourceChoice.group(valid).also { com.favlib.tv.sites.SitePlay.note(it) }.asSequence()
                        .filterNot { com.favlib.tv.sites.Match.isExcluded(it.title) }   // house rule: no Japanese content
                        .distinctBy { it.page }
                        .mapNotNull { h ->
                            val who = com.favlib.tv.watch.manualHitPerformers(h.title, h.names, library.performers, m, today) ?: return@mapNotNull null
                            com.favlib.tv.watch.BrowseEntry(
                                id = "site:" + h.page, title = h.title, durSec = h.durSec, performerIds = who,
                                sources = setOf(com.favlib.tv.watch.BrowseSrc.SITE), poster = h.thumb, page = h.page, siteName = h.site.name, siteHit = h, quality = com.favlib.tv.sites.SourceChoice.quality(h),
                            )
                        }.toList()
                }
                if (g != gen) return@launch
                val (all, fresh) = com.favlib.tv.watch.appendPage(hits, entries) { it.id }
                hits = all
                page = pg
                hasMore = fresh && got.isNotEmpty()
                note = ""
                failed = false
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (g != gen) return@launch
                hasMore = false
                failed = true
                note = when (com.favlib.tv.sites.Sites.classify(e)) {
                    com.favlib.tv.sites.SiteState.BLOCKED -> "${d.name} حجب البحث — جرّب VPN التطبيق"
                    com.favlib.tv.sites.SiteState.OFFLINE -> "ما وصلت لـ${d.name} — جرّب VPN التطبيق"
                    com.favlib.tv.sites.SiteState.TIMEOUT -> "${d.name} ما رد في وقته — جرّب مرة ثانية"
                    else -> "${d.name} رد بشي ما فهمته (${com.favlib.tv.sites.Sites.shortWhy(e)})"
                }
            } finally {
                if (g == gen) {
                    busy = false
                    if (!refused && !failed && page > 0) last = Saved(com.favlib.tv.sites.SourceChoice.full.value,
                        com.favlib.tv.ui.sites.siteNamesKey(library.performers).toLong(), d.id + "|" + text, hits, page, hasMore, note)
                }
            }
        }
    }
}

private const val VOICE_AR = "ar-SA"
private const val VOICE_EN = "en-US"

private fun voiceIntent(lang: String): Intent =
    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, lang)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, lang)
        .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        .putExtra(RecognizerIntent.EXTRA_PROMPT, if (lang == VOICE_AR) "قل اسم، أو وصف للي تبغاه" else "Say a name or a title")

/** A speech recognizer activity exists (some TVs have none). Needs the <queries> entry in the manifest. */
@Suppress("DEPRECATION")
private fun hasRecognizer(ctx: Context): Boolean = try {
    ctx.packageManager.queryIntentActivities(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH), 0).isNotEmpty()
} catch (e: Exception) { false }

@Composable
private fun SearchField(value: String, onChange: (String) -> Unit, onSearch: () -> Unit, modifier: Modifier = Modifier) {
    var focused by remember { mutableStateOf(false) }
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    BasicTextField(
        value = value,
        onValueChange = onChange,
        singleLine = true,
        textStyle = TextStyle(color = Fav.text, fontSize = 22.sp, fontFamily = Fav.plex),
        cursorBrush = SolidColor(Fav.gold),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { onSearch() }),
        // the phone's remote is no real one to Android: a text field keeps its ▲ ▼ for the cursor
        modifier = modifier
            .onPreviewKeyEvent { ev ->
                val to = when (ev.nativeKeyEvent.keyCode) {
                    AndroidKeyEvent.KEYCODE_DPAD_DOWN -> androidx.compose.ui.focus.FocusDirection.Down
                    AndroidKeyEvent.KEYCODE_DPAD_UP -> androidx.compose.ui.focus.FocusDirection.Up
                    else -> null
                }
                to != null && ev.type == KeyEventType.KeyDown && focus.moveFocus(to)
            }
            .onFocusChanged { focused = it.isFocused }
            .field(focused),
        decorationBox = { inner ->
            Box {
                if (value.isEmpty()) Text("اكتب اسم ممثلة أو عمل…", style = MaterialTheme.typography.titleMedium, color = Fav.muted)
                inner()
            }
        },
    )
}

/** Library works whose title, studio or performer names contain every word of [q] (adults only), newest first. */
private fun searchLibrary(lib: com.favlib.tv.data.LibrarySnapshot, q: String): List<com.favlib.tv.watch.BrowseEntry> {
    val words = com.favlib.tv.watch.normTitle(q).split(' ').filter { it.isNotEmpty() }
    if (words.isEmpty()) return emptyList()
    val today = java.time.LocalDate.now()
    val names = lib.performers.associate { it.id to it }
    return lib.works.asSequence()
        .filter { w -> w.who.none { id -> names[id]?.let { com.favlib.tv.watch.isMinorBirth(it.birth, today) } == true } }
        .filter { w ->
            val linked = com.favlib.tv.cloud.Cloud.state.value
            val scoped = if (linked.person in w.who && com.favlib.tv.cloud.sameStudio(w.s,linked.studio)) linked.alias else ""
            val hay = com.favlib.tv.watch.normTitle(w.t + " " + w.s + " " + scoped + " " + w.who.mapNotNull { names[it]?.name }.joinToString(" "))
            words.all { it in hay }
        }
        .sortedByDescending { it.date }
        .take(com.favlib.tv.watch.Browse.CAP)
        .map(::libraryEntry).toList()
}

private fun libraryEntry(w: com.favlib.tv.data.Work) = com.favlib.tv.watch.BrowseEntry(
    id = "w:" + w.key, title = w.t, date = w.date, durSec = w.minutes * 60, performerIds = w.who, studio = w.s,
    tags = w.tg, rating = w.r.toDouble(), seen = w.seen, queued = w.q, sources = setOf(com.favlib.tv.watch.BrowseSrc.LIBRARY),
    poster = w.p, workKey = w.key,
)

/**
 * The video sites for a search. Only when the text names a performer of the library (whole words, see
 * [com.favlib.tv.watch.performersNamedIn]) and every named one is a confirmed adult (a blocked or unknown birth date,
 * or no named performer, means no site search at all). Each result carries only the named performers it is about;
 * results whose cast names none of them are left out.
 */
private suspend fun searchSites(lib: com.favlib.tv.data.LibrarySnapshot, q: String,
    publish: (List<com.favlib.tv.watch.BrowseEntry>) -> Unit) {
    val today = java.time.LocalDate.now()
    val named = withContext(Dispatchers.Default) { com.favlib.tv.watch.performersNamedIn(q, lib.performers) }
    // same gate as every site search: a named performer of the library, all confirmed adults
    if (named.isEmpty() || named.any { com.favlib.tv.watch.isMinorBirth(it.birth, today) }) return publish(emptyList())
    val nq = com.favlib.tv.watch.normTitle(com.favlib.tv.watch.watchFold(q))
    val person = named.singleOrNull()
    val onlyName = person != null && com.favlib.tv.ui.sites.siteNames(person.name, person.aliases).any {
        com.favlib.tv.watch.normTitle(com.favlib.tv.watch.watchFold(it)) == nq
    }
    val m = withContext(Dispatchers.Default) { com.favlib.tv.watch.PerformerMatcher(lib.performers, strictAliases = true) }
    val blocked = withContext(Dispatchers.Default) { lib.performers.filter { com.favlib.tv.watch.isMinorBirth(it.birth, today) }.map { it.id }.toSet() }
    suspend fun entries(hits: List<com.favlib.tv.sites.SiteHit>) = withContext(Dispatchers.Default) {
        hits.asSequence()
            .distinctBy { it.page }
            .mapNotNull { h ->
                if (!h.sure || h.page in com.favlib.tv.sites.SiteMarks.state.value.hidden || m.matchSite(h.title, h.names + h.weak).any { it in blocked }) return@mapNotNull null
                // her own search already proved every result; a page's cast list may name her differently than the title
                val who = if (onlyName && person != null) listOf(person.id) else m.matchSite(h.title, h.names).filter { id -> named.any { it.id == id } }
                if (who.isEmpty()) return@mapNotNull null
                com.favlib.tv.watch.BrowseEntry(
                    id = "site:" + h.page, title = h.title, durSec = h.durSec, performerIds = who,
                    sources = setOf(com.favlib.tv.watch.BrowseSrc.SITE), match = h.score, poster = h.thumb, page = h.page,
                    siteName = h.site.name, siteHit = h, quality = com.favlib.tv.sites.SourceChoice.quality(h),
                )
            }
            .take(120)
            .toList()
    }
    if (onlyName && person != null) {
        com.favlib.tv.ui.sites.SiteFeed.stream(person.name, wide = true, limit = Int.MAX_VALUE, aliases = person.aliases, first = true)
            .collect { publish(entries(it)) }
        com.favlib.tv.ui.sites.SiteFeed.stream(person.name, wide = true, limit = Int.MAX_VALUE, aliases = person.aliases)
            .collect { publish(entries(it)) }
    } else {
        // results show as each site answers (the whole search can take a minute on 2 slots), the final list last
        val partial = kotlinx.coroutines.flow.MutableStateFlow<List<com.favlib.tv.sites.SiteHit>?>(null)
        val hits = kotlinx.coroutines.coroutineScope {
            val shower = launch {
                partial.collect { l -> if (l != null) { publish(entries(l)); kotlinx.coroutines.delay(800) } }
            }
            try {
                quietly {
                    com.favlib.tv.sites.Sites.searchAll(com.favlib.tv.sites.SiteQuery(title = q, performers = named.map { it.name }),
                        onPartial = { partial.value = it })
                }.orEmpty()
            } finally { shower.cancel() }
        }
        publish(entries(hits.ifEmpty { partial.value.orEmpty() }))
    }
}
