package com.favlib.tv.ui.games

import com.favlib.tv.ui.components.ButtonLook
import com.favlib.tv.ui.components.LocalButtons
import com.favlib.tv.ui.components.StageKind
import com.favlib.tv.ui.components.StagePicture
import com.favlib.tv.ui.components.PictureCard
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.BoxScope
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
    Box(Modifier.fillMaxSize()) {
        val p = pool ?: return@Box
        when {
            p.size < 4 -> {
                LaunchedEffect(Unit) { delay(60); first.tryFocus() }
                EmptyState(Icons.Filled.SportsEsports, "الألعاب تحتاج ممثلات أكثر", "أربع على الأقل لهن صورة وتاريخ ميلاد مؤكد.", Modifier.align(Alignment.Center),
                    actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
            }
            game == "guess" -> Guess(p, nav)
            game == "duel" -> Duel(p, nav)
            else -> Choice(p, first) { game = it }
        }
    }
}

@Composable
private fun Choice(pool: List<Performer>, first: FocusRequester, open: (String) -> Unit) {
    val s by Games.stats.collectAsState()
    val faces = remember(pool) { pool.filter { it.cover.isNotEmpty() }.shuffled(Random(LocalDate.now().toEpochDay())).take(3) }
    StagePicture(faces.firstOrNull()?.cover.orEmpty(), StageKind.MOOD)
    Column {
        ScreenTitle("الألعاب", subtitle = "ما تغيّر تقييماتك")
        Row(Modifier.padding(start = Dims.start - Dims.ring, top = 20.dp), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            GameCard("خمّن مين", "الصورة تنكشف شوي شوي، وكل ما عرفتها أبدر زادت نقاطك.",
                if (s.asked == 0) "ما لعبتها للحين" else "${s.right} صح من ${s.asked}، أطول سلسلة ${s.best}، ${s.points} نقطة", Modifier.focusRequester(first), { open("guess") }) {
                FavImage(faces.firstOrNull()?.cover.orEmpty(), 380.dp, 214.dp, Modifier.fillMaxSize())
                Tiles((0 until GameRules.TILES).filterTo(HashSet()) { it * 7 % 5 < 2 })
            }
            GameCard("المواجهة", "ثنتين قدامك، اختر وحدة. ويطلع لك ترتيبك من اختياراتك.",
                if (s.duels == 0) "ما لعبتها للحين" else Fmt.count(s.duels.toLong(), "مواجهة وحدة", "مواجهتين", "مواجهات", "مواجهة"), Modifier, { open("duel") }) {
                Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    for (p in faces.drop(1)) FavImage(p.cover, 190.dp, 214.dp, Modifier.weight(1f).fillMaxHeight())
                }
            }
        }
    }
}

@Composable
private fun GameCard(title: String, about: String, score: String, modifier: Modifier, open: () -> Unit, picture: @Composable BoxScope.() -> Unit) =
    PictureCard(open, modifier.width(390.dp), frame = Modifier.fillMaxWidth().aspectRatio(16f / 9f), picture = picture, text = {
        Text(title, style = FavType.pageTitle, color = Fav.text, modifier = Modifier.padding(top = 12.dp))
        Text(about, style = FavType.meta, color = Fav.text, maxLines = 2)
        Text(score, style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(top = 6.dp))
    })

/** The cover over a picture, with the squares in [shown] taken off. */
@Composable
private fun Tiles(shown: Set<Int>) = Canvas(Modifier.fillMaxSize()) {
    val w = size.width / GameRules.COLS; val h = size.height / GameRules.ROWS
    for (i in 0 until GameRules.TILES) if (i !in shown)
        drawRect(if ((i / GameRules.COLS + i % GameRules.COLS) % 2 == 0) Fav.surface else Fav.surface2, Offset(i % GameRules.COLS * w, i / GameRules.COLS * h), Size(w + 1, h + 1))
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
        ScreenTitle("خمّن مين", subtitle = "السلسلة ${stats.streak}، والنقاط ${stats.points}")
        Row(Modifier.padding(horizontal = Dims.padH, vertical = 18.dp), horizontalArrangement = Arrangement.spacedBy(32.dp)) {
            Box(Modifier.size(272.dp, 408.dp).clip(Radius.card)) {
                FavImage(q.photo, 272.dp, 408.dp, Modifier.fillMaxSize())
                val shown = remember(q, step) { q.order.take(GameRules.open(step)).toHashSet() }
                if (chosen == null) Tiles(shown)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                val c = chosen
                if (c == null) {
                    Text("مين هذي؟", style = FavType.heroSmall, color = Fav.text)
                    Text("لو عرفتها الحين: ${GameRules.points(step)} نقاط", style = FavType.meta, color = Fav.muted)
                    CompositionLocalProvider(LocalButtons provides ButtonLook.MENU) {
                        q.names.forEachIndexed { i, p -> FavButton(p.name, { pick(p) }, (if (i == 0) Modifier.focusRequester(first) else Modifier).width(380.dp).offset(x = (-16).dp)) }
                    }
                } else {
                    val right = c.id == q.who.id
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (right) Icon(Icons.Filled.CheckCircle, null, tint = Fav.ok, modifier = Modifier.size(32.dp))
                        Text(if (right) "صح! +${GameRules.points(step)}" else "لا، مو ${Fmt.iso(c.name)}", style = FavType.section, color = if (right) Fav.ok else Fav.rose)
                    }
                    Text(q.who.name, style = FavType.heroSmall, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(listOfNotNull(Fmt.age(q.who.birth)?.let { "$it سنة" }, Fmt.country(q.who.country).ifEmpty { null }).joinToString("   "), style = FavType.meta, color = Fav.muted)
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
    val table = remember(stats) { GameRules.table(stats).mapNotNull { by[it] }.take(6) }
    StagePicture(two.first.cover, StageKind.MOOD)
    Column {
        ScreenTitle("المواجهة", subtitle = if (stats.duels == 0) "اختر وحدة" else Fmt.count(stats.duels.toLong(), "مواجهة وحدة", "مواجهتين", "مواجهات", "مواجهة"))
        Row(Modifier.padding(horizontal = Dims.padH, vertical = 18.dp), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
            // the cards stay where they are from round to round: the focus never jumps
            DuelCard(two.first, Modifier.focusRequester(first)) { win(two.first, two.second) }
            DuelCard(two.second, Modifier) { win(two.second, two.first) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("ترتيبك", style = FavType.section, color = Fav.text)
                if (table.isEmpty()) Text("يطلع بعد كم مواجهة. تقييماتك ما تتغير.", style = FavType.meta, color = Fav.muted)
                table.forEachIndexed { i, p ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text("${i + 1}", style = FavType.number, color = if (i == 0) Fav.gold else Fav.muted, modifier = Modifier.width(26.dp))
                        FavImage(p.cover, 34.dp, 34.dp, Modifier.size(34.dp).clip(CircleShape))
                        Text(p.name, style = FavType.cardTitle, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                Spacer(Modifier.height(6.dp))
                FavButton("تخطّاهم", { last = setOf(two.first.id, two.second.id); round++ }, icon = Icons.Filled.SkipNext, dense = true)
            }
        }
    }
}

@Composable
private fun DuelCard(p: Performer, modifier: Modifier, choose: () -> Unit) = PictureCard(choose, modifier, frame = Modifier.size(248.dp, 372.dp),
    picture = { FavImage(p.cover, 248.dp, 372.dp, Modifier.fillMaxSize(), placeholder = initials(p.name)) },
    text = { Text(p.name, style = FavType.section, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 9.dp).width(248.dp)) })
