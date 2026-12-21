package com.favlib.tv.discover

import com.favlib.tv.data.SecretStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * StashDB / ThePornDB keys synced from the phone in `/v1/state` (tv/SYNC.md «Discover»).
 * Stored only in [SecretStore]; never logged, never put in URLs. The UI only sees whether a key exists.
 * Safe to use before [attach] (unit tests): values then live in memory only.
 */
object DiscoverKeys {
    @Volatile private var secrets: SecretStore? = null
    @Volatile private var stash: String = ""
    @Volatile private var tpdb: String = ""
    private val lock = Any()
    private var stashFromPhone = false
    private var tpdbFromPhone = false
    private val _has = MutableStateFlow(Has())
    val has: StateFlow<Has> = _has.asStateFlow()

    data class Has(val stash: Boolean = false, val tpdb: Boolean = false) { val any get() = stash || tpdb }

    /** Loads stored keys off the main thread (the keystore is slow). */
    fun attach(store: SecretStore, scope: CoroutineScope) {
        secrets = store
        scope.launch {
            val s = store.get(SecretStore.STASHDB_KEY).orEmpty()
            val t = store.get(SecretStore.TPDB_KEY).orEmpty()
            // a key the phone sent while we were reading is newer: don't overwrite it
            synchronized(lock) {
                if (!stashFromPhone) stash = s
                if (!tpdbFromPhone) tpdb = t
                publish()
            }
        }
    }

    /** From the phone: null = not sent (keep), "" = removed. Called on the sync thread. */
    fun fromPhone(stashKey: String?, tpdbKey: String?): Unit = synchronized(lock) {
        if (stashKey != null) stashFromPhone = true
        if (tpdbKey != null) tpdbFromPhone = true
        var changed = false
        if (stashKey != null && stashKey.trim() != stash) { stash = stashKey.trim(); secrets?.put(SecretStore.STASHDB_KEY, stash.ifEmpty { null }); changed = true }
        if (tpdbKey != null && tpdbKey.trim() != tpdb) { tpdb = tpdbKey.trim(); secrets?.put(SecretStore.TPDB_KEY, tpdb.ifEmpty { null }); changed = true }
        if (changed) publish()
    }

    internal fun tpdbKey(): String = tpdb
    internal fun stashKey(): String = stash

    private fun publish() { _has.value = Has(stash.isNotEmpty(), tpdb.isNotEmpty()) }
}
