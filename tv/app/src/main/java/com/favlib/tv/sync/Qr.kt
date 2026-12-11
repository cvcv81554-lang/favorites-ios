package com.favlib.tv.sync

import android.graphics.Bitmap
import android.graphics.Color
import com.favlib.tv.data.DataJson
import com.favlib.tv.data.PairInfo
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel

object Qr {
    /** Black-on-white QR bitmap of [text] (UTF-8, 1-module margin), about [size]×[size] pixels. */
    fun bitmap(text: String, size: Int): Bitmap {
        val hints = mapOf<EncodeHintType, Any>(
            EncodeHintType.CHARACTER_SET to "UTF-8",
            EncodeHintType.MARGIN to 1,
            EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M,
        )
        val side = size.coerceAtLeast(64)
        val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, side, side, hints)
        val w = matrix.width
        val h = matrix.height
        val pixels = IntArray(w * h)
        for (y in 0 until h) {
            val row = y * w
            for (x in 0 until w) pixels[row + x] = if (matrix.get(x, y)) Color.BLACK else Color.WHITE
        }
        return Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
    }

    /** The compact pairing JSON for the QR code (includes "app":"favtv","v":1). */
    fun payload(info: PairInfo): String = DataJson.json.encodeToString(PairInfo.serializer(), info)
}
