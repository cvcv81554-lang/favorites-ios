package com.favlib.tv.vpn

import android.content.Context
import android.content.Intent
import android.net.VpnService
import com.favlib.tv.data.SecretStore
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import com.wireguard.config.Interface
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.security.SecureRandom

/**
 * VPN for this app only (WireGuard, user's own provider config). Lives inside the app's process, so the
 * system's background killing of VPN apps doesn't hit it while the app is in use. Other TV apps are not routed.
 * The config (with its private key) is kept in SecretStore and never logged.
 */
object AppVpn {
    enum class State { Off, Connecting, On, Error }

    private val _state = MutableStateFlow(State.Off)
    val state: StateFlow<State> = _state
    private val _message = MutableStateFlow("")
    val message: StateFlow<String> = _message
    private val _hasConfig = MutableStateFlow(false)
    val hasConfig: StateFlow<Boolean> = _hasConfig

    private var backend: GoBackend? = null
    private var secrets: SecretStore? = null
    private var prefs: android.content.SharedPreferences? = null
    private val lock = Mutex()

    private val tunnel = object : Tunnel {
        override fun getName(): String = "favtv"
        override fun onStateChange(newState: Tunnel.State) {
            _state.value = if (newState == Tunnel.State.UP) State.On else State.Off
        }
    }

    fun init(ctx: Context) {
        if (secrets != null) return
        val app = ctx.applicationContext
        secrets = SecretStore(app)
        prefs = app.getSharedPreferences("vpn", Context.MODE_PRIVATE)
        _hasConfig.value = !secrets?.get(KEY).isNullOrBlank()
    }

    var auto: Boolean
        get() = prefs?.getBoolean("auto", true) ?: true
        set(v) { prefs?.edit()?.putBoolean("auto", v)?.apply() }

    /** Validates and stores a WireGuard config text; returns an Arabic error or null. */
    fun saveConfig(text: String): String? {
        val t = text.trim()
        if (t.length > 8_000) return "الملف كبير مرة"
        val err = runCatching { Config.parse(t.byteInputStream()) }.exceptionOrNull()
        if (err != null) return "هذا مو ملف WireGuard صحيح (لازم يكون فيه [Interface] و [Peer])"
        secrets?.put(KEY, t)
        _hasConfig.value = true
        return null
    }

    fun clearConfig() { secrets?.put(KEY, null); _hasConfig.value = false }

    /** Non-null when Android must ask the user first (start it with an activity launcher). */
    fun consentIntent(ctx: Context): Intent? = VpnService.prepare(ctx)

    suspend fun connect(ctx: Context) = withContext(Dispatchers.IO) {
        lock.withLock {
            val text = secrets?.get(KEY)
            if (text.isNullOrBlank()) { _state.value = State.Error; _message.value = "ما فيه إعدادات VPN"; return@withLock }
            _state.value = State.Connecting
            _message.value = ""
            runCatching {
                val cfg = onlyThisApp(Config.parse(text.byteInputStream()), ctx.packageName)
                val b = backend ?: GoBackend(ctx.applicationContext).also { backend = it }
                b.setState(tunnel, Tunnel.State.UP, cfg)
            }.onFailure { e ->
                _state.value = State.Error
                _message.value = "ما قدر يتصل (${e.javaClass.simpleName}) — تأكد من الملف أو جرّب سيرفر ثاني"
            }.onSuccess { _state.value = State.On; freshConnections() }
        }
    }

    /**
     * Sockets opened before the tunnel came up (or went down) stay on the old route: the app's pooled HTTP connections
     * are dropped so the next request goes through the VPN (or the normal network). The WebView makes new connections
     * per page load; a capture started after this uses the new route.
     */
    private fun freshConnections() {
        runCatching { com.favlib.tv.watch.AddonClient.http.connectionPool.evictAll() }
    }

    suspend fun disconnect() = withContext(Dispatchers.IO) {
        lock.withLock {
            runCatching { backend?.setState(tunnel, Tunnel.State.DOWN, null) }
            _state.value = State.Off
            freshConnections()
        }
    }

