import XCTest
@testable import FavCore

/// وسوم، قنوات، إنقاذ، «مثل هذا»، «لمحات»، المتابعة. نفس اختبارات التلفزيون (SitesV3Test). أسماء مخترعة.
final class SitesV3Tests: XCTestCase {
    private let day: Int64 = 24 * 3_600_000
    private func def(_ id: String) -> SiteDef { SiteCatalog.builtin.first { $0.id == id }! }
    private func hit(_ title: String, _ dur: Int = 1800, site: String = "redtube", names: [String] = [], thumb: String = "", q: Int = 0, tags: [String] = [], clip: String = "", weak: [String] = []) -> SiteHit {
        SiteHit(siteId: site, title: title, page: "https://x.example/\(site)/\(title.replacingOccurrences(of: " ", with: "-"))/\(dur)", thumb: thumb, durSec: dur, names: names, q: q, weak: weak, clip: clip, tags: tags)
    }
    private func perf(_ id: String, _ name: String, birth: String = "") -> Performer { Performer(["id": .string(id), "name": .string(name), "birth": .string(birth)]) }

    // MARK: الوسوم

    func testTagsFromTitleAndSite() {
        XCTAssertEqual(Set(SiteTags.of("Oil massage for a blonde")), ["massage", "blonde"])
        XCTAssertEqual(Set(SiteTags.of("", tags: ["Big Tits", "Outdoors", "HD", "1080p"])), ["bigtits", "outdoor"])
        XCTAssertEqual(SiteTags.of("Ginger Blond at home", names: ["Ginger Blond"]), [])
        XCTAssertEqual(SiteTags.of("The plot is thick in public opinion"), [])
        XCTAssertEqual(SiteTags.of("", tags: ["public"]), ["outdoor"])
        XCTAssertEqual(SiteTags.title("massage"), "تدليك")
        XCTAssertFalse(SiteTags.all.contains { rxHas("(?i)teen|young|school|step|mom|sister", $0.query) })
        XCTAssertEqual(Set(SiteTags.all.map(\.id)).count, SiteTags.all.count)
    }

