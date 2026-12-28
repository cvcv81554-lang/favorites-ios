package com.favlib.tv.data

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import com.favlib.tv.BuildConfig
import com.favlib.tv.sync.NetAddr
import com.favlib.tv.sync.NsdAdvertiser
import com.favlib.tv.sync.PairingStore
import com.favlib.tv.sync.SyncHandler
import com.favlib.tv.sync.SyncServer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * Wires the data + sync layer and drives it from the app lifecycle.
 *
 * - init: creates the repos and fills [Graph] at once (StateFlows start empty), then on a background
 *   thread loads the JSON files, pairing identity, and starts the sync server.
 * - The server keeps running while the process lives, so a phone that already knows our
 *   host:port can still sync while the app is in the background.
 * - NSD advertising (and its Wi-Fi multicast lock) only while the app is in the foreground:
 *   holding a multicast lock in the background keeps the Wi-Fi radio waking for every multicast
 *   packet, and the phone falls back to the last known host:port anyway (tv/SYNC.md).
 *
 * All lifecycle work runs on one control thread, so foreground/background calls apply in order.
 */
object DataModule {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val control: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "fav-data").apply { isDaemon = true }
    }

    private val initLock = Any()
    @Volatile private var initialized = false
    @Volatile private var ready = false
    @Volatile private var foreground = false

    /** True between MainActivity.onStart and onStop (used by `/v1/play`). */
    val isForeground: Boolean get() = foreground

    private lateinit var app: Application
    private lateinit var library: LibraryStore
    private lateinit var watch: WatchStore
    private lateinit var photos: PhotoStore
    private lateinit var pairing: PairingStore
    private var server: SyncServer? = null
    private var nsd: NsdAdvertiser? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    fun init(app: Application) {
        synchronized(initLock) {
            if (initialized) return
            initialized = true
        }
        this.app = app
        val dir = app.filesDir
        val secrets = SecretStore(app)
        library = LibraryStore(dir, scope)
        watch = WatchStore(dir, scope, secrets)
        photos = PhotoStore(dir)
        pairing = PairingStore(app, secrets, scope)
        com.favlib.tv.discover.DiscoverKeys.attach(secrets, scope)
        CaptionCloud.attach(secrets, scope)
        CaptionCloud.attachCount(app)

        Graph.library = library
        Graph.watch = watch
        Graph.pairing = pairing
        Graph.photos = photos
        Graph.clips = com.favlib.tv.clips.ClipStore(app)

        // v2 live sync: tell the phone when playback starts / pauses / stops or switches item
        // (progress itself is throttled in WatchStore).
        scope.launch {
            RemoteBus.nowPlaying
                .map { np -> if (np == null) null else np.item.key + (if (np.playing) "|1" else "|0") }
                .distinctUntilChanged()
                .drop(1)
                .collect { RemoteBus.touch() }
        }

        post("boot") { boot() }
    }

    fun onForeground(ctx: Context) {
        foreground = true
        post("foreground") { reconcile() }
    }

    fun onBackground(ctx: Context) {
        foreground = false
        post("background") {
            flushAll()
            reconcile()
        }
    }

    // ---- control thread ----

    private fun boot() {
        step("library") { library.load() }
        step("watch") { watch.load() }
        step("photos") { photos.loadIndex() }
        step("pairing") { pairing.load() }
        server = SyncServer(
            SyncHandler(
                library, watch, photos, pairing, BuildConfig.VERSION_NAME,
                isForeground = { foreground },
                dir = app.filesDir,
                remote = com.favlib.tv.ui.RemoteHands::run,
            ),
        )
        nsd = NsdAdvertiser(app)
        ready = true
        registerNetworkCallback()
        reconcile()
    }

    /** Brings server, published address and NSD in line with the current state. Idempotent. */
    private fun reconcile() {
        if (!ready) return
        val srv = server ?: return
        val port = if (srv.isRunning) srv.port else srv.start()
        val ip = if (port > 0) NetAddr.currentIPv4(app) ?: "" else ""
        pairing.publish(ip, port)
        val adv = nsd ?: return
        if (foreground && ip.isNotEmpty() && port > 0 && pairing.tvId.isNotEmpty()) {
            adv.register(pairing.tvId, ip, port)
        } else {
            adv.unregister()
        }
    }

    private fun flushAll() {
        if (!ready) return
        step("flush library") { library.flush() }
        step("flush watch") { watch.flush() }
        step("flush moments") { Moments.flush(); PlayQueue.flush(); Tonight.flush(); SeriesRuns.flush(); Fx.flush(); Takes.flush() }
        step("flush site marks") { com.favlib.tv.sites.SiteMarks.flush(); com.favlib.tv.sites.SiteHealth.flush() }
    }

    /** Re-publishes the address (QR + NSD TXT) when the network changes (DHCP renew, Wi-Fi ↔ Ethernet). */
    private fun registerNetworkCallback() {
        if (networkCallback != null) return
        try {
            val cm = app.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    post("net") { reconcile() }
                }

                override fun onLost(network: Network) {
                    post("net") { reconcile() }
                }

                override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                    post("net") { reconcile() }
                }
            }
            cm.registerDefaultNetworkCallback(cb)
            networkCallback = cb
        } catch (t: Throwable) {
            FavLog.w("network callback unavailable", t)
        }
    }

    private inline fun step(name: String, block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            FavLog.e("$name failed", t)
        }
    }

    private fun post(name: String, block: () -> Unit) {
        try {
            control.execute {
                try {
                    block()
                } catch (t: Throwable) {
                    FavLog.e("$name failed", t)
                }
            }
        } catch (e: RejectedExecutionException) {
            FavLog.w("$name rejected")
        }
    }
}
