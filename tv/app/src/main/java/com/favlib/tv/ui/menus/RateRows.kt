package com.favlib.tv.ui.menus

/** Where a work is rated: the dialog, or the card of a player after the end. */
enum class RatePlace { SHEET, PLAYER }

/**
 * The lines of the rating of a work, in their one order: the phone has the same (FavCore/RateRows.swift, same tests). A new
 * question is a new entry here first.
 */
enum class RateRow {
    STARS, WHEN, FX;

    companion object {
        /** [rateable]: a work of the library or a site video. [fx]: he turned the private mark on here. */
        fun shown(p: RatePlace, rateable: Boolean, fx: Boolean): List<RateRow> = entries.filter {
            when (it) { STARS -> rateable; WHEN -> rateable && p == RatePlace.SHEET; FX -> rateable && fx }
        }
    }
}
