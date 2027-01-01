package com.favlib.tv.ui.watch

import android.os.SystemClock
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.filled.HighQuality
import androidx.compose.material.icons.filled.NotInterested
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.data.Graph
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.player.Blackout
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.ui.menus.MenuLine
import com.favlib.tv.ui.menus.MenuPanel
import com.favlib.tv.ui.menus.MenuRow
import com.favlib.tv.watch.AskBudget
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.Ignored
import com.favlib.tv.watch.QuickExit
import com.favlib.tv.watch.SessionPlan
import com.favlib.tv.watch.StaleRules
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import java.io.File

/**
 * The questions the app asks by itself: «ليش طلعت؟» after a video closed at its start, and «واقفة من زمان». Every such question takes its leave
 * from [take] first: one in a visit, three in a day, whatever they ask. The rules are in watch/WatchPlus.kt; App/WatchPlus.swift is the phone's.
 */
object Asks {
    @Serializable
    internal data class State(val budget: AskBudget = AskBudget(), val exits: QuickExit = QuickExit(), val staleAt: Long = 0)

    /** [bad]: takes what it played from down in the order. */
    class Exit(val item: WatchItem, val bad: () -> Unit)
    private class Open(val exit: Exit, val since: Long, var pos: Double, var len: Double)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var file: JsonFile<State>? = null
    @Volatile private var state = State()
    private var visit = System.currentTimeMillis()
    private var left = 0L
    private var open: Open? = null
    /** Closed early, waiting for a quiet moment on a page. */
    internal var waiting by mutableStateOf<Exit?>(null)
    internal var asking by mutableStateOf<Exit?>(null)
    /** «واقفة من زمان» as offered in this visit; null = not offered. */
    private var stale: Set<String>? = null

    fun init(dir: File) {
        if (file != null) return
        val f = JsonFile(File(dir, "asks.json"), State.serializer())
        file = f
        f.read()?.let { state = it }
    }
    private fun save(s: State) { state = s; scope.launch { file?.keep { state } } }

    fun background() { left = SystemClock.elapsedRealtime() }
    fun foreground() { if (left > 0 && SystemClock.elapsedRealtime() - left > 300_000) { visit = System.currentTimeMillis(); stale = null }; left = 0 }

    /** true = ask now; it is counted. */
    @Synchronized fun take(): Boolean {
        if (DemoLaunch.active) return true
        save(state.copy(budget = state.budget.take(System.currentTimeMillis(), visit) ?: return false))
        return true
    }

    // ── closed at its start ──

    /** From the players, every second it really plays. */
    fun tick(item: WatchItem, pos: Double, len: Double, bad: () -> Unit) {
        waiting = null
        val o = open?.takeIf { it.exit.item.key == item.key } ?: Open(Exit(item, bad), SystemClock.elapsedRealtime(), pos, len).also { open = it }
        o.pos = pos; o.len = len
    }
    /** The player went away. */
    fun closed() {
        val o = open ?: return
        open = null
        val sec = (SystemClock.elapsedRealtime() - o.since) / 1000.0
        if (QuickExit.left(sec, o.pos, o.len) && state.exits.may(o.exit.item.key)) waiting = o.exit
    }
    internal fun show(x: Exit) {
        waiting = null
        save(state.copy(exits = state.exits.ask(x.item.key, System.currentTimeMillis())))
        asking = x
    }
    internal fun done(ignored: Boolean) {
        save(state.copy(exits = if (ignored) state.exits.dismissed() else state.exits.answered()))
        asking = null
    }

    // ── in the middle for three weeks ──

    /** Keys to show now, the oldest first: offered once a week, then the same ones for the rest of the visit. */
    fun staleOf(history: Map<String, WatchProgress>): List<String> {
        val now = System.currentTimeMillis()
        val l = StaleRules.stale(history.values.map { StaleRules.Item(it.item.key, it.pos, it.len, it.done, (it.updated * 1000).toLong()) }, now)
        val had = stale
        if (had != null) return l.filter { it in had }
        if (l.isEmpty() || !StaleRules.due(if (DemoLaunch.active) 0 else state.staleAt, now) || !take()) return emptyList()
        save(state.copy(staleAt = now))
        stale = l.toSet()
        return l
    }
}

/** Beside the pages, never beside a player: asks once nobody has pressed anything for a moment. */
@Composable
fun QuickExitHost(quiet: Boolean) {
    val w = Asks.waiting
    if (w != null) LaunchedEffect(w, quiet) {
        for (n in 0 until 40) {
            delay(500)
            if (Cloud.playback.value || Blackout.on) { Asks.waiting = null; return@LaunchedEffect }
            if (!quiet || SystemClock.elapsedRealtime() - Blackout.lastKey < 1_500) continue
            if (Asks.take()) Asks.show(w) else Asks.waiting = null
            return@LaunchedEffect
        }
        Asks.waiting = null
    }
    Asks.asking?.let { QuickExitMenu(it) }
}

