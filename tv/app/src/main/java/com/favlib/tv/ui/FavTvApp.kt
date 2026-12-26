@file:OptIn(ExperimentalTvMaterial3Api::class, ExperimentalComposeUiApi::class, ExperimentalFoundationApi::class)

package com.favlib.tv.ui

import androidx.compose.ui.draw.drawBehind
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay
import androidx.compose.ui.platform.LocalWindowInfo
import android.net.Uri
import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.requiredHeight
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Explore
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Slideshow
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material.icons.automirrored.outlined.Article as ArticleOutlined
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Slideshow
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.R
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.data.RemoteBus
import com.favlib.tv.data.RemotePlay
import com.favlib.tv.ui.clips.ClipsScreen
import com.favlib.tv.watch.WatchApi
import com.favlib.tv.watch.WatchCache
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.data.Graph
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.player.PlayerScreen
import com.favlib.tv.ui.components.PageScroll
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.LocalPhotoEpoch
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.lock.LockScreen
import com.favlib.tv.ui.lock.PinStore
import com.favlib.tv.ui.screens.DiscoverScreen
import com.favlib.tv.ui.screens.HomeScreen
import com.favlib.tv.ui.screens.LibraryScreen
import com.favlib.tv.ui.screens.NewsScreen
import com.favlib.tv.ui.screens.PerformerScreen
import com.favlib.tv.ui.screens.SettingsScreen
import com.favlib.tv.ui.screens.StatsScreen
import com.favlib.tv.ui.screens.WelcomeScreen
import com.favlib.tv.ui.screens.WorkScreen
import com.favlib.tv.ui.screens.WorksScreen
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.WatchItemScreen
import com.favlib.tv.ui.watch.WatchSearchScreen
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.Json

/** Routes. Top-level ones show the side rail; details and the player are full screen. */
object Routes {
    const val HOME = "home"
    const val LIBRARY = "library"
    const val WORKS = "works"
    const val WATCH = "watch"
    const val DISCOVER = "discover"
    const val NEWS = "news"
    const val STATS = "stats"
    const val SETTINGS = "settings"
    /** Full-screen clips player (no rail): "clips" or "clips?start=<clip id>". */
    const val CLIPS = "clips"
    const val PLAYER = "player"
    val top = setOf(HOME, LIBRARY, WORKS, WATCH, DISCOVER, NEWS, STATS, SETTINGS)

    /** "works?tab={tab}" -> "works", "performer/{id}" -> "performer" */
    fun base(route: String?): String = (route ?: HOME).substringBefore('?').substringBefore('/')
}

/** Works screen tabs (shared with the home shelves' «الكل»). */
object WorksTab { const val NEW = 0; const val QUEUE = 1; const val UPCOMING = 2; const val SEEN = 3; const val TOP = 4 }

/** Library filters. */
object LibFilter { const val ALL = 0; const val FAV = 1; const val TOP = 2; const val AZ = 3 }

private val navJson = Json { ignoreUnknownKeys = true; encodeDefaults = true }

/** AppNav on top of navigation-compose, plus a few UI-only shortcuts (tab / filter preselection). */
class FavNav(private val nc: NavHostController) : AppNav {
    private fun top(route: String, restore: Boolean = true) {
        nc.navigate(route) {
            popUpTo(nc.graph.findStartDestination().id) { saveState = true }
            launchSingleTop = true
            restoreState = restore
        }
    }

    private fun enc(s: String) = Uri.encode(s.ifEmpty { " " })

