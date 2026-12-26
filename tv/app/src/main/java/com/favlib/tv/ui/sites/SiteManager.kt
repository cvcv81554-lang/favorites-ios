package com.favlib.tv.ui.sites

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay

/** «إدارة المواقع»: which sites are asked, in which order, and new ones. Nothing changes before «احفظ». */
@Composable
internal fun SiteManager(enabled: Set<String>, open: (String, String) -> Unit, close: () -> Unit) {
    val mine by com.favlib.tv.sites.UserSites.sites.collectAsState()
    val check by com.favlib.tv.sites.UserSites.check.collectAsState()
    var adding by remember { mutableStateOf(false) }
    if (adding) { com.favlib.tv.ui.sites.AddSiteDialog(open) { adding = false }; return }
    var ordered by remember(mine) { mutableStateOf(SourceChoice.ordered()) }
    val stats by SourceChoice.stats.collectAsState()
    val totals by SourceChoice.works.collectAsState()
    val logs by com.favlib.tv.sites.SiteHealth.logs.collectAsState()
    var changed by remember { mutableStateOf(false) }
    var draft by remember(enabled) { mutableStateOf(enabled) }
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxHeight().panel(690.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("إدارة المواقع", style = FavType.section, color = Fav.text)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                FavButton("الكل", { draft = Sites.all.map { it.id }.toSet() - Sites.dead }, dense = true)
                FavButton("الأساسية", { draft = Sites.basic }, dense = true)
                FavButton("ولا واحد", { draft = emptySet() }, dense = true)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                FavButton("أضف موقع", { adding = true }, icon = Icons.Filled.Add, dense = true)
                val running = check?.running == true
                FavButton(if (running) "وقّف الفحص" else "افحص المواقع",
                    { if (running) com.favlib.tv.sites.UserSites.stopCheck() else com.favlib.tv.sites.UserSites.checkAll() }, icon = Icons.Filled.Refresh, dense = true)
                Text(
                    check?.let { c -> (if (c.running) "فحصت ${c.done} من ${c.total}" else "خلص الفحص: ${c.done} من ${c.total}") + "، اشتغل ${c.ok}" }
                        ?: "يجرّب كل المواقع ومعها دفعة جديدة، ويشغّل اللي يرد",
                    color = Fav.muted, style = MaterialTheme.typography.bodySmall, maxLines = 2,
                )
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                items(ordered, key = { it.id }) { site ->
                    val on = site.id in draft
                    val index = ordered.indexOf(site)
                    val hint = if (site.id in Sites.dead) "، سكّر" else if (site.id in Sites.optional) "، تجريبي" else if (site.id.startsWith("u.")) "، مضاف" else ""
                    val m = stats[site.id] ?: com.favlib.tv.sites.SiteStats()
                    val success = if (m.attempts == 0) "ما جرّبته" else "نجح ${100 * m.starts / m.attempts}٪ من ${m.attempts}"
                    val speed = if (m.starts == 0) "" else "، يبدأ خلال ${m.mean / 100 / 10.0} ث"
                    fun move(delta: Int) {
                        val target = (index + delta).coerceIn(0, ordered.lastIndex)
                        if (target == index) return
                        ordered = ordered.toMutableList().apply { add(target, removeAt(index)) }
                        changed = true
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            FavChip("${index + 1}  " + site.name + hint, on, { draft = if (on) draft - site.id else if (site.id in Sites.dead) draft else draft + site.id },
                                modifier = if (index == 0) Modifier.focusRequester(first) else Modifier,
                                secondary = if (!on) "مقفّل" else if (logs[site.id]?.let { it.paused > 0 } == true) "موقوف" else "شغّال", dense = true, line = false)
                            FavButton("هذا بس", { draft = setOf(site.id) }, dense = true)
                            FavButton("", { move(-1) }, icon = Icons.Filled.KeyboardArrowUp, dense = true)
                            FavButton("", { move(1) }, icon = Icons.Filled.KeyboardArrowDown, dense = true)
                        }
                        Text("${totals[site.id] ?: 0} عمل بهالجلسة، $success$speed", color = Fav.muted, style = FavType.meta, modifier = Modifier.padding(start = 11.dp))
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FavButton("احفظ (${draft.size})", { SourceChoice.save(if (changed) ordered.map { it.id } else SourceChoice.order.value, SourceChoice.full.value); Sites.select(draft); close() }, primary = true, dense = true)
                FavButton("إلغاء", close, dense = true)
            }
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}
