@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.lock

import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.components.panel
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Backspace
import androidx.compose.material.icons.filled.Lock
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.security.MessageDigest
import java.security.SecureRandom

/** Optional 4-digit app lock. Only a salted, stretched SHA-256 hash is stored, in private prefs. */
class PinStore(context: Context) {
    private val prefs = context.getSharedPreferences("fav_ui_lock", Context.MODE_PRIVATE)

    fun isSet(): Boolean = prefs.getString(KEY_HASH, null) != null

    fun verify(pin: String): Boolean {
        val salt = prefs.getString(KEY_SALT, null) ?: return false
        return hash(salt, pin) == prefs.getString(KEY_HASH, null)
    }

    fun set(pin: String) {
        val bytes = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val salt = bytes.joinToString("") { "%02x".format(it) }
        prefs.edit().putString(KEY_SALT, salt).putString(KEY_HASH, hash(salt, pin)).apply()
        changed.value = changed.value + 1
    }

    fun clear() {
        prefs.edit().remove(KEY_SALT).remove(KEY_HASH).apply()
        changed.value = changed.value + 1
    }

    private fun hash(salt: String, pin: String): String {
        val md = MessageDigest.getInstance("SHA-256")
        var h = (salt + pin).toByteArray(Charsets.UTF_8)
        repeat(4000) { md.reset(); md.update(salt.toByteArray(Charsets.UTF_8)); h = md.digest(h) }
        return h.joinToString("") { "%02x".format(it) }
    }

    companion object {
        private const val KEY_HASH = "pin_hash"
        private const val KEY_SALT = "pin_salt"
        private val changed = MutableStateFlow(0)

        /** Bumped whenever the PIN is set or removed (the TV home «Play Next» row re-syncs on it). */
        val changes: StateFlow<Int> get() = changed
    }
}

/** Is there a PIN? For numbers that are private while there is one. */
object Private {
    private var pins: PinStore? = null
    fun init(context: Context) { pins = PinStore(context.applicationContext) }
    fun locked(): Boolean = pins?.isSet() == true
    /** Another number each time the app was left: what the PIN opened before that is closed again. */
    var visit by mutableLongStateOf(System.currentTimeMillis()); private set
    fun left() { visit++ }
}

/** Full-screen lock shown at app start when a PIN is set. */
@Composable
fun LockScreen(store: PinStore, onUnlock: () -> Unit) {
    var error by remember { mutableStateOf<String?>(null) }
    var failures by remember { mutableIntStateOf(0) }
    var lockedUntil by remember { mutableLongStateOf(0L) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    val waiting = lockedUntil > now
    LaunchedEffect(lockedUntil) {
        while (lockedUntil > System.currentTimeMillis()) { delay(1000); now = System.currentTimeMillis() }
        now = System.currentTimeMillis()
    }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Filled.Lock, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(30.dp))
            Spacer(Modifier.height(10.dp))
            Text("المفضلة مقفلة", style = FavType.pageTitle, color = Fav.text)
            Spacer(Modifier.height(4.dp))
            Text(
                when {
                    waiting -> "حاول بعد ${((lockedUntil - now) / 1000) + 1} ثانية"
                    error != null -> error!!
                    else -> "دخّل الرمز من الريموت أو من الأزرار"
                },
                style = MaterialTheme.typography.bodyMedium,
                color = if (error != null || waiting) Fav.rose else Fav.muted,
            )
            Spacer(Modifier.height(20.dp))
            PinPad(enabled = !waiting) { entered ->
                if (store.verify(entered)) {
                    onUnlock()
                } else {
                    failures++
                    error = "الرمز غلط"
                    if (failures % 5 == 0) {
                        lockedUntil = System.currentTimeMillis() + 30_000
                        now = System.currentTimeMillis()
                    }
                }
            }
        }
    }
}