    /**
     * Pops only a settled screen: a second Back during the fade (entry not RESUMED yet) is ignored,
     * so a quick double press never pops two screens. The last entry is never popped (empty NavHost);
     * Home is shown instead.
     */
    override fun back() {
        if (nc.currentBackStackEntry?.lifecycle?.currentState != Lifecycle.State.RESUMED) return
        if (nc.previousBackStackEntry == null) home() else nc.popBackStack()
    }
    override fun home() = top(Routes.HOME)
    override fun library() = top(Routes.LIBRARY)
    override fun works() = top(Routes.WORKS)
    override fun watchHome() = top(Routes.WATCH)
    override fun discover() = top(Routes.DISCOVER)
    override fun news() = top(Routes.NEWS)
    override fun stats() = top(Routes.STATS)
    override fun settings() = top(Routes.SETTINGS)
    override fun performer(id: String) = nc.navigate("performer/${enc(id)}")
    override fun work(key: String) = nc.navigate("work/${enc(key)}")
    override fun watchItem(itemKey: String) {
        val page = com.favlib.tv.sites.SitePlay.pageOf(itemKey)   // a site play from «كمّل المشاهدة»
        if (page != null) web(page, siteTitle(itemKey)) else nc.navigate("watchItem/${enc(itemKey)}")
    }
    private fun siteTitle(key: String) = runCatching { com.favlib.tv.data.Graph.watch.history.value[key]?.item?.title }.getOrNull().orEmpty()
    override fun watchSearch(query: String) = nc.navigate("watchSearch/${enc(query)}")
    override fun sites(q: com.favlib.tv.sites.SiteQuery) =
        nc.navigate("sites/${Uri.encode(navJson.encodeToString(com.favlib.tv.sites.SiteQuery.serializer(), q))}")
    override fun vpn() = nc.navigate("vpn")
    override fun similar(key: String) = nc.navigate("similar/${enc(key)}")
    /** «لمحات» is a part of «المقاطع»: its page with that part chosen. */
    override fun glimpses() = nc.navigate("glimpses") { launchSingleTop = true }
    override fun follows() = nc.navigate("follows") { launchSingleTop = true }
    /** «الأداء والأعطال» (from Settings). */
    fun diagnostics() = nc.navigate("diag")
    /** «صحة المواقع». */
    fun siteHealth() = nc.navigate("siteHealth") { launchSingleTop = true }
    /** «قوائمي», and one list. */
    fun lists() = nc.navigate("lists") { launchSingleTop = true }
    fun list(id: String) = nc.navigate("list/${enc(id)}")
    fun channel(kind: String, ref: String) = nc.navigate("channel/$kind/${enc(ref)}") { launchSingleTop = true }
    fun moments() = nc.navigate("moments") { launchSingleTop = true }
    /** «محفوظاتي» at one of its tabs, "" = the first. */
    fun saved(tab: String) = nc.navigate("saved?tab=$tab") { launchSingleTop = true }
    fun herLine(id: String) = nc.navigate("line/${enc(id)}") { launchSingleTop = true }
    fun fx() = nc.navigate("fx") { launchSingleTop = true }
    fun rateOld() = nc.navigate("rateold") { launchSingleTop = true }
    fun games(which: String) = nc.navigate("games/${enc(which)}") { launchSingleTop = true }
    /** The channel's next video in place of the one that is open; from where he left it, without a question. */
    internal fun channelPlay(v: com.favlib.tv.player.ChannelVideo) {
        popPlayer()
        com.favlib.tv.player.QueueRun.off()
        if (v.hit != null) { nc.navigate("web/${enc(v.id)}/${enc(v.title)}"); return }
        val h = Graph.watch.history.value[v.id]
        play(PlayRequest(v.id, startAt = if (h != null && !h.done && h.len > 0 && h.pos > 60 && h.pos / h.len < 0.9) h.pos else 0.0))
    }
    /** A page sent from the phone: he asked for it, so a site that is off in the search here still opens. */
    fun webAsked(url: String, title: String) { com.favlib.tv.player.QueueRun.off(); nc.navigate("web/${enc(url)}/${enc(title)}") }
    /** The next video, whatever kind it is, in place of the one that is open. [after]: what plays now ("" = he starts it from a page). */
    fun upNext(n: com.favlib.tv.data.WatchItem, after: String, queued: Boolean) {
        com.favlib.tv.player.QueueRun.go(n, after, queued)
        popPlayer()
        nc.navigate("upnext")
    }
    internal fun playFound(f: com.favlib.tv.ui.watch.SmartPlay.Found) {
        val route = if (f.page != null) "web/${enc(f.page)}/${enc(f.title)}" else "player/${Uri.encode(navJson.encodeToString(PlayRequest.serializer(), f.req ?: return))}"
        nc.navigate(route) { popUpTo("upnext") { inclusive = true } }
    }
    fun queue() = nc.navigate("queue") { launchSingleTop = true }
    /** A performer's photos full screen. */
    fun album(id: String, at: Int) = nc.navigate("album/${enc(id)}/$at")
    override fun web(url: String, title: String) {
        val sites = com.favlib.tv.sites.Sites
        val def = sites.byHost(android.net.Uri.parse(url).host.orEmpty())
        if (def != null && def.id !in sites.enabled.value) {
            android.widget.Toast.makeText(nc.context, "الموقع مقفّل من إدارة المواقع", android.widget.Toast.LENGTH_SHORT).show()
            return
        }
        com.favlib.tv.player.QueueRun.off()
        nc.navigate("web/${enc(url)}/${enc(title)}")
    }
    override fun play(req: PlayRequest) {
        val page = com.favlib.tv.sites.SitePlay.pageOf(req.itemKey)
        if (page != null) { web(page, siteTitle(req.itemKey)); return }
        com.favlib.tv.player.QueueRun.off()
        nc.navigate("player/${Uri.encode(navJson.encodeToString(PlayRequest.serializer(), req))}")
    }

    /** Opens the clips player (at [start] when given); an open clips screen is replaced. */
    fun openClips(start: String?) {
        val route = if (start.isNullOrEmpty()) Routes.CLIPS else "${Routes.CLIPS}?start=${Uri.encode(start)}"
        if (Routes.base(nc.currentDestination?.route) == Routes.CLIPS) nc.popBackStack()
        nc.navigate(route)
    }