    func testTagsOfAPage() {
        let menu = (1...20).map { "<a href=\"/categories/menu-\($0)/\">Menu \($0)</a>" }.joined()
        let page = "<html><head><title>Garden House Story</title><meta name=\"keywords\" content=\"free porn, anal, lesbian\"></head><body>\(menu)<h1>Garden House Story</h1>"
            + "<a href=\"/tags/massage/\">massage</a> <a href=\"/categories/outdoor/\"><b>Outdoor</b></a><div class=\"related-videos\"><a href=\"/tags/anal/\">anal</a></div>"
        XCTAssertEqual(SiteTags.read(page), ["massage", "Outdoor"])
        XCTAssertEqual(SiteTags.read(#"<h1>x</h1><script type="application/ld+json">{"keywords":"Blonde,Office,Story"}</script><a href="/tags/anal/">anal</a>"#), ["Blonde", "Office", "Story"])
        XCTAssertEqual(SiteTags.read(#"<meta name="keywords" content="office, blonde"><h1>x</h1>"#), ["office", "blonde"])
        XCTAssertEqual(SiteTags.read(#"<meta name="keywords" content="free porn videos, anal"><h1>x</h1>"#), [])
        XCTAssertEqual(SiteTags.read(#"<title>Blue Room Afternoon with friends</title><body><a href="/tags/anal/">anal</a><div>Blue Room Afternoon with friends</div><a href="/tags/massage/">massage</a><a href="/tags/pov/">pov</a>"#), ["massage", "pov"])
    }

    func testTagFilter() {
        func e(_ id: String, _ t: String...) -> BrowseEntry { var x = BrowseEntry(id: id, title: id); x.siteTags = t; return x }
        let l = [e("1", "blonde", "massage"), e("2", "blonde"), e("3", "massage", "group"), e("4")]
        func ids(_ want: [String], _ without: [String]) -> Set<String> { var f = BrowseFilter(); f.siteTags = want; f.noTags = without; return Set(WatchBrowse.apply(l, f).map(\.id)) }
        XCTAssertEqual(ids(["blonde", "massage"], []), ["1"])
        XCTAssertEqual(ids([], ["group"]), ["1", "2", "4"])
        XCTAssertEqual(ids(["massage"], ["group"]), ["1"])
        var f = BrowseFilter(); f.siteTags = ["massage"]; f.noTags = ["group"]
        XCTAssertEqual(f.activeCount, 1); XCTAssertEqual(WatchBrowse.tagLine(f), "تدليك · بدون جماعي")
        let c = Dictionary(uniqueKeysWithValues: SiteTags.counts(l.map(\.siteTags), chosen: ["office"]).map { ($0.id, $0.n) })
        XCTAssertEqual(c, ["blonde": 2, "massage": 2, "group": 1, "office": 0])
        XCTAssertEqual(try JSONDecoder().decode(BrowseFilter.self, from: Data(#"{"quality":720}"#.utf8)).siteTags, [])
        XCTAssertEqual(try JSONDecoder().decode(BrowseFilter.self, from: JSONEncoder().encode(f)), f)
    }

    // MARK: القنوات

    private func own(_ h: String) -> Bool { SiteCatalog.baseDomain(h) == "tube.example" }
    func testChannelOfAPage() {
        let html = """
        <h1>Garden House</h1><a class="user" href="/members/123/">some uploader</a><a href="https://www.tube.example/channels/blue-room/?x=1"><span>Blue Room</span></a>
        <a href="/channels/">Channels</a><a href="https://other.example/channels/ads/">Ads</a><div id="related"><a href="/channels/not-this/">Not this</a></div>
        """
        XCTAssertEqual(SiteChannels.read(html, page: "https://www.tube.example/video/9/garden/", own: own), SiteChannel("https://www.tube.example/channels/blue-room", "Blue Room"))
        XCTAssertEqual(SiteChannels.read(#"<h1>x</h1><a href="/studio/garden-house/"><img></a>"#, page: "https://tube.example/v/1", own: own)?.title, "Garden House")
        XCTAssertNil(SiteChannels.read(#"<h1>x</h1><a href="/video/12/x/">x</a>"#, page: "https://tube.example/v/1", own: own))
    }
    func testPastedAddresses() {
        XCTAssertEqual(SiteChannels.clean("tube.example/channels/blue-room/videos/?page=2", own: own), "https://tube.example/channels/blue-room")
        XCTAssertEqual(SiteChannels.clean(" http://tube.example/channels/blue-room/ ", own: own), "https://tube.example/channels/blue-room")
        for bad in ["https://tube.example/", "https://tube.example/video/12/x/", "https://else.example/channels/a", "https://tube.example/channels/all", "https://tube.example/channels/blue/about/", "", "blue room"] {
            XCTAssertNil(SiteChannels.clean(bad, own: own), bad)
        }
    }
    func testChannelPagesOfApiSitesUseTheApisAddress() {
        let html = #"<a href="/video-AbC123/garden-house/" title="Garden house in the sun">x</a> 25:10"#
        XCTAssertEqual(SiteParse.page(def("eporner"), html, at: "https://www.eporner.com/profile/x/").map(\.page), ["https://www.eporner.com/embed/AbC123/"])
        XCTAssertEqual(SiteParse.embed("https://www.pornhub.com/view_video.php?viewkey=ph12ab"), "https://www.pornhub.com/embed/ph12ab")
        XCTAssertEqual(SiteParse.embed("https://www.redtube.com/123456"), "https://embed.redtube.com/?id=123456")
        XCTAssertEqual(SiteParse.embed("https://tube.example/video/1/"), "https://tube.example/video/1/")
    }

    // MARK: العمر

    func testStrangers() {
        let g = SiteStranger([perf("a", "Alina Vale", birth: "1998-01-01"), perf("m", "Mona Reed", birth: "2015-01-01"), perf("u", "Nora Quill")])
        XCTAssertEqual(g.who(hit("Alina Vale in the garden")), ["a"])
        XCTAssertEqual(g.who(hit("Somebody in the garden")), [])
        XCTAssertNil(g.who(hit("Mona Reed in the garden"))); XCTAssertNil(g.who(hit("In the garden", names: ["Nora Quill"])))
        XCTAssertNil(g.who(hit("Teen in the garden"))); XCTAssertNil(g.who(hit("In the garden", weak: ["18 years old"])))
        XCTAssertNotNil(g.who(hit("Alina Vale and her younger days")))
        XCTAssertNil(g.who(hit("Alina Vale 17 yo")))
        XCTAssertTrue(g.adult("a")); XCTAssertFalse(g.adult("u")); XCTAssertFalse(g.adult("nobody"))
    }

    // MARK: الإنقاذ

    func testGoneOnlyAfterTwoDays() {
        let t = 1000 * day
        let (a, s1) = RescueRules.seen(nil, .gone, now: t)
        XCTAssertFalse(s1); XCTAssertFalse(RescueRules.due(a, now: t + 3_600_000)); XCTAssertTrue(RescueRules.due(a, now: t + day))
        XCTAssertFalse(RescueRules.seen(a, .gone, now: t + 3_600_000).search)
        XCTAssertTrue(RescueRules.seen(a, .gone, now: t + day).search)
        XCTAssertEqual(RescueRules.seen(a, .alive, now: t + day).mark, RescueMark(at: t + day))
        XCTAssertFalse(RescueRules.seen(a, .unknown, now: t + day).search)
        let late = RescueRules.seen(a, .unknown, now: t + day).mark
        XCTAssertFalse(RescueRules.due(late, now: t + day), "no answer: not asked again the same day")
        XCTAssertTrue(RescueRules.due(late, now: t + 2 * day))
        XCTAssertFalse(RescueRules.due(RescueMark(at: t), now: t + 5 * day)); XCTAssertTrue(RescueRules.due(RescueMark(at: t), now: t + 13 * day))
    }
    func testAFewADayAndTheDoubtfulFirst() {
        let t = 1000 * day
        XCTAssertEqual(RescueRules.next(["a", "b", "c"], ["b": RescueMark(at: t - day, dead: t - day), "c": RescueMark(at: t - 20 * day)], now: t), "b")
        XCTAssertEqual(RescueRules.next(["a", "c"], ["c": RescueMark(at: t - 20 * day)], now: t), "a")
        XCTAssertNil(RescueRules.next(["a"], Dictionary(uniqueKeysWithValues: (1...RescueRules.perDay).map { ("\($0)", RescueMark(at: t)) }), now: t))
    }
    func testRemovedPages() {
        let p = "https://tube.example/video/12/garden/"
        func gone(_ html: String, _ final: String? = nil) -> Bool { RescueRules.removed(asked: p, final: final ?? p, html: html) }
        XCTAssertTrue(gone("<title>Video not found</title>"))
        XCTAssertTrue(gone("<h1>Garden</h1><p>This video has been removed at the request of its owner.</p>"))
        XCTAssertTrue(gone("<title>Tube</title>", "https://www.tube.example/"))
        XCTAssertFalse(gone("<p>This video is not available in your country</p>"))
        XCTAssertFalse(gone("<title>Garden house</title><p>25 minutes in the garden</p>"))
        XCTAssertFalse(gone("<script>var t='This video has been removed'</script><p>Garden</p>"))
    }
    func testOnlyASureCopy() {
        let lost = hit("Alina Vale - Golden Hour by the Sea", 1805), her = HitRules.Her(["Alina Vale"])
        func find(_ l: SiteHit...) -> SiteHit? { RescueRules.replacement(lost, l, hers: { her.isFirm($0.title, $0.names) }) }
        let good = hit("Golden Hour by the sea, Alina Vale", 1803, site: "xvideos", q: 720), better = hit("Alina Vale Golden Hour Sea", 1806, site: "xnxx", q: 1080)
        XCTAssertEqual(find(good, better)?.page, better.page)
        XCTAssertNil(find(hit("Alina Vale - Golden Hour by the Sea", 1300, site: "xvideos")))
        XCTAssertNil(find(hit("Golden Hour by the Sea", 1805, site: "xvideos", names: ["Mona Reed"])))
        XCTAssertNil(find(hit("Alina Vale - Blue Room", 1805, site: "xvideos")))
        XCTAssertNil(find(hit("Alina Vale - Golden Hour by the Sea 2", 1805, site: "xvideos")))
        XCTAssertNil(find(lost))
    }
    func testTheNewCopyKeepsItsPlace() {
        var d = SiteData()
        func mark(_ ts: Int64, _ t: String, who: [String]? = nil) -> SiteData.Mark { var m = SiteData.Mark(on: true, ts: ts, title: t); m.site = "redtube"; m.who = who; return m }
        d.saved = ["a": mark(10, "A", who: ["p"]), "b": mark(20, "B")]; d.seen = ["a": .init(on: true, ts: 5)]
        func copy(_ site: String, _ page: String) -> SiteHit { SiteHit(siteId: site, title: "A", page: page, durSec: 1800) }
        var r = d
        XCTAssertEqual(r.replace("a", with: copy("xvideos", "a2"), now: 100), ["v:a", "v:a2", "s:a2"])
        XCTAssertEqual(r.saved["a"]?.on, false); XCTAssertEqual(r.saved["a"]?.ts, 100)
        XCTAssertEqual(r.saved["a2"]?.ts, 10); XCTAssertEqual(r.saved["a2"]?.was, "a"); XCTAssertEqual(r.saved["a2"]?.who, ["p"])
        XCTAssertEqual(r.marks.saved.map(\.page), ["b", "a2"]); XCTAssertTrue(r.marks.seen.contains("a2"))
        // الجهازين بدّلوه بنسختين: بطاقة وحدة، ونفسها على الاثنين
        var o = d
        _ = o.replace("a", with: copy("xnxx", "a9"), now: 90)
        _ = r.merge(o)
        XCTAssertEqual(r.marks.saved.map(\.page), ["b", "a2"])
        _ = r.replace("a", with: copy("xnxx", "a7"), now: 200)
        XCTAssertNil(r.saved["a7"])
    }

    // MARK: المتابعة

    func testFollowsMergeAndTravel() throws {
        var a = SiteData()
        let keys = a.setFollow(def("redtube"), SiteChannel("https://u", "Blue Room"), true, now: 5)
        XCTAssertEqual(keys, ["f:redtube|https://u"]); XCTAssertFalse(a.isEmpty)
        XCTAssertEqual(a.marks.follows.map(\.page), ["https://u"]); XCTAssertEqual(a.marks.follows.first?.site, "redtube")
        XCTAssertEqual(a.only(keys).follows.count, 1)
        var b = SiteData()
        _ = b.setFollow(key: "redtube|https://u", false, now: 6)
        _ = a.merge(b)
        XCTAssertEqual(a.follows["redtube|https://u"]?.on, false); XCTAssertEqual(a.follows["redtube|https://u"]?.title, "Blue Room")
        let c = try JSONDecoder().decode(SiteData.self, from: Data(#"{"follows":{"redtube|u":{"on":true,"ts":5,"title":"Blue Room","site":"RedTube","thumb":""}}}"#.utf8))
        XCTAssertEqual(c.marks.follows.first?.title, "Blue Room")
        XCTAssertEqual(try JSONDecoder().decode(SiteData.self, from: JSONEncoder().encode(c)), c)
    }
    func testNewVideosOfAChannel() {
        let k = "redtube|https://tube.example/channels/blue"
        let who: (SiteHit) -> [String]? = { $0.title.contains("Mona") ? nil : [] }
        var s = SiteNews()
        let old = (1...5).map { hit("Garden \($0)") }
        s.channelStep(k, old, now: 1000, who: who)
        XCTAssertEqual(s.items.count, 3); XCTAssertFalse(s.items.contains(where: \.fresh))
        var sea = FavCore.WorkGroup(key: "sea"), past = FavCore.WorkGroup(key: "past"); sea.t = "Sea"; sea.d = "2026-12-20"; past.t = "Old sea"; past.d = "2016-12-20"
        s.channelStep(k, [hit("Sea"), hit("Old sea"), hit("Lake"), hit("Mona at home"), hit("Short", 120)] + old, now: 2000, find: { h, _ in [sea, past].first { $0.t == h.title } }, today: "2027-01-01", who: who)
        XCTAssertTrue(s.items.contains { $0.hit.title == "Lake" && !$0.isNew }); XCTAssertFalse(s.items.contains { $0.hit.title == "Old sea" })
        XCTAssertEqual(s.items.filter(\.fresh).map(\.hit.title), ["Sea"]); XCTAssertEqual(s.items.first?.from, k)
        var m = SiteMarks()
        XCTAssertTrue(s.alerts(marks: m).isEmpty)
        m.follows = [Follow(key: k, site: "redtube", page: "https://tube.example/channels/blue", title: "Blue", thumb: "", at: 1)]
        XCTAssertEqual(s.alerts(marks: m).map(\.pid), [""])
        let a = tvAlertItems(s.alerts(marks: m), performer: { _ in nil }, work: { _ in nil })
        XCTAssertEqual(a.count, 1); XCTAssertEqual(a.first?.who, "")
        s.forget(except: [])
        XCTAssertTrue(s.items.isEmpty && s.known.isEmpty)
        XCTAssertNotNil(try? JSONDecoder().decode(SiteNews.Item.self, from: Data(#"{"hit":{"site":"redtube","title":"t","page":"p","thumb":"","dur":1,"q":0,"who":[],"at":1},"fresh":true}"#.utf8)))
    }

    // MARK: «مثل هذا»

    func testAlikeFirstAndNeverItself() {
        let h = hit("Alina Vale - Golden Hour massage", 1800, tags: ["massage", "romantic"])
        let s = SimilarSeed(title: h.title, page: h.page, who: ["a"], names: ["Alina Vale"], tags: ["massage", "romantic"], hit: h)
        typealias C = SimilarRules.Cand
        let twin = C(hit("Golden hour massage - Alina Vale", 1801, site: "xvideos"), ["a"], .hers)
        let hers = C(hit("Alina Vale - Blue Room", 2000, tags: ["romantic"]), ["a"], .hers), plain = C(hit("Alina Vale - City", 1500), ["a"], .hers)
        let other = C(hit("Quiet massage", 1900, tags: ["massage", "romantic"]), [], .related), far = C(hit("Something else", 1700), [], .related)
        let mix = C(hit("Massage compilation", 4000, tags: ["massage"]), [], .search)
        let r = SimilarRules.rank(s, [far, other, plain, twin, hers, mix, C(h, ["a"], .hers)])
        XCTAssertEqual(r.map(\.hit.page), [hers, plain, other, far].map(\.hit.page))
        XCTAssertEqual(r.map(\.why), ["نفس الممثلة · رومانسي", "نفس الممثلة", "تدليك · رومانسي", "الموقع يقترحه معه"])
    }
    func testWhatIsAsked() {
        XCTAssertEqual(SimilarRules.queries(SimilarSeed(title: "Alina Vale - Golden Garden Party", names: ["Alina Vale"], tags: ["massage", "blonde"], studio: "Blue Room")), ["massage blonde", "golden garden party", "Blue Room"])
        XCTAssertTrue(SimilarRules.queries(SimilarSeed(title: "Alina Vale", names: ["Alina Vale"])).isEmpty)
    }

    // MARK: «لمحات»

    func testLooksInTurn() {
        func i(_ t: String, _ who: String, q: Int = 1080, dur: Int = 1800, clip: String = "https://x.example/c.mp4") -> GlimpseRules.Item { .init(hit(t, dur, q: q, clip: clip), [who]) }
        let l = [i("One", "a"), i("Two", "a"), i("Three", "b"), i("Short", "c", dur: 300), i("Poor", "c", q: 480), i("Blind", "c", clip: ""), i("Seen", "c")]
        let like = ["One": 0.9, "Two": 0.8, "Three": 0.1], shown = Set(GlimpseRules.met([], l[6].hit))
        XCTAssertEqual(GlimpseRules.order(l, shown: shown) { like[$0.hit.title] ?? 0 }.map(\.hit.title), ["One", "Three", "Two"])
        XCTAssertEqual(GlimpseRules.order(l, shown: shown, last: ["a"]) { like[$0.hit.title] ?? 0 }.first?.hit.title, "Three")
        XCTAssertEqual(GlimpseRules.met(Array(1...10), hit("x"), max: 3).count, 3)
    }

    // MARK: الوضع التجريبي

    func testDemoAsksNobody() {
        let all = SiteCatalog.all.map(\.base) + UserSite.readyHosts.map { "https://\($0)/" } + ["https://cdn.example/a.mp4", "https://stashdb.org/graphql", "https://127.0.0.1.example/"]
        for u in all { XCTAssertFalse(DemoWall.allows(URL(string: u), demo: true), u); XCTAssertTrue(DemoWall.allows(URL(string: u), demo: false), u) }
        XCTAssertFalse(DemoWall.allows(nil, demo: true))
        XCTAssertTrue(DemoWall.allows(URL(string: "http://127.0.0.1:8000/demo.mp4"), demo: true)); XCTAssertTrue(DemoWall.allows(URL(fileURLWithPath: "/tmp/a.jpg"), demo: true))
        let l = SiteDemo.sites.flatMap { SiteDemo.hits("Alina Vale", site: $0) }
        XCTAssertEqual(l.count, 36); XCTAssertEqual(Set(l.map(\.page)).count, 36)
        XCTAssertTrue(l.allSatisfy { $0.page.hasPrefix("https://demo.invalid/") && $0.thumb.isEmpty && $0.clip.isEmpty && $0.title.contains("Alina Vale") })
        XCTAssertTrue(SiteDemo.hits("Alina Vale", site: "xnxx").isEmpty)
    }

    // MARK: مشغّلات تحتاج طلب ثاني

    func testFilesOfTwoMorePlayers() {
        let y = SiteExtract.encodings(#"<script>var dataEncodings = [{"quality":"360","filename":"\/\/cdn.example\/a-360.mp4?t=1","name":"360p"},{"quality":"720","filename":"\/\/cdn.example\/a-720.mp4","name":"720p"},{"quality":"Auto","filename":"\/\/cdn.example\/a.m3u8","name":"Auto"}];</script>"#)
        XCTAssertEqual(y.map(\.quality), [360, 720, 0]); XCTAssertEqual(y.last?.hls, true); XCTAssertEqual(y[1].url, "//cdn.example/a-720.mp4")
        XCTAssertEqual(SiteExtract.generic(#"<x data="{&quot;hls&quot;:[0,&quot;https://cdn.example/media=hls/a.mp4&quot;],&quot;mp4&quot;:[1,[[0,&quot;https://cdn.example/k=1/a.mp4&quot;]]]}">"#).map(\.url), ["https://cdn.example/k=1/a.mp4"])
        XCTAssertEqual(SiteExtract.generic(#"o.setAttribute('src', "https:\/\/cdn.example\/a_360p.mp4"); o.setAttribute('src', "https:\/\/cdn.example\/a.mp4");"#).map(\.quality), [360, 720])
        let f = SiteExtract.configFiles(#"{"files":{"lq":"https:\/\/cdn.example\/a.mp4","hq":"https:\/\/cdn.example\/b.mp4","4k":""}}"#)
        XCTAssertEqual(Set(f.map(\.quality)), [360, 720]); XCTAssertTrue(SiteExtract.configFiles("{}").isEmpty)
        XCTAssertEqual(SiteExtract.configURL("https://www.drtuber.com/video/12345/x", html: ""), "https://www.drtuber.com/player_config_json/?vid=12345&aid=0&domain_id=0&embed=0&ref=null&check_speed=0")
        XCTAssertNil(SiteExtract.configURL("https://tube.example/video/12345/x", html: ""))
    }
}
