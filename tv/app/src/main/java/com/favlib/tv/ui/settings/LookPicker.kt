package com.favlib.tv.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.PictureCard
import com.favlib.tv.ui.components.enterAtStart
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberRowStart
import com.favlib.tv.ui.components.rowStart
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavLook
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Palette

/** «الشكل»: a small picture of the app in each palette; OK paints the whole app with it at once. */
@Composable
fun LookPicker(mem: FocusMemory, /** For the one in use. */ chosen: Modifier = Modifier) {
    val start = rememberRowStart()
    Row(Modifier.offset(x = -Dims.ring).enterAtStart(start), horizontalArrangement = Arrangement.spacedBy(Dims.gap)) {
        for (p in Palette.all) {
            val on = FavLook.chosen.id == p.id
            PictureCard(
                { FavLook.choose(p) }, if (on) chosen.rowStart(start) else Modifier.focusKey(mem, "look:${p.id}"), selected = on, frame = Modifier.size(88.dp, 53.dp),
                picture = { if (p.id == "picture") Changing() else Sample(p, Modifier.fillMaxSize()) },
                text = {
                    Text(p.name, style = FavType.badge, color = if (on) Fav.text else Fav.muted, textAlign = TextAlign.Center, maxLines = 2, modifier = Modifier.padding(top = 7.dp).width(88.dp))
                },
            )
        }
    }
}

/** A page in small: its name, a line of words, two pictures and the accent under a tab. */
@Composable
private fun Sample(p: Palette, modifier: Modifier) {
    Column(modifier.background(p.bg).padding(9.dp), verticalArrangement = Arrangement.SpaceBetween) {
        Bar(Fav.text, 34)
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) { Bar(p.gold, 14); Bar(p.muted, 20) }
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            for (c in listOf(p.surface2, p.wine)) Box(Modifier.size(30.dp, 17.dp).background(c, RoundedCornerShape(3.dp)))
        }
    }
}

@Composable
private fun Bar(c: Color, w: Int) = Box(Modifier.width(w.dp).height(4.dp).background(c, RoundedCornerShape(2.dp)))

/** «يتغير مع الصورة»: three pictures' colours side by side. */
@Composable
private fun Changing() = Row(Modifier.fillMaxSize()) {
    for (c in listOf(Color(0xFF3E6FA8), Color(0xFF9A4B52), Color(0xFF3F8F6B))) Sample(FavLook.tinted(c), Modifier.weight(1f).fillMaxHeight())
}
