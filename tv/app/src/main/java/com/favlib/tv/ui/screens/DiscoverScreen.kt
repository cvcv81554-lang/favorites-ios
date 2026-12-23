package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.runtime.rememberCoroutineScope
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.components.returning
import androidx.compose.runtime.collectAsState
import com.favlib.tv.discover.TasteCard
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Explore
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.LibIndex
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.SkeletonShelf
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot

private class LongAgo(val p: Performer, val label: String)
private class CountryGroup(val country: String, val favCount: Int, val people: List<Performer>)

private class DiscoverData(
    val today: String,
    val longAgo: List<LongAgo>,
    val neverTried: List<LongAgo>,
    val favUnseen: List<Work>,
    val studios: List<Work>,
    val studioCount: Int,
    val countries: List<CountryGroup>,
    val unrated: List<Performer>,
) {
    val isEmpty get() = longAgo.isEmpty() && neverTried.isEmpty() && favUnseen.isEmpty() && studios.isEmpty() && countries.isEmpty() && unrated.isEmpty()
}

/** Everything here comes from the library itself: no network, no guesses. */
private fun computeDiscover(x: LibIndex, off: Set<String>): DiscoverData {
    fun fine(w: Work) = !com.favlib.tv.watch.Ignored.work(w, off)
    fun fine(p: Performer) = "p:" + p.id !in off
    val s = x.snap
    val cutoff = Fmt.daysAgo(60)

    // Liked performers (fav or 3.5+) with something unseen: watched before but not lately,
    // or never watched at all (their own shelf, so «آخر مرة قبل …» always means something).
    val liked = s.performers.asSequence()
        .filter { (it.fav || it.rating >= 3.5) && fine(it) }
        .mapNotNull { p ->
            val ws = x.worksOf(p.id)
            val unseen = ws.count { !it.seen && x.released(it) }
            if (unseen == 0) return@mapNotNull null
            val last = ws.filter { it.seen }.maxOfOrNull { it.wd } ?: ""
            if (last.isNotEmpty() && last > cutoff) return@mapNotNull null
            Triple(p, last, unseen)
        }
        .toList()
    val longAgo = liked.filter { it.second.isNotEmpty() }
        .sortedWith(compareBy<Triple<Performer, String, Int>> { it.second }.thenByDescending { it.first.rating })
        .take(24)
        .map { (p, last, _) ->
            val months = Fmt.monthsSince(last)
            LongAgo(p, when {
                months == null -> "آخر مرة من زمان"
                months < 1 -> "آخر مرة قبل أسابيع"
                else -> "آخر مرة قبل " + Fmt.count(months, "شهر", "شهرين", "شهور", "شهر")
            })
        }
    val neverTried = liked.filter { it.second.isEmpty() }
        .sortedWith(compareByDescending<Triple<Performer, String, Int>> { it.first.fav }.thenByDescending { it.first.rating }.thenByDescending { it.third })
        .take(24)
        .map { (p, _, unseen) -> LongAgo(p, "عندها " + Fmt.works(unseen)) }

    val favIds = s.performers.filter { it.fav }.mapTo(HashSet()) { it.id }
    val favUnseen = s.works
        .filter { !it.seen && x.released(it) && it.who.any { id -> id in favIds } && fine(it) }
        .sortedWith(compareByDescending<Work> { x.bestRating(it) }.thenByDescending { it.date })
        .take(30)

    val followed = s.studios.map { it.trim().lowercase() }.filter { it.isNotEmpty() }.toHashSet()
    val studios = if (followed.isEmpty()) emptyList() else s.works
        .filter { x.released(it) && it.s.trim().lowercase() in followed && fine(it) }
        .sortedWith(compareBy<Work> { it.seen }.thenByDescending { it.date })
        .take(30)

    // Countries most common among favourites -> other performers from there, best rated first.
    val favs = s.performers.filter { it.fav && it.country.isNotBlank() }
    val countries = favs.groupingBy { it.country.trim().uppercase() }.eachCount()
        .entries.sortedByDescending { it.value }.take(3)
        .mapNotNull { (code, n) ->
            val people = s.performers
                .filter { !it.fav && fine(it) && it.country.trim().uppercase() == code }
                .sortedWith(compareByDescending<Performer> { it.rating }.thenByDescending { it.added })
                .take(20)
            if (people.isEmpty()) null else CountryGroup(Fmt.country(code), n, people)
        }

    val unrated = s.performers.filter { it.rating <= 0.0 && fine(it) }.sortedByDescending { it.added }.take(24)

    return DiscoverData(x.today, longAgo, neverTried, favUnseen, studios, followed.size, countries, unrated)
}

