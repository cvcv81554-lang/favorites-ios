package com.favlib.tv.ui.menus

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Compare
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.BookmarkRemove
import androidx.compose.material.icons.filled.Business
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.ImageSearch
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.material.icons.filled.NotInterested
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PersonOff
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlaylistRemove
import androidx.compose.material.icons.filled.QueuePlayNext
import androidx.compose.material.icons.filled.RemoveDone
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Subscriptions
import androidx.compose.material.icons.filled.TravelExplore
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LineStore
import com.favlib.tv.data.Performer
import com.favlib.tv.data.PlayQueue
import com.favlib.tv.data.Suggestion
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import com.favlib.tv.player.Channel
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.Rescue
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.SiteWorkRules
import com.favlib.tv.sites.SiteWorks
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.album
import com.favlib.tv.ui.channel
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.MenuDialog
import com.favlib.tv.ui.components.PinButton
import com.favlib.tv.ui.components.StarPickerDialog
import com.favlib.tv.ui.components.freshPress
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.sites.WhatIsDialog
import com.favlib.tv.ui.sites.WhatIsThis
import com.favlib.tv.ui.sites.enabledSitesLine
import com.favlib.tv.ui.sites.siteEntry
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.ui.watch.SmartPlay
import com.favlib.tv.ui.watch.rememberSmartPlay
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.Ignored
import com.favlib.tv.watch.MyRow
import com.favlib.tv.watch.RowKind
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.ui.openClipLine
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.clips.ClipFocus
import androidx.compose.material.icons.filled.Slideshow
import kotlinx.coroutines.delay

/** The one frame of every menu: a title, an optional line under it, then rows. [first] goes to the row that takes the focus. */
@Composable
fun MenuPanel(title: String, onDismiss: () -> Unit, note: String = "", again: Any? = null, content: @Composable ColumnScope.(first: FocusRequester) -> Unit) {
    val first = remember { FocusRequester() }
    MenuDialog(onDismiss) {
        Column(
            Modifier.freshPress().width(440.dp).heightIn(max = 524.dp).background(Fav.surface, Radius.panel).padding(horizontal = 12.dp, vertical = 10.dp)
                .verticalScroll(rememberScrollState()),
        ) {
            Text(title, style = FavType.section, color = Fav.text, maxLines = 2, modifier = Modifier.padding(horizontal = 16.dp))
            if (note.isNotBlank()) Text(note, style = FavType.meta, color = Fav.muted, maxLines = 2, modifier = Modifier.padding(horizontal = 16.dp))
            Box(Modifier.height(6.dp))
            content(first)
        }
        LaunchedEffect(again) { delay(60); first.tryFocus() }
    }
}

/** Between two groups of a menu. */
@Composable
fun MenuLine() { Box(Modifier.padding(horizontal = 16.dp, vertical = 3.dp).fillMaxWidth().height(1.dp).background(Fav.line)) }

/** One row of a [MenuPanel]. */
@Composable
fun MenuRow(text: String, icon: ImageVector, modifier: Modifier = Modifier, sub: String? = null, value: String? = null, primary: Boolean = false, danger: Boolean = false, onClick: () -> Unit) =
    // a whole card menu fits the screen without scrolling
    FavButton(text, onClick, (if (sub.isNullOrEmpty()) modifier.height(37.dp) else modifier).fillMaxWidth(), icon = icon, sub = sub, value = value, primary = primary, dense = true, iconTint = if (danger) Fav.rose else null)

/** What a card's menu acts on. */
fun entryOf(w: Work): BrowseEntry {
    // a watched site video is a work with a page on a site: it plays, is rated and is turned back as the video it is
    if (w.fromSite) SiteWorks.hit(w)?.let { h -> return siteEntry(h, w.who, SiteMarks.state.value).copy(title = w.t, seen = w.seen, queued = w.q) }
    return BrowseEntry(
    id = "w:" + w.key, title = w.t, date = w.date, durSec = w.minutes * 60, performerIds = w.who, studio = w.s, tags = w.tg,
    rating = w.r.toDouble(), seen = w.seen, queued = w.q, workKey = w.key,
    )
}

