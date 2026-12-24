package com.favlib.tv.player

/** Where a site video asked for by a moment or by the phone starts (seconds), taken once by its player. Main thread. */
object StartAt {
    private var page = ""
    private var sec = 0.0
    private var set = 0L
    fun ask(page: String, sec: Double) { this.page = page; this.sec = sec; set = System.currentTimeMillis() }
    fun take(page: String): Double? {
        val ok = this.page == page && sec >= 0 && System.currentTimeMillis() - set < 60_000
        this.page = ""
        return if (ok) sec else null
    }
}
