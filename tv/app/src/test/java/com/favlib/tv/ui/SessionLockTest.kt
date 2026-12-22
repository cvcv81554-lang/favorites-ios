package com.favlib.tv.ui

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionLockTest {
    @Test fun locksOnlyAfterAWhileInTheBackground() {
        assertFalse(Session.mustLock(0L, 9_999_999L))                      // never left
        assertFalse(Session.mustLock(1_000L, 31_000L))                     // system permission screen
        assertTrue(Session.mustLock(1_000L, 1_000L + Session.LOCK_AFTER_MS))
    }
}
