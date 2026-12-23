package com.favlib.tv.data

import java.io.File
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

/** His lists on the TV: what may be shown of them, and what is inside. Pure. */
object SmartLists {
    const val MAX = 40
    const val MAX_IDS = 400

    /** Only [adults] and works the TV kept (every performer in them a confirmed adult), within the caps. */
    fun clean(l: List<SmartList>, adults: Set<String>, works: Set<String>): List<SmartList> = l.asSequence()
        .filter { it.id.isNotBlank() && it.name.isNotBlank() }.distinctBy { it.id }.take(MAX)
        .map { s ->
            val ok = s.ids.asSequence().distinct().filter { it in (if (s.people) adults else works) }.take(MAX_IDS).toList()
            if (ok.size == s.ids.size) s else s.copy(ids = ok)
        }.toList()

    /** The phone's lists, or his hand-made performer lists put together here when the phone is older and sends none. */
    fun of(s: LibrarySnapshot): List<SmartList> = s.smart.ifEmpty {
        s.lists.filter { it.name.isNotBlank() }.map { l ->
            val ids = s.performers.filter { l.id in it.lists }.map { it.id }
            SmartList(l.id, l.name, "performers", ids, ids.size)
        }.filter { it.ids.isNotEmpty() }
    }

    fun find(s: LibrarySnapshot, id: String): SmartList? = of(s).firstOrNull { it.id == id }
}

/** performer → the photo he chose as her cover on this TV. */
class TvCovers(private val file: File) {
    private val json = JsonFile(file, MapSerializer(String.serializer(), String.serializer()))
    private var map: Map<String, String>? = null
    @Synchronized fun read(): Map<String, String> = map ?: (json.read() ?: emptyMap()).also { map = it }
    @Synchronized fun set(pid: String, ref: String) {
        map = read() + (pid to ref)
        runCatching { json.write(read()) }.onFailure { FavLog.w("covers not saved", it) }
    }

    companion object {
        /** Her photos with [ref] first; as they are when she has no such photo any more. */
        fun apply(p: Performer, ref: String?): Performer =
            if (ref == null || ref == p.photos.firstOrNull() || ref !in p.photos) p else p.copy(photos = listOf(ref) + (p.photos - ref))
    }
}