/** Four dots + a 3×4 keypad. Number keys on the remote work too. Calls [onComplete] at 4 digits. */
@Composable
fun PinPad(enabled: Boolean = true, onComplete: (String) -> Unit) {
    var entered by remember { mutableStateOf("") }
    val first = remember { FocusRequester() }

    fun add(d: Char) {
        if (!enabled || entered.length >= 4) return
        entered += d
        if (entered.length == 4) { val pin = entered; entered = ""; onComplete(pin) }
    }

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier.onKeyEvent { ev ->
            if (ev.type != KeyEventType.KeyDown) return@onKeyEvent false
            val digit = when (ev.key) {
                Key.Zero, Key.NumPad0 -> '0'
                Key.One, Key.NumPad1 -> '1'
                Key.Two, Key.NumPad2 -> '2'
                Key.Three, Key.NumPad3 -> '3'
                Key.Four, Key.NumPad4 -> '4'
                Key.Five, Key.NumPad5 -> '5'
                Key.Six, Key.NumPad6 -> '6'
                Key.Seven, Key.NumPad7 -> '7'
                Key.Eight, Key.NumPad8 -> '8'
                Key.Nine, Key.NumPad9 -> '9'
                else -> null
            }
            if (digit != null) { add(digit); true } else false
        },
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            repeat(4) { i ->
                Box(
                    Modifier.size(14.dp).background(if (i < entered.length) Fav.gold else Fav.glass, CircleShape),
                )
            }
        }
        Spacer(Modifier.height(22.dp))
        // Keypads read left-to-right everywhere.
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                for (row in listOf("123", "456", "789")) {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        for (c in row) {
                            PadKey(c.toString(), if (c == '1') Modifier.focusRequester(first) else Modifier) { add(c) }
                        }
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PadKey("مسح") { entered = "" }
                    PadKey("0") { add('0') }
                    PadKey("", icon = true) { entered = entered.dropLast(1) }
                }
            }
        }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; first.tryFocus() }
}

@Composable
private fun PadKey(label: String, modifier: Modifier = Modifier, icon: Boolean = false, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        modifier = modifier.size(width = 76.dp, height = 54.dp),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(50)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Color.Transparent,
            contentColor = Fav.text,
            focusedContainerColor = Fav.focus,
            focusedContentColor = Fav.onFocus,
            pressedContainerColor = Fav.focus,
            pressedContentColor = Fav.onFocus,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.06f),
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            if (icon) {
                Icon(Icons.AutoMirrored.Filled.Backspace, contentDescription = "حذف", modifier = Modifier.size(22.dp))
            } else {
                Text(label, style = if (label.length == 1) FavType.number else FavType.meta, textAlign = TextAlign.Center)
            }
        }
    }
}

/** Settings flow: choose a PIN, then repeat it. */
@Composable
fun PinSetupDialog(onDismiss: () -> Unit, onSet: (String) -> Unit) {
    var firstPin by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    PinDialogFrame(
        title = if (firstPin == null) "اختار رمز من 4 أرقام" else "عيد الرمز للتأكيد",
        message = error,
        onDismiss = onDismiss,
    ) {
        PinPad { pin ->
            val f = firstPin
            when {
                f == null -> { firstPin = pin; error = null }
                f == pin -> onSet(pin)
                else -> { firstPin = null; error = "الرمزين مو نفس بعض، من جديد" }
            }
        }
    }
}

/** Settings flow: confirm the current PIN before removing it. */
@Composable
fun PinVerifyDialog(store: PinStore, title: String, onDismiss: () -> Unit, onVerified: () -> Unit) {
    var error by remember { mutableStateOf<String?>(null) }
    PinDialogFrame(title = title, message = error, onDismiss = onDismiss) {
        PinPad { pin -> if (store.verify(pin)) onVerified() else error = "الرمز غلط" }
    }
}

@Composable
private fun PinDialogFrame(title: String, message: String?, onDismiss: () -> Unit, content: @Composable () -> Unit) {
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier.panel(400.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(title, style = FavType.section, color = Fav.text)
            Spacer(Modifier.height(4.dp))
            Text(message ?: "رجوع للإلغاء", style = MaterialTheme.typography.bodySmall, color = if (message != null) Fav.rose else Fav.muted)
            Spacer(Modifier.height(18.dp))
            content()
        }
    }
}
