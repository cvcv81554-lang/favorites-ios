package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class MemoryFailTest {
    @Test
    fun fullMemoryNeverOffersAnotherWebView() {
        val l = Capture.failLayout(CaptureFail.MEMORY, vpnOn = true, vpnBusy = false, canConnect = true, hasOther = true)
        assertEquals(listOf(FailAction.RETRY), l.main)
        assertFalse(FailAction.OPEN_PAGE in l.main + l.more)
        assertEquals(listOf(FailAction.OTHER_SITE, FailAction.BACK), l.more)
    }
}
