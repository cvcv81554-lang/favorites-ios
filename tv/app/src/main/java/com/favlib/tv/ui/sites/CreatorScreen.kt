package com.favlib.tv.ui.sites

import com.favlib.tv.ui.components.ButtonLook
import androidx.compose.runtime.CompositionLocalProvider
import com.favlib.tv.ui.components.LocalButtons
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.components.panel
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.sites.CreatorCatalog
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.FavNav
import com.favlib.tv.ui.components.*
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.time.LocalDate

@Composable
internal fun CreatorScreen(nav: AppNav, preselected: String?, close: () -> Unit) {
    val library by Graph.library.snapshot.collectAsState()
    val clips by Graph.clips.phoneClips.collectAsState()
    val people = remember(library,preselected) {
        library.performers.filter { CreatorCatalog.eligible(it) }.distinctBy { it.id }
            .sortedWith(compareByDescending<com.favlib.tv.data.Performer> { it.id == preselected }
                .thenByDescending { it.fav }.thenByDescending { it.rating })
    }
    var current by remember { mutableStateOf(preselected) }
    val p = people.firstOrNull { it.id == current } ?: people.firstOrNull()
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxHeight().panel(740.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("منصات ممثلاتي", color = Fav.text, style = FavType.section)
            if (p == null) {
                Text("ما فيه ممثلات بعمر مؤكّد في مكتبتك", color = Fav.muted)
                FavButton("رجوع", close)
                return@Column
            }
            LazyRow(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                items(people, key = { it.id }) { person ->
                    FavChip(person.name, person.id == p.id, { current = person.id },
                        modifier = if (person == people.first()) Modifier.focusRequester(first) else Modifier, dense = true)
                }
            }
            LaunchedEffect(Unit) { delay(80); first.tryFocus() }
            key(p.id) {
                var platform by remember { mutableStateOf("") }
                var qr by remember { mutableStateOf("") }
                var fetchEmpire by remember { mutableStateOf(0) }
                val local by produceState(emptyList<CreatorCatalog.Card>(), library, clips) {
                    value = withContext(Dispatchers.Default) { CreatorCatalog.local(p,library,clips,LocalDate.now()) }
                }
                val remote by produceState(CreatorCatalog.Result(emptyList(),"أدوّر على روابط رسمية…"),p) {
                    value = CreatorCatalog.remote(p)
                }
                val empire by produceState(CreatorCatalog.Result(emptyList(),""),fetchEmpire) {
                    if (fetchEmpire > 0) {
                        value = CreatorCatalog.Result(emptyList(),"أراجع AdultEmpire…")
                        value = CreatorCatalog.empire(p)
                    }
                }
                val rows = remember(local,remote,empire,platform) {
                    (local + remote.items + empire.items).filter { platform.isEmpty() || it.platform == platform }
                        .distinctBy { it.work.ifEmpty { it.clip.ifEmpty { it.link } } }
                        .sortedByDescending { it.date }
                }
                LazyRow(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    items(listOf("") + CreatorCatalog.hosts.values.distinct()) { provider ->
                        FavChip(provider.ifEmpty { "الكل" }, provider == platform, { platform = provider }, dense = true)
                    }
                }
                Text(remote.info, style = FavType.meta, color = Fav.muted, maxLines = 2)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    FavButton("راجع الاسم في AdultEmpire", { platform = "AdultEmpire"; fetchEmpire++ }, dense = true)
                    FavButton("رجوع",close,dense = true)
                }
                if (empire.info.isNotEmpty()) Text(empire.info, style = FavType.meta, color = Fav.muted, maxLines = 2)
                if (rows.isEmpty()) Text("ما لقينا أعمال أو حسابات موثّقة هنا للحين", style = FavType.meta, color = Fav.muted)
                CompositionLocalProvider(LocalButtons provides ButtonLook.MENU) { LazyColumn(Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    items(rows) { row ->
                        val type = when {
                            row.work.isNotEmpty() -> "من مكتبتك"
                            row.clip.isNotEmpty() -> "من مقاطعك"
                            row.profile -> "صفحة الممثلة"
                            else -> "رابط العمل"
                        }
                        FavButton(row.title, {
                            when {
                                row.work.isNotEmpty() -> { close(); nav.work(row.work) }
                                row.clip.isNotEmpty() && nav is FavNav -> { close(); nav.openClips(row.clip) }
                                row.link.isNotEmpty() -> qr = row.link
                            }
                        }, Modifier.fillMaxWidth(), sub = listOf(row.platform,type,row.date).filter { it.isNotEmpty() }.joinToString("   "))
                    }
                } }
                if (qr.isNotEmpty()) Dialog(onDismissRequest = { qr = "" }) {
                    Column(Modifier.panel(420.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text("امسح الرمز بالجوال لفتح الرابط الرسمي",color = Fav.text)
                        QrCode(qr,220.dp)
                        Text("بعض الأعمال تحتاج اشتراك عند المنصة", color = Fav.muted)
                        FavButton("رجوع", { qr = "" }, dense = true)
                    }
                }
            }
        }
    }
}
