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
            }.onSuccess { _state.value = State.On }
        }
    }

    suspend fun disconnect() = withContext(Dispatchers.IO) {
        lock.withLock {
            runCatching { backend?.setState(tunnel, Tunnel.State.DOWN, null) }
            _state.value = State.Off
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
        return Config.Builder().setInterface(b.build()).addPeers(cfg.peers).build()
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
}
