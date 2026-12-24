package com.favlib.tv.ui.games

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PersonSearch
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Performer
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavCard
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.initials
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius
import kotlinx.coroutines.delay
import java.time.LocalDate
import kotlin.random.Random

/** «الألعاب»: two small games with the remote. [which]: "guess", "duel" or "" for the choice. */
@Composable
fun GamesScreen(which: String, nav: AppNav) {
    val snap by rememberSnapshot()
    val pool by rememberDerived(snap) { GameRules.players(it.snap.performers, LocalDate.now()) }
    var game by rememberSaveable { mutableStateOf(which) }
    val first = remember { FocusRequester() }
    BackHandler(enabled = game.isNotEmpty() && which.isEmpty()) { game = "" }
    LaunchedEffect(game, pool != null) { if (game.isEmpty()) { delay(60); first.tryFocus() } }
    Box(Modifier.fillMaxSize().background(Fav.bg)) {
        val p = pool ?: return@Box
        when {
            p.size < 4 -> {
                LaunchedEffect(Unit) { delay(60); first.tryFocus() }
                EmptyState(Icons.Filled.SportsEsports, "الألعاب تحتاج ممثلات أكثر", "أربع على الأقل لهن صورة وتاريخ ميلاد مؤكد.", Modifier.align(Alignment.Center),
                    actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
            }
            game == "guess" -> Guess(p, nav)
            game == "duel" -> Duel(p, nav)
            else -> Choice(first) { game = it }
        }
    }
}

@Composable
private fun Choice(first: FocusRequester, open: (String) -> Unit) {
    val s by Games.stats.collectAsState()
    Column {
        ScreenTitle("الألعاب", subtitle = "على التلفزيون بس، وما تغيّر تقييماتك")
        Row(Modifier.padding(horizontal = Dims.padH, vertical = 24.dp), horizontalArrangement = Arrangement.spacedBy(Dims.gap)) {
            GameCard(Icons.Filled.PersonSearch, "خمّن مين", "الصورة تنكشف شوي شوي، وكل ما عرفتها أبدر زادت نقاطك.",
                if (s.asked == 0) "ما لعبتها للحين" else "${s.right} صح من ${s.asked} · أطول سلسلة ${s.best} · ${s.points} نقطة", Modifier.focusRequester(first)) { open("guess") }
            GameCard(Icons.Filled.Bolt, "المواجهة", "ثنتين قدامك، اختر وحدة. ويطلع لك ترتيبك من اختياراتك.",
                if (s.duels == 0) "ما لعبتها للحين" else Fmt.count(s.duels.toLong(), "مواجهة وحدة", "مواجهتين", "مواجهات", "مواجهة")) { open("duel") }
        }
    }
}

@Composable
private fun GameCard(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, about: String, score: String, modifier: Modifier = Modifier, open: () -> Unit) =
    FavCard(open, modifier.width(380.dp)) {
        Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, null, tint = Fav.gold, modifier = Modifier.size(40.dp))
            Text(title, style = FavType.section, color = Fav.text)
            Text(about, style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            Text(score, style = MaterialTheme.typography.labelLarge, color = Fav.gold)
        }
    }

