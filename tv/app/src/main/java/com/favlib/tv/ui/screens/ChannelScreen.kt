package com.favlib.tv.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.player.Channel
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.channelPlay
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.Spinner
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first

/** «قناتك»: finds the first video and plays it. Coming back here from the player means the channel is over: straight on back. */
@Composable
fun ChannelScreen(kind: String, ref: String, nav: AppNav) {
    var started by rememberSaveable { mutableStateOf(false) }
    var empty by remember { mutableStateOf(false) }
    val back = remember { FocusRequester() }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(Unit) {
        // the page is only left once it is settled (the shell ignores a Back during the fade)
        suspend fun settled() { owner.lifecycle.currentStateFlow.first { it.isAtLeast(Lifecycle.State.RESUMED) } }
        if (started) { settled(); Channel.stop(); nav.back(); return@LaunchedEffect }
        val v = Channel.start(kind, ref)
        settled()
        if (v == null) { empty = true; delay(60); back.tryFocus() } else { started = true; nav.channelPlay(v) }
    }
    Box(Modifier.fillMaxSize().background(Fav.bg), contentAlignment = Alignment.Center) {
        when {
            empty -> EmptyState(
                Icons.Filled.LiveTv, "ما عند قناتك شي جاهز للحين",
                "القناة تشغّل اللي له مصدر جاهز: أعمال لقاها التطبيق في المواقع، ومحفوظاتك، وملفاتك. خلّ التطبيق مفتوح شوي بدون ما تلمس الريموت وهو يجهّزها.",
                actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = back,
            )
            !started -> Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Spinner(48.dp)
                Text("أختار لك أول فيديو…", style = MaterialTheme.typography.titleMedium, color = Fav.muted)
            }
        }
    }
}