    /**
     * Plays a line of clips over the page he is on (Back returns to it). [replace]: in the place of an open clips screen, for one the
     * phone sends. Every clip passes the gate of the feed there.
     */
    fun openClipLine(l: ClipSession.Strip, replace: Boolean = false) {
        ClipSession.putStrip(l)
        if (replace && inClips()) nc.popBackStack()
        nc.navigate("${Routes.CLIPS}?line=${l.id}")
    }

    /** True when the full-screen work player is open. */
    fun inPlayer(): Boolean = Routes.base(nc.currentDestination?.route) == Routes.PLAYER
    fun inClips(): Boolean = Routes.base(nc.currentDestination?.route) == Routes.CLIPS
    /** Leaves the open player, the site player included (never a second video under the new one). */
    fun popPlayer() { if (inPlayer() || Routes.base(nc.currentDestination?.route) in setOf("web", "upnext")) nc.popBackStack() }

    fun worksTab(tab: Int) = top("${Routes.WORKS}?tab=$tab", restore = false)
    fun libraryFilter(filter: Int) = top("${Routes.LIBRARY}?filter=$filter", restore = false)
    /** Settings at one of its categories ([com.favlib.tv.ui.menus.SetCat]). */
    fun settingsAt(cat: String) = top("${Routes.SETTINGS}?cat=$cat", restore = false)
    /** «الأعمال» of one studio, over the page he is on: Back returns to it. */
    fun studioWorks(name: String) = nc.navigate("${Routes.WORKS}?studio=${enc(name)}")
}

/** Opens a works tab when the nav supports it, else plain works. */
fun AppNav.worksTab(tab: Int) { if (this is FavNav) worksTab(tab) else works() }
fun AppNav.libraryFilter(filter: Int) { if (this is FavNav) libraryFilter(filter) else library() }
fun AppNav.settingsAt(cat: String) { if (this is FavNav) settingsAt(cat) else settings() }
fun AppNav.studioWorks(name: String) { if (this is FavNav) studioWorks(name) else works() }
/** Opens the clips section, optionally at one clip. */
fun AppNav.openClips(start: String? = null) { if (this is FavNav) openClips(start) }
/** [ClipSession.Strip]: a shelf from one clip on, a session, the week's digest, or the phone's clip with the ones after it. */
fun AppNav.openClipLine(l: ClipSession.Strip, replace: Boolean = false) { if (this is FavNav) openClipLine(l, replace) }
/** Opens «الأداء والأعطال». */
fun AppNav.diagnostics() { if (this is FavNav) diagnostics() }
fun AppNav.siteHealth() { if (this is FavNav) siteHealth() }
fun AppNav.lists() { if (this is FavNav) lists() }
fun AppNav.list(id: String) { if (this is FavNav) list(id) }
/** «قناتك»: [kind] and [ref] of [com.favlib.tv.player.Channel]. */
fun AppNav.channel(kind: String = com.favlib.tv.player.Channel.MINE, ref: String = "") { if (this is FavNav) channel(kind, ref) }
/** The next video in place of this one ([com.favlib.tv.player.QueueRun]). */
fun AppNav.upNext(n: com.favlib.tv.data.WatchItem, after: String, queued: Boolean = true) { if (this is FavNav) upNext(n, after, queued) }
internal fun AppNav.playFound(f: com.favlib.tv.ui.watch.SmartPlay.Found) { if (this is FavNav) playFound(f) }
/** «التالي». */
fun AppNav.queue() { if (this is FavNav) queue() }
fun AppNav.saved(tab: String = "") { if (this is FavNav) saved(tab) }
/** «أعمالها بالترتيب». */
fun AppNav.herLine(id: String) { if (this is FavNav) herLine(id) }
fun AppNav.moments() { if (this is FavNav) moments() }
fun AppNav.fx() { if (this is FavNav) fx() }
/** «قيّم القديم». */
fun AppNav.rateOld() { if (this is FavNav) rateOld() }
fun AppNav.games(which: String = "") { if (this is FavNav) games(which) }
internal fun AppNav.channelPlay(v: com.favlib.tv.player.ChannelVideo) { if (this is FavNav) channelPlay(v) }
/** Leaves the open player, then goes elsewhere: never a screen on top of a running video. */
fun AppNav.instead(go: AppNav.() -> Unit) { (this as? FavNav)?.popPlayer(); go() }
fun AppNav.album(id: String, at: Int) { if (this is FavNav) album(id, at) }

/**
 * A play request waiting for the shell: from the phone (RemoteBus.play) or a «Play Next» deep link
 * (MainActivity). Kept while the PIN lock or the pairing screen is up and run once the main shell shows.
 */
object PendingPlay {
    val req = MutableStateFlow<RemotePlay?>(null)

    /** A phone request older than this when the shell gets to it is dropped (nobody is waiting for it). */
    const val MAX_AGE_MS = 120_000L

    /** The last phone request and when it arrived (elapsedRealtime); deep links are not stamped. */
    @Volatile private var fromPhoneAt: Pair<RemotePlay, Long>? = null

