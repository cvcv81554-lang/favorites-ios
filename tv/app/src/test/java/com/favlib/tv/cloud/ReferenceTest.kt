package com.favlib.tv.cloud

import com.favlib.tv.data.*
import org.junit.Assert.*
import org.junit.Test

class ReferenceTest {
    private val work=Work("a",t="Evening Walk",s="Demo Studio",d="2020-05-06",du=17,who=listOf("p"))
    private val file=CloudFile("","","0001.mov",42,id="demo",seconds=1028,checked=true,frames=listOf(1234567L))
    private val items=listOf(work,work.copy(key="b",t="Daylight"),work.copy(key="c",t="A Summer Day"))
    @Test fun roundedThreeWayTieNeedsEvidence() {
        val tied=suggest(file,items)
        assertEquals(1,tied.map { it.score }.distinct().size)
        assertNull(confident(tied))
        val refs=mapOf("a" to Reference(1001),"b" to Reference(1028,listOf("one","two")),"c" to Reference(1011))
        val precise=suggest(file,items,refs=refs)
        assertEquals("b",precise.first().work.key)
        assertNull(confident(precise))
        val ranked=suggest(file,items,refs=refs,looks=mapOf("one" to Look(-1L),"two" to Look(1234567L)))
        assertEquals("two",ranked.first().picture)
        assertEquals(100,ranked.first().visual)
        assertEquals("b",confident(ranked)?.key)
    }
    @Test fun colorsAndPositionMatter() {
        val a=Look(7654321,List(12) { if (it<6) 0 else 0xffffff })
        assertEquals(100,a.similarity(a))
        assertTrue(a.similarity(a.copy(colors=a.colors.reversed()))<80)
    }
    @Test fun rejectConflictsAndUnexpectedSources() {
        assertEquals(0,Reference(1234).plus(Reference(2100)).seconds)
        assertTrue(References.studioPage("https://wowgirls.com.example.org/title").isBlank())
        assertTrue(References.studioPage("https://wowgirls.com/title?token=test").isBlank())
        val page="""<script type="application/ld+json">{"@type":"VideoObject","name":"Evening Walk","duration":"PT17M8S","thumbnailUrl":["https://www.wowgirls.com/a.jpg","https://www.wowgirls.com/b.jpg"]}</script>"""
        val result=References.video(page,work)
        assertEquals(1028,result?.seconds)
        assertEquals(2,result?.pictures?.size)
        assertNull(References.video(page,items[1]))
    }
    @Test fun metadataMustMatchTheRightWork() {
        val stash="""{"data":{"queryScenes":{"scenes":[{"id":"abc","title":"Evening Walk","studio":{"name":"Demo Studio"},"release_date":"2020-05-06","duration":1028,"images":[{"url":"https://stashdb.org/scene.jpg"}]}]}}}"""
        val tp="""{"data":[{"id":43,"title":"Evening Walk","site":{"name":"Demo Studio"},"date":"2020-05-06","duration":1028,"image":"https://cdn.theporndb.net/image.jpg"}]}"""
        for ((raw,source) in listOf(stash to true,tp to false)) {
            val parsed=References.parse(raw,source,items).second.getValue("a")
            assertEquals(1028,parsed.seconds)
            assertEquals(1,parsed.pictures.size)
            assertTrue(References.parse(raw.replace("2020","2018"),source,items).second.isEmpty())
        }
    }
    @Test fun revisitOnlyUnresolvedWithReferenceImagery() {
        val a=Account("","","",listOf(file),1)
        val v=Vault(person="p",accounts=listOf(a))
        val index=CloudIndex(pending=listOf(1 to file),review=mapOf(file.id to suggest(file,items)))
        assertTrue(deeper(v,index,0).isEmpty())
        val richer=index.copy(review=mapOf(file.id to suggest(file,items,mapOf("a" to 1234567L))))
        assertEquals(1,deeper(v,richer,0).size)
        for (f in listOf(file.copy(manual=""),file.copy(detailed=true),file.copy(checked=false)))
            assertTrue(deeper(v,richer.copy(pending=listOf(1 to f)),0).isEmpty())
    }
}
