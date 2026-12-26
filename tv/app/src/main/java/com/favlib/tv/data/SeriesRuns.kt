package com.favlib.tv.data

import com.favlib.tv.watch.SeriesRules
import com.favlib.tv.watch.SeriesRun
import com.favlib.tv.watch.Timeline
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

/** «أعمالها بالترتيب»: how far he is with each performer, shared with the phone (`runs`, tv/SYNC.md v6). The rules are [SeriesRules]. */
object SeriesRuns {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _all = MutableStateFlow<Map<String, SeriesRun>>(emptyMap())
    val all: StateFlow<Map<String, SeriesRun>> = _all
    private var saver: DebouncedSaver? = null

    @Synchronized fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "series_runs.json"), MapSerializer(String.serializer(), SeriesRun.serializer()))
        f.read()?.let { _all.value = SeriesRules.merge(it, _all.value) }
        saver = DebouncedSaver(scope, 500, "series_runs.json") { f.write(_all.value) }
    }
    fun flush() { saver?.flush() }

    @Synchronized private fun edit(m: Map<String, SeriesRun>) {
        if (m == _all.value) return
        _all.value = m
        saver?.schedule()
        RemoteBus.touch()
    }
    fun start(pid: String, after: Work?) = edit(SeriesRules.start(_all.value, pid, after, System.currentTimeMillis()))
    fun stop(pid: String) = edit(SeriesRules.stop(_all.value, pid, System.currentTimeMillis()))

    /** null in = a phone that doesn't speak it, null out = nothing to tell. */
    @Synchronized fun exchange(theirs: Map<String, SeriesRun>?): Map<String, SeriesRun>? {
        if (theirs == null) return null
        val m = SeriesRules.merge(_all.value, theirs)
        if (m != _all.value) { _all.value = m; saver?.schedule() }
        return m.filter { (k, v) -> theirs[k] != v }.ifEmpty { null }
    }

    /** Her works in order, and the place of the next one (null = no run). Off the main thread for a large library. */
    class Line(val pid: String, val works: List<Work>, val next: Int?)
    fun line(pid: String, works: List<Work>, today: String, runs: Map<String, SeriesRun> = _all.value, plays: Map<String, List<Long>> = Moments.plays.value): Line {
        val l = Timeline.line(works, pid, today)
        val r = runs[pid]?.takeIf { it.on } ?: return Line(pid, l, null)
        return Line(pid, l, SeriesRules.next(l, r, played(r, plays)))
    }
    /** He marked [key] «من زمان»: a line that stands at it goes on. The time it began stays (one more), so what he watched since still counts. */
    fun passed(key: String, works: List<Work>, today: String) {
        val now = _all.value
        for ((pid, r) in SeriesRules.running(now)) {
            val last = SeriesRules.passed(Timeline.line(works, pid, today), r, setOf(key), played(r, Moments.plays.value)) ?: continue
            synchronized(this) { if (_all.value[pid] == r) edit(SeriesRules.start(_all.value, pid, last, 0)) }
        }
    }
    private fun played(r: SeriesRun, plays: Map<String, List<Long>>): (Work) -> Long {
        val day = EditLogic.day(r.ts, java.util.TimeZone.getDefault())
        return { w ->
            val keys = if (w.fromSite) w.pages.map { "site:$it" } else listOf(w.key) + com.favlib.tv.sites.SiteWorks.linked(w.key).map { "site:$it" }
            val at = keys.maxOfOrNull { plays[it]?.lastOrNull() ?: 0L } ?: 0L
            // «علّمه شفته» by hand after he began moves it on too
            maxOf(at, if (w.seen && w.wd.isNotEmpty() && w.wd >= day) r.ts + 1 else 0L)
        }
    }
}