    fun fromPhone(r: RemotePlay) {
        fromPhoneAt = r to SystemClock.elapsedRealtime()
        req.value = r
    }

    fun isStale(r: RemotePlay): Boolean {
        val p = fromPhoneAt ?: return false
        return p.first === r && SystemClock.elapsedRealtime() - p.second > MAX_AGE_MS
    }
}

/**
 * Survives recomposition and config changes. Locks again on a new process, when the user leaves the app with Back, and
 * after [LOCK_AFTER_MS] in the background (a short trip to a system screen — VPN or install permission — doesn't lock).
 */
internal object Session {
    const val LOCK_AFTER_MS = 60_000L
    var unlocked = false
    var leftAt = 0L
    /** Bumped to bring the lock up now (the phone's «اقفل»); only with a PIN. */
    val locks = MutableStateFlow(0)
    fun lock() { unlocked = false; RemoteBus.locked.value = true; locks.value++ }
    fun mustLock(leftAt: Long, now: Long): Boolean = leftAt > 0L && now - leftAt >= LOCK_AFTER_MS
}

@Composable
fun FavTvApp() {
    val context = LocalContext.current
    val pin = remember { PinStore(context.applicationContext) }
    var unlocked by remember { mutableStateOf(Session.unlocked || !pin.isSet()) }

    // Photo revision from the data layer: images waiting for a synced file re-resolve when it changes.
    val photoRevision by Graph.photos.revision.collectAsState()

    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val o = androidx.lifecycle.LifecycleEventObserver { _, e ->
            when (e) {
                androidx.lifecycle.Lifecycle.Event.ON_STOP -> {
                    Session.leftAt = SystemClock.elapsedRealtime()
                    if ((owner as? android.app.Activity)?.isFinishing == true) Session.unlocked = false
                }
                androidx.lifecycle.Lifecycle.Event.ON_START -> {
                    if (pin.isSet() && Session.mustLock(Session.leftAt, SystemClock.elapsedRealtime())) { Session.unlocked = false; unlocked = false; RemoteBus.locked.value = true }
                    Session.leftAt = 0L
                }
                else -> {}
            }
        }
        owner.lifecycle.addObserver(o)
        onDispose { owner.lifecycle.removeObserver(o) }
    }

    LaunchedEffect(Unit) { Session.locks.collect { if (it > 0 && !Session.unlocked && pin.isSet()) unlocked = false } }

    // While the PIN lock is up /v1/play answers "locked" (the phone asks to unlock first).
    SideEffect { RemoteBus.locked.value = !unlocked }
    LaunchedEffect(com.favlib.tv.player.Blackout.on) { RemoteBus.touch() }   // the phone's remote shows it
    // «شغّل على التلفزيون» from the phone: kept until the shell runs it (dropped after PendingPlay.MAX_AGE_MS).
    LaunchedEffect(Unit) { RemoteBus.play.collect { PendingPlay.fromPhone(it) } }
    // In-app VPN: reconnect on start when the user turned it on.
    com.favlib.tv.ui.vpn.VpnAutoConnect()

    Box(Modifier.fillMaxSize().background(Fav.bg)) {
        CompositionLocalProvider(LocalPhotoEpoch provides photoRevision, LocalBringIntoViewSpec provides PageScroll) {
            if (!unlocked) {
                SideEffect { com.favlib.tv.diag.Diag.screen = "القفل" }
                LockScreen(pin) { Session.unlocked = true; unlocked = true }
            } else {
                Gate()
            }
        }
        if (unlocked) com.favlib.tv.ui.saver.SaverHost()
        com.favlib.tv.player.BlackoutCover()
    }
}

/** Shows pairing until the TV is paired and has a library (or the user chooses to browse). */
@Composable
private fun Gate() {
    val paired by Graph.pairing.paired.collectAsState()
    val snapState = rememberSnapshot()
    val hasLibrary = snapState.value.performers.isNotEmpty()
    var browseAnyway by rememberSaveable { mutableStateOf(false) }
    if ((paired && hasLibrary) || ((browseAnyway || DemoLaunch.active) && hasLibrary)) {
        MainShell()
    } else {
        SideEffect { com.favlib.tv.diag.Diag.screen = "الربط" }
        WelcomeScreen(hasLibrary = hasLibrary, onBrowse = { browseAnyway = true })
    }
}

/** [icon] in outline, [on] filled for the page he is on. */
private data class RailItem(val route: String, val label: String, val icon: ImageVector, val on: ImageVector)

