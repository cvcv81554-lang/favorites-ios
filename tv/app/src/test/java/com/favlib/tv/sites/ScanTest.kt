package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ScanTest {
    private fun same(rx: Regex, input: String) {
        val a = rx.findAll(input).toList()
        val b = rx.scan(input).toList()
        assertEquals(a.size, b.size)
        for (i in a.indices) {
            assertEquals(a[i].range, b[i].range)
            assertEquals(a[i].value, b[i].value)
            assertEquals(a[i].groupValues, b[i].groupValues)
            assertEquals(a[i].groups.size, b[i].groups.size)
            for (g in a[i].groups.indices) assertEquals(a[i].groups[g]?.range, b[i].groups[g]?.range)
        }
    }

    @Test
    fun matchesFindAll() {
        val html = "<a href=\"/v/1\" title=\"One\">x</a><a href=\"/v/2\">y</a><meta content=\"z\"><a href=\"/v/3\" title=\"Three\">"
        same(Regex("""href="(/v/\d+)"(?:\s+title="([^"]+)")?"""), html)
        same(Regex("""<meta[^>]+>"""), html)
        same(Regex("""\d*"""), "a12b3")        // empty matches advance like findAll
        same(Regex("""(x)|(y)"""), "xyx")       // an unmatched group is "" / null
        assertEquals(listOf("1", "2", "3"), Regex("""/v/(\d)""").scan(html).map { it.groupValues[1] }.toList())
        assertNull(Regex("q").scan(html).firstOrNull())
        assertEquals("/v/2", Regex("""/v/\d""").scan(html).first().next()?.value)
    }
}
