package com.favlib.tv.diag

import android.os.SystemClock
import fi.iki.elonen.NanoHTTPD
import fi.iki.elonen.NanoHTTPD.IHTTPSession
import fi.iki.elonen.NanoHTTPD.Response
import java.security.SecureRandom

/**
 * «أرسل السجل للجوال»: the redacted log as a page on the TV's existing LAN server (sync/SyncServer.kt) at
 * /diag/<token> (+ «.txt» to download). The token is random, made when the diagnostics screen opens, and dies
 * when the screen closes or after 10 minutes — no other path answers.
 */
object DiagWeb {
    private const val TTL_MS = 10 * 60_000L
    @Volatile private var token = ""
    @Volatile private var until = 0L

    /** A fresh token, valid [TTL_MS]. */
    fun open(): String {
        val abc = "abcdefghijkmnpqrstuvwxyz23456789"
        val r = SecureRandom()
        val t = (1..16).map { abc[r.nextInt(abc.length)] }.joinToString("")
        until = SystemClock.elapsedRealtime() + TTL_MS
        token = t
        return t
    }

    fun close() { token = ""; until = 0L }

    /** Minutes left (0 = closed). */
    fun minutesLeft(): Int {
        if (token.isEmpty()) return 0
        val left = until - SystemClock.elapsedRealtime()
        return if (left <= 0) 0 else ((left + 59_999) / 60_000).toInt()
    }

    private fun ok(t: String): Boolean {
        val cur = token
        if (cur.isEmpty() || t.length != cur.length || SystemClock.elapsedRealtime() > until) return false
        var diff = 0
        for (i in cur.indices) diff = diff or (cur[i].code xor t[i].code)
        return diff == 0
    }

    fun handle(session: IHTTPSession): Response? {
        val uri = session.uri ?: return null
        if (!uri.startsWith("/diag/")) return null
        val rest = uri.removePrefix("/diag/")
        val asFile = rest.endsWith(".txt")
        if (!ok(rest.removeSuffix(".txt"))) {
            return NanoHTTPD.newFixedLengthResponse(Response.Status.NOT_FOUND, "text/html; charset=utf-8",
                page("الرابط انتهى", "افتح «الأداء والأعطال» في التلفزيون واضغط «أرسل السجل للجوال» من جديد.", null, null))
        }
        val text = runCatching { DiagMonitor.shareText() }.getOrElse { "تعذّر تجهيز السجل: ${it.javaClass.simpleName}" }
        if (asFile) {
            return NanoHTTPD.newFixedLengthResponse(Response.Status.OK, "text/plain; charset=utf-8", text).apply {
                addHeader("Content-Disposition", "attachment; filename=\"favtv-log.txt\"")
                addHeader("Cache-Control", "no-store")
            }
        }
        return NanoHTTPD.newFixedLengthResponse(Response.Status.OK, "text/html; charset=utf-8",
            page("سجل المفضلة TV", "انسخ النص أو نزّله كملف، وأرسله في المحادثة.", text, "/diag/$rest.txt")).apply {
            addHeader("Cache-Control", "no-store")
        }
    }

    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")

    private fun page(title: String, note: String, text: String?, fileUrl: String?): String {
        val body = if (text == null) "" else """
<div class="row"><button onclick="cp()">انسخ النص</button><a class="btn" href="${esc(fileUrl.orEmpty())}">نزّله كملف</a></div>
<p id="ok"></p>
<textarea id="t" readonly dir="auto">${esc(text)}</textarea>
<script>function cp(){var t=document.getElementById('t');t.focus();t.select();t.setSelectionRange(0,t.value.length);
var ok=false;try{ok=document.execCommand('copy')}catch(e){}
document.getElementById('ok').textContent=ok?'انتسخ ✓':'حدد النص وانسخه بيدك';}</script>"""
        return """<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>body{font-family:-apple-system,system-ui,sans-serif;background:#140A0F;color:#F3EDEA;margin:0;padding:20px}
h1{color:#D4AF6A;font-size:22px;margin:0 0 6px}p{color:#C9BDB8;line-height:1.6;margin:6px 0}
.row{display:flex;gap:10px;margin:12px 0}
button,.btn{flex:1;padding:14px;border:0;border-radius:12px;background:#D4AF6A;color:#140A0F;font-size:16px;font-weight:700;text-align:center;text-decoration:none}
.btn{background:#2E1B24;color:#F3EDEA}
textarea{width:100%;height:68vh;box-sizing:border-box;border-radius:12px;border:1px solid #4a3340;background:#22131A;color:#F3EDEA;padding:12px;font:12px ui-monospace,monospace;white-space:pre}</style>
</head><body><h1>${esc(title)}</h1><p>${esc(note)}</p>$body</body></html>"""
    }
}
