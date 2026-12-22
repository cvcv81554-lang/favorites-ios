package com.favlib.tv.sites

import android.os.SystemClock
import fi.iki.elonen.NanoHTTPD
import fi.iki.elonen.NanoHTTPD.IHTTPSession
import fi.iki.elonen.NanoHTTPD.Response
import java.security.SecureRandom

/**
 * «أضف موقع» from the phone's browser: /sites?t=<token> on the TV's LAN server, opened from the QR code. The token is
 * random, lives while the dialog is open (15 minutes at most), and only lets the phone add an address.
 */
object SiteWeb {
    @Volatile private var token = ""
    @Volatile private var until = 0L

    fun open(): String {
        val abc = "abcdefghijkmnpqrstuvwxyz23456789"
        val r = SecureRandom()
        token = (1..14).map { abc[r.nextInt(abc.length)] }.joinToString("")
        until = SystemClock.elapsedRealtime() + 15 * 60_000L
        return token
    }
    fun close() { token = ""; until = 0L }
    private fun ok(t: String?): Boolean = token.isNotEmpty() && SystemClock.elapsedRealtime() < until &&
        java.security.MessageDigest.isEqual(t.orEmpty().toByteArray(), token.toByteArray())

    fun handle(session: IHTTPSession): Response? {
        if (session.uri != "/sites") return null
        val t = session.parameters["t"]?.firstOrNull()
        if (!ok(t)) return html(Response.Status.UNAUTHORIZED, page("الرابط انتهى", "افتح «أضف موقع» في التلفزيون وصوّر الرمز من جديد.", null))
        if (session.method == NanoHTTPD.Method.POST) {
            val len = session.headers["content-length"]?.trim()?.toIntOrNull() ?: 0
            if (len <= 0 || len > 8_000) return html(Response.Status.BAD_REQUEST, page("كبير مرة", "الصق روابط المواقع بس.", t))
            session.parseBody(HashMap<String, String>())
            return html(Response.Status.OK, page("المفضلة TV", UserSites.add(session.parameters["s"]?.firstOrNull().orEmpty()) + ". النتيجة تطلع على الشاشة.", t))
        }
        return html(Response.Status.OK, page("أضف موقع", "الصق رابط الموقع. تقدر تضيف أكثر من واحد، كل رابط في سطر.", t))
    }

    private fun html(status: Response.Status, body: String): Response =
        NanoHTTPD.newFixedLengthResponse(status, "text/html; charset=utf-8", body).apply { addHeader("Cache-Control", "no-store") }
    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")

    private fun page(title: String, text: String, t: String?): String {
        val form = if (t == null) "" else """
<form method="post" action="/sites?t=${esc(t)}"><textarea name="s" dir="ltr" autocapitalize="off" autocorrect="off" placeholder="example.com"></textarea>
<button type="submit">أضف للتلفزيون</button></form>"""
        return """<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>body{font-family:-apple-system,system-ui,sans-serif;background:#140A0F;color:#F4EEF0;margin:0;padding:24px}h1{font-size:24px}p{color:#C9BDB8;line-height:1.6}
textarea{width:100%;height:150px;box-sizing:border-box;border-radius:12px;border:1px solid #4a3340;background:#22131A;color:#F4EEF0;padding:12px;font:16px ui-monospace,monospace}
button{margin-top:14px;width:100%;padding:14px;border:0;border-radius:12px;background:#D4AF6A;color:#140A0F;font-size:17px;font-weight:700}</style></head>
<body><h1>${esc(title)}</h1><p>${esc(text)}</p>$form</body></html>"""
    }
}
