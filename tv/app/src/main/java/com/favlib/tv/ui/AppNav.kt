package com.favlib.tv.ui

import com.favlib.tv.player.PlayRequest

/** Navigation actions available to every screen (implemented in FavTvApp with navigation-compose). */
interface AppNav {
    fun back()
    fun home()
    fun library()
    fun works()
    fun watchHome()
    fun discover()
    fun news()
    fun stats()
    fun settings()
    fun performer(id: String)
    fun work(key: String)
    fun watchItem(itemKey: String)
    fun watchSearch(query: String)
    fun play(req: PlayRequest)
    /** «من المواقع»: search the video sites for a work. */
    fun sites(q: com.favlib.tv.sites.SiteQuery)
    /** Open a site page in the remote-driven web player. */
    fun web(url: String, title: String = "")
    /** [web] in place of the site player that is open. */
    fun webNext(url: String, title: String) { back(); web(url, title) }
    /** «مثل هذا»: [key] = a site video's page, or `w:` + a library work's key. */
    fun similar(key: String) {}
    /** «لمحات» and «القنوات اللي تتابعها». */
    fun glimpses() {}
    fun follows() {}
    /** In-app VPN settings. */
    fun vpn()
}
