package com.favlib.tv.data

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey

/**
 * Small secrets (pairing key, Real-Debrid key) in EncryptedSharedPreferences.
 * Falls back to plain app-private prefs if the keystore is unusable (some TV firmwares).
 * Opening is slow (keystore), so it happens lazily — only touch this from background threads.
 */
class SecretStore(context: Context) {
    private val app = context.applicationContext

    private val prefs: SharedPreferences by lazy { open() }

    private fun open(): SharedPreferences {
        return try {
            val master = MasterKey.Builder(app)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            EncryptedSharedPreferences.create(
                app,
                "fav_secure",
                master,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
            )
        } catch (t: Throwable) {
            FavLog.w("encrypted prefs unavailable, using private prefs", t)
            app.getSharedPreferences("fav_secure_fallback", Context.MODE_PRIVATE)
        }
    }

    fun get(name: String): String? = try {
        prefs.getString(name, null)
    } catch (t: Throwable) {
        FavLog.w("secret read failed: $name", t)
        null
    }

    fun put(name: String, value: String?) {
        try {
            val e = prefs.edit()
            if (value == null) e.remove(name) else e.putString(name, value)
            e.commit()
        } catch (t: Throwable) {
            FavLog.w("secret write failed: $name", t)
        }
    }

    companion object {
        const val PAIR_KEY = "pair_key"
        const val RD_KEY = "rd_key"
        /** Discover keys from the phone (/v1/state). Never logged. */
        const val STASHDB_KEY = "stashdb_key"
        const val TPDB_KEY = "tpdb_key"
    }
}
