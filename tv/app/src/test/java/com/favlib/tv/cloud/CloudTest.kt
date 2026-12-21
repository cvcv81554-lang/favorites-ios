package com.favlib.tv.cloud

import com.favlib.tv.data.*
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate
import java.security.SecureRandom

class CloudTest {
    private val p = Performer("p","Demo Artist",birth="1988-06-21")
    private val w = Work("w",t="An Example Title",s="Demo Studio",d="2020-01-01",du=20,who=listOf(p.id))
    private val f = CloudFile("node","","12345.mp4",1000,id="a",seconds=1201)
    private fun index(vararg files: CloudFile, slot: Int=1, artist: Performer=p, works: List<Work> = listOf(w),
                      date: String="") = makeIndex(
        Vault(p.id,"DemoStudio","Stage",listOf(Account("user","","",files.toList(),slot)),date),
        LibrarySnapshot(performers=listOf(artist),works=works),today=LocalDate.of(2026,1,1))

    @Test fun numbersAndDurationAreNotEnough() {
        val i = index(f)
        assertTrue(i.clips.isEmpty())
        assertEquals(w,i.review.getValue("a").single().work)
        assertEquals("w",index(f.copy(title=w.t)).clips.single().workKey)
        assertTrue(index(f.copy(title=w.t),works=listOf(w,w.copy(key="other"))).works.isEmpty())
    }
    @Test fun albumFiveCanMixStudiosButNeverArtists() {
        val file = f.copy(manual=w.key)
        val other = w.copy(s="Different")
        for (slot in 1..4) assertTrue(index(file,slot=slot,works=listOf(other)).works.isEmpty())
        assertEquals(1,index(file,slot=5,works=listOf(other)).clips.size)
        assertTrue(index(file,slot=5,works=listOf(other.copy(who=listOf("another")))).clips.isEmpty())
    }
    @Test fun lockedByAgeAndRelease() {
        val file = f.copy(manual=w.key)
        for (birth in listOf("","invalid","2002-01-02","2011-01-01"))
            assertTrue(index(file,artist=p.copy(birth=birth)).works.isEmpty())
        for (bad in listOf(w.copy(who=listOf("p","other")),w.copy(upc=true),w.copy(d=""),w.copy(d="2027-01-01")))
            assertTrue(index(file,works=listOf(bad)).works.isEmpty())
    }
    @Test fun fifthAccountPhotosNeedValidDate() {
        val file = f.copy(photo=true)
        assertTrue(index(file,slot=5).photos.isEmpty())
        assertTrue(index(file,slot=5,date="2005-03-01").photos.isEmpty())
        assertTrue(index(file,slot=3,date="2020-03-01").photos.isEmpty())
        assertEquals(listOf(f.url.replace(".mp4",".jpg")), index(file,slot=5,date="2020-03-01").photos)
    }
    @Test fun versionsAndDuplicates() {
        val a = f.copy(manual="w",height=720,fingerprint="1234567890123456789012")
        val i = index(a,a.copy(id="b"),a.copy(id="c",fingerprint="",height=1080))
        assertEquals(listOf("c","a"),i.works["w"]?.map { it.id })
        assertEquals(1,i.clips.size)
        assertTrue(index(a.copy(manual="",title=w.t)).works.isEmpty())
    }
    @Test fun visualSimilarityIsOnlyASuggestion() {
        val bits = 217654333143L
        val s = suggest(f.copy(frames=listOf(bits)),listOf(w),mapOf("w" to bits)).single()
        assertTrue(s.score>30)
        assertFalse(s.proof)
    }
    @Test fun streamSeeksAndBounds() {
        assertEquals(1L to 9L,MegaClient.segment("bytes=1-",10))
        assertEquals(0L to 9L,MegaClient.segment(null,10))
        assertEquals(3L to 9L,MegaClient.segment("bytes=3-12",10))
        assertThrows(IllegalArgumentException::class.java) { MegaClient.segment("bytes=12-",10) }
        val rng=SecureRandom()
        val raw=ByteArray(32).also(rng::nextBytes)
        val plain=ByteArray(171).also(rng::nextBytes)
        val data=MegaClient.fileCipher(raw,0).doFinal(plain)
        assertArrayEquals(plain.copyOfRange(51,171),MegaClient.fileCipher(raw,48)
            .doFinal(data.copyOfRange(48,171)).drop(3).toByteArray())
    }
}
