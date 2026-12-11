package com.favlib.tv.sync

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** A body that could not be opened (wrong key, tampered, truncated). */
class CryptoException(message: String, cause: Throwable? = null) : Exception(message, cause)

/**
 * AES-256-GCM in CryptoKit `SealedBox.combined` layout: nonce(12) || ciphertext || tag(16).
 * Pure JVM (javax.crypto), safe to call from any thread.
 */
object Crypto {
    const val KEY_SIZE = 32
    const val NONCE_SIZE = 12
    const val TAG_SIZE = 16

    private val random = SecureRandom()

    fun randomBytes(n: Int): ByteArray {
        val b = ByteArray(n)
        random.nextBytes(b)
        return b
    }

    fun seal(key: ByteArray, plaintext: ByteArray): ByteArray = seal(key, plaintext, randomBytes(NONCE_SIZE))

    /** Deterministic variant for tests; never reuse a nonce with the same key in production. */
    fun seal(key: ByteArray, plaintext: ByteArray, nonce: ByteArray): ByteArray {
        require(key.size == KEY_SIZE) { "key must be 32 bytes" }
        require(nonce.size == NONCE_SIZE) { "nonce must be 12 bytes" }
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_SIZE * 8, nonce))
            val ctAndTag = cipher.doFinal(plaintext)
            val out = ByteArray(NONCE_SIZE + ctAndTag.size)
            System.arraycopy(nonce, 0, out, 0, NONCE_SIZE)
            System.arraycopy(ctAndTag, 0, out, NONCE_SIZE, ctAndTag.size)
            return out
        } catch (e: GeneralSecurityException) {
            throw CryptoException("seal failed", e)
        }
    }

    /** Opens a combined box; throws [CryptoException] on any failure. */
    fun open(key: ByteArray, combined: ByteArray): ByteArray {
        if (key.size != KEY_SIZE) throw CryptoException("bad key size")
        if (combined.size < NONCE_SIZE + TAG_SIZE) throw CryptoException("body too short")
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val spec = GCMParameterSpec(TAG_SIZE * 8, combined, 0, NONCE_SIZE)
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), spec)
            return cipher.doFinal(combined, NONCE_SIZE, combined.size - NONCE_SIZE)
        } catch (e: GeneralSecurityException) {
            throw CryptoException("open failed", e)
        }
    }

    fun gzip(data: ByteArray): ByteArray {
        val bos = ByteArrayOutputStream(maxOf(64, data.size / 4))
        GZIPOutputStream(bos).use { it.write(data) }
        return bos.toByteArray()
    }

    /** Gunzips with an output cap (default 256 MB) so a hostile body cannot exhaust memory. */
    fun gunzip(data: ByteArray, maxBytes: Int = 256 * 1024 * 1024): ByteArray {
        val bos = ByteArrayOutputStream(minOf(maxOf(256, data.size * 4), 32 * 1024 * 1024))
        GZIPInputStream(ByteArrayInputStream(data)).use { input ->
            val buf = ByteArray(64 * 1024)
            var total = 0
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                total += n
                if (total > maxBytes) throw IOException("gunzip: body too large")
                bos.write(buf, 0, n)
            }
        }
        return bos.toByteArray()
    }

    /** gzip then seal (outgoing bodies). */
    fun pack(key: ByteArray, json: ByteArray): ByteArray = seal(key, gzip(json))

    /** open then gunzip (incoming bodies). Throws [CryptoException] when the box does not open. */
    fun unpack(key: ByteArray, body: ByteArray): ByteArray = gunzip(open(key, body))
}