@Composable
private fun QuickExitMenu(x: Asks.Exit) {
    val ctx = LocalContext.current
    fun say(t: String) = android.widget.Toast.makeText(ctx.applicationContext, t, android.widget.Toast.LENGTH_SHORT).show()
    if (!DemoLaunch.active) LaunchedEffect(x) { delay(15_000); Asks.done(ignored = true) }
    MenuPanel("ليش طلعت منه؟", { Asks.done(ignored = true) }, note = x.item.title) { first ->
        MenuRow(QuickExit.Answer.QUALITY.title, Icons.Filled.HighQuality, Modifier.focusRequester(first), sub = "أنزّل هالمصدر في الترتيب") {
            Asks.done(false)
            x.bad()
            say("نزّلته في ترتيب مصادرك")
        }
        MenuRow(QuickExit.Answer.TASTE.title, Icons.Filled.NotInterested, sub = "ما أقترحه لك") {
            Asks.done(false)
            Graph.watch.removeProgress(x.item.key)
            SiteMarks.ignore(Ignored.workKey(x.item.workKey ?: x.item.key), true, x.item.title)
            say("ما عاد يطلع لك في الاقتراحات")
        }
        MenuRow(QuickExit.Answer.LATER.title, Icons.Filled.BookmarkAdd, sub = "أحطه في «للمشاهدة»") {
            Asks.done(false)
            val page = SitePlay.pageOf(x.item.key)
            if (page != null) SitePlay.hit(page)?.takeIf { !SiteMarks.isSaved(page) }?.let { SiteMarks.toggleSaved(it, SitePlay.who(page)) }
            else if (Graph.watch.queue.value.items.none { it.key == x.item.key }) Graph.watch.toggleQueue(x.item)
            say("تلقاه في «للمشاهدة»")
        }
    }
}

/** OK on a card of «واقفة من زمان». */
@Composable
internal fun StaleMenu(e: BrowseEntry, all: List<String>, resume: () -> Unit, restart: () -> Unit, close: () -> Unit) {
    val key = e.itemKey ?: return
    MenuPanel(e.title, close, note = e.why) { first ->
        MenuRow("كمّله", Icons.Filled.PlayArrow, Modifier.focusRequester(first), primary = true) { close(); resume() }
        MenuRow("من البداية", Icons.Filled.Replay) { close(); restart() }
        MenuLine()
        MenuRow("شيله من «كمّل»", Icons.Filled.Clear) { close(); Graph.watch.removeProgress(key) }
        if (all.size > 1) MenuRow("شيلها كلها", Icons.Filled.DeleteSweep, value = all.size.toString(), danger = true) { close(); all.forEach { Graph.watch.removeProgress(it) } }
    }
}

/** «على قد وقتك»: the time, then what fits it. [pool] is built when the panel opens. */
@Composable
internal fun SessionPanel(pool: suspend () -> List<Pair<BrowseEntry, SessionPlan.Item>>, play: (List<BrowseEntry>, Int) -> Unit, close: () -> Unit) {
    var minutes by remember { mutableIntStateOf(0) }
    val all by produceState<List<Pair<BrowseEntry, SessionPlan.Item>>?>(null) { value = withContext(Dispatchers.Default) { pool() } }
    var before by remember { mutableStateOf(emptySet<String>()) }
    var line by remember { mutableStateOf<List<BrowseEntry>?>(null) }
    fun build(again: Boolean) {
        val l = all ?: return
        if (again) before = before + line.orEmpty().map { it.id }
        val ids = SessionPlan.build(l.map { it.second }, minutes, before)
        if (again && ids.any { it in before }) before = emptySet()
        val by = l.associate { it.first.id to it.first }
        line = ids.mapNotNull { by[it] }
    }
    if (minutes == 0) {
        MenuPanel("على قد وقتك", close, note = "أختار لك أعمال تخلص قريب من الوقت") { first ->
            SessionPlan.CHOICES.forEachIndexed { i, m -> MenuRow("$m دقيقة", Icons.Filled.Schedule, if (i == 0) Modifier.focusRequester(first) else Modifier) { minutes = m; before = emptySet(); line = null } }
        }
        return
    }
    LaunchedEffect(all, minutes) { if (all != null && line == null) build(false) }
    val l = line
    val sum = l.orEmpty().sumOf { (it.durSec + 30) / 60 }
    val note = when { l == null -> "أختار لك…"; l.isEmpty() -> "ما لقيت أعمال ما شفتها ومدتها معروفة تكفي"; sum < minutes * 2 / 3 -> "ما لقيت شي يكمّل الوقت: $sum دقيقة"; else -> "$sum دقيقة، تشتغل ورا بعض" }
    MenuPanel("جلسة $minutes دقيقة", { minutes = 0 }, note = note, again = l == null) { first ->
        if (l.isNullOrEmpty()) MenuRow("وقت ثاني", Icons.Filled.Schedule, Modifier.focusRequester(first)) { minutes = 0 }
        else {
            MenuRow("شغّلها", Icons.Filled.PlayArrow, Modifier.focusRequester(first), primary = true) { close(); play(l, minutes) }
            MenuRow("غيّرها", Icons.Filled.Shuffle) { build(true) }
            MenuLine()
            for (e in l) MenuRow(e.title, Icons.Filled.Clear, value = "${(e.durSec + 30) / 60} د") { line = l - e }
        }
    }
}
