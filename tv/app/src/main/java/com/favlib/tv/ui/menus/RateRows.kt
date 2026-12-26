package com.favlib.tv.ui.menus

/** Where a work is rated: the dialog, the card of a player after the end, or «قيّم القديم». */
enum class RatePlace { SHEET, PLAYER, SESSION }

/**
 * The lines of the rating of a work, in their one order: the phone has the same (FavCore/RateRows.swift, same tests). A new
 * question is a new entry here first.
 */
enum class RateRow {
    STARS, WHEN, FX, REDO,
    /** Behind «أكثر». */ HEAT, LIKE, HER;

    companion object {
        /** [rateable]: a work of the library or a site video. [fx]: he turned the private mark on here. [cast]: performers in it. */
        fun shown(p: RatePlace, rateable: Boolean, fx: Boolean, seen: Boolean = false, cast: Int = 1, more: Boolean = false): List<RateRow> = if (!rateable) emptyList() else entries.filter {
            when (it) {
                STARS, REDO -> true
                WHEN -> p == RatePlace.SHEET && (!seen || more)
                FX -> fx
                HEAT -> fx && more
                LIKE -> more
                HER -> more && cast > 1
            }
        }
    }
}

/** «وش عجبك؟»: four that stay, then up to three tags of the work; what he chose before stays visible. */
object LikeChoice {
    val FIXED = listOf("her" to "هي", "perf" to "الأداء", "story" to "القصة", "photo" to "التصوير")
    fun all(tags: List<String>, had: List<String> = emptyList()): List<Pair<String, String>> =
        FIXED + (tags.filter { it.isNotBlank() }.take(3) + had.filter { it.startsWith("#") }.map { it.drop(1) }).distinct().map { "#$it" to it }
}
