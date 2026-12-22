package com.favlib.tv.ui.vpn

import android.app.Activity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Autorenew
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.PowerSettingsNew
import androidx.compose.material.icons.filled.VpnKey
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.QrCode
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.vpn.AppVpn
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun VpnScreen(@Suppress("UNUSED_PARAMETER") nav: AppNav) {
    val ctx = LocalContext.current
    remember { AppVpn.init(ctx); true }
    val state by AppVpn.state.collectAsState()
    val msg by AppVpn.message.collectAsState()
    val hasConfig by AppVpn.hasConfig.collectAsState()
    val info by Graph.pairing.pairInfo.collectAsState()
    var showQr by remember { mutableStateOf(!hasConfig) }
    var auto by remember { mutableStateOf(AppVpn.auto) }
    val token = remember(showQr) { AppVpn.newToken() }
    val scope = rememberCoroutineScope()
    val mainFocus = remember { FocusRequester() }

    // again when the phone's settings arrive: the main button is another one then
    LaunchedEffect(hasConfig) { if (hasConfig) showQr = false; delay(80); mainFocus.tryFocus() }

    val consent = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
        if (r.resultCode == Activity.RESULT_OK) scope.launch { AppVpn.connect(ctx) }
    }
    fun connect() {
        val i = AppVpn.consentIntent(ctx)
        if (i != null) consent.launch(i) else scope.launch { AppVpn.connect(ctx) }
    }

    Column(Modifier.fillMaxSize().background(Fav.bg).padding(bottom = 40.dp)) {
        ScreenTitle("VPN للتطبيق", subtitle = "يمر منه اتصال المفضلة TV بس، ويبقى شغال ما دام التطبيق مفتوح")
        Spacer(Modifier.height(24.dp))
        Row(Modifier.padding(horizontal = Dims.padH), horizontalArrangement = Arrangement.spacedBy(40.dp)) {
            Column(Modifier.widthIn(max = 620.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                val (label, color) = when (state) {
                    AppVpn.State.On -> "متصل ✓" to Fav.ok
                    AppVpn.State.Connecting -> "يتصل…" to Fav.gold
                    AppVpn.State.Error -> "ما اتصل" to Fav.rose
                    AppVpn.State.Off -> (if (hasConfig) "مو متصل" else "ما فيه إعدادات للحين") to Fav.muted
                }
                Text(label, style = MaterialTheme.typography.headlineSmall, color = color)
                if (msg.isNotEmpty()) Text(msg, style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (hasConfig) {
                        val on = state == AppVpn.State.On || state == AppVpn.State.Connecting
                        FavButton(if (on) "افصل" else "اتصل", { if (on) scope.launch { AppVpn.disconnect() } else connect() },
                            Modifier.focusRequester(mainFocus), icon = Icons.Filled.PowerSettingsNew, primary = true)
                        FavButton(if (showQr) "إخفاء الرمز" else "غيّر الإعدادات", { showQr = !showQr }, icon = Icons.Filled.Edit)
                    } else {
                        FavButton("أعرض الرمز", { showQr = true }, Modifier.focusRequester(mainFocus), icon = Icons.Filled.VpnKey, primary = true)
                    }
                }
                FavButton(
                    if (auto) "يتصل تلقائيًا لمن تفتح التطبيق" else "ما يتصل تلقائيًا",
                    { auto = !auto; AppVpn.auto = auto }, icon = Icons.Filled.Autorenew,
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    "الإعدادات من مزوّد VPN يعطيك ملف WireGuard (مثلاً Proton VPN: من حسابك ← Downloads ← WireGuard configuration). " +
                        "الملف فيه مفتاحك الخاص ويبقى محفوظ في التلفزيون بس.",
                    style = MaterialTheme.typography.bodyMedium, color = Fav.muted,
                )
            }
            val pi = info
            if (showQr && pi != null) {
                val url = "http://${pi.h}:${pi.p}/vpn?t=$token"
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    QrCode(url, 260.dp)
                    Text("صوّر الرمز بجوالك (نفس الواي فاي)\nوالصق ملف الإعدادات", style = MaterialTheme.typography.bodyMedium, color = Fav.text)
                    Text(url, style = MaterialTheme.typography.labelMedium, color = Fav.muted,
                        modifier = Modifier.background(Fav.surface, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 4.dp).width(320.dp))
                }
            }
        }
    }
}

/** Connects at app start when the user enabled it and Android already allowed the VPN (no dialog). */
@Composable
fun VpnAutoConnect() {
    val ctx = LocalContext.current
    LaunchedEffect(Unit) {
        AppVpn.init(ctx)
        if (AppVpn.auto && AppVpn.hasConfig.value && AppVpn.consentIntent(ctx) == null &&
            AppVpn.state.value == AppVpn.State.Off) {
            AppVpn.connect(ctx)
        }
    }
}
