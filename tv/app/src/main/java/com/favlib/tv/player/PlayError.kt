package com.favlib.tv.player

import androidx.media3.common.PlaybackException

/**
 * A short Gulf-Arabic reason for a Media3 error (shown in the «why it failed» line and used to move on to the next
 * link). [http]: the HTTP status when the error is a bad response code, else 0.
 */
fun playErrorReason(code: Int, http: Int = 0): String = when {
    http == 403 || http == 404 || http == 410 -> "رابط منتهي"
    http >= 500 -> "السيرفر طايح ($http)"
    http > 0 -> "خطأ $http"
    code == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED ||
        code == PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED ||
        code == PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED ||
        code == PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES ||
        code == PlaybackException.ERROR_CODE_DECODING_FAILED -> "صيغة ما يدعمها التلفزيون"
    code == PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED -> "صيغة صوت ما يدعمها التلفزيون"
    code == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED ||
        code == PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED -> "نوع ملف ما يدعمه التلفزيون"
    code == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED ||
        code == PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED -> "ملف تالف"
    code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ||
        code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "السيرفر ما رد"
    code == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS -> "رابط منتهي"
    code == PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE -> "مو فيديو"
    else -> "خطأ تشغيل"
}