/** The same for something of an add-on or a site he is in the middle of. */
fun entryOf(x: WatchItem): BrowseEntry {
    val page = SitePlay.pageOf(x.key)
    return BrowseEntry(
        id = x.workKey?.let { "w:$it" } ?: x.key, title = x.title, date = x.date, performerIds = x.performerIds, studio = x.studio,
        queued = Graph.watch.queue.value.items.any { it.key == x.key }, workKey = x.workKey, itemKey = x.key, page = page, siteHit = page?.let { SitePlay.hit(it) },
    )
}

/** The menu a held OK (or the menu key) opens on any card, the same on every screen. */
class CardMenu internal constructor(internal val sp: SmartPlay) {
    internal class OnEntry(val e: BrowseEntry, val suggested: Boolean, val opensPage: Boolean)
    internal class OnPerson(val id: String, val name: String, val key: String, val known: Boolean, val suggested: Boolean, val open: () -> Unit)
    internal var entry by mutableStateOf<OnEntry?>(null)
    internal var person by mutableStateOf<OnPerson?>(null)

    fun work(w: Work, suggested: Boolean = false) { entry = OnEntry(entryOf(w), suggested, opensPage = true) }
    fun item(x: WatchItem) { WatchCache.put(x); entry = OnEntry(entryOf(x), false, opensPage = false) }
    internal fun site(h: SiteHit, who: List<String>) { entry = OnEntry(siteEntry(h, who, SiteMarks.state.value), false, opensPage = false) }
    fun performer(p: Performer, suggested: Boolean = false) { person = OnPerson(p.id, p.name, Ignored.performerKey(p.id), true, suggested) { sp.performer(p.id) } }
    /** Somebody who is not in his library yet. */
    fun suggestion(s: Suggestion, open: () -> Unit) { person = OnPerson(s.id, s.name, Ignored.suggestionKey(s.id), false, true, open) }
}

/** [onGone]: the card is leaving its row (hand the focus on). */
@Composable
fun rememberCardMenu(nav: AppNav, onGone: () -> Unit = {}): CardMenu {
    val sp = rememberSmartPlay(nav)
    val m = remember(sp) { CardMenu(sp) }
    m.entry?.let { t -> EntryMenu(t.e, sp, t.e.queued, t.suggested, t.opensPage, onGone) { m.entry = null } }
    m.person?.let { t -> PersonMenu(t, nav, onGone) { m.person = null } }
    WhatIsDialog()
    return m
}

private enum class Page { MAIN, NEXT, SOURCES, COPIES, WHO, RATE, WHEN }

