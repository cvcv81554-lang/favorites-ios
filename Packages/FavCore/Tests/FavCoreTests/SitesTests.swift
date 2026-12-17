import XCTest
@testable import FavCore

/// «من المواقع»: قراءة النتائج (بأشكالها الحقيقية، بأسماء مخترعة)، الترتيب، واستخراج الرابط المباشر — نفس اختبارات التلفزيون.
final class SitesTests: XCTestCase {
    func def(_ id: String) -> SiteDef { SiteCatalog.def(id)! }

    func testVariantsAndEncoding() {
        let q = SiteQuery(title: "Golden Hour Sunset [4K] (2024)", performers: ["Alina Vale", "Mia Stone"])
        XCTAssertEqual(q.variants(), ["Alina Vale Golden Hour Sunset", "Golden Hour Sunset", "Alina Vale Mia Stone"])
        XCTAssertEqual(SiteQuery(title: "", performers: ["Alina Vale"]).variants(), ["Alina Vale"])
        XCTAssertTrue(SiteQuery(title: "", performers: ["Alina Vale"]).performerOnly)
        XCTAssertEqual(def("spankbang").searchURL("golden hour")?.absoluteString, "https://spankbang.com/s/golden+hour/?o=all")
        XCTAssertEqual(def("porntrex").browseURL("Golden Hour")?.absoluteString, "https://www.porntrex.com/search/golden-hour/")
        XCTAssertEqual(def("hqporner").performerURL("Alina Vale")?.absoluteString, "https://hqporner.com/actress/alina-vale")
    }

    func testClockAndDurations() {
        XCTAssertEqual(SiteMatch.clock("12:34"), 754)
        XCTAssertEqual(SiteMatch.clock("1:02:03"), 3723)
        XCTAssertEqual(SiteMatch.clock("abc"), 0)
        XCTAssertEqual(SiteMatch.durationIn("<span>30:05</span>"), 1805)
        XCTAssertEqual(SiteMatch.durationIn("<span class=\"duration\">12 min</span>"), 720)
        XCTAssertEqual(SiteMatch.durationIn("<span>25m 12s</span>"), 1512)
        XCTAssertEqual(SiteMatch.durationIn("<b>1h 2m</b>"), 3720)
    }

    func testScoreAndRank() {
        let q = SiteQuery(title: "Golden Hour Sunset", performers: ["Alina Vale"], studio: "Lumen", durSec: 1800)
        let good = SiteHit(siteId: "eporner", title: "Alina Vale - Golden Hour Sunset (Lumen)", page: "https://x/1", durSec: 1810)
        let weak = SiteHit(siteId: "eporner", title: "Random clip", page: "https://x/2", durSec: 300)
        XCTAssertGreaterThan(SiteMatch.score(q, good), 0.8)
        XCTAssertLessThan(SiteMatch.score(q, weak), 0.1)
        let comp = SiteHit(siteId: "eporner", title: "Alina Vale Golden Hour Sunset compilation", page: "https://x/3")
        XCTAssertGreaterThan(SiteMatch.score(q, good), SiteMatch.score(q, comp))
        let p = SiteQuery(title: "", performers: ["Alina Vale"])
        XCTAssertGreaterThan(SiteMatch.score(p, SiteHit(siteId: "pornhub", title: "Hot evening", page: "https://x/4", names: ["Alina Vale"])), 0.9)
        let a = SiteHit(siteId: "eporner", title: "a", page: "https://x/a", score: 0.9)
        let b = SiteHit(siteId: "eporner", title: "b", page: "https://x/b", score: 0.9)
        let c = SiteHit(siteId: "pornhub", title: "c", page: "https://x/c", score: 0.9)
        XCTAssertEqual(SiteMatch.rank([a, b, c]).map(\.siteId), ["eporner", "pornhub", "eporner"])
        XCTAssertTrue(SiteMatch.isExcluded("JAV something"))
        XCTAssertTrue(SiteMatch.isExcluded("タイトル"))
        XCTAssertFalse(SiteMatch.isExcluded("Golden Hour"))
    }

