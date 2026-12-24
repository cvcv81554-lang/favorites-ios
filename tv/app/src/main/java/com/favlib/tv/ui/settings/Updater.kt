package com.favlib.tv.ui.settings

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import com.favlib.tv.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit

sealed interface UpdateState {
    data object Idle : UpdateState
    data object Checking : UpdateState
    data object UpToDate : UpdateState
    data class Available(val version: Int, val url: String, val size: Long) : UpdateState
    data class Downloading(val version: Int, val progress: Float) : UpdateState
    /** [note]: what to do before «ثبّت» works (the file is kept, so nothing downloads twice). */
    data class Ready(val version: Int, val file: File, val note: String = "") : UpdateState
    data class Error(val message: String) : UpdateState
}

/**
 * Self-update from the GitHub release at BuildConfig.UPDATE_URL.
 * The release title is "Favorites TV 1.0.N"; N is compared with BuildConfig.VERSION_CODE.
 */
object Updater {
    private val client by lazy {
        // shares the app's one connection pool + dispatcher; no call timeout (the APK is a long download)
        com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(0, TimeUnit.SECONDS)
            .connectTimeout(15, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).build()
    }
    private val _state = MutableStateFlow<UpdateState>(UpdateState.Idle)
    val state: StateFlow<UpdateState> = _state.asStateFlow()

    /** Size and SHA-256 the release page gives for the file last seen there. */
    private var wantSize = 0L
    private var wantSha = ""
    fun file(ctx: Context) = File(File(ctx.cacheDir, "updates"), "FavoritesTV.apk")
    /** A checked file from an earlier run ([AutoUpdate]). */
    internal fun found(version: Int, f: File) { if (_state.value is UpdateState.Idle) _state.value = UpdateState.Ready(version, f); opened() }
    /** Ready before the app was opened (again): what the home page asks about ([UpdateReady]). */
    val offer = MutableStateFlow<UpdateState.Ready?>(null)
    fun opened() { offer.value = _state.value as? UpdateState.Ready }

    private val versionRe = Regex("""(\d+)\.(\d+)\.(\d+)""")

    private fun versionIn(s: String): Int? = versionRe.findAll(s).lastOrNull()?.groupValues?.get(3)?.toIntOrNull()

    suspend fun check() = withContext(Dispatchers.IO) {
        _state.value = UpdateState.Checking
        _state.value = try {
            val req = Request.Builder().url(BuildConfig.UPDATE_URL)
                .header("Accept", "application/vnd.github+json")
                .header("User-Agent", "FavoritesTV")
                .build()
            client.newCall(req).execute().use { resp ->
                when {
                    resp.code == 404 -> UpdateState.Error("ما فيه إصدار منشور للحين")
                    !resp.isSuccessful -> UpdateState.Error("ما قدرت أتحقق (${resp.code})")
                    else -> parseRelease(resp.body?.string().orEmpty())
                }
            }
        } catch (e: Exception) {
            UpdateState.Error("ما قدرت أتصل. تأكد من الإنترنت.")
        }
    }

    private fun parseRelease(body: String): UpdateState {
        val obj = Json.parseToJsonElement(body).jsonObject
        val title = obj["name"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val apk: JsonObject = obj["assets"]?.jsonArray
            ?.map { it.jsonObject }
            ?.firstOrNull { it["name"]?.jsonPrimitive?.contentOrNull.orEmpty().endsWith(".apk", ignoreCase = true) }
            ?: return UpdateState.Error("الإصدار ما فيه ملف APK")
        val apkName = apk["name"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val version = versionIn(title) ?: versionIn(apkName) ?: return UpdateState.Error("ما عرفت رقم الإصدار")
        val url = apk["browser_download_url"]?.jsonPrimitive?.contentOrNull ?: return UpdateState.Error("رابط التحميل ناقص")
        val size = apk["size"]?.jsonPrimitive?.longOrNull ?: 0L
        wantSize = size
        wantSha = UpdateRules.sha(apk["digest"]?.jsonPrimitive?.contentOrNull)
        return if (version > BuildConfig.VERSION_CODE) UpdateState.Available(version, url, size) else UpdateState.UpToDate
    }

    suspend fun download(ctx: Context, version: Int, url: String) = withContext(Dispatchers.IO) {
        _state.value = UpdateState.Downloading(version, 0f)
        val dir = File(ctx.cacheDir, "updates").apply { mkdirs() }
        val part = File(dir, "FavoritesTV.apk.part")
        val target = file(ctx)
        _state.value = try {
            val req = Request.Builder().url(url).header("User-Agent", "FavoritesTV").build()
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) throw IOException("HTTP ${resp.code}")
                val body = resp.body ?: throw IOException("empty body")
                val total = body.contentLength()
                body.byteStream().use { input ->
                    part.outputStream().use { out ->
                        val buf = ByteArray(64 * 1024)
                        var done = 0L
                        var lastPct = -1
                        while (true) {
                            ensureActive()
                            val r = input.read(buf)
                            if (r < 0) break
                            out.write(buf, 0, r)
                            done += r
                            if (total > 0) {
                                val pct = (done * 100 / total).toInt()
                                if (pct != lastPct) { lastPct = pct; _state.value = UpdateState.Downloading(version, pct / 100f) }
                            }
                        }
                    }
                }
            }
            target.delete()
            if (!part.renameTo(target)) throw IOException("rename failed")
            val why = AutoUpdate.check(ctx, target, version, wantSize, wantSha)
            if (why.isEmpty()) { AutoUpdate.keep(ctx, version, wantSize, wantSha); UpdateState.Ready(version, target) }
            else {
                target.delete()
                com.favlib.tv.data.FavLog.w("update refused: $why")
                UpdateState.Error("الملف اللي وصل مو سليم. جرّب مرة ثانية.")
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            part.delete()
            _state.value = UpdateState.Idle
            throw e
        } catch (e: Exception) {
            part.delete()
            UpdateState.Error("انقطع التحميل. جرّب مرة ثانية.")
        }
    }

    /** Opens the system installer; first sends him to the permission screen if needed. */
    fun install(ctx: Context, ready: UpdateState.Ready) {
        try {
            if (!ctx.packageManager.canRequestPackageInstalls()) {
                val i = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${ctx.packageName}"))
                ctx.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                _state.value = ready.copy(note = "فعّل «السماح من هذا المصدر» وارجع اضغط «ثبّت» مرة ثانية")
                return
            }
            val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.files", ready.file)
            val i = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(i)
        } catch (e: ActivityNotFoundException) {
            _state.value = ready.copy(note = "افتح إعدادات التلفزيون ← التطبيقات ← الوصول الخاص ← تثبيت تطبيقات غير معروفة")
        }
    }

    /** Ready file left over from an earlier download is still valid only for a newer build. */
    fun reset() { if (_state.value !is UpdateState.Downloading) _state.value = UpdateState.Idle }
}