@Composable
internal fun EntryMenu(e: BrowseEntry, sp: SmartPlay, queued: Boolean, suggested: Boolean, opensPage: Boolean, onGone: () -> Unit = {}, close: () -> Unit) {
    var page by remember { mutableStateOf(Page.MAIN) }
    var last by remember { mutableStateOf(CardAct.PLAY) }
    val people = remember(e.id) { e.performerIds.distinct().mapNotNull { id -> runCatching { Graph.library.performer(id) }.getOrNull() } }
    // the library work this card is: a site video only when it is the whole of it
    val key = e.workKey ?: e.link?.takeIf { e.full }
    val work = remember(key) { key?.let { runCatching { Graph.library.work(it) }.getOrNull() } }
    val pageKey = remember(e.id) { e.workKey ?: e.link ?: e.page?.let { SiteWorkRules.PREFIX + it }?.takeIf { SiteWorks.work(it) != null } }
    val upcoming = work != null && (work.upc || work.date > Fmt.today())
    when (page) {
        Page.RATE -> {
            RateDialog(remember(e.id) { sp.rateOn(e) }) { close() }
            return
        }
        Page.WHEN -> { WhenMenu({ page = Page.MAIN }) { wo -> close(); sp.setSeen(e, wo) }; return }
        Page.NEXT -> {
            val x = nextItem(e)
            MenuPanel("شغّله بعده", { page = Page.MAIN }, note = e.title, again = page) { first ->
                MenuRow("بعد الحالي على طول", Icons.Filled.QueuePlayNext, Modifier.focusRequester(first), primary = true) { close(); if (x != null) sp.playNext(x, first = true) }
                MenuRow("آخر القائمة", Icons.AutoMirrored.Filled.PlaylistAdd, sub = "فيها ${PlayQueue.items.size}") { close(); if (x != null) sp.playNext(x, first = false) }
            }
            return
        }
        Page.SOURCES -> { SourcesPage(e, sp, frames = { page = Page.COPIES }, back = { page = Page.MAIN }, close = close); return }
        Page.COPIES -> { com.favlib.tv.ui.sites.CopyFrames(e, back = { page = Page.SOURCES }) { all, h -> close(); sp.choose(all.first(), h) }; return }
        Page.WHO -> {
            MenuPanel("ممثلاته", { page = Page.MAIN }, again = page) { first ->
                people.forEachIndexed { i, p -> MenuRow(p.name, Icons.Filled.Person, if (i == 0) Modifier.focusRequester(first) else Modifier) { close(); sp.performer(p.id) } }
            }
            return
        }
        Page.MAIN -> Unit
    }
    val site = e.siteHit
    val groups = cardMenu(CardFacts(
        work = e.workKey != null || (e.itemKey != null && e.page == null), site = site != null, upcoming = upcoming, seen = e.seen, rateable = sp.canRate(e), sitePage = site != null && pageKey != null,
        performers = people.size, studio = e.studio.isNotBlank(), opensPage = opensPage, suggested = suggested, upgraded = com.favlib.tv.sites.Upgrades.canUndo(e.page),
    ))
    val focusOn = if (groups.any { last in it }) last else groups.first().first()
    MenuPanel(e.title.ifBlank { "بدون عنوان" }, close, note = e.why.replace(" · ", "، "), again = page) { first ->
        fun at(a: CardAct) = if (a == focusOn) Modifier.focusRequester(first) else Modifier
        groups.forEachIndexed { i, acts ->
            if (i > 0) MenuLine()
            for (a in acts) when (a) {
                CardAct.PLAY -> MenuRow("شغّل", Icons.Filled.PlayArrow, at(a), primary = true) { close(); if (opensPage) sp.say("أدوّر على أفضل مصدر…"); sp.auto(e) }
                CardAct.NEXT -> {
                    val x = nextItem(e)
                    if (x != null && PlayQueue.contains(x.key)) MenuRow("شيله من «التالي»", Icons.Filled.PlaylistRemove, at(a)) { close(); PlayQueue.remove(x.key) }
                    else MenuRow("شغّله بعده", Icons.Filled.QueuePlayNext, at(a)) {
                        if (x == null) close() else if (PlayQueue.items.isEmpty()) { close(); sp.playNext(x, first = true) } else { last = a; page = Page.NEXT }
                    }
                }
                CardAct.SOURCES -> MenuRow("كل المصادر", Icons.Filled.VideoLibrary, at(a)) { last = a; page = Page.SOURCES }
                CardAct.QUEUE -> MenuRow(Say.queue(queued), if (queued) Icons.Filled.BookmarkRemove else Icons.Filled.BookmarkAdd, at(a)) { close(); sp.toggleQueue(e.copy(queued = queued)) }
                CardAct.SEEN -> MenuRow(Say.seen(e.seen), if (e.seen) Icons.Filled.RemoveDone else Icons.Filled.CheckCircle, at(a)) {
                    // something of an add-on without a library work has no place for «من زمان»
                    if (e.seen) { close(); sp.setSeen(e, null) } else if (e.workKey == null && e.siteHit == null) { close(); sp.setSeen(e, "") } else { last = a; page = Page.WHEN }
                }
                CardAct.RATE -> MenuRow(Say.rate(sp.stars(e) > 0), Icons.Filled.Star, at(a)) { last = a; page = Page.RATE }
                CardAct.SIMILAR -> MenuRow("مثل هذا", Icons.Filled.AutoAwesome, at(a)) { close(); sp.similar(e) }
                CardAct.WHO -> MenuRow("ممثلاته", Icons.Filled.Person, at(a), value = people.joinToString(", ") { it.name }) {
                    if (people.size == 1) { close(); sp.performer(people[0].id) } else { last = a; page = Page.WHO }
                }
                CardAct.STUDIO -> MenuRow("الاستديو", Icons.Filled.Business, at(a), value = e.studio) { close(); sp.studio(e.studio) }
                CardAct.CHANNEL -> MenuRow("تابع القناة", Icons.Filled.Subscriptions, at(a)) { close(); site?.let(sp::follow) }
                CardAct.WHAT -> MenuRow("وش هذا الفيديو؟", Icons.Filled.ImageSearch, at(a)) { close(); site?.let { WhatIsThis.open(it.page, it.title, e.performerIds) } }
                CardAct.PAGE -> MenuRow("صفحة العمل", Icons.Filled.Info, at(a)) { close(); if (pageKey != null) sp.openWork(pageKey) else sp.openPage(e, null) }
                CardAct.OLD_COPY -> MenuRow("رجّع النسخة القديمة", Icons.AutoMirrored.Filled.Undo, at(a)) { close(); e.page?.let { com.favlib.tv.sites.Upgrades.undo(it) }; sp.say("رجّعت القديمة، وما راح أبدّلها") }
                CardAct.NOT_SUGGEST -> MenuRow("لا تقترح لي هذا", Icons.Filled.NotInterested, at(a)) {
                    close(); SiteMarks.ignore(Ignored.key(e), true, e.title); sp.say(TURNED_AWAY); onGone()
                }
                CardAct.NOT_HER -> MenuRow("مو ${people.firstOrNull()?.name ?: "هي"}", Icons.Filled.PersonOff, at(a)) {
                    close(); val pid = e.performerIds.firstOrNull(); if (site != null && pid != null) SiteMarks.notHer(site, pid)
                }
                CardAct.HIDE -> MenuRow("أخفه", Icons.Filled.VisibilityOff, at(a), danger = true) { close(); site?.let { SiteMarks.hide(it) } }
            }
        }
    }
}