    func testApiParsers() {
        let ep = #"{"videos":[{"id":"abc123","title":"Golden Hour","keywords":"Alina Vale, blonde","embed":"https://www.eporner.com/embed/abc123/","length_sec":1805,"default_thumb":{"src":"https://static.eporner.com/t.jpg"}}]}"#
        let e = SiteParse.parse(def("eporner"), ep)
        XCTAssertEqual(e.first?.page, "https://www.eporner.com/embed/abc123/")
        XCTAssertEqual(e.first?.durSec, 1805)
        XCTAssertEqual(e.first?.names, ["Alina Vale"])
        let ph = #"{"videos":[{"video_id":"ph5f1","title":"Golden Hour","duration":"30:05","default_thumb":"https://ci.phncdn.com/t.jpg","pornstars":[{"pornstar_name":"Alina Vale"}]}]}"#
        let p = SiteParse.parse(def("pornhub"), ph)
        XCTAssertEqual(p.first?.page, "https://www.pornhub.com/embed/ph5f1")
        XCTAssertEqual(p.first?.durSec, 1805)
        XCTAssertEqual(p.first?.names, ["Alina Vale"])
        XCTAssertTrue(SiteParse.isApiEmpty(#"{"code":"2001","message":"No Videos found!"}"#))
    }

    func testHtmlBlocksDoNotLeak() {
        let html = """
        <div class="thumb-block"><a href="/video.aaa111/first_video"><img data-src="https://img/1.jpg"></a>
        <p class="title"><a href="/video.aaa111/first_video" title="First Video Title">First</a><span class="duration">12 min</span></p></div>
        <div class="thumb-block"><a href="/video.bbb222/second_video"><img data-src="https://img/2.jpg"></a>
        <p class="title"><a href="/video.bbb222/second_video" title="Second &amp; Title">Second</a></p></div>
        """
        let hits = SiteParse.parse(def("xvideos"), html)
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits[0].page, "https://www.xvideos.com/video.aaa111/first_video")
        XCTAssertEqual(hits[0].title, "First Video Title")
        XCTAssertEqual(hits[0].durSec, 720)
        XCTAssertEqual(hits[1].title, "Second & Title")
        XCTAssertEqual(hits[1].thumb, "https://img/2.jpg")
        XCTAssertEqual(hits[1].durSec, 0)
    }

    func testXhamsterInitials() {
        let body = #"window.initials={"videoThumbProps":[{"id":1,"title":"Golden Hour \u0026 More","duration":1805,"pageURL":"https:\/\/xhamster.com\/videos\/golden-hour-xhAbC12","thumbURL":"https:\/\/thumb\/1.jpg"},{"id":2,"title":"Other","duration":300,"pageURL":"https:\/\/xhamster.com\/videos\/other-xhZz99","thumbURL":"https:\/\/thumb\/2.jpg"}]};"#
        let hits = SiteParse.parse(def("xhamster"), body)
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits[0].title, "Golden Hour & More")
        XCTAssertEqual(hits[0].durSec, 1805)
    }

