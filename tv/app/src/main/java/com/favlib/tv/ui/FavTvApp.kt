@file:OptIn(ExperimentalTvMaterial3Api::class, ExperimentalComposeUiApi::class)

package com.favlib.tv.ui

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.RecentActors
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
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
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.data.Graph
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.player.PlayerScreen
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
import com.favlib.tv.ui.watch.WatchHomeScreen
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
    override fun watchItem(itemKey: String) = nc.navigate("watchItem/${enc(itemKey)}")
    override fun watchSearch(query: String) = nc.navigate("watchSearch/${enc(query)}")
    override fun play(req: PlayRequest) =
        nc.navigate("player/${Uri.encode(navJson.encodeToString(PlayRequest.serializer(), req))}")

    fun worksTab(tab: Int) = top("${Routes.WORKS}?tab=$tab", restore = false)
    fun libraryFilter(filter: Int) = top("${Routes.LIBRARY}?filter=$filter", restore = false)
}

/** Opens a works tab when the nav supports it, else plain works. */
fun AppNav.worksTab(tab: Int) { if (this is FavNav) worksTab(tab) else works() }
fun AppNav.libraryFilter(filter: Int) { if (this is FavNav) libraryFilter(filter) else library() }

/** Survives recomposition and config changes; a new process (app start) locks again. */
private object Session { var unlocked = false }

@Composable
fun FavTvApp() {
    val context = LocalContext.current
    val pin = remember { PinStore(context.applicationContext) }
    var unlocked by remember { mutableStateOf(Session.unlocked || !pin.isSet()) }

    // Photo revision from the data layer: images waiting for a synced file re-resolve when it changes.
    val photoRevision by Graph.photos.revision.collectAsState()

    Box(Modifier.fillMaxSize().background(Fav.bg)) {
        CompositionLocalProvider(LocalPhotoEpoch provides photoRevision) {
            if (!unlocked) {
                LockScreen(pin) { Session.unlocked = true; unlocked = true }
            } else {
                Gate()
            }
        }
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
        WelcomeScreen(hasLibrary = hasLibrary, onBrowse = { browseAnyway = true })
    }
}

private data class RailItem(val route: String, val label: String, val icon: ImageVector)

private val railItems = listOf(
    RailItem(Routes.HOME, "الرئيسية", Icons.Filled.Home),
    RailItem(Routes.LIBRARY, "المكتبة", Icons.Filled.RecentActors),
    RailItem(Routes.WORKS, "الأعمال", Icons.Filled.VideoLibrary),
    RailItem(Routes.WATCH, "المشاهدة", Icons.Filled.PlayCircle),
    RailItem(Routes.DISCOVER, "اكتشف", Icons.Filled.Explore),
    RailItem(Routes.NEWS, "الأخبار", Icons.AutoMirrored.Filled.Article),
    RailItem(Routes.STATS, "الإحصائيات", Icons.Filled.BarChart),
)
private val settingsItem = RailItem(Routes.SETTINGS, "الإعدادات", Icons.Filled.Settings)

private val fast = tween<Float>(150)

