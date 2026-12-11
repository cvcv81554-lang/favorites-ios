package com.favlib.tv.data

/**
 * When to wake the phone's long-poll (`RemoteBus.touch()`) for watch progress (tv/SYNC.md «v2»).
 * The player saves the position every ~10 s; the phone only needs it every 20 s while playing,
 * but at once when playback pauses or stops. A trailing touch (see WatchStore) covers the last save
 * of a burst. Pure, so it can be unit-tested.
 */
class TouchThrottle(private val minGapMs: Long = 20_000L) {
    private val last = HashMap<String, Long>()

    /** True (and remembers [nowMs]) when [key] was not touched within the last [minGapMs]. */
    @Synchronized
    fun shouldTouch(key: String, nowMs: Long): Boolean {
        val l = last[key]
        if (l != null && nowMs - l in 0L until minGapMs) return false
        last[key] = nowMs
        if (last.size > 64) last.keys.retainAll(setOf(key))
        return true
    }

    /** Forgets [key] so its next save touches at once. */
    @Synchronized
    fun reset(key: String) {
        last.remove(key)
    }

    companion object {
        /**
         * A progress save for [key] is "while playing" only when the player says it is playing that item;
         * otherwise (paused, stopped, nothing published) it is reported at once.
         */
        fun isWhilePlaying(np: NowPlaying?, key: String): Boolean = np != null && np.playing && np.item.key == key
    }
}
