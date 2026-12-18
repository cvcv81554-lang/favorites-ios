package com.favlib.tv.discover

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.util.concurrent.TimeUnit

/**
 * Optional extra photos for a StashDB suggestion on the TV, using the key synced from the phone
 * (header `ApiKey`, never in the URL, never logged). Any failure returns an empty list.
 */
object StashDbClient {
    private val ID = Regex("^[0-9A-Za-z-]{8,64}$")
    private val http by lazy {
        // shares the app's one connection pool + dispatcher threads (each OkHttpClient.Builder() made its own: threads on a 32-bit TV)
        com.favlib.tv.watch.AddonClient.http.newBuilder().connectTimeout(8, TimeUnit.SECONDS).readTimeout(10, TimeUnit.SECONDS).build()
    }
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun photos(id: String, max: Int = 6): List<String> = withContext(Dispatchers.IO) {
        val key = DiscoverKeys.stashKey()
        if (key.isEmpty() || !ID.matches(id)) return@withContext emptyList()
        try {
            val body = buildJsonObject {
                put("query", JsonPrimitive("query(\$id:ID!){findPerformer(id:\$id){images{url}}}"))
                put("variables", buildJsonObject { put("id", JsonPrimitive(id)) })
            }.toString()
            val req = Request.Builder().url("https://stashdb.org/graphql")
                .header("ApiKey", key)
                .post(body.toRequestBody("application/json".toMediaType()))
                .build()
            http.newCall(req).execute().use { r ->
                if (!r.isSuccessful) return@use emptyList()
                val text = r.body?.string() ?: return@use emptyList()
                val root = json.parseToJsonElement(text) as? JsonObject ?: return@use emptyList()
                val imgs = root["data"]?.jsonObject?.get("findPerformer")?.jsonObject?.get("images")?.jsonArray ?: return@use emptyList()
                imgs.mapNotNull { it.jsonObject["url"]?.jsonPrimitive?.contentOrNull }
                    .filter { it.startsWith("https://") && !it.contains('?') }
                    .distinct().take(max)
            }
        } catch (e: Exception) {
            emptyList()
        }
    }
}
