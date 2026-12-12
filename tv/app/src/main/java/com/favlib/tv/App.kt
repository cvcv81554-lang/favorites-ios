package com.favlib.tv

import android.app.Application
import com.favlib.tv.data.DataModule

class App : Application() {
    override fun onCreate() {
        super.onCreate()
        // Fills com.favlib.tv.data.Graph (library, watch state, pairing, photos) and starts the sync server.
        DataModule.init(this)
        com.favlib.tv.sites.Sites.init(this)
        com.favlib.tv.vpn.AppVpn.init(this)
        // «Play Next» row on the Android TV home (safe to call more than once; no-op on TVs without the provider).
        runCatching { com.favlib.tv.tvhome.WatchNextPublisher.start(this) }
    }
}
