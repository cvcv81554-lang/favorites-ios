package com.favlib.tv.ui.sites

import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.components.MenuDialog
import com.favlib.tv.ui.components.panel
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Language
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.sites.SiteQuery
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay

/**
 * Asked every time a work is played: Real-Debrid / add-ons, or the video sites.
 * The option picked last time has the focus, so OK twice repeats the usual choice.
 */
@Composable
fun SourceChoiceDialog(
    title: String,
    rdLabel: String = "ريل ديبريد والإضافات",
    rdSub: String? = null,
    onCloud: (() -> Unit)? = null,
    onRd: () -> Unit,
    onSites: () -> Unit,
    onDismiss: () -> Unit,
) {
    val rdFocus = remember { FocusRequester() }
    val sitesFocus = remember { FocusRequester() }
    MenuDialog(onDismiss) {
        Column(
            Modifier.panel(460.dp), verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text("من وين تبغى تشغّل؟", style = FavType.section, color = Fav.text, modifier = Modifier.padding(start = 16.dp))
            if (title.isNotBlank()) Text(title, style = FavType.meta, color = Fav.muted, maxLines = 2, modifier = Modifier.padding(start = 16.dp))
            Spacer(Modifier.height(6.dp))
            if (onCloud!=null) FavButton("من ملفاتي في MEGA",onCloud,Modifier.fillMaxWidth())
            FavButton(rdLabel, { Sites.lastChoice = "rd"; onRd() }, Modifier.fillMaxWidth().focusRequester(rdFocus),
                icon = Icons.Filled.Bolt, primary = true, sub = rdSub)
            FavButton("من المواقع", { Sites.lastChoice = "sites"; onSites() }, Modifier.fillMaxWidth().focusRequester(sitesFocus),
                icon = Icons.Filled.Language, sub = enabledSitesLine())
        }
    }
    LaunchedEffect(Unit) {
        delay(60)
        if (Sites.lastChoice == "sites") sitesFocus.tryFocus() else rdFocus.tryFocus()
    }
}

/** The sites that are really on («Eporner · SpankBang · …»), for the «من المواقع» sub-line. */
fun enabledSitesLine(max: Int = 4): String {
    val on = Sites.enabled.value
    val names = Sites.all.filter { it.id in on }.map { it.name }
    if (names.isEmpty()) return "كل المواقع مطفية، شغّلها من الإعدادات"
    return names.take(max).joinToString("، ") + if (names.size > max) " +${names.size - max}" else ""
}

/**
 * Builds the site query for a library work. A work's `du` is in minutes (backup format) while the sites give
 * seconds: small values are taken as minutes.
 */
fun siteQueryFor(title: String, performers: List<String>, studio: String, durSec: Int, source: String = "") =
    SiteQuery(title = title, performers = performers, studio = studio, durSec = if (durSec in 1..400) durSec * 60 else durSec, source = source)
