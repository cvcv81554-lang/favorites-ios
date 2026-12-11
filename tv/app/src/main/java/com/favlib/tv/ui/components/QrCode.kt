package com.favlib.tv.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.favlib.tv.data.PairInfo
import com.favlib.tv.sync.Qr
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** QR code on a white card (quiet zone included), generated off the main thread. */
@Composable
fun QrCode(text: String, size: Dp, modifier: Modifier = Modifier) {
    val px = with(LocalDensity.current) { (size - 24.dp).roundToPx() }.coerceAtLeast(64)
    val bitmap by produceState<ImageBitmap?>(initialValue = null, text, px) {
        value = withContext(Dispatchers.Default) {
            runCatching { Qr.bitmap(text, px).asImageBitmap() }.getOrNull()
        }
    }
    Box(modifier.size(size).background(Color.White, RoundedCornerShape(14.dp)).padding(12.dp)) {
        bitmap?.let {
            Image(it, contentDescription = "رمز QR", modifier = Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
        }
    }
}

/** The pairing QR payload (compact JSON of PairInfo, defaults included). */
fun pairPayload(info: PairInfo): String = Qr.payload(info)