private val railItems = listOf(
    RailItem(Routes.HOME, "الرئيسية", Icons.Outlined.Home, Icons.Filled.Home),
    RailItem(Routes.LIBRARY, "المكتبة", Icons.Outlined.People, Icons.Filled.People),
    RailItem(Routes.WORKS, "الأعمال", Icons.Outlined.VideoLibrary, Icons.Filled.VideoLibrary),
    RailItem(Routes.DISCOVER, "اكتشف", Icons.Outlined.Explore, Icons.Filled.Explore),
    RailItem(Routes.WATCH, "المشاهدة", Icons.Outlined.PlayCircle, Icons.Filled.PlayCircle),
    RailItem(Routes.CLIPS, "المقاطع", Icons.Outlined.Slideshow, Icons.Filled.Slideshow),
    RailItem(Routes.NEWS, "الأخبار", Icons.AutoMirrored.Outlined.ArticleOutlined, Icons.AutoMirrored.Filled.Article),
    RailItem(Routes.STATS, "الإحصائيات", Icons.Outlined.BarChart, Icons.Filled.BarChart),
    RailItem(Routes.SETTINGS, "الإعدادات", Icons.Outlined.Settings, Icons.Filled.Settings),
).sortedBy { com.favlib.tv.ui.menus.RAIL.indexOf(it.route) }

private val fast = tween<Float>(150)