    func testDirectLinks() {
        XCTAssertEqual(SiteExtract.epornerHash("0123456789abcdef0123456789abcdef"), "bd4yv1275p7zbd4yv1275p7z")
        XCTAssertEqual(SiteExtract.epornerParams("EP.video.player.hash = '0123456789abcdef0123456789abcdef'; EP.video.player.vid = 'AbC123';")?.vid, "AbC123")
        let xhr = #"{"available":true,"sources":{"mp4":{"720p HD":{"src":"https://cdn/720.mp4"},"1080p(60fps)":{"src":"https://cdn/1080.mp4"},"2160p":{"src":"https://cdn/4k.mp4"}},"hls":{"auto":{"src":"https://cdn/m.m3u8"}}}}"#
        XCTAssertEqual(SiteExtract.pick(SiteExtract.parseEpornerXhr(xhr))?.url, "https://cdn/1080.mp4")

        let ph = #"var flashvars_1 = {"mediaDefinitions":[{"format":"hls","videoUrl":"https:\/\/cdn\/720\/master.m3u8?a=1","quality":"720"},{"format":"mp4","videoUrl":"https:\/\/www.pornhub.com\/video\/get_media?s=abc","quality":[],"remote":true}],"y":"]"};"#
        let (direct, remote) = SiteExtract.phEntries(SiteExtract.mediaDefinitions(ph) ?? [])
        XCTAssertEqual(direct.map(\.url), ["https://cdn/720/master.m3u8?a=1"])
        XCTAssertEqual(remote, ["https://www.pornhub.com/video/get_media?s=abc"])

        XCTAssertEqual(SiteExtract.pick(SiteExtract.xvideos("html5player.setVideoUrlHigh('https://cdn/high.mp4'); html5player.setVideoHLS('https://cdn/hls.m3u8');"))?.url, "https://cdn/hls.m3u8")
        XCTAssertEqual(SiteExtract.pick(SiteExtract.spankbang("var stream_data = {'240p': ['https://sb/240.mp4'], '720p': ['https://sb/720.mp4'], '1080p': [], 'm3u8': ['https://sb/m.m3u8']};"))?.url, "https://sb/720.mp4")
        let xh = #"{"xplayerSettings":{"sources":{"hls":{"h264":{"url":"https:\/\/xh\/master.m3u8"}},"standard":{"h264":[{"quality":"480p","url":"https:\/\/xh\/480.mp4"},{"quality":"720p","url":"https:\/\/xh\/720.mp4"}]}}}}"#
        XCTAssertEqual(SiteExtract.xhamster(xh).count, 3)
        XCTAssertEqual(SiteExtract.pick(SiteExtract.xhamster(xh))?.url, "https://xh/720.mp4")

        let plain = "https://h/get_file/1/0123456789abcdef0123456789abcdef/1/1.mp4/"
        XCTAssertEqual(SiteExtract.kvsRealURL(plain, license: "$537128317418536"), plain)
        let real = SiteExtract.kvsRealURL("function/0/" + plain, license: "$537128317418536")
        let hash = real?.split(separator: "/", omittingEmptySubsequences: false).map(String.init)[5] ?? ""
        XCTAssertEqual(hash.count, 32)
        XCTAssertEqual(hash.sorted(), "0123456789abcdef0123456789abcdef".sorted())
        XCTAssertNil(SiteExtract.kvsRealURL("function/0/" + plain, license: "12"))
        let kvs = "var flashvars = { license_code: '$537128317418536', video_url: '\(plain)', video_url_text: '480p', video_alt_url: 'https://h/get_file/1/0123456789abcdef0123456789abcdef/1/1_720p.mp4/', video_alt_url_text: '720p' };"
        XCTAssertEqual(SiteExtract.pick(SiteExtract.kvs(kvs))?.quality, 720)

        XCTAssertEqual(SiteExtract.pick(SiteExtract.generic(#"<source src="//cdn.x/v.mp4" size="1080"><source src="https://cdn.x/w.mp4" size="480">"#))?.url, "//cdn.x/v.mp4")
        XCTAssertNil(SiteExtract.sniffed("https://cdn.x/preview/clip.mp4"))
        XCTAssertEqual(SiteExtract.sniffed("https://cdn.x/hls/master.m3u8?t=1")?.hls, true)
        XCTAssertEqual(SiteExtract.watchURL("https://www.pornhub.com/embed/ph5f1"), "https://www.pornhub.com/view_video.php?viewkey=ph5f1")
        XCTAssertEqual(SiteExtract.watchURL("https://embed.redtube.com/?id=123"), "https://www.redtube.com/123")
    }
}
