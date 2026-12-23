@file:OptIn(ExperimentalLayoutApi::class)

package com.favlib.tv.ui.screens

import com.favlib.tv.ui.channel
import androidx.compose.material.icons.filled.LiveTv
import com.favlib.tv.ui.components.returning
import androidx.compose.runtime.collectAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cake
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.PersonOff
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Public
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Straighten
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.album
import com.favlib.tv.ui.components.CardShape
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavCard
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InfoChip
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.SectionHeader
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.StarPickerDialog
import com.favlib.tv.ui.components.Stars
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.initials
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.watch.PerformerWatchRow

private class PerfWorks(
    val today: String,
    val total: Int,
    val seenCount: Int,
    val newest: List<Work>,
    val unseen: List<Work>,
    val seen: List<Work>,
    val upcoming: List<Work>,
    /** Year of her first known release, "" when unknown. */
    val since: String,
)

@Composable
fun PerformerScreen(id: String, nav: AppNav) {
    val snap by rememberSnapshot()
    val original = remember(snap, id) { Graph.library.performer(id) }
    val cloud = com.favlib.tv.cloud.Cloud.state.collectAsState().value
    val p = if (id == cloud.person) original?.copy(photos=original.photos+cloud.photos) else original
    var connect by remember { mutableStateOf(false) }
    if (connect) com.favlib.tv.cloud.CloudDialog(id) { connect=false }
    val works by rememberDerived(snap, id) { x ->
        val all = x.worksOf(id)
        val released = all.filter { x.released(it) }
        PerfWorks(
            today = x.today,
            total = all.size,
            seenCount = all.count { it.seen },
            newest = released.sortedByDescending { it.date }.take(30),
            unseen = released.filter { !it.seen }.sortedByDescending { it.date },
            seen = all.filter { it.seen }.sortedByDescending { it.wd.ifEmpty { it.date } },
            upcoming = all.filter { x.upcoming(it) }.sortedBy { it.date.ifEmpty { "9999" } },
            since = released.map { it.date.take(4) }.filter { it.length == 4 }.minOrNull() ?: "",
        )
    }
    val mem = rememberFocusMemory()
    // First focus on «قيّمها» (an OK there opens a dialog), not on the favourite toggle.
    val rateFocus = remember { FocusRequester() }
    val backFocus = remember { FocusRequester() }
    var rating by remember { mutableStateOf(false) }

    if (p == null) {
        InitialFocus(null, backFocus)
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(
                Icons.Filled.PersonOff, "ما لقيتها في المكتبة", "يمكن انحذفت من جوالك في آخر مزامنة.",
                actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = backFocus,
            )
        }
        return
    }
    val listReady = works != null || !mem.returning
    InitialFocus(mem, rateFocus, ready = listReady)
    var photoIndex by rememberSaveable(id) { mutableIntStateOf(0) }
    val photo = p.photos.getOrNull(photoIndex) ?: p.cover
    val w = works
    val workSize = Dims.workW to Dims.workW * 0.5625f

    if (!listReady) { Box(Modifier.fillMaxSize()); return }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        item(key = "header") {
            Row(Modifier.bringIntoViewOnFocus().padding(start = Dims.padH, end = Dims.padH, top = 28.dp)) {
                FavImage(photo, 200.dp, 300.dp, Modifier.size(200.dp, 300.dp).clip(CardShape), placeholder = initials(p.name))
                Spacer(Modifier.width(28.dp))
                Column(Modifier.weight(1f)) {
                    Text(p.name, style = FavType.pageTitle, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (p.aliases.isNotBlank()) {
                        Text(p.aliases, style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Spacer(Modifier.height(8.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (p.rating > 0) {
                            Stars(p.rating, 20.dp)
                            Spacer(Modifier.width(8.dp))
                            Text(Fmt.one(p.rating), style = MaterialTheme.typography.titleMedium, color = Fav.text)
                        } else {
                            Text("بدون تقييم", style = FavType.meta, color = Fav.muted)
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Fmt.age(p.birth)?.let { InfoChip("$it سنة", icon = Icons.Filled.Cake) }
                        if (p.country.isNotBlank()) InfoChip(Fmt.country(p.country), icon = Icons.Filled.Public)
                        p.height?.let { if (it > 0) InfoChip("${it.toInt()} سم", icon = Icons.Filled.Straighten) }
                        if (p.statusLabel.isNotBlank()) InfoChip(p.statusLabel)
                        if (p.careerSrc.isNotBlank() && p.careerSrc != p.statusLabel) InfoChip(p.careerSrc)
                        for (t in p.tags.take(6)) InfoChip(t)
                    }
                    if (w != null && w.total > 0) {
                        Spacer(Modifier.height(14.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                            Figure("${w.total}", "أعمالها")
                            Figure("${w.seenCount}", "شفتها")
                            Figure("${w.unseen.size}", "ما شفتها")
                            if (w.since.isNotEmpty()) Figure(w.since, "أول عمل")
                        }
                    }
                    if (p.notes.isNotBlank()) {
                        Spacer(Modifier.height(10.dp))
                        Text(p.notes, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    Spacer(Modifier.height(18.dp))
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        // The label flips on OK, so the change is visible right away.
                        FavButton(
                            if (p.fav) "في المفضلة" else "أضف للمفضلة",
                            { Graph.library.setFav(p.id, !p.fav) },
                            Modifier.focusKey(mem, "fav"),
                            icon = if (p.fav) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
                            iconTint = if (p.fav) Fav.rose else null,
                        )
                        FavButton(
                            if (p.rating > 0) "غيّر التقييم" else "قيّمها",
                            { rating = true },
                            Modifier.focusRequester(rateFocus).focusKey(mem, "rate"),
                            icon = Icons.Filled.Star, primary = true,
                        )
                        if (p.photos.isNotEmpty()) FavButton("ألبومها", { nav.album(p.id, photoIndex) }, Modifier.focusKey(mem, "album"), icon = Icons.Filled.PhotoLibrary)
                        FavButton("قناتها", { nav.channel(com.favlib.tv.player.Channel.PERSON, p.id) }, Modifier.focusKey(mem, "channel"), icon = Icons.Filled.LiveTv)
                        com.favlib.tv.ui.components.PinButton(com.favlib.tv.watch.MyRow(com.favlib.tv.watch.RowKind.PERFORMER.id, p.id, p.name), Modifier.focusKey(mem, "pin"))
                    }
                }
                // The end side: her latest release, and the storage link under it.
                val latest = w?.newest?.firstOrNull()
                val canLink = (cloud.person.isBlank() || cloud.person == id) && com.favlib.tv.sites.CreatorCatalog.eligible(p)
                if (latest != null || canLink) {
                    Spacer(Modifier.width(24.dp))
                    Column(Modifier.width(Dims.workW)) {
                        if (latest != null) {
                            Text("آخر عمل لها", style = FavType.cardTitle, color = Fav.muted)
                            Spacer(Modifier.height(8.dp))
                            WorkCard(latest, { nav.work(latest.key) }, Modifier.focusKey(mem, "latest:${latest.key}"), today = w?.today.orEmpty())
                            Spacer(Modifier.height(12.dp))
                        }
                        if (canLink) FavButton(
                            "ربط التخزين السحابي", { connect = true }, Modifier.fillMaxWidth().focusKey(mem, "cloud"),
                            icon = Icons.Filled.Cloud, dense = true,
                        )
                    }
                }
            }
        }
        if (p.photos.size > 1) item(key = "photos") {
            Column(Modifier.bringIntoViewOnFocus().padding(top = 18.dp)) {
                SectionHeader("الصور", subtitle = "اختار صورة تطلع فوق · اضغط مطوّل تفتح كبيرة")
                LazyRow(
                    contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    itemsIndexed(p.photos, key = { i, ref -> "$i:$ref" }) { i, ref ->
                        PhotoThumb(ref, i == photoIndex, Modifier.focusKey(mem, "photo:$i"), { nav.album(p.id, i) }) { photoIndex = i }
                    }
                }
            }
        }
        if (w != null) {
            if (w.newest.isNotEmpty()) item(key = "new") {
                Shelf("أعمالها الجديدة", w.newest, { it.key }, allSize = workSize) { x ->
                    WorkCard(x, { nav.work(x.key) }, Modifier.focusKey(mem, "new:${x.key}"), today = w.today)
                }
            }
            if (w.unseen.isNotEmpty()) item(key = "unseen") {
                Shelf("ما شفتها", w.unseen, { it.key }, subtitle = "${w.unseen.size}") { x ->
                    WorkCard(x, { nav.work(x.key) }, Modifier.focusKey(mem, "un:${x.key}"), today = w.today)
                }
            }
            if (w.upcoming.isNotEmpty()) item(key = "upcoming") {
                Shelf("القادمة", w.upcoming, { it.key }) { x ->
                    WorkCard(x, { nav.work(x.key) }, Modifier.focusKey(mem, "up:${x.key}"), today = w.today)
                }
            }
            if (w.seen.isNotEmpty()) item(key = "seen") {
                Shelf("شفتها", w.seen, { it.key }, subtitle = "${w.seen.size}") { x ->
                    WorkCard(x, { nav.work(x.key) }, Modifier.focusKey(mem, "seen:${x.key}"), today = w.today)
                }
            }
        }
        item(key = "watch") { PerformerWatchRow(p.id, nav, mem) }
        item(key = "sites") { com.favlib.tv.ui.sites.SitePerformerRow(p.name, nav, mem, aliases = p.aliases) }
    }

    if (rating) {
        StarPickerDialog(
            title = "تقييمك لـ ${p.name}",
            initial = p.rating,
            onDismiss = { rating = false },
            onSave = { v -> Graph.library.ratePerformer(p.id, v); rating = false },
        )
    }
}

/** One number about her with its name under it. */
@Composable
private fun Figure(value: String, label: String) {
    Column {
        Text(value, style = FavType.section, color = Fav.text, maxLines = 1)
        Text(label, style = FavType.badge, color = Fav.muted, maxLines = 1)
    }
}

@Composable
private fun PhotoThumb(ref: String, selected: Boolean, modifier: Modifier, onLong: () -> Unit, onClick: () -> Unit) {
    FavCard(onClick, modifier.size(80.dp, 120.dp), onLongClick = onLong, selected = selected) {
        FavImage(ref, 80.dp, 120.dp, Modifier.size(80.dp, 120.dp))
    }
}
