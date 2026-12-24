package com.favlib.tv.sync

/** `/v1/remote` (tv/SYNC.md v3): which commands are allowed when, and the button codes. Pure. */
object RemoteRules {
    /** Android key codes by the protocol's names ("home" is not a key an app can press: it opens the app's first page). */
    val KEYS: Map<String, Int> = mapOf(
        "up" to 19, "down" to 20, "left" to 21, "right" to 22, "ok" to 23, "okLong" to 23, "back" to 4, "menu" to 82,
        "playPause" to 85, "next" to 87, "rewind" to 89, "forward" to 90,
    )
    val ROUTES = setOf("watch", "library", "search", "home")
    const val MAX_TEXT = 200

    /** The answer to a «lock» on a TV without a PIN: done as far as it can be, and the phone may say how to set one. */
    const val NO_PIN = "noPin"

    /** null = go on; else the reason. The lock comes before everything: nothing about the command is answered behind it. Locking again is fine. */
    fun refuse(c: RemoteCommand, foreground: Boolean, locked: Boolean): String? = when {
        c.cmd == "lock" -> null
        locked -> "locked"
        !foreground -> "background"
        !valid(c) -> "bad"
        else -> null
    }

    private fun valid(c: RemoteCommand): Boolean = when (c.cmd) {
        "key" -> c.key == "home" || c.key in KEYS
        "text" -> c.text.isNotEmpty() && c.text.length <= MAX_TEXT && c.text.none { it.isISOControl() }
        "seek" -> c.to.isFinite() && c.to >= 0
        "blackout" -> true
        "open" -> c.route in ROUTES
        else -> false
    }

    /** `/v1/play` kind "site": an https page of a real host, and everybody named in it known here as a confirmed adult. [birth]: null = not in the library. */
    fun site(r: com.favlib.tv.data.RemotePlay, birth: (String) -> String?): Boolean {
        val host = runCatching { java.net.URI(r.page).takeIf { it.scheme.equals("https", true) }?.host }.getOrNull() ?: return false
        return '.' in host && r.page.length <= 2_000 && r.startAt.isFinite() && !com.favlib.tv.sites.Match.isExcluded(r.title) &&
            r.who.all { id -> birth(id)?.let { !com.favlib.tv.watch.isMinorBirth(it) } == true }
    }
}
