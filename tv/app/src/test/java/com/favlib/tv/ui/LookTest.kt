package com.favlib.tv.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import com.favlib.tv.ui.components.PageScroll
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.Palette
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LookTest {
    private fun contrast(a: Color, b: Color): Float {
        val (x, y) = listOf(a.luminance(), b.luminance()).sortedDescending()
        return (x + 0.05f) / (y + 0.05f)
    }

    @Test fun everyPaletteIsReadable() {
        for (p in Palette.all) {
            for (ground in listOf(p.bg, p.surface, p.surface2)) assertTrue("${p.id}: muted text", contrast(p.muted, ground) >= 4.5f)
            assertTrue("${p.id}: accent", contrast(p.gold, p.bg) >= 4.5f)
            assertTrue("${p.id}: text on the filled choice", contrast(Fav.text, p.wine) >= 4.5f)
        }
        assertTrue(contrast(Fav.onFocus, Fav.focus) >= 7f)
    }

    @Test fun palettesHaveTheirOwnIds() = assertEquals(listOf("wine", "black", "night", "emerald", "picture"), Palette.all.map { it.id })

    @Test fun aPageThatFitsDoesNotMove() {
        assertEquals(0f, PageScroll.calculateScrollDistance(0f, 200f, 1080f), 0f)
        assertEquals(0f, PageScroll.calculateScrollDistance(800f, 280f, 1080f), 0f)
        assertTrue(PageScroll.calculateScrollDistance(900f, 280f, 1080f) > 0f)
        assertTrue(PageScroll.calculateScrollDistance(-40f, 280f, 1080f) < 0f)
    }
}
