package com.favlib.tv.ui.settings

import org.junit.Assert.*
import org.junit.Test

class AutoUpdateTest {
    private val mine = UpdateRules.Apk("com.favlib.favoritestv", 200, setOf("k"), 0)
    private val next = mine.copy(version = 210, size = 1_000, sha = "ab")
    private fun refuse(f: UpdateRules.Apk?, wanted: Int = 210, size: Long = 1_000, sha: String = "AB") = UpdateRules.refuse(f, mine, wanted, size, sha)

    @Test fun onlyThisAppNewerWholeAndSignedTheSame() {
        assertEquals("", refuse(next)); assertEquals("a release page without size and digest", "", refuse(next.copy(sha = ""), size = 0, sha = ""))
        assertEquals("unreadable", refuse(null)); assertEquals("package", refuse(next.copy(name = "x"))); assertEquals("version", refuse(next.copy(version = 209)))
        assertEquals("version", refuse(next.copy(version = 200), wanted = 200)); assertEquals("size", refuse(next.copy(size = 999))); assertEquals("digest", refuse(next.copy(sha = "cd")))
        assertEquals("signature", refuse(next.copy(certs = setOf("other")))); assertEquals("signature", refuse(next.copy(certs = emptySet())))
    }

    @Test fun onceADay() {
        val h = 3600_000L; val now = 1_000 * h
        assertTrue(UpdateRules.due(now, 0, true)); assertFalse(UpdateRules.due(now, now - 10 * h, true)); assertTrue(UpdateRules.due(now, now - 23 * h, true))
        assertTrue("a look that failed", UpdateRules.due(now, now - 4 * h, false)); assertFalse(UpdateRules.due(now, now - h, false)); assertTrue("the clock went back", UpdateRules.due(now, now + h, true))
        assertEquals("ab12", UpdateRules.sha("sha256:ab12")); assertEquals("", UpdateRules.sha(null)); assertEquals("", UpdateRules.sha("md5:1"))
    }
}
