package com.favlib.tv.ui.games

import com.favlib.tv.data.DebouncedSaver
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.DataJson
import com.favlib.tv.data.Performer
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import java.io.File
import java.time.LocalDate
import kotlin.math.abs
import kotlin.math.pow
import kotlin.random.Random

/** What the two games remember, on this TV only. [elo] is the duel's own number: it never becomes a rating of his. */
@Serializable
data class GameStats(
    val asked: Int = 0, val right: Int = 0, val streak: Int = 0, val best: Int = 0, val points: Int = 0,
    val duels: Int = 0, val elo: Map<String, Double> = emptyMap(), val met: Map<String, Int> = emptyMap(),
)

/** «خمّن مين» and «المواجهة». Pure (GameRulesTest). */
object GameRules {
    const val COLS = 8
    const val ROWS = 9
    const val TILES = COLS * ROWS
    /** The picture opens in this many steps. */
    const val STEPS = 12
    const val START = 1000.0

    /** Only confirmed adults with a photo and a name. */
    fun players(all: List<Performer>, today: LocalDate): List<Performer> =
        all.filter { it.name.isNotBlank() && it.cover.isNotEmpty() && !isMinorBirth(it.birth, today) }.distinctBy { it.id }

    class Question(val who: Performer, val photo: String, val names: List<Performer>, /** Tiles in the order they open. */ val order: List<Int>)

    /** One of them and three others, the closer the harder: same country or about the same age first. null with fewer than four. */
    fun question(pool: List<Performer>, last: Collection<String>, r: Random): Question? {
        if (pool.map { it.name.trim().lowercase() }.distinct().size < 4) return null
        val fresh = pool.filter { it.id !in last }.ifEmpty { pool }
        // the ones he likes come up a little more often
        val who = List(2) { fresh.random(r) }.maxBy { (if (it.fav) 1.0 else 0.0) + it.rating / 5 }
        fun year(p: Performer) = p.birth.take(4).toIntOrNull() ?: 0
        val others = pool.filter { it.id != who.id && !it.name.trim().equals(who.name.trim(), true) }.distinctBy { it.name.trim().lowercase() }.shuffled(r)
            .sortedByDescending { (if (it.country.isNotBlank() && it.country == who.country) 2 else 0) + (if (abs(year(it) - year(who)) <= 3) 1 else 0) }
            .take(9).shuffled(r).take(3)
        if (others.size < 3) return null
        return Question(who, who.photos.filter { it.isNotBlank() }.random(r), (others + who).shuffled(r), (0 until TILES).shuffled(r))
    }

    /** How many tiles are open after [step] steps; the last few open the whole picture. */
    fun open(step: Int): Int = (TILES * step.coerceIn(0, STEPS) / STEPS)
    fun points(step: Int): Int = ((STEPS - step).coerceAtLeast(0) * 10 / STEPS).coerceAtLeast(1)

    fun answered(s: GameStats, right: Boolean, step: Int): GameStats {
        val streak = if (right) s.streak + 1 else 0
        return s.copy(asked = s.asked + 1, right = s.right + if (right) 1 else 0, streak = streak, best = maxOf(s.best, streak), points = s.points + if (right) points(step) else 0)
    }

    /** The two for a duel: one who met few others yet, and one close to her; never the pair just shown. */
    fun pair(pool: List<Performer>, s: GameStats, last: Set<String>, r: Random): Pair<Performer, Performer>? {
        if (pool.size < 2) return null
        fun elo(p: Performer) = s.elo[p.id] ?: START
        val a = List(5) { pool.random(r) }.minBy { s.met[it.id] ?: 0 }
        val b = pool.filter { it.id != a.id && !(a.id in last && it.id in last) }.ifEmpty { pool.filter { it.id != a.id } }.shuffled(r).take(9).minByOrNull { abs(elo(it) - elo(a)) } ?: return null
        return if (r.nextBoolean()) a to b else b to a
    }

    fun won(s: GameStats, winner: String, loser: String): GameStats {
        val w = s.elo[winner] ?: START; val l = s.elo[loser] ?: START
        val by = 32 * (1 - 1 / (1 + 10.0.pow((l - w) / 400)))
        fun more(id: String) = (s.met[id] ?: 0) + 1
        return s.copy(duels = s.duels + 1, elo = s.elo + (winner to w + by) + (loser to l - by), met = s.met + (winner to more(winner)) + (loser to more(loser)))
    }
    /** Best of the duels: at least three each, so one lucky win isn't a place. */
    fun table(s: GameStats, max: Int = 10): List<String> = s.elo.entries.filter { (s.met[it.key] ?: 0) >= 3 }.sortedByDescending { it.value }.take(max).map { it.key }
}

/** games.json. */
object Games {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _stats = MutableStateFlow(GameStats())
    val stats: StateFlow<GameStats> = _stats
    private var saver: DebouncedSaver? = null

    @Synchronized fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "games.json"), GameStats.serializer())
        f.read()?.let { _stats.value = it }
        saver = DebouncedSaver(scope, 1_000, "games.json") { f.write(_stats.value) }
    }
    fun update(change: (GameStats) -> GameStats) { _stats.value = change(_stats.value); saver?.schedule() }

    internal fun export(): String = DataJson.json.encodeToString(GameStats.serializer(), _stats.value)
    internal fun import(s: String) { val b = DataJson.json.decodeFromString(GameStats.serializer(), s); if (b.asked + b.duels > _stats.value.asked + _stats.value.duels) update { b } }
}
