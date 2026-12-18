package com.favlib.tv.data

import org.junit.Assert.*
import org.junit.Test

class LibraryIndexTest {
    @Test fun nameLookupNeverReadsWorks() {
        val inaccessible = object : AbstractList<Work>() {
            override val size: Int get() = error("unexpected works access")
            override fun get(index: Int): Work = error("unexpected work lookup")
        }
        val index = LibraryStore.Index(LibrarySnapshot(performers = listOf(Performer("a", "Demo")), works = inaccessible))
        assertEquals("Demo", index.performers["a"]?.name)
    }

    @Test fun eachCastListIsNewestFirst() {
        val works = listOf(Work("old", y = "2018", who = listOf("a", "b")),
            Work("new", d = "2025-01-10", who = listOf("a")), Work("none", who = listOf("a")))
        val index = LibraryStore.Index(LibrarySnapshot(works = works))
        assertEquals(listOf("new", "old", "none"), index.worksOf("a").map { it.key })
        assertEquals("old", index.worksOf("b").single().key)
        assertTrue(index.worksOf("c").isEmpty())
        assertSame(index.worksOf("a"), index.worksOf("a"))
    }
}
