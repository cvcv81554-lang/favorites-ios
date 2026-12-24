package com.favlib.tv.ui.saver

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.drawable.BitmapDrawable
import android.os.SystemClock
import android.service.dreams.DreamService
import android.view.KeyEvent
import android.view.View
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.viewinterop.AndroidView
import coil.imageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.diag.DiagMonitor
import com.favlib.tv.player.Blackout
import com.favlib.tv.ui.Session
import com.favlib.tv.ui.lock.PinStore
import com.favlib.tv.watch.WatchLocalPrefs
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalDate

/** «شاشة التوقف»: what may show and when. */
object SaverRules {
    class Photo(val ref: String, val name: String)

    /** The photos of his favourites (confirmed adults only), one of each before a second of anybody. */
    fun photos(lib: LibrarySnapshot, today: LocalDate, seed: Long): List<Photo> {
        val r = java.util.Random(seed)
        val each = lib.performers.filter { it.fav && it.photos.isNotEmpty() && !isMinorBirth(it.birth, today) }.shuffled(r)
            .map { p -> p.photos.filter { it.startsWith("https://") || it.startsWith("file:") }.shuffled(r).map { Photo(it, p.name) } }
        return (0 until (each.maxOfOrNull { it.size } ?: 0)).flatMap { i -> each.mapNotNull { it.getOrNull(i) } }
    }

    /** Behind the PIN nothing shows: not before it was typed, and not once the app would ask for it again. */
    fun open(pinSet: Boolean, unlocked: Boolean, leftAt: Long, now: Long): Boolean = !pinSet || (unlocked && !Session.mustLock(leftAt, now))
}

/** The state of the one inside the app. */
object Saver {
    var on by mutableStateOf(false)
        private set
    @Volatile private var awake = SystemClock.elapsedRealtime()
    private var waking = -1

    fun touch() { awake = SystemClock.elapsedRealtime() }
    fun idle(): Long = SystemClock.elapsedRealtime() - maxOf(awake, Blackout.lastKey)
    fun show() { on = true }
    fun hide() { on = false; touch() }

    /** Before anything else gets a button: the one that wakes the screen does nothing more, its release included. */
    fun key(e: KeyEvent): Boolean {
        if (e.keyCode == waking && (e.action == KeyEvent.ACTION_UP || e.repeatCount > 0)) { if (e.action == KeyEvent.ACTION_UP) waking = -1; return true }
        if (!on || e.keyCode in setOf(KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE)) return false
        if (e.action == KeyEvent.ACTION_DOWN) { waking = e.keyCode; hide() }
        return true
    }

    private fun dream(ctx: Context) = ComponentName(ctx, PhotoDream::class.java)
    /** The TV's own screensaver list offers it only after he asked for it. */
    fun dreamOn(ctx: Context) = ctx.packageManager.getComponentEnabledSetting(dream(ctx)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
    fun setDream(ctx: Context, on: Boolean) = ctx.packageManager.setComponentEnabledSetting(dream(ctx),
        if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
}

/** Watches the idle time while the app is open with nothing playing and no dialog up, and shows the photos over everything. */
@Composable
fun SaverHost() {
    val minutes by WatchLocalPrefs.saverMinutes.collectAsState()
    val focused = LocalWindowInfo.current.isWindowFocused
    LaunchedEffect(minutes, focused) {
        if (minutes <= 0 || !focused) return@LaunchedEffect
        Saver.touch()
        while (true) {
            delay(5_000)
            if (Cloud.playback.value || Blackout.on || !DiagMonitor.foreground) { if (Saver.on) Saver.hide() else Saver.touch() }
            else if (!Saver.on && Saver.idle() >= minutes * 60_000L) Saver.show()
        }
    }
    DisposableEffect(Unit) { onDispose { Saver.hide() } }
    if (!Saver.on) return
    val ctx = LocalContext.current
    val view = remember { SaverView(ctx) }
    AndroidView({ view }, Modifier.fillMaxSize())
    LaunchedEffect(view) { view.play { true } }
}

/** Android's screensaver («PhotoDream» in the TV's settings), off until he turns it on in the app. */
class PhotoDream : DreamService() {
    private var scope: CoroutineScope? = null
    private var view: SaverView? = null

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        isInteractive = false
        isFullscreen = true
        view = SaverView(this).also { setContentView(it) }
    }
    override fun onDreamingStarted() {
        super.onDreamingStarted()
        val pin = PinStore(applicationContext)
        WatchLocalPrefs.attach(applicationContext)
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main).also { s ->
            s.launch { view?.play { SaverRules.open(pin.isSet(), Session.unlocked, Session.leftAt, SystemClock.elapsedRealtime()) } }
        }
    }
    override fun onDreamingStopped() { scope?.cancel(); scope = null; super.onDreamingStopped() }
    override fun onDetachedFromWindow() { scope?.cancel(); view = null; super.onDetachedFromWindow() }
}

