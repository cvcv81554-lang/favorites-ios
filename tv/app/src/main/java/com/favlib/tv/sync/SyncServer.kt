package com.favlib.tv.sync

import com.favlib.tv.data.FavLog
import fi.iki.elonen.NanoHTTPD
import fi.iki.elonen.NanoHTTPD.IHTTPSession
import fi.iki.elonen.NanoHTTPD.Method
import fi.iki.elonen.NanoHTTPD.Response
import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream

/**
 * The TV's HTTP endpoint (NanoHTTPD). Port: 38551, then 38552…38560, then any free port.
 * Each request runs on its own NanoHTTPD thread (DefaultAsyncRunner: one thread per connection, no fixed pool);
 * [SyncHandler] serialises them, except `/v1/wait`, which parks its own thread for ≤ 25 s and is capped at
 * two concurrent waits (extra ones are answered at once), so long-polls cannot pile up threads.
 */
class SyncServer(private val handler: SyncHandler) {

    private var http: Http? = null

    val isRunning: Boolean
        @Synchronized get() = http?.isAlive == true

    /** Listening port, or 0 when stopped. */
    val port: Int
        @Synchronized get() = http?.takeIf { it.isAlive }?.listeningPort ?: 0

    /** Starts (if not running) and returns the port, or 0 when no port could be bound. */
    @Synchronized
    fun start(): Int {
        http?.let { if (it.isAlive) return it.listeningPort }
        http = null
        val candidates = (FIRST_PORT..LAST_PORT).toList() + 0
        for (p in candidates) {
            val server = Http(p, handler)
            try {
                server.start(SOCKET_TIMEOUT_MS, true)
                http = server
                FavLog.i("sync server listening on ${server.listeningPort}")
                return server.listeningPort
            } catch (e: IOException) {
                try {
                    server.stop()
                } catch (ignored: Throwable) {
                }
            }
        }
        FavLog.e("sync server: no port could be bound")
        return 0
    }

    @Synchronized
    fun stop() {
        try {
            http?.stop()
        } catch (t: Throwable) {
            FavLog.w("sync server stop failed", t)
        }
        http = null
    }

    private class Http(port: Int, private val handler: SyncHandler) : NanoHTTPD(port) {

        override fun serve(session: IHTTPSession): Response {
            return try {
                // VPN setup page for the phone's browser (token-protected; see vpn/VpnWeb.kt)
                com.favlib.tv.vpn.VpnWeb.handle(session)?.let { return it }
                // «أضف موقع» (token-protected, only while its dialog is open; see sites/SiteWeb.kt)
                com.favlib.tv.sites.SiteWeb.handle(session)?.let { return it }
                // «أرسل السجل للجوال» (token-protected, only while the diagnostics screen is open; see diag/DiagWeb.kt)
                com.favlib.tv.diag.DiagWeb.handle(session)?.let { return it }
                if (session.method != Method.POST) return empty(Response.Status.NOT_FOUND)
                val path = session.uri ?: ""
                if (path !in SyncHandler.PATHS) return empty(Response.Status.NOT_FOUND)
                val headers = session.headers
                val length = headers["content-length"]?.trim()?.toLongOrNull()
                    ?: return empty(Response.Status.BAD_REQUEST)
                if (length < 0 || length > MAX_BODY) return empty(Response.Status.BAD_REQUEST)
                val body = readExactly(session.inputStream, length.toInt())
                    ?: return empty(Response.Status.BAD_REQUEST)
                val reply = handler.handle(path, headers["x-fav-tv"], body)
                respond(reply)
            } catch (t: Throwable) {
                FavLog.e("sync server: request failed", t)
                empty(Response.Status.INTERNAL_ERROR)
            }
        }

        private fun respond(reply: SyncHandler.Reply): Response {
            val status = when (reply.status) {
                200 -> Response.Status.OK
                400 -> Response.Status.BAD_REQUEST
                401 -> Response.Status.UNAUTHORIZED
                404 -> Response.Status.NOT_FOUND
                503 -> Response.Status.SERVICE_UNAVAILABLE
                else -> Response.Status.INTERNAL_ERROR
            }
            if (reply.status != 200) return empty(status)
            return NanoHTTPD.newFixedLengthResponse(
                status, MIME, ByteArrayInputStream(reply.body), reply.body.size.toLong(),
            )
        }

        private fun empty(status: Response.Status): Response =
            NanoHTTPD.newFixedLengthResponse(status, MIME, ByteArrayInputStream(ByteArray(0)), 0L)

        /** Reads exactly [length] bytes (the body); null if the stream ends early. */
        private fun readExactly(input: InputStream, length: Int): ByteArray? {
            val buf = ByteArray(length)
            var off = 0
            while (off < length) {
                val n = input.read(buf, off, length - off)
                if (n < 0) return null
                off += n
            }
            return buf
        }
    }

    companion object {
        const val FIRST_PORT = 38551
        const val LAST_PORT = 38560
        private const val SOCKET_TIMEOUT_MS = 30_000
        private const val MAX_BODY = 64L * 1024 * 1024
        private const val MIME = "application/octet-stream"
    }
}
