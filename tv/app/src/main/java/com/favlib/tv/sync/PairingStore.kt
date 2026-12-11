package com.favlib.tv.sync

import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import com.favlib.tv.data.FavLog
import com.favlib.tv.data.PairInfo
import com.favlib.tv.data.PairingRepo
import com.favlib.tv.data.SecretStore
import com.favlib.tv.data.SyncPhase
import com.favlib.tv.data.SyncStatus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * PairingRepo: TV identity (tvId in private prefs, key in [SecretStore]), the QR payload and the
 * sync status shown in the UI. Status callbacks come from server threads.
 */
class PairingStore(
    context: Context,
    private val secrets: SecretStore,
    private val scope: CoroutineScope,
) : PairingRepo {

    private val app = context.applicationContext
    private val prefs: SharedPreferences by lazy { app.getSharedPreferences("fav_pair", Context.MODE_PRIVATE) }
    private val lock = Any()

    private val _pairInfo = MutableStateFlow<PairInfo?>(null)
    private val _paired = MutableStateFlow(false)
    private val _status = MutableStateFlow(SyncStatus())
    override val pairInfo: StateFlow<PairInfo?> = _pairInfo.asStateFlow()
    override val paired: StateFlow<Boolean> = _paired.asStateFlow()
    override val status: StateFlow<SyncStatus> = _status.asStateFlow()

    @Volatile var tvId: String = ""
        private set
    @Volatile private var key: ByteArray = ByteArray(0)
    @Volatile private var host: String = ""
    @Volatile private var port: Int = 0
    private var watchdog: Job? = null

    /** Current pairing key (empty until [load] ran). Never log it. */
    fun keyBytes(): ByteArray = key

    val isLoaded: Boolean get() = key.size == Crypto.KEY_SIZE

    /** Loads or creates tvId and key (background thread). */
    fun load() {
        val storedId = prefs.getString("tv_id", null)
        val id: String = if (storedId != null && ID_PATTERN.matches(storedId)) {
            storedId
        } else {
            val fresh = hex(Crypto.randomBytes(8))
            prefs.edit().putString("tv_id", fresh).apply()
            fresh
        }
        val storedKey: ByteArray? = secrets.get(SecretStore.PAIR_KEY)?.let { decodeKey(it) }
        val k: ByteArray = if (storedKey != null) {
            storedKey
        } else {
            val fresh = Crypto.randomBytes(Crypto.KEY_SIZE)
            secrets.put(SecretStore.PAIR_KEY, encodeKey(fresh))
            fresh
        }
        synchronized(lock) {
            tvId = id
            key = k
            _paired.value = prefs.getBoolean("paired", false)
            _status.value = _status.value.copy(lastSync = prefs.getLong("last_sync", 0L))
        }
        republish()
    }

    /** Server address changed (or became known). Empty host = no network yet. */
    fun publish(host: String, port: Int) {
        this.host = host
        this.port = port
        republish()
        if (host.isEmpty() && _status.value.phase != SyncPhase.Syncing) {
            _status.value = _status.value.copy(message = "التلفزيون مو متصل بالشبكة")
        } else if (host.isNotEmpty() && _status.value.message == "التلفزيون مو متصل بالشبكة") {
            _status.value = _status.value.copy(message = "")
        }
    }

    private fun republish() {
        val h = host
        val p = port
        val k = key
        _pairInfo.value = if (h.isEmpty() || p <= 0 || k.size != Crypto.KEY_SIZE || tvId.isEmpty()) {
            null
        } else {
            PairInfo(id = tvId, n = TV_NAME, h = h, p = p, k = encodeKey(k))
        }
    }

    override fun unpair() {
        scope.launch {
            val k = Crypto.randomBytes(Crypto.KEY_SIZE)
            secrets.put(SecretStore.PAIR_KEY, encodeKey(k))
            synchronized(lock) {
                key = k
                _paired.value = false
                watchdog?.cancel()
                _status.value = SyncStatus(message = "انلغى الربط — امسح الرمز من الجوال من جديد")
            }
            prefs.edit().putBoolean("paired", false).putLong("last_sync", 0L).apply()
            republish()
            FavLog.i("unpaired: new key generated")
        }
    }

    // ---- status callbacks from the sync handler ----

    /**
     * Only records the phone's name. The phone sends a bare hello every 60 s while it is open (to ask about
     * pending edits), so a hello must not switch to «جاري المزامنة» or re-arm the watchdog: the real work
     * (library/photos) sets Syncing and /v1/state finishes the round.
     */
    fun onHello(phone: String) {
        val name = phone.trim().take(60)
        if (name.isEmpty()) return
        synchronized(lock) {
            val s = _status.value
            if (s.phoneName != name) _status.value = s.copy(phoneName = name)
        }
    }

    fun onLibrary(missingPhotos: Int) = update {
        it.copy(
            phase = SyncPhase.Syncing,
            photosPending = missingPhotos,
            message = if (missingPhotos > 0) "وصلت المكتبة — باقي $missingPhotos صورة" else "وصلت المكتبة",
        )
    }

    fun onPhotos(remaining: Int) = update {
        it.copy(
            phase = SyncPhase.Syncing,
            photosPending = remaining,
            message = if (remaining > 0) "جاري نقل الصور — باقي $remaining" else "وصلت كل الصور",
        )
    }

    fun onStateDone() {
        val now = System.currentTimeMillis()
        update {
            it.copy(
                phase = SyncPhase.Done,
                lastSync = now,
                message = if (it.photosPending > 0) "تمت المزامنة — باقي ${it.photosPending} صورة" else "تمت المزامنة",
            )
        }
        val wasPaired = _paired.value
        _paired.value = true
        val e = prefs.edit().putLong("last_sync", now)
        if (!wasPaired) e.putBoolean("paired", true)
        e.apply()
    }

    /** A request addressed to this TV that did not decrypt: the phone has an old key. */
    fun onAuthFailed() = update {
        it.copy(phase = SyncPhase.Error, message = "المفتاح ما يطابق — اربط الجوال من جديد")
    }

    fun onError(message: String) = update { it.copy(phase = SyncPhase.Error, message = message) }

    private fun update(f: (SyncStatus) -> SyncStatus) {
        synchronized(lock) {
            _status.value = f(_status.value)
            armWatchdog()
        }
    }

    /** If the phone goes quiet mid-round (app closed), stop showing "syncing" after 90 s. */
    private fun armWatchdog() {
        watchdog?.cancel()
        if (_status.value.phase != SyncPhase.Syncing) return
        watchdog = scope.launch {
            delay(90_000)
            synchronized(lock) {
                val s = _status.value
                if (s.phase == SyncPhase.Syncing) {
                    _status.value = s.copy(
                        phase = if (s.lastSync > 0) SyncPhase.Done else SyncPhase.Idle,
                        message = "توقفت المزامنة قبل ما تكمل — تكمل المرة الجاية",
                    )
                }
            }
        }
    }

    companion object {
        const val TV_NAME = "المفضلة TV"
        private val ID_PATTERN = Regex("^[0-9a-f]{16}$")

        fun encodeKey(k: ByteArray): String = Base64.encodeToString(k, Base64.NO_WRAP)

        fun decodeKey(s: String): ByteArray? = try {
            val b = Base64.decode(s, Base64.DEFAULT)
            if (b.size == Crypto.KEY_SIZE) b else null
        } catch (ignored: Throwable) {
            null
        }

        fun hex(b: ByteArray): String {
            val sb = StringBuilder(b.size * 2)
            for (x in b) {
                val v = x.toInt() and 0xFF
                sb.append("0123456789abcdef"[v ushr 4])
                sb.append("0123456789abcdef"[v and 0x0F])
            }
            return sb.toString()
        }
    }
}