/** What a card is as one of «التالي». */
private fun nextItem(e: BrowseEntry): WatchItem? {
    val page = e.page ?: e.siteHit?.page
    if (page != null && e.workKey == null)
        return WatchItem(SitePlay.historyKey(page), HitRules.display(e.title), e.date, e.siteHit?.thumb?.ifEmpty { null } ?: e.poster, e.performerIds, studio = e.siteHit?.site?.name ?: e.siteName)
    e.itemKey?.let { k -> WatchCache.get(k) }?.let { return it }
    return e.workKey?.let { Graph.library.work(it) }?.let { LineStore.of(it) }
}

private const val TURNED_AWAY = "ما عاد يطلع لك في الاقتراحات. ترجّعه من الإعدادات"

/** «كل المصادر»: his files, Real-Debrid and the add-ons, every copy on the sites. */
@Composable
private fun SourcesPage(e: BrowseEntry, sp: SmartPlay, frames: () -> Unit, back: () -> Unit, close: () -> Unit) {
    val copies = remember(e.page, e.siteHit) {
        e.siteHit?.let { SitePlay.note(listOf(it)) }
        e.page?.let { SitePlay.options(it) }.orEmpty()
    }
    val cloud = e.workKey != null && e.workKey in Cloud.state.value.works
    val addons = e.page == null || e.workKey != null || e.itemKey != null
    val lost = e.siteHit?.takeIf { Rescue.lost(it.page) }
    MenuPanel("كل المصادر", back, note = e.title) { first ->
        var taken = false
        fun at(): Modifier = if (taken) Modifier else { taken = true; Modifier.focusRequester(first) }
        if (cloud) MenuRow("من ملفاتي في MEGA", Icons.Filled.Cloud, at()) { close(); sp.cloud(e) }
        if (addons) MenuRow("ريل ديبريد والإضافات", Icons.Filled.Bolt, at(), sub = "كل الروابط واختر بنفسك") { close(); sp.addons(e) }
        if (copies.size > 1) {
            if (cloud || addons) MenuLine()
            MenuRow("قارنها بالصور", Icons.Filled.Compare, at(), sub = "لقطة من كل نسخة وحجمها", onClick = frames)
            for ((i, h) in copies.withIndex()) {
                val px = SourceChoice.quality(h)
                MenuRow(h.site.name, Icons.Filled.Language, at(), sub = listOf(if (i == 0) "المقترح" else "", if (px > 0) "${px}p" else "", Fmt.duration(h.durSec)).filter { it.isNotEmpty() }.joinToString("   ")) {
                    close(); sp.choose(copies.first(), h)
                }
            }
        } else MenuRow(if (e.page != null) "صفحته في الموقع" else "من المواقع", Icons.Filled.Language, at(), sub = if (e.page != null) e.siteName.ifEmpty { null } else enabledSitesLine()) { close(); sp.sites(e) }
        if (lost != null) { MenuLine(); MenuRow("دوّر له نسخة", Icons.Filled.TravelExplore, at(), sub = Rescue.GONE) { close(); sp.rescue(lost) } }
    }
}

