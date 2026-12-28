package com.favlib.tv

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import com.favlib.tv.data.DataModule
import com.favlib.tv.data.DemoData
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibraryStore
import com.favlib.tv.data.RemotePlay
import com.favlib.tv.data.WatchItem
import com.favlib.tv.clips.Clips
import com.favlib.tv.ui.PendingPlay
import com.favlib.tv.watch.WatchApi
import com.favlib.tv.ui.FavTvApp
import com.favlib.tv.ui.theme.FavTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        com.favlib.tv.diag.DiagMonitor.onActivityCreated(this)
        com.favlib.tv.ui.theme.FavLook.attach(this)
        com.favlib.tv.diag.Perf.attach(this)
        com.favlib.tv.ui.RemoteHands.attach(this)
        // CI screenshots only: fill an empty TV with a neutral demo library and open a given screen.
        if (intent?.getBooleanExtra("demo", false) == true && DemoLaunch.emulator) {
            DemoLaunch.waves = intent?.getBooleanExtra("waves", false) == true
            DemoLaunch.active = true   // first: nothing after this may reach a real site (DemoWall)
            val lib = Graph.library
            if (lib.snapshot.value.performers.isEmpty() && lib is LibraryStore) lib.replaceSnapshot(DemoData.snapshot())
            val demo = WatchItem(key = "local:demo", title = "Demo", poster = "https://picsum.photos/seed/favtvw1/800/450", performerIds = listOf("demo-p1", "demo-p8"), workKey = "demo-w1", studio = "Velvet Films", date = "2026-11-26")
            for (s in listOf(12, 47, 71)) com.favlib.tv.data.Moments.set(demo, s, true)
            Graph.watch.saveProgress(com.favlib.tv.data.WatchProgress(item = demo, pos = 40.0, len = 100.0,
                streamURL = "http://127.0.0.1:8000/demo.mp4"))
            runCatching { com.favlib.tv.sites.SiteMarks.adopt(DemoData.siteWorks()) }
            if (intent?.getBooleanExtra("ear", false) == true) com.favlib.tv.player.EarCheck.run(this, "http://127.0.0.1:8000/demo.mp4")
            if (intent?.getBooleanExtra("queue", false) == true) {
                val works = Graph.library.snapshot.value.works.filter { !it.seen && !it.upc }
                com.favlib.tv.data.PlayQueue.fill(works.drop(3).take(4).map { com.favlib.tv.data.LineStore.of(it) }, "على قد وقتك")
                for (w in works.drop(9).take(2)) com.favlib.tv.data.Tonight.add(com.favlib.tv.data.LineStore.of(w))
            }
            runCatching { DemoData.watchPlus(intent?.getBooleanExtra("ask", false) == true) }
            DemoLaunch.day = intent?.getStringExtra("day")?.let { runCatching { java.time.LocalDate.now().with(java.time.temporal.TemporalAdjusters.previousOrSame(java.time.DayOfWeek.valueOf(it))).atTime(20, 0) }.getOrNull() }
            if (intent?.getBooleanExtra("fx", false) == true) DemoData.fx().let { com.favlib.tv.data.Fx.put(it, true); com.favlib.tv.data.Takes.put(DemoData.takes(it)) }   // invented marks, for the pictures
            getSharedPreferences("display_options", 0).edit().putBoolean("rate_more", intent?.getBooleanExtra("more", false) == true).apply()
            DemoLaunch.route = intent?.getStringExtra("route")
            intent?.getStringExtra("tab")?.let { com.favlib.tv.watch.WatchLocalPrefs.lastTab = it }   // a tab of the watch section
            intent?.getStringExtra("palette")?.let { com.favlib.tv.ui.theme.FavLook.preview(it) }
            runCatching {
                val clips = Clips.repo(this)
                if (clips.phoneClips.value.isEmpty()) { clips.replaceFromPhone(DemoData.clips()); for (id in DemoData.savedClips) clips.setSave(id, true) }
            }
        }
        // «Play Next» on the Android TV home screen; not again when the activity is only recreated.
        if (savedInstanceState == null) handleDeepLink(intent)
        setContent {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                FavTheme { FavTvApp() }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleDeepLink(intent)
    }

    /** favtv://watch/<url-encoded item key> → continue that watch item (after the PIN lock, if any). */
    private fun handleDeepLink(i: Intent?) {
        val uri = i?.data ?: return
        if (!"favtv".equals(uri.scheme, ignoreCase = true) || !"watch".equals(uri.host, ignoreCase = true)) return
        val key = uri.encodedPath?.trim('/')?.let { Uri.decode(it) }.orEmpty()
        if (key.isEmpty()) return
        val item = runCatching { WatchApi.item(key) }.getOrNull() ?: WatchItem(key = key)
        PendingPlay.req.value = RemotePlay(kind = "item", item = item, startAt = -1.0)
    }

    override fun dispatchKeyEvent(e: android.view.KeyEvent): Boolean = com.favlib.tv.ui.saver.Saver.key(e) || com.favlib.tv.player.Blackout.key(e) || super.dispatchKeyEvent(e)

    override fun onStart() { super.onStart(); com.favlib.tv.ui.settings.Updater.opened(); com.favlib.tv.diag.DiagMonitor.foreground = true; com.favlib.tv.ui.watch.Asks.foreground(); DataModule.onForeground(this) }
    override fun onStop() { com.favlib.tv.ui.lock.Private.left(); com.favlib.tv.player.Blackout.hide(resume = false); com.favlib.tv.diag.DiagMonitor.foreground = false; com.favlib.tv.ui.watch.Asks.background(); DataModule.onBackground(this); super.onStop() }
}