@Composable
fun DiscoverScreen(nav: AppNav) {
    val snap by rememberSnapshot()
    val off = com.favlib.tv.sites.SiteMarks.state.collectAsState().value.ignored
    val data by rememberDerived(snap, off) { computeDiscover(it, off) }
    val mem = rememberFocusMemory()
    val none = remember { FocusRequester() }
    val stage = remember { StageFocus() }
    val first = remember { FocusRequester() }
    val d = data
    val today = java.time.LocalDate.now()
    // Phone-ranked suggestions (tv/SYNC.md «Discover»); the TV re-checks age itself (DiscoverLogic).
    val split = remember(snap, today, off) {
        com.favlib.tv.discover.DiscoverLogic.split(snap.suggestions, today, dismissed = off.filter { it.startsWith("s:") }.mapTo(HashSet()) { it.drop(2) })
    }
    val suggestions = split.picks + split.young
    val young = split.young
    val other = split.picks
    val keys by com.favlib.tv.discover.DiscoverKeys.has.collectAsState()
    val scope = rememberCoroutineScope()
    var detail by remember { mutableStateOf<com.favlib.tv.data.Suggestion?>(null) }
    detail?.let { choice -> com.favlib.tv.discover.SuggestionDialog(choice) { acted ->
        detail = null
        // her card leaves the shelf: hand the focus to the first one that stays
        if (acted) scope.launch { delay(250); first.tryFocus() }
    } }
    val menu = com.favlib.tv.ui.components.rememberSuggestMenu { scope.launch { delay(250); first.tryFocus() } }
    // First card of the first shelf gets the initial focus.
    val firstKey = d?.let {
        when {
            other.isNotEmpty() -> "pick:" + other.first().id
            young.isNotEmpty() -> "young:" + young.first().id
            it.longAgo.isNotEmpty() -> "la:${it.longAgo[0].p.id}"
            it.neverTried.isNotEmpty() -> "nt:${it.neverTried[0].p.id}"
            it.favUnseen.isNotEmpty() -> "fu:${it.favUnseen[0].key}"
            it.studios.isNotEmpty() -> "st:${it.studios[0].key}"
            it.countries.isNotEmpty() -> "c:${it.countries[0].country}:${it.countries[0].people[0].id}"
            it.unrated.isNotEmpty() -> "ur:${it.unrated[0].id}"
            else -> null
        }
    }
    InitialFocus(mem, if (d != null && d.isEmpty && suggestions.isEmpty()) none else first, ready = d != null)
    val perfMod = { key: String ->
        Modifier.focusKey(mem, key).then(if (key == firstKey) Modifier.focusRequester(first) else Modifier)
    }

    if (d != null && d.isEmpty && suggestions.isEmpty()) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(
                Icons.Filled.Explore, "ما فيه شي نقترحه للحين",
                "علّم مفضلاتك وقيّم ممثلاتك من جوالك أو من ملفاتهن هنا، والاقتراحات تطلع من مكتبتك.",
                actionLabel = "افتح المكتبة", onAction = { nav.library() }, actionFocus = none,
            )
        }
        return
    }

    if (d == null && mem.returning) { Box(Modifier.fillMaxSize()); return }
    StageFollower(stage, other.firstOrNull()?.image ?: d?.longAgo?.firstOrNull()?.p?.cover ?: "")
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        val hasKeys = snap.taste?.hasKeys == true || keys.any
        item(key = "title") {
            ScreenTitle("اكتشف", subtitle = when {
                !hasKeys -> "الترشيحات تحتاج مفتاح StashDB أو ThePornDB من جوالك: المزيد، ثم المفاتيح"
                suggestions.isEmpty() -> "افتح «اكتشف» بالجوال مرة وزامن عشان توصلك الترشيحات"
                else -> "على ذوقك، وكل وحدة معها السبب"
            })
        }
        item(key = "taste") { TasteCard(snap.taste) }
        if (d != null) for ((prefix, list) in listOf("pick:" to other, "young:" to young)) {
            if (list.isNotEmpty()) item(key = prefix) {
                Shelf(if (prefix == "pick:") "مقترحات لك" else "من 18 إلى 21", list, { it.id },
                    subtitle = if (prefix == "pick:") "اضغط لمعرفة السبب" else "تاريخ ميلاد كامل فقط") { choice ->
                    val p = Performer(id = choice.id, name = choice.name, birth = choice.birth,
                        photos = listOf(choice.image).filter { it.startsWith("https://") })
                    val sub = listOfNotNull(com.favlib.tv.discover.DiscoverLogic.matchLabel(choice), com.favlib.tv.discover.DiscoverLogic.headline(choice).ifBlank { null }).joinToString("   ")
                    PerformerCard(p, { detail = choice }, perfMod(prefix + choice.id).follow(stage, choice.image), subtitle = sub.ifBlank { null },
                        onLongClick = { menu.suggestion(choice) { detail = choice } })
                }
            }
        }
        if (d == null) {
            item(key = "sk") { SkeletonShelf(Dims.perfW, Dims.perfW * 1.5f) }
        } else {
            discoverShelves(d, nav, perfMod, menu, stage)
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.discoverShelves(
    d: DiscoverData,
    nav: AppNav,
    perfMod: (String) -> Modifier,
    menu: com.favlib.tv.ui.components.SuggestMenu,
    stage: StageFocus,
) {
    if (d.longAgo.isNotEmpty()) item(key = "longAgo") {
        Shelf("ممثلات ما شفت لهن من زمان", d.longAgo, { it.p.id }, subtitle = "عندهن أعمال ما شفتها") { a ->
            PerformerCard(a.p, { nav.performer(a.p.id) }, perfMod("la:${a.p.id}").follow(stage, a.p.cover), subtitle = a.label, onLongClick = { menu.performer(a.p) { nav.performer(a.p.id) } })
        }
    }
    if (d.neverTried.isNotEmpty()) item(key = "neverTried") {
        Shelf("ما جربتهن", d.neverTried, { it.p.id }, subtitle = "مفضلات أو تقييمهن عالي، وما شفت لهن شي") { a ->
            PerformerCard(a.p, { nav.performer(a.p.id) }, perfMod("nt:${a.p.id}").follow(stage, a.p.cover), subtitle = a.label, onLongClick = { menu.performer(a.p) { nav.performer(a.p.id) } })
        }
    }
    if (d.favUnseen.isNotEmpty()) item(key = "favUnseen") {
        Shelf("أعمال عالية لمفضلاتك ما شفتها", d.favUnseen, { it.key }) { w ->
            WorkCard(w, { nav.work(w.key) }, perfMod("fu:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w) { nav.work(w.key) } })
        }
    }
    if (d.studios.isNotEmpty()) item(key = "studios") {
        Shelf("من استديوهات تتابعها", d.studios, { it.key }, subtitle = Fmt.studios(d.studioCount)) { w ->
            WorkCard(w, { nav.work(w.key) }, perfMod("st:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w) { nav.work(w.key) } })
        }
    }
    for (g in d.countries) {
        item(key = "c:${g.country}") {
            Shelf(
                "من ${g.country}", g.people, { it.id },
                subtitle = "نفس بلد " + Fmt.count(g.favCount.toLong(), "مفضلة وحدة", "مفضلتين", "من مفضلاتك", "من مفضلاتك"),
            ) { p ->
                PerformerCard(p, { nav.performer(p.id) }, perfMod("c:${g.country}:${p.id}").follow(stage, p.cover), onLongClick = { menu.performer(p) { nav.performer(p.id) } })
            }
        }
    }
    if (d.unrated.isNotEmpty()) item(key = "unrated") {
        Shelf("ما قيّمتها للحين", d.unrated, { it.id }, subtitle = "الأحدث إضافة") { p ->
            PerformerCard(p, { nav.performer(p.id) }, perfMod("ur:${p.id}").follow(stage, p.cover), subtitle = Fmt.country(p.country).ifEmpty { null }, onLongClick = { menu.performer(p) { nav.performer(p.id) } })
        }
    }
}
