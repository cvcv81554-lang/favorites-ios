package com.favlib.tv.cloud

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.Json
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.ResponseBody.Companion.asResponseBody
import okio.buffer
import okio.source
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.nio.ByteBuffer
import java.util.Base64
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.CipherInputStream
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

internal class TransferLimit(val seconds: Long) : IOException()
internal object MegaClient {
    // The app's shared pool. No call timeout: playback reads one range for as long as the video plays.
    private val http = com.favlib.tv.watch.AddonClient.http.newBuilder().followRedirects(false).followSslRedirects(false)
        .connectTimeout(12,TimeUnit.SECONDS).readTimeout(22,TimeUnit.SECONDS).callTimeout(0,TimeUnit.SECONDS).build()
    private const val endpoint = "https://g.api.mega.co.nz/cs"
    private fun post(url: String, data: String, challenge: String = ""): JSONObject {
        require(url.substringBefore('?') == endpoint)
        val req = Request.Builder().url(url).post(data.toRequestBody("application/json".toMediaType()))
        if (challenge.isNotEmpty()) req.header("X-Hashcash", challenge)
        return http.newCall(req.build()).execute().use { r ->
            val src = checkNotNull(r.body).source()
            require(!src.request(12L*1024*1024))
            JSONObject().put("challenge",r.header("X-Hashcash").orEmpty()).put("body",src.readUtf8())
        }
    }

    private class Bridge(private var login: String, val result: CompletableDeferred<String>) {
        @JavascriptInterface fun take(): String = login.also { login = "" }
        @JavascriptInterface fun call(url: String, body: String, token: String): String = try {
            check(!result.isCompleted)
            post(url,body,token).toString()
        } catch (_: Exception) { "" }
        @JavascriptInterface fun finish(value: String) { result.complete(value) }
    }

    @SuppressLint("SetJavaScriptEnabled")
    suspend fun index(context: Context, input: String): Account {
        fun asset(path: String) = context.assets.open(path).bufferedReader().use { it.readText() }
        val page = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'unsafe-inline'\">" +
            "<script>" + asset("package/dist/main.browser-umd.js") + "</script><script>" + asset("cloud.js") + "</script>"
        // brings the browser's library in here: on the main thread it held the picture for 2.4 s
        withContext(Dispatchers.IO) { runCatching { WebSettings.getDefaultUserAgent(context) } }
        val raw = withContext(Dispatchers.Main) {
            val result = CompletableDeferred<String>()
            val view = WebView(context)
            try {
                view.settings.apply {
                    blockNetworkLoads = true
                    allowFileAccess = false
                    allowContentAccess = false
                    cacheMode = WebSettings.LOAD_NO_CACHE
                    javaScriptEnabled = true
                }
                view.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest) = true
                    override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                        result.complete("")
                        return true
                    }
                }
                view.addJavascriptInterface(Bridge(input,result),"Bridge")
                view.loadDataWithBaseURL("https://index.invalid/",page,"text/html","UTF-8",null)
                withTimeout(90_000) { result.await() }
            } finally {
                result.cancel()
                view.destroy()
            }
        }
        return Json.decodeFromString<Account>(raw).also { require(it.sid.isNotEmpty() && it.user.isNotEmpty()) }
    }

    private fun command(sid: String, body: JSONObject): String {
        val url = endpoint.toHttpUrl().newBuilder().addQueryParameter("id",System.nanoTime().toString())
            .addQueryParameter("sid",sid).build()
        return post(url.toString(),JSONArray().put(body).toString()).getString("body")
    }
    fun logout(sid: String) = runCatching { command(sid,JSONObject().put("a","sml")).trim() in setOf("0","[0]") }.getOrDefault(false)

    private val links = mutableMapOf<String, Pair<Long,String>>()
    @Synchronized fun clear() = links.clear()
    @Synchronized private fun link(sid: String, f: CloudFile): String {
        val now = System.currentTimeMillis()
        links[f.id]?.takeIf { it.first > now }?.let { return it.second }
        val obj = JSONObject().put("a","g").put("g",1).put("ssl",2).put("n",f.node)
        val response = command(sid,obj).trim()
        if (response in setOf("-17","[-17]")) throw TransferLimit(3600)
        val result = JSONArray(response).getJSONObject(0)
        if (result.optInt("e")==-17) throw TransferLimit(3600)
        require(result.getLong("s") == f.size)
        val url = result.getString("g").toHttpUrl()
        require(url.isHttps && url.port == 443 && (url.host.endsWith(".mega.co.nz") || url.host.endsWith(".mega.nz")))
        if (links.size >= 32) links.clear()
        links[f.id] = now + 180_000L to url.toString()
        return url.toString()
    }

    // Read an aligned segment from a user's own file. MEGA uses CTR for seekable partial reads.
    fun stream(sid: String, f: CloudFile, start: Long, end: Long): java.io.InputStream {
        val aligned = start - start%16
        val uri = link(sid,f) + "/" + aligned + "-" + end
        val cipher = fileCipher(Base64.getDecoder().decode(f.secret),aligned)
        val resp = http.newCall(Request.Builder().url(uri).build()).execute()
        try {
            if (resp.code == 509) {
                clear()
                throw TransferLimit((resp.header("X-Mega-Time-Left")?.toLongOrNull() ?: 3600L).coerceIn(60L,604800L))
            }
            if (resp.code != 200) { clear(); throw IOException("MEGA " + resp.code) }
            val stream = CipherInputStream(checkNotNull(resp.body).byteStream().buffered(65536),cipher)
            repeat((start-aligned).toInt()) { if (stream.read() < 0) throw IOException() }
            return stream
        } catch (e: Exception) { resp.close(); throw e }
    }
    fun fileCipher(raw: ByteArray, aligned: Long): Cipher {
        require(raw.size == 32 && aligned >= 0 && aligned % 16 == 0L)
        val key = ByteArray(16) { (raw[it].toInt() xor raw[it+16].toInt()).toByte() }
        val iv = ByteBuffer.allocate(16).put(raw,16,8).putLong(aligned/16).array()
        return Cipher.getInstance("AES/CTR/NoPadding").apply {
            init(Cipher.DECRYPT_MODE,SecretKeySpec(key,"AES"),IvParameterSpec(iv))
        }
    }

    val media = Interceptor { chain ->
        val request = chain.request()
        if (request.url.host != "cloud.invalid") return@Interceptor chain.proceed(request)
        try {
            val id = request.url.pathSegments.last().substringBefore('.')
            val (account,f) = Cloud.resolve(id) ?: throw IOException()
            val range = request.header("Range")
            val (start,end) = segment(range,f.size)
            val length = end-start+1
            val body = stream(account.sid,f,start,end).source().buffer().asResponseBody(null,length)
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(if (range==null) 200 else 206)
                .message("OK").header("Accept-Ranges","bytes").header("Cache-Control","no-store")
                .header("Content-Length",length.toString())
                .apply { if (range != null) header("Content-Range","bytes $start-$end/"+f.size) }
                .body(body).build()
        } catch (_: Exception) { throw IOException("Cloud media unavailable") }
    }
    fun segment(range: String?, size: Long): Pair<Long,Long> {
        val r = range?.removePrefix("bytes=") ?: "0-"
        val start = r.substringBefore('-').toLong()
        val end = minOf(size-1,r.substringAfter('-').ifEmpty { (size-1).toString() }.toLong())
        require(start in 0..end)
        return start to end
    }
}