/**
 * One photo at a time, slowly moving, fading to black before the next is decoded — so a single bitmap of the screen's size is
 * all it holds. A plain view: the system's screensaver has no Compose around it.
 */
class SaverView(ctx: Context) : View(ctx) {
    private var bmp: Bitmap? = null
    private var name = ""
    private var n = 0
    private var from = 0L
    private val m = Matrix()
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val label = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 26f * resources.displayMetrics.density
        typeface = runCatching { resources.getFont(com.favlib.tv.R.font.alexandria_semibold) }.getOrNull() }

    init { setBackgroundColor(Color.BLACK) }

    /** Goes on until cancelled; [open] is asked before every photo, and a black screen stays when it says no. */
    suspend fun play(open: () -> Boolean) {
        while (true) {
            val names = WatchLocalPrefs.saverNames.value
            val list = SaverRules.photos(Graph.library.snapshot.value, LocalDate.now(), System.nanoTime())
            if (list.isEmpty() || !open()) { bmp = null; invalidate(); delay(3_000); continue }
            for (p in list) {
                if (!open()) break
                val b = decode(p.ref) ?: continue
                bmp = b; name = if (names) p.name else ""; n++; from = SystemClock.uptimeMillis()
                invalidate()
                delay(SHOW)
                bmp = null
                invalidate()
            }
            delay(500)
        }
    }

    private suspend fun decode(ref: String): Bitmap? {
        val data = Graph.photos.model(ref) ?: return null
        val req = ImageRequest.Builder(context).data(data).size(1920, 1080).allowHardware(false).allowRgb565(true).memoryCachePolicy(CachePolicy.DISABLED).build()
        return ((context.imageLoader.execute(req) as? SuccessResult)?.drawable as? BitmapDrawable)?.bitmap
    }

    override fun onDraw(c: Canvas) {
        super.onDraw(c)
        val b = bmp ?: return
        val t = SystemClock.uptimeMillis() - from
        val a = minOf(t.toFloat() / FADE, (SHOW - t).toFloat() / FADE, 1f).coerceIn(0f, 1f)
        val k = (t.toFloat() / SHOW).coerceIn(0f, 1f)
        val tall = b.height > b.width
        // a tall photo keeps its whole height, now here now there (no spot of the panel lights all night); a wide one fills the screen
        val s = (if (tall) height.toFloat() / b.height else maxOf(width.toFloat() / b.width, height.toFloat() / b.height)) * (1f + 0.07f * k)
        val room = width - b.width * s
        val x = if (tall) room * floatArrayOf(0.5f, 0.2f, 0.8f)[n % 3] else room * (if (n % 2 == 0) k else 1 - k)
        m.setScale(s, s)
        m.postTranslate(x, (height - b.height * s) * 0.5f)
        paint.alpha = (a * 255).toInt()
        c.drawBitmap(b, m, paint)
        if (name.isNotEmpty()) { label.alpha = (a * 200).toInt(); c.drawText(name, width * 0.05f, height * 0.93f, label) }
        postInvalidateDelayed(33)
    }

    private companion object { const val SHOW = 12_000L; const val FADE = 1_600L }
}