@Composable
private fun MainShell() {
    val nc = rememberNavController()
    val nav = remember(nc) { FavNav(nc) }
    val entry by nc.currentBackStackEntryAsState()
    val base = Routes.base(entry?.destination?.route)
    val showRail = base in Routes.top
    SideEffect { com.favlib.tv.cloud.Cloud.playback.value = base in setOf(Routes.PLAYER,Routes.CLIPS,"glimpses","web","upnext") }
    // «الأداء والأعطال»: every event keeps the screen it happened on.
    SideEffect { com.favlib.tv.diag.Diag.screen = com.favlib.tv.diag.DiagRules.screenName(base); RemoteHands.route = base }
    // «ريموت الجوال»: go to a section
    LaunchedEffect(nav) {
        RemoteBus.open.collect { r ->
            nav.popPlayer()
            when (r) { "watch" -> nav.watchHome(); "library" -> nav.library(); "search" -> nav.watchSearch(""); else -> nav.home() }
        }
    }
    val railFocus = remember { FocusRequester() }
    var railHasFocus by remember { mutableStateOf(false) }
    var remoteMsg by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    // Safety net: when the focused control disappears (a cleared filter, a card that left its row) Compose keeps no
    // focus at all and swallows the arrow keys. Screens place their own focus; this only acts when none did.
    val contentFocus = remember { FocusRequester() }
    var anyFocus by remember { mutableStateOf(false) }
    val windowFocused = LocalWindowInfo.current.isWindowFocused   // false while a dialog is up
    LaunchedEffect(anyFocus, windowFocused, base) {
        while (!anyFocus && windowFocused && base != "web") {      // the site player's WebView holds focus itself
            delay(1_200)
            contentFocus.tryFocus()                                // the first focusable control; tried again while loading
        }
    }

    Box(Modifier.fillMaxSize().onFocusChanged { anyFocus = it.hasFocus }) {
        com.favlib.tv.ui.components.StageHost()
        NavHost(
            navController = nc,
            startDestination = Routes.HOME,
            modifier = Modifier.fillMaxSize().focusRequester(contentFocus),
            enterTransition = { fadeIn(fast) },
            exitTransition = { fadeOut(fast) },
            popEnterTransition = { fadeIn(fast) },
            popExitTransition = { fadeOut(fast) },
        ) {
            composable(Routes.HOME) {
                BesideRail { HomeScreen(nav) }
                // CI screenshots: jump to the requested screen once.
                LaunchedEffect(Unit) { DemoLaunch.route?.let { r -> DemoLaunch.route = null; runCatching { nc.navigate(r) } } }
            }
            composable(
                "${Routes.LIBRARY}?filter={filter}",
                arguments = listOf(navArgument("filter") { type = NavType.IntType; defaultValue = -1 }),
            ) { e -> BesideRail { LibraryScreen(nav, e.arguments?.getInt("filter") ?: -1) } }
            composable(
                "${Routes.WORKS}?tab={tab}&studio={studio}",
                arguments = listOf(navArgument("tab") { type = NavType.IntType; defaultValue = -1 }, navArgument("studio") { type = NavType.StringType; defaultValue = "" }),
            ) { e -> BesideRail { WorksScreen(nav, e.arguments?.getInt("tab") ?: -1, e.arguments?.getString("studio").orEmpty().trim()) } }
            composable(Routes.WATCH) { BesideRail { com.favlib.tv.ui.watch.WatchBrowseScreen(nav) } }
            composable(
                "${Routes.CLIPS}?start={start}&line={line}",
                arguments = listOf(navArgument("start") { type = NavType.StringType; nullable = true; defaultValue = null }, navArgument("line") { type = NavType.IntType; defaultValue = 0 }),
            ) { e -> ClipsScreen(e.arguments?.getString("start")?.ifEmpty { null }, nav, e.arguments?.getInt("line") ?: 0) }
            composable(Routes.DISCOVER) { BesideRail { DiscoverScreen(nav) } }
            composable(Routes.NEWS) { BesideRail { NewsScreen(nav) } }
            composable(Routes.STATS) { BesideRail { StatsScreen(nav) } }
            composable("${Routes.SETTINGS}?cat={cat}", arguments = listOf(navArgument("cat") { type = NavType.StringType; defaultValue = "" })) { e ->
                BesideRail { SettingsScreen(nav, e.arguments?.getString("cat").orEmpty()) }
            }
            composable("performer/{id}", arguments = listOf(navArgument("id") { type = NavType.StringType })) { e ->
                PerformerScreen(e.arguments?.getString("id").orEmpty(), nav)
            }
            composable("work/{key}", arguments = listOf(navArgument("key") { type = NavType.StringType })) { e ->
                WorkScreen(e.arguments?.getString("key").orEmpty(), nav)
            }
            composable("watchItem/{key}", arguments = listOf(navArgument("key") { type = NavType.StringType })) { e ->
                WatchItemScreen(e.arguments?.getString("key").orEmpty(), nav)
            }
            composable("watchSearch/{q}", arguments = listOf(navArgument("q") { type = NavType.StringType })) { e ->
                WatchSearchScreen(e.arguments?.getString("q").orEmpty().trim(), nav)
            }
            composable("vpn") { com.favlib.tv.ui.vpn.VpnScreen(nav) }
            composable("siteHealth") { com.favlib.tv.ui.sites.SiteHealthScreen(nav) }
            composable("similar/{key}", arguments = listOf(navArgument("key") { type = NavType.StringType })) { e ->
                com.favlib.tv.ui.sites.SimilarScreen(nav, e.arguments?.getString("key").orEmpty())
            }
            composable("glimpses") { ClipsScreen(null, nav, startTab = com.favlib.tv.clips.ClipTab.LOOKS) }
            composable("follows") { com.favlib.tv.ui.sites.FollowsScreen(nav) }
            composable("saved?tab={tab}", arguments = listOf(navArgument("tab") { type = NavType.StringType; defaultValue = "" })) { e ->
                com.favlib.tv.ui.screens.SavedScreen(nav, e.arguments?.getString("tab").orEmpty())
            }
            // the old doors of two of its tabs
            composable("lists") { com.favlib.tv.ui.screens.SavedScreen(nav, "lists") }
            composable("line/{id}", arguments = listOf(navArgument("id") { type = NavType.StringType })) { e ->
                com.favlib.tv.ui.screens.HerLineScreen(e.arguments?.getString("id").orEmpty(), nav)
            }
            composable("list/{id}", arguments = listOf(navArgument("id") { type = NavType.StringType })) { e ->
                com.favlib.tv.ui.screens.ListScreen(e.arguments?.getString("id").orEmpty(), nav)
            }
            composable(
                "album/{id}/{at}",
                arguments = listOf(navArgument("id") { type = NavType.StringType }, navArgument("at") { type = NavType.IntType }),
            ) { e -> com.favlib.tv.ui.screens.AlbumScreen(e.arguments?.getString("id").orEmpty(), e.arguments?.getInt("at") ?: 0, nav) }
            composable("queue") { com.favlib.tv.ui.screens.QueueScreen(nav) }
            composable("upnext") { com.favlib.tv.ui.screens.NextScreen(nav) }
            composable("moments") { com.favlib.tv.ui.screens.SavedScreen(nav, "moments") }
            composable("fx") { com.favlib.tv.ui.screens.FxScreen(nav) }
            composable("rateold") { com.favlib.tv.ui.screens.RateOldScreen(nav) }
            composable("games/{which}", arguments = listOf(navArgument("which") { type = NavType.StringType })) { e ->
                com.favlib.tv.ui.games.GamesScreen(e.arguments?.getString("which").orEmpty().trim(), nav)
            }
            composable("channel/{kind}/{ref}", arguments = listOf(navArgument("kind") { type = NavType.StringType }, navArgument("ref") { type = NavType.StringType })) { e ->
                com.favlib.tv.ui.screens.ChannelScreen(e.arguments?.getString("kind").orEmpty(), e.arguments?.getString("ref").orEmpty().trim(), nav)
            }
            composable("diag") { com.favlib.tv.ui.screens.DiagnosticsScreen(nav) }
            composable("sites/{q}", arguments = listOf(navArgument("q") { type = NavType.StringType })) { e ->
                val raw = e.arguments?.getString("q").orEmpty()
                val q = remember(raw) { runCatching { navJson.decodeFromString(com.favlib.tv.sites.SiteQuery.serializer(), raw) }.getOrNull() }
                if (q != null) com.favlib.tv.ui.sites.SitesScreen(nav, q)
            }
            composable(
                "web/{url}/{title}",
                arguments = listOf(navArgument("url") { type = NavType.StringType }, navArgument("title") { type = NavType.StringType }),
            ) { e ->
                val url = e.arguments?.getString("url").orEmpty().trim()
                if (url.startsWith("https://") || url.startsWith("http://")) {
                    com.favlib.tv.ui.sites.WebPlayerScreen(nav, url, e.arguments?.getString("title").orEmpty().trim())
                }
            }
            composable("player/{req}", arguments = listOf(navArgument("req") { type = NavType.StringType })) { e ->
                val raw = e.arguments?.getString("req").orEmpty()
                // The route keeps its original startAt / streamId. Once used, a rebuilt route (config change,
                // coming back to this entry, process restore) resumes from history instead of seeking back there.
                var used by rememberSaveable { mutableStateOf(false) }
                val req = remember(raw) {
                    runCatching { navJson.decodeFromString(PlayRequest.serializer(), raw) }.getOrNull()
                        ?.let { r -> if (used) r.copy(startAt = -1.0, streamId = null) else r }
                }
                if (req != null) {
                    LaunchedEffect(req) { used = true }
                    PlayerScreen(req, nav)
                }
                else LaunchedEffect(Unit) {
                    // back() ignores unsettled entries: wait for the enter fade to finish.
                    e.lifecycle.currentStateFlow.first { it.isAtLeast(Lifecycle.State.RESUMED) }
                    nav.back()
                }
            }
        }

        if (showRail) {
            // Dim the screen while the rail is open (it overlays, the content does not re-layout).
            if (railHasFocus) Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f)))
            SideRail(
                selected = base,
                expanded = railHasFocus,
                focusRequester = railFocus,
                onFocusChange = { railHasFocus = it },
                onSelect = { route ->
                    when (route) {
                        Routes.HOME -> nav.home()
                        Routes.LIBRARY -> nav.library()
                        Routes.WORKS -> nav.works()
                        Routes.WATCH -> nav.watchHome()
                        Routes.CLIPS -> nav.openClips(null)
                        Routes.DISCOVER -> nav.discover()
                        Routes.NEWS -> nav.news()
                        Routes.STATS -> nav.stats()
                        Routes.SETTINGS -> nav.settings()
                    }
                },
                modifier = Modifier.align(Alignment.CenterStart),
            )
        }

        if (remoteMsg.isNotEmpty()) {
            Text(
                remoteMsg,
                style = MaterialTheme.typography.titleSmall,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 36.dp)
                    .background(Fav.badgeBg, RoundedCornerShape(50))
                    .padding(horizontal = 22.dp, vertical = 10.dp),
            )
        }
    }

    com.favlib.tv.ui.watch.QuickExitHost(quiet = windowFocused && base !in setOf(Routes.PLAYER, Routes.CLIPS, "web", "glimpses", "album"))

    // Requests from the phone / the Android TV home row, run once the shell is up (after the PIN lock).
    val pending by PendingPlay.req.collectAsState()
    LaunchedEffect(pending) {
        val r = pending ?: return@LaunchedEffect
        PendingPlay.req.value = null
        if (PendingPlay.isStale(r)) return@LaunchedEffect
        com.favlib.tv.ui.saver.Saver.hide()
        when (r.kind) {
            "clip" -> {
                val c = r.clip ?: r.workKey?.let { k -> Graph.library.work(k)?.let { w -> ClipFeed.trailers(listOf(w)).firstOrNull() } }
                if (c != null) {
                    // like «item» / «work»: never leave the work player running under the clips
                    nav.popPlayer()
                    // what follows it on the phone follows it here (ui/clips/ClipsScreen.kt takes it)
                    ClipSession.putLine(c, r.line, r.startAt)
                    if (nav.inClips()) ClipSession.jump.value = c
                    else { ClipSession.putExtra(c); nav.openClips(c.id) }
                }
            }
            "item" -> {
                val item = r.item
                if (item != null && item.key.isNotEmpty()) {
                    // Keep a richer cached copy (history / feed) over a bare key from a deep link.
                    if (item.metas.isNotEmpty() || WatchApi.item(item.key) == null) WatchCache.put(item)
                    nav.popPlayer()
                    nav.play(PlayRequest(itemKey = item.key, startAt = r.startAt))
                }
            }
            "site" -> {
                nav.popPlayer()
                val def = com.favlib.tv.sites.Sites.byId(r.site) ?: com.favlib.tv.sites.Sites.byHost(Uri.parse(r.page).host.orEmpty())
                // what the phone knows of it, unless the TV has met the video itself
                if (def != null && com.favlib.tv.sites.SitePlay.hit(r.page) == null)
                    com.favlib.tv.sites.SitePlay.note(listOf(com.favlib.tv.sites.SiteHit(def, r.title, r.page, r.thumb.takeIf { it.startsWith("https://") }.orEmpty())))
                if (r.who.isNotEmpty()) com.favlib.tv.sites.SitePlay.setWho(r.page, r.who)
                if (r.startAt >= 0) com.favlib.tv.player.StartAt.ask(r.page, r.startAt)
                nav.webAsked(r.page, r.title)
            }
            "work" -> {
                val w = r.workKey?.let { Graph.library.work(it) }
                if (w != null) {
                    // Same path as the work page's play button: find a playable result, else open the work.
                    scope.launch {
                        remoteMsg = "أدوّر على رابط لـ«${w.t.ifEmpty { "العمل" }}»…"
                        val found = runCatching { WatchApi.findForWork(w) }.getOrNull()
                        remoteMsg = ""
                        if (found != null) {
                            WatchCache.put(found)
                            nav.popPlayer()
                            nav.play(PlayRequest(itemKey = found.key, startAt = r.startAt))
                        } else {
                            nav.work(w.key)
                        }
                    }
                }
            }
        }
    }

    // Back on Home's content opens the rail; Back again (rail focused) leaves the app.
    // Other top-level screens pop to Home through NavHost's own handler.
    BackHandler(enabled = showRail && base == Routes.HOME && !railHasFocus) { railFocus.tryFocus() }
}

