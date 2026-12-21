package com.favlib.tv.data

import com.favlib.tv.sync.Merge
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class LibraryStoreTest {
    private fun snap(rev: Long, rating: Double, fav: Boolean = false) =
        LibrarySnapshot(rev = rev, performers = listOf(Performer("a", name = "Demo", birth = "1990-01-01", rating = rating, fav = fav)))

    private fun withStore(block: (LibraryStore) -> Unit) {
        val dir = Files.createTempDirectory("fav-lib").toFile()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try { block(LibraryStore(dir, scope)) } finally { scope.cancel(); dir.deleteRecursively() }
    }

    @Test
    fun acknowledgedButIgnoredEditShowsThePhoneValue() = withStore { s ->
        s.replaceSnapshot(snap(1, 3.0))
        s.ratePerformer("a", 5.0)
        assertEquals(5.0, s.performer("a")!!.rating, 0.0)
        val id = s.pendingEdits().single().id
        s.replaceSnapshot(snap(2, 4.0))   // the phone has a newer rating and will ignore ours
        assertEquals(5.0, s.performer("a")!!.rating, 0.0)
        s.acknowledge(listOf(id))
        assertEquals(4.0, s.performer("a")!!.rating, 0.0)
        assertEquals(0, s.pendingCount())
    }

    @Test
    fun acknowledgingOneEditKeepsTheOthersOnTop() = withStore { s ->
        s.replaceSnapshot(snap(1, 3.0))
        s.ratePerformer("a", 5.0)
        s.setFav("a", true)
        val rating = s.pendingEdits().first { "rating" in it.set }.id
        s.replaceSnapshot(snap(2, 5.0))
        s.acknowledge(listOf(rating))
        assertTrue(s.performer("a")!!.fav)
        assertEquals(5.0, s.performer("a")!!.rating, 0.0)
        s.acknowledge(listOf("unknown"))
        assertEquals(1, s.pendingCount())
    }

    @Test
    fun minorsNeverEnterTheTvLibrary() = withStore { s ->
        val young = Performer("b", name = "Demo B", birth = "2015-01-01")
        val undated = Performer("c", name = "Demo C")
        s.replaceSnapshot(snap(1, 0.0).let { it.copy(performers = it.performers + young + undated, works = listOf(Work("w", who = listOf("a", "b")))) })
        assertEquals(listOf("a"), s.snapshot.value.performers.map { it.id })
        assertTrue(s.snapshot.value.works.isEmpty())
        assertFalse(s.snapshot.value.performers.any { it.id == "c" })
    }

    @Test
    fun tvStampIsAlwaysAfterTheEntryItReplaces() {
        assertEquals(100.0, Merge.stampAfter(100.0, null), 0.0)
        assertEquals(100.0, Merge.stampAfter(100.0, 50.0), 0.0)
        assertTrue(Merge.stampAfter(100.0, 500.0) > 500.0)   // TV clock behind the phone
    }
}
