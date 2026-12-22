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
        val s = suggest(f.copy(seconds=0,frames=listOf(bits)),listOf(w),mapOf("w" to bits)).single()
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

    private val bits=217654333143L
    private val file=f.copy(checked=true,frames=listOf(bits,167788923L))
    private val account=Account("user","","",listOf(file),1)
    private val vault=Vault(p.id,"DemoStudio.com","Alias",listOf(account))
    private val lib=LibrarySnapshot(performers=listOf(p),works=listOf(w))

    @Test fun numberedFileUsesDurationAndSavedFrame() {
        assertTrue(makeIndex(vault,lib).works.isEmpty())
        assertEquals(file,makeIndex(vault,lib,mapOf(w.key to (bits xor 3L))).works[w.key]?.single())
        assertNull(plan(vault,0).next)
        assertNull(confident(suggest(file.copy(seconds=500),listOf(w),mapOf(w.key to bits))))
    }
    @Test fun nearTieAndUnlinkRequireReview() {
        val covers=mapOf("w" to bits,"b" to (bits xor 1L))
        assertNull(confident(suggest(file,listOf(w,w.copy(key="b")),covers)))
        val v=vault.copy(accounts=listOf(account.copy(files=listOf(file.copy(manual="")))))
        assertTrue(makeIndex(v,lib,covers).works.isEmpty())
    }
    @Test fun threeHintsInOrder() {
        val i=index(f.copy(checked=true),works=(1..5).map { w.copy(key=it.toString(),du=1200+10*it) })
        val best=i.review.getValue("a")
        assertEquals(listOf("1","2","3"),best.map { it.work.key })
        assertTrue(best.all { it.reason.isNotBlank() })
        assertTrue(i.works.isEmpty())
    }
    @Test fun resumePastTwentyFiveIgnoringPhotos() {
        val done=(1..30).map { f.copy(id="f"+it,checked=true) }
        val v=vault.copy(accounts=listOf(account.copy(files=done+f.copy(photo=true)+f)),automatic=true)
        val saved=kotlinx.serialization.json.Json.encodeToString(Vault.serializer(),v)
        val step=plan(kotlinx.serialization.json.Json.decodeFromString(Vault.serializer(),saved),0)
        assertEquals(31,step.total)
        assertEquals(30,step.done)
        assertEquals(f,step.next?.second)
    }
    @Test fun quotaBlocksOnlyOneAccountAndRetriesLater() {
        val a=account.copy(files=listOf(f),quotaUntil=3000)
        val b=a.copy(slot=5,quotaUntil=0,files=listOf(f.copy(id="b",retryAt=1000)))
        val v=vault.copy(accounts=listOf(a,b))
        assertTrue(plan(v,100).limited)
        assertEquals(1000L,plan(v,100).retry)
        assertNull(plan(v,100).next)
        assertEquals(5,plan(v,1000).next?.first?.slot)
        assertEquals(1,plan(v,3000).next?.first?.slot)
    }

    @Test fun aLookalikeSisterSceneBlocksTheAutoLink() {
        // Two seconds from one work and a fair likeness: proof on its own, but a scene that is not in the
        // library would attach to whichever work happens to be about as long, unless the look singles it out.
        val one=w.copy(key="one",du=1203,p="p1")
        val two=w.copy(key="two",du=2400,p="p2")
        val probe=f.copy(checked=true,seconds=1202,samples=listOf(Look(bits)))
        val sister=mapOf("p1" to Look(bits xor 0x3FL),"p2" to Look(bits xor 0x7FL))
        val ranked=suggest(probe,listOf(one,two),looks=sister)
        assertTrue(ranked.first().proof)
        assertNull(confident(ranked))
        val apart=mapOf("p1" to Look(bits xor 0x3FL),"p2" to Look(bits xor 0xFFFFFFFFL))
        assertEquals("one",confident(suggest(probe,listOf(one,two),looks=apart))?.key)
        // an exact title is its own proof
        assertEquals("one",confident(suggest(probe.copy(title=one.t),listOf(one,two.copy(t="Other Scene")),looks=sister))?.key)
    }
    @Test fun shortlistDecidesLikeTheFullRanking() {
        val works=(1..12).map { n -> w.copy(key="k$n",du=1180+n*7,p="p$n") }
        val probe=f.copy(checked=true,seconds=1215,samples=listOf(Look(bits),Look(bits xor 0x5555L)))
        for (seed in 0..40) {
            val rng=java.util.Random(seed.toLong())
            val looks=works.associate { it.p to Look(bits xor (rng.nextLong() and (if (seed%3==0) 0xFFL else 0xFFFFFFL))) }
            val full=suggest(probe,works,looks=looks)
            val short=shortlist(full)
            assertTrue(short.size<=full.size)
            assertEquals(full.take(3),short.take(3))
            assertEquals(confident(full)?.key,confident(short)?.key)
        }
    }
    @Test fun fingerprintFindsTheWork() {
        val head = ByteArray(65536)
        val tail = ByteArray(65536)
        head[0] = 1
        tail[8] = 2
        assertEquals("0000000000020003", oshash(131072,head,tail))
        head[15] = -1   // sums wrap like unsigned 64-bit numbers
        assertEquals("ff00000000020003", oshash(131072,head,tail))
        val hash = "00000000000000ab"
        val refs = mapOf("w" to Reference(hashes=listOf(hash)))
        fun index(file: CloudFile, r: Map<String,Reference>, works: List<Work> = listOf(w)) = makeIndex(
            Vault(p.id,"DemoStudio","Stage",listOf(Account("user","","",listOf(file),1)),refs=r),
            LibrarySnapshot(performers=listOf(p),works=works),today=LocalDate.of(2026,1,1))
        val file = f.copy(seconds=0,oshash=hash)
        assertEquals("w",index(file,refs).clips.single().workKey)
        assertEquals(1,index(file,refs).hashed)
        assertTrue(index(file.copy(manual=""),refs).works.isEmpty())
        assertTrue(index(file,refs+("x" to Reference(hashes=listOf(hash))),listOf(w,w.copy(key="x"))).works.isEmpty())
        assertTrue(index(file,refs,listOf(w.copy(s="Other"))).works.isEmpty())
        val v = Vault(accounts=listOf(Account("","","",listOf(f,file,f.copy(photo=true)),1)))
        assertTrue(unhashed(v).isEmpty())
        assertEquals(listOf(f),unhashed(v.copy(refs=refs)).map { it.second })
        val raw = "{\"data\":{\"queryScenes\":{\"scenes\":[{\"id\":\"s1\",\"title\":\"x\",\"fingerprints\":[" +
            "{\"hash\":\"00000000000000AB\",\"algorithm\":\"OSHASH\"},{\"hash\":\"aaaaaaaaaaaaaaaa\",\"algorithm\":\"PHASH\"}]}]}}}"
        assertEquals(listOf(hash),References.parse(raw,true,listOf(w.copy(u="https://stashdb.org/scenes/s1"))).second.getValue("w").hashes)
    }
}
