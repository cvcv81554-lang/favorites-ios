package com.favlib.tv.data

import java.util.Calendar

/**
 * «شفته من زمان»: seen, and not a new watch (docs/RATING-WORKS.md). `wo` = "old" or a year; the day (`wd`) wins when there is one.
 * Pure; the phone's FavCore/OldWatch.swift has the same rules and the same tests: change both.
 */
object OldWatch {
    const val LONG = "old"

    fun clean(s: String): String = when {
        s == LONG -> s
        s.length == 4 && s.all { it in '0'..'9' } && s.toInt() in 1950..2200 -> s
        else -> ""
    }
    /** Two copies of a work: a year says more than «من زمان», the earlier one was the first time. */
    fun better(a: String, b: String): String {
        val x = clean(a); val y = clean(b)
        return when { x.isEmpty() -> y; y.isEmpty() -> x; x == LONG -> y; y == LONG -> x; else -> minOf(x, y) }
    }
    /**
     * Is an entry of the watch history taken out when he says «من زمان» of its work? Stopped half way, or finished by a mark of his hand.
     * One that ended in a player (it has a length) is a real watch with its day: it stays.
     */
    fun closes(pos: Double, len: Double, done: Boolean): Boolean = if (done) len <= 0 else pos > 0
    fun label(wo: String): String = when (val c = clean(wo)) { "" -> ""; LONG -> "شفته من زمان"; else -> "شفته $c" }
    /** For «سنة…», newest first. */
    fun choices(year: Int = Calendar.getInstance().get(Calendar.YEAR), count: Int = 25): List<Int> = List(count) { year - it }
}
