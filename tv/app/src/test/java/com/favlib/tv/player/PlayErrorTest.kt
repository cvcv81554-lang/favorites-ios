package com.favlib.tv.player

import androidx.media3.common.PlaybackException
import org.junit.Assert.assertEquals
import org.junit.Test

class PlayErrorTest {
    @Test
    fun reasons() {
        assertEquals("رابط منتهي", playErrorReason(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS, 410))
        assertEquals("صيغة ما يدعمها التلفزيون", playErrorReason(PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES))
        assertEquals("نوع ملف ما يدعمه التلفزيون", playErrorReason(PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED))
        assertEquals("السيرفر ما رد", playErrorReason(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT))
        assertEquals("خطأ تشغيل", playErrorReason(PlaybackException.ERROR_CODE_UNSPECIFIED))
    }
}