/** A section's own place next to the rail. Per page, not on the host: a page that fades out keeps its place. */
@Composable
private fun BesideRail(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxSize().padding(start = Dims.railW)) {
        CompositionLocalProvider(com.favlib.tv.ui.components.LocalEdge provides com.favlib.tv.ui.theme.Space.rail, content = content)
    }
}

@Composable
private fun SideRail(
    selected: String,
    expanded: Boolean,
    focusRequester: FocusRequester,
    onFocusChange: (Boolean) -> Unit,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val width by animateDpAsState(if (expanded) 248.dp else Dims.railW, tween(160), label = "rail")
    Column(
        modifier
            .fillMaxHeight()
            .width(width)
            .background(if (expanded) Brush.horizontalGradient(railShade(Fav.bg)) else Brush.horizontalGradient(listOf(Color.Transparent, Color.Transparent)))
            .onFocusChanged { onFocusChange(it.hasFocus) }
            // Entering the rail always lands on the current section.
            .focusProperties { enter = { focusRequester } }
            .focusGroup()
            // Overscan: 34 dp start inset (+14 dp inside each button) keeps icons 48 dp from the edge.
            .padding(start = 34.dp, end = 8.dp, top = Dims.padTop, bottom = Dims.padTop),
    ) {
        // the app's name only while the rail is open: closed, one gold thing stands here, the page he is on
        Row(Modifier.padding(horizontal = 13.dp).height(40.dp), verticalAlignment = Alignment.CenterVertically) {
            if (expanded) {
                Icon(painterResource(R.drawable.ic_mark), contentDescription = null, tint = Fav.gold, modifier = Modifier.size(26.dp))
                Spacer(Modifier.width(12.dp))
                Text("المفضلة", style = FavType.section, color = Fav.text, maxLines = 1)
            }
        }
        Spacer(Modifier.weight(1f))
        // 9 × 44 + 8 × 6 = 444 dp in the 446 left under the name: nothing is squeezed
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (item in railItems) {
                RailButton(item, item.route == selected, expanded, focusRequester, onSelect)
            }
        }
    }
}

