package com.favlib.tv.sync

import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.atomic.AtomicInteger

/**
 * `/v1/wait` long-poll (tv/SYNC.md «v2»): the pure parts, so they can be unit-tested.
 *
 * Each waiting request blocks its own NanoHTTPD thread (never the SyncHandler lock), so at most
 * [WaitGate.max] waits run at once; any extra one is answered at once.
 */
object LiveWait {
    /** The longest a wait is held open (the phone's read timeout is 35 s). */
    const val MAX_WAIT_MS = 25_000L

    /** Concurrent waits allowed (one phone normally holds one; a second covers a reconnect / second phone). */
    const val MAX_WAITERS = 2

    /**
     * Something new for the phone? The counter moved past `since`, or differs from it in any other way
     * (the TV process restarted: the counter began again at that process's start time in ms) — then the
     * phone should resync too.
     */
    fun pending(since: Long, change: Long): Boolean = change != since

    /**
     * Blocks the calling thread until [pending] or [timeoutMs]; returns the counter value to report.
     * Returns at once when it is already pending.
     */
    fun await(counter: StateFlow<Long>, since: Long, timeoutMs: Long = MAX_WAIT_MS): Long {
        val now = counter.value
        if (pending(since, now) || timeoutMs <= 0) return now
        return runBlocking {
            withTimeoutOrNull(timeoutMs) { counter.first { pending(since, it) } }
        } ?: counter.value
    }
}

/** Caps concurrent waits; [tryEnter] must be paired with [exit] when it returned true. */
class WaitGate(val max: Int = LiveWait.MAX_WAITERS) {
    private val active = AtomicInteger(0)

    val count: Int get() = active.get()

    fun tryEnter(): Boolean {
        while (true) {
            val c = active.get()
            if (c >= max) return false
            if (active.compareAndSet(c, c + 1)) return true
        }
    }

    fun exit() {
        active.updateAndGet { if (it > 0) it - 1 else 0 }
    }
}
