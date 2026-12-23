package com.favlib.tv.ui.sites

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.sites.SiteTest
import com.favlib.tv.sites.SiteWeb
import com.favlib.tv.sites.UserSites
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.QrCode
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay

/** «أضف أي موقع»: a QR for the phone or the remote's keyboard on one side, the added sites and their test on the other. */
@Composable
internal fun AddSiteDialog(open: ((String, String) -> Unit)?, /** Opened to follow a channel by its address. */ channels: Boolean = false, close: () -> Unit) {
    val said by com.favlib.tv.sites.Follows.said.collectAsState()
    val sites by UserSites.sites.collectAsState()
    val testing by UserSites.testing.collectAsState()
    val info by Graph.pairing.pairInfo.collectAsState()
    val token = remember { SiteWeb.open() }
    DisposableEffect(Unit) { onDispose { SiteWeb.close() } }
    var text by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    val first = remember { FocusRequester() }
    // the field takes focus only once the button had it: else the dialog opens with the keyboard over it
    var armed by remember { mutableStateOf(false) }
    fun add() { if (text.isNotBlank()) { if (channels) { note = ""; com.favlib.tv.sites.Follows.add(text) } else note = UserSites.add(text); text = "" } }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Row(
            Modifier.width(820.dp).fillMaxHeight().background(Fav.surface, RoundedCornerShape(20.dp)).padding(24.dp),
            horizontalArrangement = Arrangement.spacedBy(28.dp),
        ) {
            Column(Modifier.width(290.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(if (channels) "تابع قناة أو استديو" else "أضف أي موقع", style = FavType.section, color = Fav.text)
                info?.let { pi ->
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        QrCode("http://${pi.h}:${pi.p}/sites?t=$token", 170.dp)
                        Text("صوّره بجوالك والصق الرابط (نفس الواي فاي)", style = MaterialTheme.typography.bodyMedium, color = Fav.text, textAlign = TextAlign.Center)
                    }
                }
                Text("أو اكتبه بالريموت", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                var focus by remember { mutableStateOf(false) }
                BasicTextField(
                    text, { text = it.take(300) },
                    Modifier.focusProperties { canFocus = armed }.fillMaxWidth().border(2.dp, if (focus) Fav.gold else Fav.line, RoundedCornerShape(8.dp)).padding(10.dp).onFocusChanged { focus = it.isFocused },
                    singleLine = true, textStyle = MaterialTheme.typography.bodyLarge.copy(color = Fav.text, textDirection = TextDirection.Ltr),
                    cursorBrush = SolidColor(Fav.gold),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { add() }),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    FavButton("أضف", { add() }, Modifier.focusRequester(first), icon = Icons.Filled.Add, primary = true, dense = true)
                    FavButton("رجوع", close, dense = true)
                }
                (if (channels || note.startsWith("هذي قناة")) said.ifEmpty { note } else note).let { t -> if (t.isNotEmpty()) Text(t, style = MaterialTheme.typography.bodyMedium, color = Fav.gold) }
            }
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (channels) item {
                    Text("افتح صفحة القناة أو الاستديو في موقعها وانسخ رابطها. مثل: صفحة قناة، استديو، أو صاحب فيديوهات.", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
                } else if (sites.isEmpty()) item {
                    Text("ما أضفت مواقع للحين. أول ما تضيف واحد أدوّر على بحثه وأجرّبه وأشغّله لحالي.", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
                }
                if (!channels) items(sites.sortedWith(compareBy({ it.ready }, { -it.at })), key = { it.host }) { s ->
                    val busy = s.host in testing
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(s.name.ifEmpty { s.host } + " · " + s.host, style = FavType.cardTitle, color = Fav.text, maxLines = 1)
                        Text(
                            when {
                                busy -> "أفحصه الحين…"
                                s.paused -> "وقّفته لأنه تعطّل، وأجرّبه كل يوم"
                                else -> s.test.label
                            },
                            style = FavType.meta, color = if (!busy && !s.paused && s.test.searchable) Fav.ok else Fav.muted, maxLines = 2,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (open != null && s.base.isNotEmpty() && s.test != SiteTest.REFUSED) FavButton("افتحه", { open(s.base + "/", s.name) }, icon = Icons.Filled.Language, dense = true)
                            if (!busy && s.test != SiteTest.REFUSED) FavButton("افحصه", { UserSites.test(s.host) }, icon = Icons.Filled.Refresh, dense = true)
                            FavButton("احذفه", { first.tryFocus(); UserSites.remove(s.host) }, icon = Icons.Filled.Delete, dense = true)
                        }
                    }
                }
            }
        }
        LaunchedEffect(Unit) { delay(80); first.tryFocus(); delay(120); armed = true }
    }
}
