package com.favlib.tv.sync

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class CryptoTest {

    private fun hex(s: String): ByteArray = ByteArray(s.length / 2) { i -> s.substring(i * 2, i * 2 + 2).toInt(16).toByte() }

    private fun toHex(b: ByteArray): String = b.joinToString("") { String.format("%02x", it.toInt() and 0xFF) }

    private val key = ByteArray(32) { it.toByte() }   // 00 01 … 1f

    @Test
    fun roundTrip() {
        val plain = "{\"phone\":\"آيفون محمد\",\"appVersion\":\"3.0.1\"}".toByteArray(Charsets.UTF_8)
        val box = Crypto.seal(key, plain)
        assertEquals(Crypto.NONCE_SIZE + plain.size + Crypto.TAG_SIZE, box.size)
        assertArrayEquals(plain, Crypto.open(key, box))
    }

    @Test
    fun noncesAreRandom() {
        val plain = "same".toByteArray()
        assertNotEquals(toHex(Crypto.seal(key, plain)), toHex(Crypto.seal(key, plain)))
    }

    @Test
    fun tamperedBodyIsRejected() {
        val box = Crypto.seal(key, "hello".toByteArray())
        for (i in intArrayOf(0, Crypto.NONCE_SIZE, box.size - 1)) {
            val bad = box.copyOf()
            bad[i] = (bad[i].toInt() xor 0x01).toByte()
            try {
                Crypto.open(key, bad)
                fail("tampered byte $i accepted")
            } catch (ignored: CryptoException) {
            }
        }
    }

    @Test(expected = CryptoException::class)
    fun wrongKeyIsRejected() {
        val box = Crypto.seal(key, "hello".toByteArray())
        Crypto.open(ByteArray(32) { 7 }, box)
    }

    @Test(expected = CryptoException::class)
    fun truncatedBodyIsRejected() {
        Crypto.open(key, ByteArray(27))
    }

    /**
     * Vector generated with Python `cryptography`:
     * AESGCM(bytes(range(32))).encrypt(bytes.fromhex("000102030405060708090a0b"), b"favtv sync v1 test vector", None),
     * prefixed with the nonce — the CryptoKit SealedBox.combined layout.
     */
    @Test
    fun matchesCryptoKitCombinedLayout() {
        val nonce = hex("000102030405060708090a0b")
        val plain = "favtv sync v1 test vector".toByteArray(Charsets.US_ASCII)
        val expected = "000102030405060708090a0b" +
            "2163a06fb3c5b162e322b7fd80c90c08f0a2a74295182b134a" +
            "2fcf32640d3f127d52a78d44e3429a6f"
        assertEquals(expected, toHex(Crypto.seal(key, plain, nonce)))
        assertArrayEquals(plain, Crypto.open(key, hex(expected)))
    }

    @Test
    fun gzipRoundTripAndPack() {
        val json = ("{\"works\":[" + (1..500).joinToString(",") { "{\"key\":\"w$it\",\"t\":\"عنوان $it\"}" } + "]}")
            .toByteArray(Charsets.UTF_8)
        val gz = Crypto.gzip(json)
        assertTrue(gz.size < json.size)
        assertArrayEquals(json, Crypto.gunzip(gz))
        assertArrayEquals(json, Crypto.unpack(key, Crypto.pack(key, json)))
    }

    @Test(expected = java.io.IOException::class)
    fun gunzipHonoursCap() {
        Crypto.gunzip(Crypto.gzip(ByteArray(10_000)), maxBytes = 1_000)
    }
}