@Composable
private fun RailButton(
    item: RailItem,
    selected: Boolean,
    expanded: Boolean,
    focusRequester: FocusRequester,
    onSelect: (String) -> Unit,
) {
    Surface(
        onClick = { onSelect(item.route) },
        modifier = (if (selected) Modifier.focusRequester(focusRequester) else Modifier).fillMaxWidth().requiredHeight(44.dp).then(if (selected && !expanded) Modifier.edgeBar(Fav.gold) else Modifier),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(50)),
        // The page he is on: the filled icon in the accent with a bar at the edge; the focus is light.
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Color.Transparent,
            contentColor = if (selected) Fav.gold else Fav.muted,
            focusedContainerColor = Fav.focus,
            focusedContentColor = Fav.onFocus,
            pressedContainerColor = Fav.focus,
            pressedContentColor = Fav.onFocus,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
    ) {
        Row(Modifier.fillMaxSize().padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (selected && expanded) item.on else item.icon, contentDescription = item.label, modifier = Modifier.size(24.dp))
            if (expanded) {
                Spacer(Modifier.width(14.dp))
                Text(item.label, style = MaterialTheme.typography.titleSmall, maxLines = 1)
            }
        }
    }
}

/** The bar at the screen's edge beside the page he is on. */
@Composable
private fun Modifier.edgeBar(c: Color): Modifier {
    val rtl = androidx.compose.ui.platform.LocalLayoutDirection.current == androidx.compose.ui.unit.LayoutDirection.Rtl
    return drawBehind {
        val w = 4.dp.toPx(); val h = 22.dp.toPx(); val out = 34.dp.toPx()   // the rail's own inset
        drawRoundRect(c, androidx.compose.ui.geometry.Offset(if (rtl) size.width + out - w else -out, (size.height - h) / 2), androidx.compose.ui.geometry.Size(w * 2, h),
            androidx.compose.ui.geometry.CornerRadius(w))
    }
}

/** Solid on the side of the labels, clear towards the page. */
@Composable
private fun railShade(bg: Color): List<Color> {
    val l = listOf(bg.copy(alpha = 0f), bg.copy(alpha = 0.94f), bg)
    return if (androidx.compose.ui.platform.LocalLayoutDirection.current == androidx.compose.ui.unit.LayoutDirection.Rtl) l else l.reversed()
}
