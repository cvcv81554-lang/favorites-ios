package com.favlib.tv.data

import com.favlib.tv.diag.DiagRules
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

class JsonFileTest {
    /** The crash of asks.json: eight threads save one file at once. */
    @Test fun manyWritersOfOneFile() {
        val dir = Files.createTempDirectory("jf").toFile()
        val f = JsonFile(java.io.File(dir, "asks.json"), ListSerializer(Int.serializer()))
        val failed = AtomicInteger()
        val last = AtomicInteger()
        (0 until 8).map { thread { repeat(40) { try { f.write(List(200) { last.get() }) } catch (e: Throwable) { failed.incrementAndGet() } } } }.forEach { it.join() }
        assertEquals(0, failed.get())
        assertEquals(200, f.read()!!.size)
        (0 until 8).map { thread { repeat(20) { last.incrementAndGet(); f.keep { listOf(last.get()) } } } }.forEach { it.join() }
        assertEquals("the newest is in the file", listOf(160), f.read())
        assertEquals(listOf("asks.json"), dir.list()!!.toList())
    }

    @Test fun clearsAgainOnlyWhenItGrew() {
        val mb = 1024L
        assertTrue(DiagRules.worthClearing(410 * mb, 2500 * mb, 0, 0, 0))
        assertFalse(DiagRules.worthClearing(415 * mb, 2502 * mb, 400 * mb, 2495 * mb, 95_000))
        assertTrue(DiagRules.worthClearing(450 * mb, 2502 * mb, 400 * mb, 2495 * mb, 95_000))
        assertTrue(DiagRules.worthClearing(405 * mb, 2600 * mb, 400 * mb, 2495 * mb, 95_000))
        assertTrue(DiagRules.worthClearing(405 * mb, 2500 * mb, 400 * mb, 2495 * mb, 700_000))
    }
}