@Composable
private fun MainShell() {
    val nc = rememberNavController()
    val nav = remember(nc) { FavNav(nc) }
    val entry by nc.currentBackStackEntryAsState()
    val base = Routes.base(entry?.destination?.route)
    val showRail = base in Routes.top
    val railFocus = remember { FocusRequester() }
    var railHasFocus by remember { mutableStateOf(false) }

    Box(Modifier.fillMaxSize()) {
        NavHost(
            navController = nc,
            startDestination = Routes.HOME,
            modifier = Modifier.fillMaxSize().padding(start = if (showRail) Dims.railW else 0.dp),
            enterTransition = { fadeIn(fast) },
            exitTransition = { fadeOut(fast) },
            popEnterTransition = { fadeIn(fast) },
            popExitTransition = { fadeOut(fast) },
        ) {
            composable(Routes.HOME) {
                HomeScreen(nav)
                // CI screenshots: jump to the requested screen once.
                LaunchedEffect(Unit) { DemoLaunch.route?.let { r -> DemoLaunch.route = null; runCatching { nc.navigate(r) } } }
            }
            composable(
                "${Routes.LIBRARY}?filter={filter}",
                arguments = listOf(navArgument("filter") { type = NavType.IntType; defaultValue = -1 }),
            ) { e -> LibraryScreen(nav, e.arguments?.getInt("filter") ?: -1) }
            composable(
                "${Routes.WORKS}?tab={tab}",
                arguments = listOf(navArgument("tab") { type = NavType.IntType; defaultValue = -1 }),
            ) { e -> WorksScreen(nav, e.arguments?.getInt("tab") ?: -1) }
            composable(Routes.WATCH) { WatchHomeScreen(nav) }
            composable(Routes.DISCOVER) { DiscoverScreen(nav) }
            composable(Routes.NEWS) { NewsScreen(nav) }
            composable(Routes.STATS) { StatsScreen(nav) }
            composable(Routes.SETTINGS) { SettingsScreen(nav) }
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
            composable("player/{req}", arguments = listOf(navArgument("req") { type = NavType.StringType })) { e ->
                val raw = e.arguments?.getString("req").orEmpty()
                val req = remember(raw) { runCatching { navJson.decodeFromString(PlayRequest.serializer(), raw) }.getOrNull() }
                if (req != null) PlayerScreen(req, nav)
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
                        Routes.DISCOVER -> nav.discover()
                        Routes.NEWS -> nav.news()
                        Routes.STATS -> nav.stats()
                        Routes.SETTINGS -> nav.settings()
                    }
                },
                modifier = Modifier.align(Alignment.CenterStart),
            )
        }
    }

    // Back on Home's content opens the rail; Back again (rail focused) leaves the app.
    // Other top-level screens pop to Home through NavHost's own handler.
    BackHandler(enabled = showRail && base == Routes.HOME && !railHasFocus) { railFocus.tryFocus() }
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
            .background(if (expanded) Fav.surface else Fav.bg)
            .onFocusChanged { onFocusChange(it.hasFocus) }
            // Entering the rail always lands on the current section.
            .focusProperties { enter = { focusRequester } }
            .focusGroup()
            // Overscan: 34 dp start inset (+14 dp inside each button) keeps icons 48 dp from the edge.
            .padding(start = 34.dp, end = 8.dp, top = Dims.padTop, bottom = Dims.padTop),
    ) {
        Row(Modifier.padding(horizontal = 13.dp).height(40.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_mark), contentDescription = null, tint = Color.Unspecified, modifier = Modifier.size(26.dp))
            if (expanded) {
                Spacer(Modifier.width(12.dp))
                Text("المفضلة", style = MaterialTheme.typography.titleMedium, color = Fav.text, maxLines = 1)
            }
        }
        Spacer(Modifier.weight(1f))
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            for (item in railItems) {
                RailButton(item, item.route == selected, expanded, focusRequester, onSelect)
            }
        }
        Spacer(Modifier.weight(1f))
        RailButton(settingsItem, settingsItem.route == selected, expanded, focusRequester, onSelect)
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
        modifier = (if (selected) Modifier.focusRequester(focusRequester) else Modifier).fillMaxWidth().height(48.dp),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(12.dp)),
        // Current section: wine fill + gold icon, readable at a glance; focus is solid gold.
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (selected) Fav.wine else Color.Transparent,
            contentColor = if (selected) Fav.gold else Fav.muted,
            focusedContainerColor = Fav.gold,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
    ) {
        Row(Modifier.fillMaxSize().padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(item.icon, contentDescription = item.label, modifier = Modifier.size(24.dp))
            if (expanded) {
                Spacer(Modifier.width(14.dp))
                Text(item.label, style = MaterialTheme.typography.titleSmall, maxLines = 1)
            }
        }
    }
}