@Composable
private fun PersonMenu(t: CardMenu.OnPerson, nav: AppNav, onGone: () -> Unit, close: () -> Unit) {
    val ctx = LocalContext.current
    var rating by remember { mutableStateOf(false) }
    val p = remember(t.id) { if (t.known) runCatching { Graph.library.performer(t.id) }.getOrNull() else null }
    if (rating && p != null) {
        StarPickerDialog("تقييمك لـ ${p.name}", p.rating, onDismiss = { rating = false }, onSave = { v -> Graph.library.ratePerformer(p.id, v); close() })
        return
    }
    MenuPanel(t.name, close, again = rating) { first ->
        personMenu(p != null, p?.photos?.isNotEmpty() == true, t.suggested).forEachIndexed { i, acts ->
            if (i > 0) MenuLine()
            for (a in acts) when (a) {
                PersonAct.OPEN -> MenuRow(if (p != null) "افتح ملفها" else "افتح", Icons.Filled.Person, Modifier.focusRequester(first), primary = true) { close(); t.open() }
                PersonAct.CHANNEL -> MenuRow("شغّل قناتها", Icons.Filled.LiveTv) { close(); nav.channel(Channel.PERSON, t.id) }
                PersonAct.CLIPS -> MenuRow("شغّل مقاطعها", Icons.Filled.Slideshow) {
                    close(); nav.openClipLine(ClipSession.Strip(emptyList(), "جلسة ${t.name}", focus = ClipFocus("pf", t.id, t.name), handsFree = true))
                }
                PersonAct.FAV -> { val on = p?.fav == true; MenuRow(Say.fav(on), if (on) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder) { close(); Graph.library.setFav(t.id, !on) } }
                PersonAct.RATE -> MenuRow(Say.rateHer((p?.rating ?: 0.0) > 0), Icons.Filled.Star) { rating = true }
                PersonAct.ALBUM -> MenuRow("ألبومها", Icons.Filled.PhotoLibrary) { close(); nav.album(t.id, 0) }
                PersonAct.PIN -> PinButton(MyRow(RowKind.PERFORMER.id, t.id, t.name), Modifier.fillMaxWidth().height(37.dp), dense = true)
                PersonAct.NOT_SUGGEST -> MenuRow("لا تقترح لي هذا", Icons.Filled.NotInterested) {
                    close(); SiteMarks.ignore(t.key, true, t.name)
                    Toast.makeText(ctx.applicationContext, TURNED_AWAY, Toast.LENGTH_SHORT).show()
                    onGone()
                }
            }
        }
    }
}
