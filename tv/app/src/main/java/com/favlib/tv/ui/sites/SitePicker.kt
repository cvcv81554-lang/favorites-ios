package com.favlib.tv.ui.sites

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.DoneAll
import androidx.compose.material.icons.filled.RemoveDone
import androidx.compose.material.icons.filled.Star
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.Icon
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.sites.SiteDef
import com.favlib.tv.sites.SiteResult
import com.favlib.tv.sites.SiteState
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.ui.theme.Space
import com.favlib.tv.ui.watch.CardBadge
import kotlinx.coroutines.delay

/** How a site did on its last search, for the picker: the words and their tone. */
internal enum class PickTone { OK, WARN, BAD, NONE }

internal data class PickStatus(val text: String, val tone: PickTone)

/** «يشتغل · لقى 12», «تعذّر · 404», «محجوب · 403», «ما جرّبته للحين» (pure, tested). */
internal fun pickStatus(r: SiteResult?): PickStatus {
    if (r == null) return PickStatus("ما جرّبته للحين", PickTone.NONE)
    val why = if (r.why.isNotEmpty()) " · ${r.why}" else ""
    return when (r.state) {
        SiteState.OK -> PickStatus("يشتغل · آخر بحث لقى ${r.count}", PickTone.OK)
        SiteState.EMPTY -> PickStatus("يشتغل · آخر بحث ما لقى شي", PickTone.OK)
        SiteState.BLOCKED -> PickStatus("محجوب$why", PickTone.BAD)
        SiteState.OFFLINE -> PickStatus("ما يفتح$why", PickTone.BAD)
        SiteState.TIMEOUT -> PickStatus("تعذّر · ما رد في وقته", PickTone.WARN)
        SiteState.ERROR -> PickStatus("تعذّر$why", PickTone.WARN)
    }
}

/** The sites of the shortcut «الأساسية»: the catalog before the Dec 2026 additions. */
internal fun basicSites(): Set<String> = Sites.all.filterNot { it.defaultOff }.map { it.id }.toSet()

/**
 * «اختيار المواقع»: every site with an on/off switch and how it did last time. Searches, the «من المواقع» tab and the
 * play choice use only the sites that are on. Saved at once on the TV ([Sites.setEnabled]); D-pad: shortcuts on top,
 * then two columns of sites, «تم» at the bottom (Back closes too).
 */
@Composable
fun SitePickerDialog(onDismiss: () -> Unit) {
    val enabled by Sites.enabled.collectAsState()
    val health by Sites.health.collectAsState()
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier.width(880.dp).background(Fav.surface, Radius.panel).padding(Space.xl),
            verticalArrangement = Arrangement.spacedBy(Space.m),
        ) {
            Text("اختيار المواقع", style = FavType.section, color = Fav.text)
            val on = Sites.all.count { it.id in enabled }
            Text(
                if (on == 0) "كل المواقع مقفلة — ما راح أدوّر في أي موقع لين تشغّل واحد."
                else "مفعّل $on من ${Sites.all.size}. البحث وتبويب «من المواقع» يستخدمون المفعّلة بس، والاختيار ينحفظ على التلفزيون.",
                style = FavType.meta, color = if (on == 0) Fav.gold else Fav.muted,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(Space.s)) {
                FavChip("كل المواقع", enabled.size == Sites.all.size, { Sites.setAllEnabled(Sites.all.map { it.id }.toSet()) },
                    Modifier.focusRequester(first), icon = Icons.Filled.DoneAll)
                FavChip("الأساسية", enabled == basicSites(), { Sites.setAllEnabled(basicSites()) }, icon = Icons.Filled.Star)
                FavChip("ولا شي", enabled.isEmpty(), { Sites.setAllEnabled(emptySet()) }, icon = Icons.Filled.RemoveDone)
            }
            LazyVerticalGrid(
                columns = GridCells.Fixed(2),
                modifier = Modifier.fillMaxWidth().heightIn(max = 400.dp),
                contentPadding = PaddingValues(vertical = Space.xs),
                horizontalArrangement = Arrangement.spacedBy(Space.m),
                verticalArrangement = Arrangement.spacedBy(Space.s),
            ) {
                items(Sites.all, key = { it.id }) { d ->
                    val isOn = d.id in enabled
                    SiteToggle(d, isOn, pickStatus(health[d.id])) { Sites.setEnabled(d.id, !isOn) }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                FavButton("تم", onDismiss, primary = true)
            }
        }
    }
    LaunchedEffect(Unit) { delay(60); first.tryFocus() }
}

@Composable
private fun SiteToggle(d: SiteDef, on: Boolean, st: PickStatus, onToggle: () -> Unit) {
    Surface(
        onClick = onToggle,
        modifier = Modifier.fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(Radius.card),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (on) Fav.surface2 else Fav.bg,
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2,
            pressedContentColor = Fav.text,
        ),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(BorderStroke(3.dp, Fav.gold), shape = Radius.card)),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.02f),
    ) {
        Row(Modifier.padding(horizontal = Space.l, vertical = Space.s), verticalAlignment = Alignment.CenterVertically) {
            Icon(
                if (on) Icons.Filled.CheckBox else Icons.Filled.CheckBoxOutlineBlank, contentDescription = null,
                tint = if (on) Fav.gold else Fav.muted, modifier = Modifier.size(26.dp),
            )
            Spacer(Modifier.width(Space.m))
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(d.name, style = FavType.cardTitle, color = if (on) Fav.text else Fav.muted, maxLines = 1)
                    if (d.official) { Spacer(Modifier.width(Space.s)); CardBadge("رسمي", fg = Fav.gold) }
                    if (d.defaultOff) { Spacer(Modifier.width(Space.s)); CardBadge("جديد") }
                }
                Spacer(Modifier.height(2.dp))
                Text(
                    st.text, style = FavType.meta, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    color = when (st.tone) {
                        PickTone.OK -> Fav.ok
                        PickTone.WARN -> Fav.gold
                        PickTone.BAD -> Fav.rose
                        PickTone.NONE -> Fav.muted
                    },
                )
            }
        }
    }
}

/** The picker's entry line: «7 من 24 موقع» (buttons of the watch tab, the results screen and settings). */
fun pickerLabel(enabled: Set<String>): String = "اختيار المواقع · ${Sites.all.count { it.id in enabled }} من ${Sites.all.size}"

