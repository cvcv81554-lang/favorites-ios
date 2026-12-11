package com.favlib.tv.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.R
import com.favlib.tv.data.Graph
import com.favlib.tv.data.SyncPhase
import com.favlib.tv.data.SyncStatus
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.QrCode
import com.favlib.tv.ui.components.pairPayload
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.theme.Fav

/** First run (or unpaired / empty library): big pairing QR, three steps, live sync status. */
@Composable
fun WelcomeScreen(hasLibrary: Boolean, onBrowse: () -> Unit) {
    val info by Graph.pairing.pairInfo.collectAsState()
    val status by Graph.pairing.status.collectAsState()
    val paired by Graph.pairing.paired.collectAsState()
    val browseFocus = remember { FocusRequester() }

    Row(
        Modifier.fillMaxSize().background(Fav.bg).padding(horizontal = 64.dp, vertical = 40.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_mark), contentDescription = null, tint = Color.Unspecified, modifier = Modifier.size(34.dp))
                Spacer(Modifier.width(12.dp))
                Text("المفضلة TV", style = MaterialTheme.typography.headlineLarge, color = Fav.text)
            }
            Spacer(Modifier.height(10.dp))
            Text(
                if (paired) "الجوال مربوط. ننتظر المكتبة توصل." else "اربط التلفزيون بجوالك عشان تطلع مكتبتك هنا.",
                style = MaterialTheme.typography.bodyLarge, color = Fav.muted,
            )
            Spacer(Modifier.height(28.dp))
            Step(1, "افتح «المفضلة» على جوالك")
            Step(2, "المزيد ← ربط التلفزيون")
            Step(3, "صوّر الرمز اللي على الشاشة")
            Spacer(Modifier.height(24.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Wifi, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text("الجوال والتلفزيون لازم يكونون على نفس الواي فاي", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            }
            Spacer(Modifier.height(20.dp))
            SyncLine(status)
            if (hasLibrary) {
                Spacer(Modifier.height(22.dp))
                FavButton("تصفح المكتبة الموجودة", onBrowse, modifier = Modifier.focusRequester(browseFocus), primary = true)
                LaunchedEffect(Unit) { withFrameNanos { }; browseFocus.tryFocus() }
            }
        }
        Spacer(Modifier.width(48.dp))
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            val i = info
            if (i != null) {
                QrCode(pairPayload(i), 300.dp)
                Spacer(Modifier.height(12.dp))
                Text(i.n, style = MaterialTheme.typography.titleMedium, color = Fav.text)
                // Addresses read left-to-right.
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                    Text("${i.h}:${i.p}", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                }
            } else {
                Box(Modifier.size(300.dp).background(Fav.surface, RoundedCornerShape(14.dp)), contentAlignment = Alignment.Center) {
                    Text("يجهّز الاتصال…", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
                }
                Spacer(Modifier.height(12.dp))
                Text(status.message.ifEmpty { "تأكد إن التلفزيون متصل بالشبكة" }, style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            }
        }
    }
}

@Composable
private fun Step(n: Int, text: String) {
    Row(Modifier.padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(32.dp).background(Fav.surface2, CircleShape), contentAlignment = Alignment.Center) {
            Text("$n", style = MaterialTheme.typography.titleMedium, color = Fav.text)
        }
        Spacer(Modifier.width(14.dp))
        Text(text, style = MaterialTheme.typography.titleLarge, color = Fav.text)
    }
}

/** One status line + a progress bar while photos are coming in. */
@Composable
fun SyncLine(status: SyncStatus, modifier: Modifier = Modifier) {
    val (icon, color) = when (status.phase) {
        SyncPhase.Error -> Icons.Filled.ErrorOutline to Fav.rose
        SyncPhase.Syncing -> Icons.Filled.Sync to Fav.text
        else -> Icons.Filled.Sync to Fav.muted
    }
    val text = status.message.ifEmpty {
        when (status.phase) {
            SyncPhase.Idle -> "بانتظار الجوال"
            SyncPhase.Syncing -> "جاري المزامنة…"
            SyncPhase.Done -> "تمت المزامنة"
            SyncPhase.Error -> "صار خطأ في المزامنة"
        }
    }
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(text, style = MaterialTheme.typography.bodyMedium, color = color)
            if (status.phoneName.isNotEmpty()) {
                Text(" · ${status.phoneName}", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            }
        }
        if (status.phase == SyncPhase.Syncing && status.photosPending > 0) {
            Spacer(Modifier.height(8.dp))
            // Total = the largest pending count seen this session, so the bar shows real progress.
            val total = remember { mutableIntStateOf(0) }
            LaunchedEffect(status.photosPending) {
                if (status.photosPending > total.intValue) total.intValue = status.photosPending
            }
            val t = maxOf(total.intValue, status.photosPending, 1)
            val frac = (1f - status.photosPending.toFloat() / t).coerceIn(0.03f, 1f)
            Box(Modifier.width(320.dp).height(6.dp).background(Fav.surface2, RoundedCornerShape(3.dp))) {
                Box(Modifier.fillMaxWidth(frac).height(6.dp).background(Fav.text.copy(alpha = 0.8f), RoundedCornerShape(3.dp)))
            }
            Spacer(Modifier.height(4.dp))
            Text("باقي " + Fmt.count(status.photosPending.toLong(), "صورة وحدة", "صورتين", "صور", "صورة"), style = MaterialTheme.typography.bodySmall, color = Fav.muted)
        }
    }
}
