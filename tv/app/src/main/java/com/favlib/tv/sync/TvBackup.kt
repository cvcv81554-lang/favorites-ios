package com.favlib.tv.sync

import android.content.Context
import android.content.SharedPreferences
import com.favlib.tv.sites.SiteNews
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.sites.UserSites
import com.favlib.tv.watch.MyRows
import com.favlib.tv.watch.WatchLocalPrefs
import java.io.File
import java.security.MessageDigest

/**
 * The settings that live only on this TV, kept on the phone as well (`tvBackup`, tv/SYNC.md v3): the sites he added, their
 * order and choice, the watch section's options, what was found for him, his rows. Never keys, the VPN, the PIN or cookies.
 */
object TvBackup {
    /** How the TV stands: [WANT] a new install that asks for the phone's copy first, [OWN] its data is the truth. */
    internal const val WANT = "want"
    internal const val OWN = "own"

    /** What one round decides (pure, TvBackupTest). */
    internal class Plan(val apply: Boolean, val own: Boolean, val send: Boolean, val want: Boolean)
    internal fun plan(mode: String, updated: Long, have: Long?, restore: TvBackupData?): Plan = when {
        have == null && restore == null -> Plan(apply = false, own = false, send = false, want = false)   // a phone that keeps none
        mode == WANT && restore != null && restore.data.isNotEmpty() -> Plan(apply = true, own = true, send = false, want = false)
        mode == WANT && (have ?: 0) > 0 -> Plan(apply = false, own = false, send = false, want = true)
        else -> Plan(apply = false, own = mode == WANT, send = updated > (have ?: 0), want = false)       // nothing to restore: ours counts from now on
    }

    /** The stamp moves when something changed; what is found for him changes all day, so alone it counts twice a day at most. */
    internal fun stamp(old: Long, oldMain: String, oldNews: String, main: String, news: String, now: Long): Long = when {
        old == 0L || main != oldMain -> maxOf(now, old + 1)
        news != oldNews && now - old > 12 * 3600_000L -> maxOf(now, old + 1)
        else -> old
    }

    private var prefs: SharedPreferences? = null

    /** App start, before the phone can reach the TV: a TV without a library file has never synced. */
    fun init(ctx: Context) {
        val p = ctx.getSharedPreferences("tv_backup", Context.MODE_PRIVATE)
        if (p.getString("mode", null) == null) p.edit().putString("mode", if (File(ctx.filesDir, "library.json").exists()) OWN else WANT).apply()
        prefs = p
    }

    /** Sync thread. The copy to send (null = the phone's is as new) and whether we want the phone's. */
    internal fun round(have: Long?, restore: TvBackupData?): Pair<TvBackupData?, Boolean>? {
        val p = prefs ?: return null
        var mode = p.getString("mode", OWN) ?: OWN
        if (have == null && restore == null) return null
        val first = plan(mode, 0, have, restore)
        if (first.apply && restore != null) {
            apply(restore.data)
            val (m, n) = prints(collect())
            p.edit().putString("mode", OWN).putString("main", m).putString("news", n).putLong("updated", restore.updated).apply()
            return null
        }
        if (first.want) return null to true
        if (first.own) { mode = OWN; p.edit().putString("mode", OWN).apply() }
        val data = collect()
        val (m, n) = prints(data)
        val old = p.getLong("updated", 0)
        val now = stamp(old, p.getString("main", "").orEmpty(), p.getString("news", "").orEmpty(), m, n, System.currentTimeMillis())
        if (now != old) p.edit().putString("main", m).putString("news", n).putLong("updated", now).apply()
        return (if (plan(mode, now, have, null).send) TvBackupData(now, data) else null) to false
    }

    private fun collect(): Map<String, String> = mapOf(
        "userSites" to UserSites.export(), "siteOrder" to SourceChoice.export(), "siteEnabled" to Sites.export(),
        "watchLocal" to WatchLocalPrefs.export(), "siteNews" to SiteNews.export(), "rows" to MyRows.export(),
        "look" to com.favlib.tv.ui.theme.FavLook.export(),
        "games" to com.favlib.tv.ui.games.Games.export(),
        "glimpse" to com.favlib.tv.sites.Glimpse.export(),
    )

    /** One after the other: a part that can't be read is left as it is. */
    private fun apply(d: Map<String, String>) {
        fun part(name: String, block: (String) -> Unit) { d[name]?.takeIf { it.isNotBlank() }?.let { runCatching { block(it) } } }
        part("userSites", UserSites::import)     // before the choice: it names them
        part("siteOrder", SourceChoice::import)
        part("siteEnabled", Sites::import)
        part("watchLocal", WatchLocalPrefs::import)
        part("siteNews", SiteNews::import)
        part("rows", MyRows::import)
        part("look", com.favlib.tv.ui.theme.FavLook::import)
        part("games", com.favlib.tv.ui.games.Games::import)
        part("glimpse", com.favlib.tv.sites.Glimpse::import)
        com.favlib.tv.diag.Perf.apply()
    }

    private fun prints(d: Map<String, String>) = sha(d.filterKeys { it != "siteNews" && it != "glimpse" }.toSortedMap().toString()) to sha(d["siteNews"].orEmpty() + d["glimpse"].orEmpty())
    private fun sha(s: String) = MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
}