    /** Same tunnel, restricted to this app's own traffic (other TV apps keep the normal network). */
    private fun onlyThisApp(cfg: Config, pkg: String): Config {
        val i = cfg.`interface`
        val b = Interface.Builder()
            .addAddresses(i.addresses)
            .addDnsServers(i.dnsServers)
            .setKeyPair(i.keyPair)
            .includeApplication(pkg)
        i.listenPort.ifPresent { b.setListenPort(it) }
        i.mtu.ifPresent { b.setMtu(it) }
        val peers = cfg.peers.map { peer -> if (peer.allowedIps.any { it.mask == 0 }) withoutPrivate(peer) else peer }
        return Config.Builder().setInterface(b.build()).addPeers(peers).build()
    }

    /**
     * Full-tunnel peer → same peer routing everything except private/LAN ranges (like the WireGuard app's
     * «Exclude private IPs»), so home servers (add-ons, the phone) stay reachable while the VPN is on.
     */
    private fun withoutPrivate(peer: com.wireguard.config.Peer): com.wireguard.config.Peer {
        val b = com.wireguard.config.Peer.Builder()
            .setPublicKey(peer.publicKey)
            .addAllowedIps(PUBLIC_V4.map { com.wireguard.config.InetNetwork.parse(it) })
            .addAllowedIps(peer.allowedIps.filter { it.address is java.net.Inet6Address })
        peer.endpoint.ifPresent { b.setEndpoint(it) }
        peer.persistentKeepalive.ifPresent { b.setPersistentKeepalive(it) }
        peer.preSharedKey.ifPresent { b.setPreSharedKey(it) }
        return b.build()
    }

    // ── one-time token for the phone page (/vpn) ──────────────────────────────
    @Volatile private var token: String = ""
    @Volatile private var tokenAt: Long = 0

    fun newToken(): String {
        val abc = "abcdefghijkmnpqrstuvwxyz23456789"
        val r = SecureRandom()
        token = (1..12).map { abc[r.nextInt(abc.length)] }.joinToString("")
        tokenAt = System.currentTimeMillis()
        return token
    }

    fun tokenOk(t: String?): Boolean =
        !t.isNullOrEmpty() && token.isNotEmpty() && t == token && System.currentTimeMillis() - tokenAt < 15 * 60_000

    private const val KEY = "vpn_wg_conf"

    /** 0.0.0.0/0 minus 10/8, 172.16/12, 192.168/16, 169.254/16, 127/8 and multicast (so the phone sync/discovery keeps working). */
    private val PUBLIC_V4 = listOf(
        "0.0.0.0/5", "8.0.0.0/7", "11.0.0.0/8", "12.0.0.0/6", "16.0.0.0/4", "32.0.0.0/3", "64.0.0.0/3", "96.0.0.0/4",
        "112.0.0.0/5", "120.0.0.0/6", "124.0.0.0/7", "126.0.0.0/8", "128.0.0.0/3", "160.0.0.0/5", "168.0.0.0/8",
        "169.0.0.0/9", "169.128.0.0/10", "169.192.0.0/11", "169.224.0.0/12", "169.240.0.0/13", "169.248.0.0/14",
        "169.252.0.0/15", "169.255.0.0/16", "170.0.0.0/7", "172.0.0.0/12", "172.32.0.0/11", "172.64.0.0/10",
        "172.128.0.0/9", "173.0.0.0/8", "174.0.0.0/7", "176.0.0.0/4", "192.0.0.0/9", "192.128.0.0/11",
        "192.160.0.0/13", "192.169.0.0/16", "192.170.0.0/15", "192.172.0.0/14", "192.176.0.0/12", "192.192.0.0/10",
        "193.0.0.0/8", "194.0.0.0/7", "196.0.0.0/6", "200.0.0.0/5", "208.0.0.0/4",
    )
}
