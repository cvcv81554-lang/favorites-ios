package com.favlib.tv.vpn

import fi.iki.elonen.NanoHTTPD
import fi.iki.elonen.NanoHTTPD.IHTTPSession
import fi.iki.elonen.NanoHTTPD.Response

/**
 * Tiny page served by the TV's sync server at /vpn?t=<token>: the phone (same Wi-Fi, opened from the QR on the
 * TV's VPN screen) pastes its WireGuard config. The token is random, shown only on the TV, valid 15 minutes.
 */
object VpnWeb {
    fun handle(session: IHTTPSession): Response? {
        if (session.uri != "/vpn") return null
        val token = session.parameters["t"]?.firstOrNull()
        if (!AppVpn.tokenOk(token)) return html(Response.Status.UNAUTHORIZED, page("الرابط انتهى", "افتح صفحة الـ VPN في التلفزيون وصوّر الرمز من جديد.", null))
        if (session.method == NanoHTTPD.Method.POST) {
            val len = session.headers["content-length"]?.trim()?.toIntOrNull() ?: 0
            if (len <= 0 || len > 16_000) return html(Response.Status.BAD_REQUEST, page("كبير مرة", "الملف أكبر من المتوقع.", token))
            val files = HashMap<String, String>()
            session.parseBody(files)
            val conf = session.parameters["conf"]?.firstOrNull().orEmpty()
            val err = AppVpn.saveConfig(conf)
            return if (err == null) html(Response.Status.OK, page("تم ✓", "وصلت الإعدادات للتلفزيون. ارجع للتلفزيون واضغط «اتصل».", null))
            else html(Response.Status.OK, page("فيه مشكلة", err, token))
        }
        return html(Response.Status.OK, page("VPN للمفضلة TV", "افتح ملف الإعدادات (.conf) من مزوّدك، انسخ كل اللي فيه والصقه هنا.", token))
    }

    private fun html(status: Response.Status, body: String): Response =
        NanoHTTPD.newFixedLengthResponse(status, "text/html; charset=utf-8", body)

    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")

    private fun page(title: String, text: String, token: String?): String {
        val form = if (token == null) "" else """
            <form method="post" action="/vpn?t=${esc(token)}">
              <textarea name="conf" dir="ltr" placeholder="[Interface]&#10;PrivateKey = …&#10;Address = …&#10;&#10;[Peer]&#10;PublicKey = …&#10;Endpoint = …"></textarea>
              <button type="submit">أرسل للتلفزيون</button>
            </form>"""
        return """<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>body{font-family:-apple-system,system-ui,sans-serif;background:#140A0F;color:#F3EDEA;margin:0;padding:24px}
h1{color:#D4AF6A;font-size:24px}p{color:#C9BDB8;line-height:1.6}
textarea{width:100%;height:240px;box-sizing:border-box;border-radius:12px;border:1px solid #4a3340;background:#22131A;color:#F3EDEA;padding:12px;font:14px ui-monospace,monospace}
button{margin-top:14px;width:100%;padding:14px;border:0;border-radius:12px;background:#D4AF6A;color:#140A0F;font-size:17px;font-weight:700}</style>
</head><body><h1>${esc(title)}</h1><p>${esc(text)}</p>$form</body></html>"""
    }
}