@Composable
private fun Guess(pool: List<Performer>, nav: AppNav) {
    val stats by Games.stats.collectAsState()
    var last by remember { mutableStateOf<List<String>>(emptyList()) }
    var round by remember { mutableIntStateOf(0) }
    val q = remember(round, pool) { GameRules.question(pool, last, Random.Default) } ?: return
    var step by remember(q) { mutableIntStateOf(1) }
    var chosen by remember(q) { mutableStateOf<Performer?>(null) }
    val first = remember(q) { FocusRequester() }
    val next = remember(q) { FocusRequester() }
    LaunchedEffect(q) { delay(60); first.tryFocus() }
    LaunchedEffect(q, chosen) { while (chosen == null && step < GameRules.STEPS) { delay(1_500); step++ } }
    LaunchedEffect(chosen) { if (chosen != null) { delay(60); next.tryFocus() } }
    fun pick(p: Performer) {
        if (chosen != null) return
        chosen = p
        last = (last + q.who.id).takeLast(20)
        Games.update { GameRules.answered(it, p.id == q.who.id, step) }
    }
    Column {
        ScreenTitle("خمّن مين", subtitle = "السلسلة ${stats.streak} · النقاط ${stats.points}")
        Row(Modifier.padding(horizontal = Dims.padH, vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(32.dp)) {
            Box(Modifier.size(272.dp, 408.dp).clip(Radius.card)) {
                FavImage(q.photo, 272.dp, 408.dp, Modifier.fillMaxSize())
                val shown = remember(q, step) { q.order.take(GameRules.open(step)).toHashSet() }
                if (chosen == null) Canvas(Modifier.fillMaxSize()) {
                    val w = size.width / GameRules.COLS; val h = size.height / GameRules.ROWS
                    for (i in 0 until GameRules.TILES) if (i !in shown)
                        drawRect(if ((i / GameRules.COLS + i % GameRules.COLS) % 2 == 0) Fav.surface else Fav.surface2, Offset(i % GameRules.COLS * w, i / GameRules.COLS * h), Size(w + 1, h + 1))
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                val c = chosen
                if (c == null) {
                    Text("مين هذي؟", style = FavType.section, color = Fav.text)
                    Text("لو عرفتها الحين: ${GameRules.points(step)} نقاط", style = MaterialTheme.typography.bodyMedium, color = Fav.gold)
                    q.names.forEachIndexed { i, p -> FavButton(p.name, { pick(p) }, (if (i == 0) Modifier.focusRequester(first) else Modifier).fillMaxWidth(0.8f)) }
                } else {
                    val right = c.id == q.who.id
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (right) Icon(Icons.Filled.CheckCircle, null, tint = Fav.ok, modifier = Modifier.size(32.dp))
                        Text(if (right) "صح! +${GameRules.points(step)}" else "لا، مو ${Fmt.iso(c.name)}", style = FavType.section, color = if (right) Fav.ok else Fav.rose)
                    }
                    Text(q.who.name, style = FavType.pageTitle, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(listOfNotNull(Fmt.age(q.who.birth)?.let { "$it سنة" }, Fmt.country(q.who.country).ifEmpty { null }).joinToString(" · "), style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        FavButton("اللي بعدها", { round++ }, Modifier.focusRequester(next), icon = Icons.Filled.SkipNext, primary = true)
                        FavButton("ملفها", { nav.performer(q.who.id) }, icon = Icons.Filled.Person)
                    }
                }
            }
        }
    }
}

@Composable
private fun Duel(pool: List<Performer>, nav: AppNav) {
    val stats by Games.stats.collectAsState()
    var last by remember { mutableStateOf<Set<String>>(emptySet()) }
    var round by remember { mutableIntStateOf(0) }
    val two = remember(round, pool) { GameRules.pair(pool, Games.stats.value, last, Random.Default) } ?: return
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    fun win(w: Performer, l: Performer) { Games.update { GameRules.won(it, w.id, l.id) }; last = setOf(w.id, l.id); round++ }
    val by = remember(pool) { pool.associateBy { it.id } }
    val table = remember(stats) { GameRules.table(stats).mapNotNull { by[it] }.take(8) }
    Column {
        ScreenTitle("المواجهة", subtitle = "اختر وحدة · ${stats.duels}")
        Row(Modifier.padding(horizontal = Dims.padH, vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
            // the cards stay where they are from round to round: the focus never jumps
            DuelCard(two.first, Modifier.focusRequester(first)) { win(two.first, two.second) }
            DuelCard(two.second, Modifier) { win(two.second, two.first) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                FavButton("تخطّاهم", { last = setOf(two.first.id, two.second.id); round++ }, icon = Icons.Filled.SkipNext, dense = true)
                Text("ترتيبك من المواجهات", style = FavType.cardTitle, color = Fav.text)
                if (table.isEmpty()) Text("يطلع بعد كم مواجهة. تقييماتك ما تتغير.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                table.forEachIndexed { i, p ->
                    Text("${i + 1}. ${Fmt.iso(p.name)}", style = MaterialTheme.typography.bodyLarge, color = if (i == 0) Fav.gold else Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable
private fun DuelCard(p: Performer, modifier: Modifier, choose: () -> Unit) = FavCard(choose, modifier.width(236.dp)) {
    FavImage(p.cover, 236.dp, 354.dp, Modifier.size(236.dp, 354.dp), placeholder = initials(p.name))
    Text(p.name, style = FavType.cardTitle, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp))
}
