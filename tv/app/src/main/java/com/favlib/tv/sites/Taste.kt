package com.favlib.tv.sites

import com.favlib.tv.data.LibrarySnapshot
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln

/**
 * What he likes, learned from what he did with videos: watched long, saved, closed at once, hid, and how he rated works
 * and performers. Pure (TasteTest); only orders results, never hides one.
 */
class Taste private constructor(private val words: Map<String, Double>, private val people: Map<String, Double>, private val sites: Map<String, Double>,
                                private val lengths: DoubleArray, private val own: Set<String>, val known: Boolean) {
    /** −1…1 and the word that weighed most for it. */
    fun of(h: SiteHit, who: List<String>, tags: List<String> = emptyList()): Pair<Double, String> {
        var s = 0.0; var top = 0.0; var why = ""
        val ws = tokens(h.title, own) + tags.flatMap { tokens(it, own) }
        for (w in ws) words[w]?.let { v -> s += v; if (v > top) { top = v; why = w } }
        if (ws.isNotEmpty()) s /= 1.0 + ln(1.0 + ws.size / 4.0)
        s += who.mapNotNull { people[it] }.maxOrNull() ?: 0.0
        s += sites[h.site.id] ?: 0.0
        if (h.durSec > 0) s += lengths[bucket(h.durSec)]
        return (2.0 / (1.0 + exp(-s)) - 1.0) to (if (top >= 0.35) why else "")
    }

    companion object {
        private val STOP = ("video videos full scene hot sexy sex porn xxx part with gets fuck fucks fucked fucking hard big her his for and the from you your she him new " +
            "girl girls babe woman man guy after before into over this that when while onlyfans official hd 4k").split(' ').toSet()
        internal fun tokens(s: String, own: Set<String>): Set<String> =
            Match.words(s).filterTo(LinkedHashSet()) { it.length >= 3 && it !in STOP && it !in own && !it.all { c -> c.isDigit() } }
        private fun bucket(sec: Int) = when { sec < 600 -> 0; sec < 1200 -> 1; sec < 2100 -> 2; sec < 3600 -> 3; else -> 4 }

        /** How a play went: watched long = good, closed within a minute and a half = bad. */
        fun outcome(p: SitePlayed): Double = when {
            p.watched >= 900 || (p.dur > 0 && p.watched >= p.dur * 0.5) -> 1.0
            p.watched >= 300 -> 0.5
            p.watched < 90 && p.dur > 300 -> -0.7
            else -> 0.1
        }

        /** [clips]: what his clips say about each performer, small ([com.favlib.tv.clips.OneTaste]). */
        fun of(lib: LibrarySnapshot, m: SiteMarks.State, clips: Map<String, Double> = emptyMap()): Taste {
            val own = lib.performers.flatMap { Match.words(it.name) }.toSet()
            val sum = HashMap<String, Double>(); val n = HashMap<String, Int>()
            val site = HashMap<String, Double>(); val siteN = HashMap<String, Int>()
            val len = DoubleArray(5); val lenN = IntArray(5)
            val person = HashMap<String, Double>(); val personN = HashMap<String, Int>()
            fun learn(title: String, tags: List<String>, v: Double) {
                for (w in tokens(title, own) + tags.flatMap { tokens(it, own) }) { sum[w] = (sum[w] ?: 0.0) + v; n[w] = (n[w] ?: 0) + 1 }
            }
            for (p in m.played) {
                val v = outcome(p)
                learn(p.title, emptyList(), v)
                site[p.site] = (site[p.site] ?: 0.0) + v; siteN[p.site] = (siteN[p.site] ?: 0) + 1
                if (p.dur > 0) { val b = bucket(p.dur); len[b] += v; lenN[b]++ }
                for (id in p.who) { person[id] = (person[id] ?: 0.0) + v; personN[id] = (personN[id] ?: 0) + 1 }
            }
            for (s in m.saved) learn(s.title, emptyList(), 1.0)
            for (t in m.hiddenTitles) learn(t, emptyList(), -0.8)
            for (t in m.refused) learn(t, emptyList(), -0.5)
            for (x in m.rated) {
                val v = (x.stars - 3) / 2.5
                learn(x.title, emptyList(), v)
                for (id in x.who) { person[id] = (person[id] ?: 0.0) + v; personN[id] = (personN[id] ?: 0) + 1 }
            }
            for (w in lib.works) if (w.r > 0) learn(w.s, w.tg, (w.r - 3) / 2.5) else if (w.fav) learn(w.s, w.tg, 0.8)
            // what the phone worked out from all his ratings and clips («ذوقك»): tags «#X», studios «استوديو X», the rest by its words
            val told = HashMap<String, Double>()
            for (t in lib.taste?.takeIf { it.sufficient }?.let { it.likes + it.dislikes }.orEmpty())
                for (w in tokens(t.label.removePrefix("#").removePrefix("استوديو ").removePrefix("استديو "), own)) told[w] = (told[w] ?: 0.0) + t.w.coerceIn(-100, 100) / 100.0 * 0.5
            // a word seen once says little: pulled towards nothing until it repeats
            fun shrink(v: Double, k: Int, by: Double) = v / (k + by)
            val words = (sum.keys + told.keys).associateWith { w -> (sum[w]?.let { shrink(it, n[w]!!, 3.0) * 1.2 } ?: 0.0) + (told[w] ?: 0.0).coerceIn(-0.6, 0.6) }.filterValues { abs(it) >= 0.08 }
            val people = lib.performers.associate { p ->
                p.id to ((if (p.rating > 0) (p.rating - 3.0) * 0.25 else 0.0) + (if (p.fav) 0.25 else 0.0) + com.favlib.tv.clips.OneTaste.joined(shrink(person[p.id] ?: 0.0, personN[p.id] ?: 0, 3.0) * 0.6, clips[p.id] ?: 0.0))
            }.filterValues { abs(it) > 0.01 }
            return Taste(words, people, site.mapValues { (k, v) -> shrink(v, siteN[k]!!, 5.0) * 0.5 },
                DoubleArray(5) { shrink(len[it], lenN[it], 5.0) * 0.6 }, own, words.isNotEmpty() || people.isNotEmpty())
        }

        /**
         * «مو فلانة» learned: is this one like those he said are not her? [wrong] = their titles. Most of a rejected title's
         * own words, or a word two rejected ones share and none of the videos he kept or watched of her has.
         */
        fun rejected(title: String, wrong: List<String>, good: List<String>, own: Set<String>): Boolean {
            if (wrong.isEmpty()) return false
            val t = tokens(title, own)
            if (t.isEmpty()) return false
            val bad = wrong.map { tokens(it, own) }
            if (bad.any { b -> b.size >= 3 && b.count { it in t } * 10 >= b.size * 7 }) return true
            val fine = good.flatMapTo(HashSet()) { tokens(it, own) }
            return t.any { w -> w.length >= 4 && w !in fine && bad.count { w in it } >= 2 }
        }
    }
}
