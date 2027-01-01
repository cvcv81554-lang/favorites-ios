import XCTest
@testable import FavCore

/// نفس اختبارات التلفزيون (HitRulesTest / TasteTest / StoryTest / SiteFinderTest / SceneCreditsTest / KeepPlacesTest / SiteFeedTest). أسماء مخترعة.
final class HitRulesTests: XCTestCase {
    private func hit(_ title: String, _ dur: Int = 1800, site: String = "redtube", names: [String] = [], weak: [String] = [], credited: Bool = false,
                     page: String? = nil, thumb: String = "", q: Int = 0) -> SiteHit {
        SiteHit(siteId: site, title: title, page: page ?? "https://x/\(site)/\(title)/\(dur)", thumb: thumb, durSec: dur, names: names, q: q, weak: weak, credited: credited)
    }
    private let her = HitRules.Her(["Alina Vale", "Alina Valentine"], ["Amber Rose", "Alinka"])
    private func perf(_ id: String, _ name: String, _ aliases: String = "", birth: String = "1990-01-01", stash: String = "") -> Performer {
        Performer(["id": .string(id), "name": .string(name), "aliases": .string(aliases), "birth": .string(birth), "stashId": .string(stash)])
    }
    private func work(_ k: String, _ t: String, _ s: String = "", du: Int = 0, who: [Performer] = []) -> FavCore.WorkGroup {
        var g = FavCore.WorkGroup(key: k); g.t = t; g.s = s; g.du = du; g.who = who; return g
    }

    func testOnlyRealCreditIsProof() {
        XCTAssertEqual(HitRules.claim(her, hit("Alina Vale - Golden Hour")), .yes)
        XCTAssertEqual(HitRules.claim(her, hit("Golden Hour", names: ["Alina Valentine"])), .yes)
        XCTAssertEqual(HitRules.claim(her, hit("Golden Hour", weak: ["Alina Vale"])), .check)
        XCTAssertEqual(HitRules.claim(her, hit("Golden Hour", credited: true)), .check)
        XCTAssertEqual(HitRules.claim(her, hit("Amber Rose at home")), .check)
        XCTAssertEqual(HitRules.claim(her, hit("Alina Lopez at home")), .no)
        XCTAssertEqual(HitRules.claim(her, hit("Alina Vale lookalike gets a massage")), .no)
    }

    func testGamingVideosAndOneWordNames() {
        XCTAssertEqual(HitRules.claim(her, hit("Halloween Minecraft let's play three with Alina Vale")), .no)
        XCTAssertFalse(HitRules.offTopic("Let's play doctor with Alina Vale"))
        let one = HitRules.Her(["Alinka"])
        XCTAssertEqual(HitRules.claim(one, hit("Alinka at the beach")), .check)
        XCTAssertEqual(HitRules.claim(one, hit("At the beach", names: ["Alinka"])), .yes)
        XCTAssertEqual(SiteParse.unescape("let&amp;rsquo;s play"), "let's play")
        XCTAssertEqual(HitRules.display("[4K] Alina Vale - Golden Hour (1080p) #hot - Pornhub"), "Alina Vale - Golden Hour")
        XCTAssertTrue(HitRules.mix("Alina Vale - POV VR"))
        XCTAssertEqual(HitRules.display("[4K] A"), "[4K] A")
    }

    func testTheVideoPageDecides() {
        XCTAssertEqual(HitRules.settle(her, SiteFact(cast: ["Alina Vale", "John D"])), .yes)
        XCTAssertEqual(HitRules.settle(her, SiteFact(cast: ["Amber Rose"])), .check)
        XCTAssertEqual(HitRules.settle(her, SiteFact()), .check)
        XCTAssertEqual(HitRules.settle(her, SiteFact(cast: ["Someone Else"])), .no)
    }

    func testCastComesFromTheVideoNotTheSuggestions() {
        let html = """
        <nav><a href="/models/top-girl/">Top Girl</a></nav><h1>Golden Hour</h1>
        <div>Models: <a href="https://x.com/models/alina-vale/"><span>Alina Vale</span></a> <a href="/pornstars/mia-day">Mia Day</a></div>
        <div class="related-videos"><a href="/models/other-woman/">Other Woman</a></div>
        """
        XCTAssertEqual(HitRules.cast(html), ["Alina Vale", "Mia Day"])
        XCTAssertEqual(HitRules.cast(#"{"@type":"VideoObject","actor":[{"@type":"Person","name":"Alina Vale"}]}<h1>x</h1>"#), ["Alina Vale"])
        XCTAssertTrue(HitRules.cast(#"<h1>x</h1><a href="/models/all/">All</a>"#).isEmpty)
    }

    func testQualityAndLength() {
        XCTAssertEqual(HitRules.cardQuality(#"<span class="q">HD</span>"#), 720)
        XCTAssertEqual(HitRules.cardQuality("<i>1080p</i>"), 1080)
        XCTAssertEqual(HitRules.cardQuality("<b> 4K </b>"), 2160)
        XCTAssertEqual(HitRules.cardQuality("<b>Some title in hd here</b>"), 0)
        XCTAssertEqual(HitRules.pageSeconds(#"<meta property="video:duration" content="1805">"#), 1805)
        XCTAssertEqual(HitRules.pageSeconds(#"{"duration":"PT0H30M5S"}"#), 1805)
        XCTAssertEqual(HitRules.pageSeconds("var flashvars = { x: 'true', duration: '2089', y: 1 }"), 2089)
        XCTAssertEqual(SiteMatch.durationIn("<!-- <div class=\"duration\">28m:09s</div> -->"), 1689)
        XCTAssertEqual(SiteMatch.durationIn("<div>HD 23:10</div>"), 1390)
        XCTAssertTrue(HitRules.full(1200, 0)); XCTAssertFalse(HitRules.full(600, 0)); XCTAssertFalse(HitRules.full(0, 0))
        XCTAssertFalse(HitRules.full(1200, 2400)); XCTAssertTrue(HitRules.full(1900, 2400))
    }

    func testDuplicatesFoldButPartsAndDifferentVideosStay() {
        func n(_ l: SiteHit...) -> Int { HitRules.groups(l).count }
        XCTAssertEqual(n(hit("Alina Vale Golden Hour Sunset", 1800), hit("Golden Hour Sunset with Alina Vale HD", 1803, site: "xozilla")), 1)
        XCTAssertEqual(n(hit("Golden hour", 1800), hit("ALINA - golden hour [1080p]", 1801)), 1)
        XCTAssertEqual(n(hit("A", 1800, thumb: "https://t/1"), hit("B", 1790, site: "xozilla", thumb: "https://t/1")), 1)
        XCTAssertEqual(n(hit("Golden Hour part 1", 1800), hit("Golden Hour part 2", 1801)), 2)
        XCTAssertEqual(n(hit("Golden Hour Sunset", 1800), hit("Golden Hour Sunset", 400, site: "xozilla")), 2)
        XCTAssertEqual(n(hit("Rainy morning coffee", 1800), hit("Evening pool party", 1801)), 2)
        XCTAssertEqual(n(hit("BRAZZERS firefighter pole slide", 930), hit("BRAZZERS housewives plan party", 930, site: "xozilla")), 2)
        XCTAssertEqual(n(hit("Garden visit with guest", 2394), hit("Guest", 2394, site: "xozilla")), 1)
        XCTAssertTrue(HitRules.mix("Best of 2025 compilation")); XCTAssertFalse(HitRules.mix("Golden Hour"))
        XCTAssertEqual(n(hit("Golden Hour Sunset", 0), hit("Golden Hour Sunset", 0, site: "xozilla")), 2)
    }

    func testHerNameAloneDoesNotMakeTwoVideosTheSame() {
        let l = ["morning coffee", "pool party", "yoga class", "late shift", "road trip", "rainy day", "first date"].enumerated().map { hit("Alina Vale \($1)", 1500 + $0) }
        XCTAssertEqual(HitRules.groups(l).count, 7)
    }

    func testLibraryWorkIsRecognisedOnlyWithEvidence() {
        let works = HitRules.Works([work("a", "Golden Hour Sunset Drive", "Lumen", du: 30), work("b", "First Time", "Lumen", du: 40), work("c", "Alina", "Lumen", du: 40)], names: ["Alina Vale"])
        XCTAssertEqual(works.find(hit("Alina Vale - golden hour sunset drive", 0)), "a")
        XCTAssertNil(works.find(hit("Alina Vale first time on camera", 900)))
        XCTAssertEqual(works.find(hit("Lumen - Alina Vale - First Time", 900)), "b")
        XCTAssertEqual(works.find(hit("Alina Vale first time", 2410)), "b")
        XCTAssertNil(works.find(hit("Alina Vale golden hour sunset drive compilation", 9000)))
    }

    func testEveryNameIsSearchedAndSharedOnesNeedProof() {
        let p = perf("p1", "Alina Vale", "Alina V, Amber Rose, =Alinka, Mia, Vale Queen, Solo", stash: "me")
        let lib = [p, perf("p2", "Other Star", "Vale Queen")]
        let h = AliasGuard.split(p, library: lib, taken: ["amber rose"])
        XCTAssertEqual(h.firm.first, "Alina Vale")
        XCTAssertTrue(h.firm.contains("Alinka"))
        for n in ["Amber Rose", "Vale Queen", "Solo"] { XCTAssertTrue(h.loose.contains(n), n) }
        XCTAssertEqual(AliasGuard.split(p, library: lib, taken: nil).firm, ["Alina Vale", "Alinka"])   // ما فيه أحد نسأله
        XCTAssertFalse(h.all.contains("Mia"))
        let raw = #"{"data":{"n0":[{"id":"me","name":"Alina Vale","aliases":["Amber Rose"],"scene_count":90},{"id":"x","name":"Amber Rose","aliases":[],"scene_count":40}],"n1":[{"id":"y","name":"Zed","aliases":["Alina V"],"scene_count":1}]}}"#
        XCTAssertEqual(AliasGuard.parse(raw, names: ["Amber Rose", "Alina V"], mine: "me"), ["amber rose"])
        XCTAssertNil(AliasGuard.parse("<html>", names: ["A B"], mine: "me"))
    }

    func testDuplicateLibraryNameIsSearchedOnlyWhenEveryEntryIsAnAdult() {
        let a = perf("a", "Example Artist"), adult = perf("b", "Example Artist"), unknown = perf("c", "Example Artist", birth: "")
        XCTAssertEqual(AliasGuard.searchable("Example Artist", library: [a, adult])?.id, "a")
        XCTAssertNil(AliasGuard.searchable("Example Artist", library: [a, unknown]))
        XCTAssertNil(AliasGuard.searchable("Nobody Here", library: [a]))
    }

    func testTheJudgeUsesPageMarksAndAges() {
        let p = perf("p", "Alina Vale"), young = perf("y", "Nora Finch", birth: "")
        var data = SiteData()
        let bad = hit("Alina Vale hidden one")
        _ = data.hide(bad, now: 1)
        let j = SiteJudge(pid: "p", her: HitRules.Her(["Alina Vale"]), works: [work("w", "Golden Hour Sunset Drive", du: 30, who: [p])], marks: data.marks, library: [p, young])
        XCTAssertNil(j.judge(bad, nil))
        XCTAssertNil(j.judge(hit("Alina Vale and Nora Finch at home"), nil))   // ممثلة مو مؤكد عمرها
        XCTAssertNil(j.judge(hit("Alina Vale gone"), SiteFact(d: -1)))
        let maybe = hit("Rainy evening", credited: true)
        XCTAssertEqual(j.judge(maybe, nil)?.sure, false)
        let proven = j.judge(maybe, SiteFact(h: 1080, d: 1500, cast: ["Alina Vale"]))
        XCTAssertEqual(proven?.sure, true); XCTAssertEqual(proven?.q, 1080); XCTAssertEqual(proven?.durSec, 1500)
        XCTAssertNil(j.judge(maybe, SiteFact(cast: ["Someone Else"])))
        XCTAssertEqual(j.judge(hit("Alina Vale golden hour sunset drive"), nil)?.work, "w")
    }

    func testNewIsWhatTheStudioReleasedLately() throws {
        func w(_ k: String, _ d: String, seen: Bool = false) -> FavCore.WorkGroup { var g = FavCore.WorkGroup(key: k); g.t = k; g.d = d; g.du = 30; g.seen = seen; return g }
        let works = ["n": w("n", "2026-12-20"), "o": w("o", "2019-05-01"), "s": w("s", "2026-12-22", seen: true)], today = "2027-01-01"
        func of(_ t: String, _ k: String) -> SiteHit { var h = hit(t); h.work = k; return h }
        let a = hit("Alina Vale one"), new = of("Alina Vale Blue Garden", "n"), twin = of("Alina Vale - Blue Garden full", "n"), old = of("Alina Vale Old Garden", "o"), seen = of("Alina Vale Seen", "s")
        var s = SiteNews()
        s.step("p", [a], now: 1000, works: works, today: today)
        XCTAssertEqual(s.items.map(\.isNew), [false])
        s.step("p", [a, old, seen, new], now: 2000, works: works, today: today)
        XCTAssertEqual(s.items.filter(\.isNew).map(\.hit.page), [new.page]); XCTAssertEqual(s.items.first?.orig, "2026-12-20")
        XCTAssertTrue(s.items.contains { $0.hit.page == old.page && !$0.isNew })
        s.step("p", [twin, a, old], now: 3000, works: works, today: today)
        XCTAssertEqual(s.items.filter(\.isNew).count, 1)
        let l = s.alerts(marks: SiteMarks(), titles: { _ in "Blue Garden" })
        XCTAssertEqual(l.map(\.id), ["siteNew:n"]); XCTAssertEqual(l.first?.title, "Blue Garden")
        let back = try JSONDecoder().decode(SiteNews.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.known, s.known); XCTAssertEqual(back.told, ["n": 2000])
        XCTAssertNil(SiteNews.released("2026", today: today)); XCTAssertNil(SiteNews.released("2026-10-01", today: today)); XCTAssertNil(SiteNews.released("2027-02-01", today: today))
    }

    func testAChangedSiteGetsItsNewSearch() throws {
        let d = try XCTUnwrap(SiteCatalog.builtin.first { $0.id == "4tube" })
        var r = UserSite(host: "4tube.com"); r.search = "https://www.4tube.com/find/{qd}"; r.link = #"href="(/v/[0-9]+)""#; r.test = .search
        XCTAssertEqual(d.fixed(r).id, "4tube"); XCTAssertEqual(d.fixed(r).search, r.search); XCTAssertTrue(d.fixed(r).alt.contains(d.search))
        XCTAssertEqual(d.fixed(nil), d); r.test = .page; XCTAssertEqual(d.fixed(r), d)
    }

    func testPreparationTakesTurns() {
        let p = perf("p", "Alina Vale"), minor = perf("m", "Nora Finch", birth: "")
        let now: Int64 = 1_800_000_000_000
        var s = SiteNews()
        let w = work("w", "Golden Hour Sunset", du: 30, who: [p]), no = work("x", "Hidden", du: 30, who: [p, minor])
        guard case .performer(let first)? = s.next(favs: [minor, p], works: [w, no], ready: [], now: now) else { return XCTFail() }
        XCTAssertEqual(first.id, "p")
        s.prepared("p", [hit("Alina Vale one")], now: now)
        guard case .work(let next)? = s.next(favs: [p], works: [w, no], ready: [], now: now) else { return XCTFail() }
        XCTAssertEqual(next.key, "w")
        s.triedWork("w", nil, who: ["p"], now: now)
        XCTAssertNil(s.next(favs: [p], works: [w, no], ready: [], now: now + 1000))
        XCTAssertTrue(s.wanted([w], ready: ["w"], now: now + 40 * 86_400_000).isEmpty)
    }
}

final class SiteTasteTests: XCTestCase {
    private func hit(_ t: String, _ dur: Int = 1800) -> SiteHit { SiteHit(siteId: "eporner", title: t, page: t, durSec: dur) }
    private func perf(_ id: String, _ name: String, _ r: Double, fav: Bool = false) -> Performer { Performer(["id": .string(id), "name": .string(name), "rating": .double(r), "fav": .bool(fav), "birth": "1990-01-01"]) }

    func testLikesWhatHeWatchesAndNotWhatHeCloses() {
        var m = SiteMarks()
        for i in 0..<4 {
            m.played.append(.init(page: "a\(i)", title: "Alina Vale massage number \(i)", site: "eporner", watched: 1500, dur: 1800, at: 1))
            m.played.append(.init(page: "b\(i)", title: "Alina Vale wrestling number \(i)", site: "eporner", watched: 20, dur: 1800, at: 1))
        }
        let t = SiteTaste(performers: [perf("p", "Alina Vale", 4)], works: [], marks: m)
        let a = t.of(hit("Oil massage with Alina Vale"), who: ["p"]), b = t.of(hit("Wrestling with Alina Vale"), who: ["p"])
        XCTAssertGreaterThan(a.score, b.score)
        XCTAssertEqual(a.why, "massage")
        XCTAssertTrue(a.score <= 1 && b.score >= -1)
    }
    func testRatingsCount() {
        let works = (0..<4).map { i -> FavCore.WorkGroup in var g = FavCore.WorkGroup(key: "w\(i)"); g.t = "x"; g.s = "Lumen"; g.tg = ["Outdoor"]; g.r = 5; return g }
        let t = SiteTaste(performers: [perf("a", "Aa Bb", 5, fav: true), perf("b", "Cc Dd", 1)], works: works, marks: SiteMarks())
        XCTAssertGreaterThan(t.of(hit("One"), who: ["a"]).score, t.of(hit("One"), who: ["b"]).score)
        XCTAssertGreaterThan(t.of(hit("Outdoor fun"), who: ["a"]).score, t.of(hit("Indoor fun"), who: ["a"]).score)
        XCTAssertEqual(SiteTaste(performers: [], works: [], marks: SiteMarks()).of(hit("Any"), who: []).score, 0, accuracy: 0.001)
    }
    func testCorrectionsAreLearned() {
        let own: Set<String> = ["alina", "vale"], wrong = ["Alina Vale cooking stream highlights", "Alina Vale cooking pasta live"]
        XCTAssertTrue(SiteTaste.rejected("Alina Vale cooking again", wrong: wrong, good: [], own: own))
        XCTAssertFalse(SiteTaste.rejected("Alina Vale at the beach", wrong: wrong, good: [], own: own))
        XCTAssertFalse(SiteTaste.rejected("Alina Vale cooking again", wrong: wrong, good: ["Alina Vale cooking naked"], own: own))
        let p = Performer(["id": "p", "name": "Alina Vale", "aliases": "Amber Rose, Alina V"])
        XCTAssertEqual(AliasGuard.misleading(p, wrong: ["Amber Rose at home", "Best of Amber Rose"]), ["amber rose"])
    }
}

final class SiteStoryTests: XCTestCase {
    func testKvsTimeline() {
        let l = SiteStory.kvs("var flashvars = { timeline_screens_url: 'https://x.com/contents/videos_screenshots/1/2/timelines/t/{time}.jpg', timeline_screens_interval: '10', timeline_screens_count: '30', };")
        XCTAssertEqual(l.count, 30)
        XCTAssertEqual(SiteStory.at(l, 25)?.url, "https://x.com/contents/videos_screenshots/1/2/timelines/t/3.jpg")
        XCTAssertEqual(SiteStory.at(l, 9999)?.url.hasSuffix("/30.jpg"), true)
    }
    func testSheets() {
        let l = SiteStory.ph(#"{"thumbs":{"samplingFrequency":9,"type":"normal","cdnType":"cloudflare","urlPattern":"https:\/\/c.com\/a\/(m=x)(mh=y)S{3}.jpg","thumbHeight":"90","thumbWidth":"160"}}"#)
        XCTAssertEqual(l.count, 100)
        let f = SiteStory.at(l, 9 * 26 + 1)
        XCTAssertEqual(f?.url, "https://c.com/a/(m=x)(mh=y)S1.jpg"); XCTAssertEqual(f?.x, 160); XCTAssertEqual(f?.y, 0)
    }
    func testWebVtt() {
        let l = SiteStory.vtt("WEBVTT\n\n00:00.000 --> 00:10.000\nsheet.jpg#xywh=0,0,160,90\n\n1:00:10.000 --> 1:00:20.000\nsheet.jpg#xywh=160,0,160,90\n", base: "https://c.com/v/thumbs.vtt?x=1")
        XCTAssertEqual(l.last, StoryFrame(3610, "https://c.com/v/sheet.jpg", x: 160, y: 0, w: 160, h: 90))
        XCTAssertEqual(SiteStory.vttURL(#"tracks:[{file:"https:\/\/c.com\/v\/thumbs.vtt",kind:"thumbnails"}]"#, page: "https://c.com/"), "https://c.com/v/thumbs.vtt")
    }
    func testLooks() {
        XCTAssertEqual(SitePeek.clip(#"<a data-preview-custom="https://x.com/get_file/1/2_preview.mp4/" href="/v">"#), "https://x.com/get_file/1/2_preview.mp4/")
        XCTAssertEqual(SitePeek.clip(#"<img data-video-id="//x.com/1.jpg">"#), "")
        XCTAssertEqual(SitePeek.stills(SiteHit(siteId: "eporner", title: "a", page: "b", thumb: "https://t.com/1/320x180/7.jpg"))[2], "https://t.com/1/320x180/3.jpg")
        XCTAssertEqual(SitePeek.stills(SiteHit(siteId: "eporner", title: "a", page: "b", thumb: "https://static.eporner.com/thumbs/static4/1/12/123/1234/9_240.jpg")).count, 8)
    }
}

final class SiteFinderTests: XCTestCase {
    func testAddresses() {
        XCTAssertEqual(SiteFinder.host(" https://www.Example.com/videos?x=1 "), "example.com")
        XCTAssertEqual(SiteFinder.host("tube.example.xxx"), "tube.example.xxx")
        for bad in ["", "hello", "192.168.1.5", "http://localhost/a", "tv.local", "a b.com", "example.co.uk"] { XCTAssertNil(SiteFinder.host(bad), bad) }
        XCTAssertEqual(SiteFinder.hosts("a.com\nhttps://b.org/x, a.com ؟"), ["a.com", "b.org"])
    }
    func testHouseRules() {
        XCTAssertTrue(SiteFinder.refused("bestjav.com", ""))
        XCTAssertTrue(SiteFinder.refused("example.com", "Leaked videos"))
        XCTAssertTrue(SiteFinder.refused("some-torrent.org", ""))
        XCTAssertFalse(SiteFinder.refused("example.com", "Free HD videos"))
        for h in UserSite.readyHosts { XCTAssertEqual(SiteFinder.host(h), h); XCTAssertFalse(SiteFinder.refused(h, ""), h); XCTAssertNil(SiteCatalog.byHost(h), h) }
        XCTAssertEqual(Set(UserSite.readyHosts).count, UserSite.readyHosts.count)
    }
    func testSearchAddressFromTheForm() {
        let html = """
        <form action="/login"><input name="user" type="text"></form>
        <form method=get action='/search/'><input type="hidden" name="type" value="videos"><input type="search" name="q"></form>
        <script type="application/ld+json">{"target":"https:\\/\\/www.tube.test\\/find?k={search_term_string}"}</script>
        """
        XCTAssertEqual(SiteFinder.forms(html, base: "https://www.tube.test"),
                       ["https://www.tube.test/search/?type=videos&q={q}", "https://www.tube.test/search/{qd}/", "https://www.tube.test/find?k={q}"])
        XCTAssertTrue(SiteFinder.forms(#"<form action="https://ads.test/s"><input name="q"></form>"#, base: "https://www.tube.test").isEmpty)
        XCTAssertEqual(SiteFinder.openSearchForm(#"<Url type="text/html" template="https://tube.test/s?q={searchTerms}&amp;p={startPage?}"/>"#, base: "https://tube.test"), "https://tube.test/s?q={q}")
    }

    private func page(_ card: (Int) -> String) -> String {
        "<nav><a href='/categories/ana-lima/'>Ana Lima</a><a href='/models/ana-lima/'><img src=x>Ana Lima 1:00</a></nav>" + (1...12).map { "<div>" + card($0) + "</div>" }.joined()
    }
    private func read(_ html: String) -> [SiteHit] {
        guard let link = SiteFinder.linkPattern(html, words: ["ana", "lima"], own: { $0.replacingOccurrences(of: "www.", with: "") == "tube.test" }) else { return [] }
        return SiteParse.html(SiteDef("u.tube.test", "Tube", .html, "https://tube.test/s/{qd}/", link: link, base: "https://tube.test", domains: ["tube.test"]), html)
    }
    func testResultLinksOfDifferentLayouts() {
        let a = read(page { "<a href=\"/video/\(1000 + $0)/ana-lima-scene-\($0)/\"><img src=\"//c.test/\($0).jpg\" alt=\"Ana Lima scene \($0)\"><b>12:3\($0 % 10)</b></a>" })
        XCTAssertEqual(a.count, 12)
        XCTAssertEqual(a.first?.page, "https://tube.test/video/1001/ana-lima-scene-1/")
        XCTAssertEqual(a.first?.durSec, 751)
        XCTAssertEqual(read(page { "<a href=\"https://www.tube.test/ana-lima-in-the-garden-\($0)/\" title=\"Ana Lima in the garden \($0)\"><img data-src=\"/t/\($0).jpg\"></a>" }).count, 12)
        XCTAssertEqual(read(page { "<a href=\"/watch/ab\($0)9xk7/ana-lima-part-\($0).html\"><img src=\"/\($0).jpg\"></a>" }).count, 12)
        // صفحة تتجاهل البحث مو بحث
        XCTAssertTrue(read(page { "<a href=\"/video/\($0)/some-other-title-\($0)/\"><img src=\"/\($0).jpg\"> 10:00</a>" }).isEmpty)
        XCTAssertTrue(read("<a href='/about-us/'>Ana Lima</a>").isEmpty)
    }
    func testPerformerPages() {
        let own: (String) -> Bool = { $0.hasSuffix("site.com") }, b = "https://site.com"
        XCTAssertEqual(SiteFinder.performerPath(#"<a href="https://site.com/pornstars/alina-vale/">"#, name: "Alina Vale", base: b, own: own), "https://site.com/pornstars/{slug}/")
        XCTAssertEqual(SiteFinder.performerPath("<a href='/en/models/alina-vale.html'>", name: "Alina Vale", base: b, own: own), "https://site.com/en/models/{slug}.html")
        XCTAssertNil(SiteFinder.performerPath(#"<a href="https://ads.net/models/alina-vale/">"#, name: "Alina Vale", base: b, own: own))
        XCTAssertNil(SiteFinder.performerPath(#"<a href="/models/alina-valery/">"#, name: "Alina Vale", base: b, own: own))
        XCTAssertTrue(SiteParse.isHerPage(finalURL: "https://x/models/alina-vale/", body: "<title>Alina Vale videos</title>", name: "Alina Vale"))
        XCTAssertFalse(SiteParse.isHerPage(finalURL: "https://x/models/", body: "<title>Alina Vale videos</title>", name: "Alina Vale"))
    }
    func testOnlyAWorkingSiteIsSearched() {
        var s = UserSite(host: "tube.test")
        s.base = "https://tube.test"; s.search = "https://tube.test/s/{q}"; s.link = #"href="(/v/[0-9]+)""#; s.domains = ["tube.test"]
        XCTAssertNil(s.def)
        s.test = .search
        XCTAssertEqual(s.def?.id, "u.tube.test")
        s.kvs = true; s.test = .works
        XCTAssertEqual(s.def?.media, .kvs)
        // ما رد الحين: يوقف مؤقت وما يضيع اللي نعرفه
        let off = UserSite.settle(old: s, new: UserSite(host: "tube.test"), ready: false, now: 5)
        XCTAssertEqual(off.test, .new)
        var dead = UserSite(host: "tube.test"); dead.test = .offline
        let paused = UserSite.settle(old: s, new: dead, ready: false, now: 5)
        XCTAssertTrue(paused.paused); XCTAssertEqual(paused.search, s.search); XCTAssertNil(paused.def)
        XCTAssertEqual(try JSONDecoder().decode(UserSite.self, from: Data(#"{"host":"a.com","x":1}"#.utf8)).test, .new)
    }
}

final class SiteChoiceTests: XCTestCase {
    private func hit(_ id: String, _ title: String = "Example Artist at the beach", _ dur: Int = 700) -> SiteHit { SiteHit(siteId: id, title: title, page: "https://\(id).example/\(title)", durSec: dur) }

    func testSameWorkRanksQualityAndKeepsBackup() {
        let a = hit("eporner"), b = hit("redtube", a.title + " 1080p", 705)
        let g = SiteChoice.group([a, b, a])
        XCTAssertEqual(g.count, 1); XCTAssertEqual(g[0].page, b.page); XCTAssertEqual(g[0].others, [a])
        var maybe = b; maybe.sure = false
        XCTAssertTrue(SiteChoice.group([a, maybe])[0].sure)
    }
    func testRankUsesStartupReliabilityAndManualPriority() {
        let a = hit("eporner"), b = hit("redtube")
        let fast = SiteStats().add(ok: true, ms: 1000, height: 1080)
        let slow = SiteStats().add(ok: true, ms: 9500, height: 480).add(ok: false, ms: 100, height: 0)
        XCTAssertEqual(slow.attempts, 2); XCTAssertEqual(slow.mean, 9500)
        XCTAssertEqual(SiteChoice.group([a, b], stats: ["redtube": fast, "eporner": slow])[0].page, b.page)
        XCTAssertEqual(SiteChoice.group([a, b], order: ["redtube"])[0].page, b.page)
        XCTAssertEqual(SiteChoice.ordered(SiteCatalog.builtin, order: ["xnxx"], stats: [:]).first?.id, "xnxx")
        XCTAssertEqual(SiteChoice.group([a, hit("redtube", "Example Artist at the beach teaser", 705)], fullOnly: true), [a])
        XCTAssertFalse(SiteChoice.longForm(hit("eporner", "x", 599)))
    }
    func testOrderPutsFullVideosFirstAndSitesTakeTurns() {
        let a1 = hit("eporner", "a1", 100), a2 = hit("eporner", "a2", 1100), b1 = hit("pornhub", "b1", 1200)
        XCTAssertEqual(SiteChoice.order([a1, a2, b1], wide: true), [a2, b1, a1])
        XCTAssertEqual(SiteChoice.order([a1, a2, b1], wide: false, limit: 2).count, 2)
        XCTAssertEqual(SiteChoice.takeTurns(["a1", "a2", "a3", "b1", "c1", "c2"], by: { $0.prefix(1) }), ["a1", "b1", "c1", "a2", "c2", "a3"])
        XCTAssertEqual(SiteChoice.neverShrink([a1, b1], [a2, a1]).map(\.title), ["a2", "a1", "b1"])
    }
    func testCreditedNameIsSearchedFirstAndScored() {
        let id = "0a1b2c3d-1111-2222-3333-444455556666"
        XCTAssertEqual(SceneCredits.sceneId("https://stashdb.org/scenes/\(id)"), id)
        XCTAssertNil(SceneCredits.sceneId("https://stashdb.org.evil.com/scenes/\(id)"))
        let credits = SceneCredits.parse(#"{"data":{"findScene":{"performers":[{"as":"Mila K","performer":{"id":"p1","name":"Demo Artist"}},{"as":null,"performer":{"id":"p2","name":"Other Artist"}},{"as":null,"performer":{"id":"p3","name":"Stash Name"}}]}}}"#)
        let ids = ["My Name": "p1", "Third": "p3"]
        XCTAssertEqual(SceneCredits.pair(["My Name", "other artist", "Third", "Nobody"], credits) { ids[$0] ?? "" }, ["Mila K", "", "Stash Name", ""])
        let q = SiteQuery(title: "Summer Garden Story", performers: ["Demo Artist"])
        var c = q; c.credits = ["Mila K"]
        XCTAssertEqual(q.variants(), ["Demo Artist Summer Garden Story", "Summer Garden Story", "Demo Artist"])
        XCTAssertEqual(c.variants().first, "Mila K Summer Garden Story")
        let h = SiteHit(siteId: "eporner", title: "Mila K - Summer Garden Story", page: "https://x.test/1")
        XCTAssertGreaterThan(SiteMatch.score(c, h), SiteMatch.score(q, h))
    }
}

final class SiteDataTests: XCTestCase {
    private func hit(_ p: String, _ t: String = "T", others: [SiteHit] = []) -> SiteHit { SiteHit(siteId: "eporner", title: t, page: p, thumb: "th", durSec: 1800, others: others, q: 1080) }

    func testMarksAndUndo() {
        var d = SiteData()
        XCTAssertEqual(d.setSaved(hit("a"), true, who: ["p"], now: 10), ["v:a"])
        XCTAssertEqual(d.marks.saved.first?.who, ["p"]); XCTAssertEqual(d.marks.saved.first?.q, 1080)
        let keys = d.hide(hit("a", "Bad one", others: [hit("b")]), now: 20)
        XCTAssertEqual(keys, ["h:a", "h:b", "v:a"])
        XCTAssertTrue(d.marks.saved.isEmpty); XCTAssertEqual(d.marks.hidden, ["a", "b"]); XCTAssertEqual(d.marks.hiddenTitles, ["Bad one"])
        _ = d.notHer(hit("c", "Not her"), pid: "p", now: 21)
        XCTAssertEqual(d.marks.wrong["p"], ["Not her"])
        _ = d.showHidden(now: 20)   // ساعة الجهاز رجعت: الوقت يبقى أحدث من اللي قبله
        XCTAssertTrue(d.marks.hidden.isEmpty && d.marks.notHer.isEmpty)
        XCTAssertEqual(d.hidden["a"]?.ts, 21)
        XCTAssertEqual(d.setSeen(["a"], false, now: 5), [])
    }

    func testMergeNewestWinsAndTiesStayOn() {
        var a = SiteData(), b = SiteData()
        a.hidden["x"] = .init(on: true, ts: 10, title: "T"); b.hidden["x"] = .init(on: false, ts: 20)
        a.seen["y"] = .init(on: false, ts: 5); b.seen["y"] = .init(on: true, ts: 5)
        b.seen["z"] = .init(on: true, ts: 1)
        a.seen["k"] = .init(on: true, ts: 9); b.seen["k"] = .init(on: false, ts: 3)
        XCTAssertEqual(a.merge(b), ["h:x", "s:y", "s:z"])
        XCTAssertEqual(a.hidden["x"]?.on, false); XCTAssertEqual(a.hidden["x"]?.title, "T")
        XCTAssertEqual(a.seen["y"]?.on, true); XCTAssertEqual(a.seen["k"]?.on, true)
        XCTAssertTrue(a.merge(b).isEmpty)
        var c = b; _ = c.merge(a)
        XCTAssertEqual(c.marks.seen, a.marks.seen); XCTAssertEqual(c.marks.hidden, a.marks.hidden)
    }

    func testPlayedJoinsByDay() {
        let day: Int64 = 86_400_000
        var a = SiteData(), b = SiteData()
        _ = a.addPlayed(.init(page: "p", title: "t", site: "s", watched: 100, dur: 1800, at: day + 5))
        _ = a.addPlayed(.init(page: "p", title: "t", site: "s", watched: 60, dur: 1800, at: day + 50))
        XCTAssertEqual(a.played.map(\.watched), [160])
        XCTAssertTrue(a.addPlayed(.init(page: "p", title: "t", site: "s", watched: 2, dur: 1800, at: day)).isEmpty)
        _ = b.addPlayed(.init(page: "p", title: "t", site: "s", watched: 400, dur: 1800, at: day + 9))
        _ = b.addPlayed(.init(page: "p", title: "t", site: "s", watched: 30, dur: 1800, at: 3 * day))
        XCTAssertEqual(a.merge(b).count, 2)
        XCTAssertEqual(a.played.map(\.watched).sorted(), [30, 400])
    }

    func testCapsSubsetAndLenientReading() throws {
        var d = SiteData()
        for i in 0..<520 { _ = d.setSaved(hit("p\(i)"), true, who: [], now: Int64(i + 1)) }
        d.cap()
        XCTAssertEqual(d.saved.count, 500); XCTAssertNil(d.saved["p0"]); XCTAssertNotNil(d.saved["p519"])
        XCTAssertEqual(d.only(["v:p519", "s:p1"]).saved.count, 1)
        let raw = #"{"saved":{"a":{"on":true,"ts":12,"site":"eporner","title":"T","dur":1800.0,"who":["p"],"new":1},"bad":3},"seen":{"b":{"ts":4}},"played":[{"page":"a","watched":60,"at":7},{"x":1}],"later":{}}"#
        let r = try JSONDecoder().decode(SiteData.self, from: Data(raw.utf8))
        XCTAssertEqual(r.saved["a"]?.dur, 1800); XCTAssertNil(r.saved["bad"]); XCTAssertEqual(r.seen["b"]?.on, true); XCTAssertEqual(r.played.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(SiteData.self, from: JSONEncoder().encode(r)), r)
        XCTAssertTrue(try JSONDecoder().decode(SiteData.self, from: Data("{}".utf8)).isEmpty)
    }
}

final class SiteParserUpdateTests: XCTestCase {
    private func def(_ id: String) -> SiteDef { SiteCatalog.def(id)! }

    func testKvsLinksInEveryLayout() {
        let html = """
        <div class="thumb"><a href="/video/golden-hour-sunset/" title="Golden Hour Sunset"><img data-original="https://cdn.pornhat.com/t/1.jpg"></a><span>12:30</span></div>
        <div class="thumb"><a href="/videos/123456/blue-room/" title="Blue Room"><img src="https://cdn.pornhat.com/t/2.jpg"></a><span>8:05</span></div>
        <div class="thumb"><a href="https://www.pornhat.com/v/late-night-drive/" title="Late Night Drive"></a></div>
        <a href="/videos/most-popular/">Most popular</a> <a href="/videos/latest/">Latest</a>
        <a href="https://ads.example.net/video/buy-this-now/" title="An ad's video">ad</a>
        <a href="/categories/blonde-hair/">Blonde</a>
        """
        let hits = SiteParse.html(def("pornhat"), html, at: "https://www.pornhat.com/search/x/")
        XCTAssertEqual(hits.map(\.page), ["https://www.pornhat.com/video/golden-hour-sunset/", "https://www.pornhat.com/videos/123456/blue-room/", "https://www.pornhat.com/v/late-night-drive/"])
        XCTAssertEqual(hits.first?.durSec, 750)
        XCTAssertEqual(hits.first?.title, "Golden Hour Sunset")
        XCTAssertEqual(hits[1].thumb, "https://cdn.pornhat.com/t/2.jpg")
    }
    func testMirrorRedirectsKeepTheSitesLinks() {
        let d = def("pornhat")
        XCTAssertFalse(SiteCatalog.noteMirror(d, "https://www.pornhat.com/search/x/"))
        XCTAssertFalse(SiteCatalog.noteMirror(d, "https://blocked.example.sa/"))
        XCTAssertFalse(SiteCatalog.noteMirror(d, "https://www.othertube.com/search/x/"))
        XCTAssertTrue(SiteCatalog.noteMirror(d, "https://www.pornhat.one/search/x/"))
        XCTAssertEqual(SiteCatalog.byHost("www.pornhat.one")?.id, "pornhat")
        let hits = SiteParse.html(d, #"<a href="/video/golden-hour-sunset/" title="Golden Hour Sunset"></a>"#, at: "https://www.pornhat.one/search/x/")
        XCTAssertEqual(hits.first?.page, "https://www.pornhat.one/video/golden-hour-sunset/")
    }
    func testNewSourcesParseTheirOwnCards() {
        let paths = ["porntube": "/videos/demo_123", "drtuber": "/video/555/demo", "sunporno": "/videos/456", "pornflip": "/AbC123xYz_9/demo-scene", "thumbzilla": "/video/abc/demo",
                     "pornotube": "/en/video/321", "tube8": "/porn-video/123456/", "pornerbros": "/videos/demo-scene_12345", "fux": "/video/123/demo-scene",
                     "empflix": "/amateur/Demo-Scene/video12345", "analdin": "/videos/1234/demo-scene/", "xozilla": "/videos/1234/demo-scene/"]
        for (id, path) in paths {
            XCTAssertTrue(SiteCatalog.optional.contains(id), id)
            let html = "<a data-video-url=\"\(path)\" title=\"Example Artist Demo\">x</a><a href=\"https://elsewhere.invalid\(path)\">ad</a>"
            XCTAssertEqual(SiteParse.html(def(id), html).map(\.page), [def(id).base + path], id)
        }
        XCTAssertTrue(SiteCatalog.basic.isDisjoint(with: SiteCatalog.optional))
    }
    func testCardBadgesCoversAndClips() {
        let html = """
        <div><a href="/videos/1234/demo-scene/"><img src="https://c/placeholder.jpg" data-original="https://c/v/320x180/3.jpg" data-preview="https://c/v/1.mp4"><span class="is-hd"></span></a>
        <a title="Add to favourites"></a><strong class="title">Demo Scene Long</strong><em>Full video 23:10</em></div>
        """
        let h = SiteParse.html(def("xozilla"), html).first
        XCTAssertEqual(h?.thumb, "https://c/v/320x180/3.jpg"); XCTAssertEqual(h?.clip, "https://c/v/1.mp4"); XCTAssertEqual(h?.q, 720)
        XCTAssertEqual(h?.durSec, 1390); XCTAssertEqual(h?.title, "Demo scene")
    }
    func testEmptySearchIsNotAWall() {
        let own = "<html><title>XNXX.COM - No video match</title>" + String(repeating: "x", count: 4000) + "</html>"
        XCTAssertTrue(def("xnxx").notFoundEmpty && SiteParse.isOwnPage(def("xnxx"), own))
        XCTAssertFalse(SiteParse.isOwnPage(def("xvideos"), own))
        XCTAssertEqual(SiteParse.wall(asked: "https://www.youporn.com/search/?query=a+b", final: "https://www.youporn.com/", body: "<html></html>"), "redirect")
        XCTAssertNil(SiteParse.wall(asked: "https://www.xvideos.com/?k=a+b", final: "https://www.xvideos.com/?k=a+b", body: "nothing"))
        XCTAssertEqual(SiteParse.wall(asked: "https://www.x.com/s/a", final: "https://www.x.com/s/a", body: "<p>Please verify your age to continue</p>"), "age wall")
        XCTAssertEqual(SiteResult(.error, why: "404").label, "تعذّر · 404")
        XCTAssertFalse(SiteResult(.error, at: Date(timeIntervalSinceNow: -60), why: "404").recentlyFailed())
        XCTAssertTrue(SiteResult(.blocked).recentlyFailed())
        let d = def("pornhat")
        XCTAssertEqual(d.searchForms(page: 1, working: d.alt[0]).first, d.alt[0])
        XCTAssertTrue(d.searchForms(page: 2, working: nil).isEmpty)
    }
    func testBestVariantOfAMasterPlaylist() {
        let m = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480\n480/i.m3u8\n#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=5000000,RESOLUTION=1920x1080\n1080/i.m3u8?t=1\n#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=3840x2160\n4k.m3u8\n"
        XCTAssertEqual(SiteExtract.bestVariant(m, base: "https://c.com/v/master.m3u8?x=1"), SiteMediaCand("https://c.com/v/1080/i.m3u8?t=1", 1080, true))
        XCTAssertNil(SiteExtract.bestVariant("#EXTM3U\n#EXTINF:4,\na.ts", base: "https://c.com/a.m3u8"))
        XCTAssertNil(SiteExtract.bestVariant("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=1280x720,AUDIO=\"a\"\nx.m3u8", base: "https://c.com/a.m3u8"))
    }
    func testWatchPagesAndAgeWall() {
        XCTAssertEqual(SiteExtract.watchURL("https://www.redtube.com/embed/77"), "https://www.redtube.com/77")
        XCTAssertEqual(SiteExtract.watchURL("https://www.youporn.com/embed/16012345/some-title"), "https://www.youporn.com/watch/16012345/")
        XCTAssertEqual(SiteExtract.watchURL("https://spankbang.com/abc12/embed/"), "https://spankbang.com/abc12/video/")
        XCTAssertEqual(SiteExtract.capturePages("https://embed.redtube.com/?id=123456"), ["https://www.redtube.com/123456", "https://embed.redtube.com/?id=123456"])
        let html = "<html><head><title>Redtube</title><script>var a = 1;</script></head><body><p>Your elected officials are requiring us to verify your age before allowing you access.</p></body></html>"
        XCTAssertFalse(SiteExtract.pageText(html).contains("var a"))
        XCTAssertEqual(SiteCapture.classifyPage(title: SiteExtract.pageTitle(html), text: SiteExtract.pageText(html)), .ageWall)
        let api = #"{"mediaDefinitions":[{"format":"hls","videoUrl":"https:\/\/www.redtube.com\/media\/hls?s=eyJ","quality":"","remote":false}]}"#
        XCTAssertEqual(SiteExtract.phEntries(SiteExtract.mediaDefinitions(api) ?? []).remote, ["https://www.redtube.com/media/hls?s=eyJ"])
    }
}

final class WatchRowsTests: XCTestCase {
    private func perf(_ id: String, fav: Bool = false, _ r: Double = 0, birth: String = "1990-01-01") -> Performer { Performer(["id": .string(id), "name": .string("Name \(id)"), "fav": .bool(fav), "rating": .double(r), "birth": .string(birth)]) }
    private func work(_ k: String, _ who: [Performer], du: Int = 30, r: Int = 0, seen: Bool = false, wd: String = "") -> FavCore.WorkGroup {
        var g = FavCore.WorkGroup(key: k); g.t = "Work \(k)"; g.du = du; g.r = r; g.who = who; g.seen = seen; g.wd = wd; g.d = "2024-01-01"; return g
    }
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    func testDaysAndWords() {
        XCTAssertEqual(WatchRows.day("1970-01-02"), 1)
        XCTAssertEqual(WatchRows.day("2024-03-01")! - WatchRows.day("2024-02-28")!, 2)
        XCTAssertNil(WatchRows.day("2024"))
        XCTAssertEqual(WatchRows.ago(0, 60), "قبل شهرين"); XCTAssertEqual(WatchRows.ago(0, 5), "قبل 5 أيام")
        XCTAssertEqual(WatchRows.hours(150), "2 س 30 د")
        // نفس مولّد جافا: new Random(42).nextInt(25)
        var r = WatchRows.JavaRandom(42)
        XCTAssertEqual(r.next(10), 0); XCTAssertEqual(r.next(10), 3); XCTAssertEqual(r.next(10), 8)
    }
    func testEveningHasDifferentPeopleAndNoMinors() {
        let ps = (0..<8).map { perf("p\($0)", fav: true, 5) }, minor = perf("m", fav: true, 5, birth: "")
        let works = ps.enumerated().flatMap { i, p in [work("a\(i)", [p]), work("b\(i)", [p])] } + [work("bad", [minor])]
        let plan = WatchRows.plan(performers: ps + [minor], works: works, past: [], studios: [], now: now)
        let t = plan.first { $0.id == "tonight" }
        XCTAssertNotNil(t); XCTAssertTrue((3...5).contains(t!.works.count)); XCTAssertFalse(t!.works.contains("bad"))
        let who = t!.works.compactMap { k in works.first { $0.key == k }?.who.first?.id }
        XCTAssertEqual(Set(who).count, who.count)
        XCTAssertEqual(plan, WatchRows.plan(performers: ps + [minor], works: works, past: [], studios: [], now: now))
        XCTAssertTrue(t!.why[t!.works[0]]!.contains("مفضلتك"))
    }
    func testAgainAndForgotten() {
        let p = perf("p", fav: true, 5)
        let old = (0..<3).map { work("o\($0)", [p], r: 5, seen: true, wd: "2020-01-0\($0 + 1)") }
        let left = (0..<3).map { work("l\($0)", [perf("x")]) }
        let past = left.map { WatchPast(workKey: $0.key, performerIds: ["x"], pos: 600, len: 1800, updated: 1_700_000_000) }
        let plan = WatchRows.plan(performers: [p, perf("x")], works: old + left, past: past, studios: [], now: now)
        XCTAssertEqual(plan.first { $0.id == "again" }?.works, ["o0", "o1", "o2"])
        XCTAssertEqual(Set(plan.first { $0.id == "forgotten" }?.works ?? []), ["l0", "l1", "l2"])
        XCTAssertTrue(plan.first { $0.id == "forgotten" }!.why["l0"]!.contains("الدقيقة 10"))
    }
    func testCardsStayWhereTheyAreAndCopiesMerge() {
        func e(_ p: String, _ others: String...) -> BrowseEntry {
            var x = BrowseEntry(id: "site:" + p, title: p); x.page = p; x.siteName = "Eporner"
            x.siteHit = SiteHit(siteId: "eporner", title: p, page: p, others: others.map { SiteHit(siteId: "redtube", title: $0, page: $0) }); return x
        }
        let out = WatchBrowse.keepPlaces([e("a"), e("b"), e("c")], [e("x"), e("y", "b"), e("a")])
        XCTAssertEqual(out.map(\.id), ["site:a", "site:b", "site:x"]); XCTAssertEqual(out[1].page, "y")
        XCTAssertEqual(WatchBrowse.siteCounts([e("y", "b"), e("a")]).map(\.value), ["Eporner", "RedTube"])

        var w = BrowseEntry(id: "w:1", title: "W"); w.workKey = "1"; w.sources = [.library]
        var s = e("s"); s.link = "1"; s.quality = 1080; s.match = 0.5
        var clip = e("clip"); clip.link = "1"; clip.full = false; clip.durSec = 300
        let m = WatchBrowse.onto(works: [w], sites: [s, clip])
        XCTAssertEqual(m[0].first?.page, "s"); XCTAssertEqual(m[0].first?.quality, 1080); XCTAssertEqual(m[1].map(\.id), ["site:clip"])
        var maybe = e("m"); maybe.sure = false; maybe.quality = 480
        let k = WatchBrowse.siteKinds([s, clip, maybe], hd: false, site: "")
        XCTAssertEqual(k[.full]?.count, 1); XCTAssertEqual(k[.clips]?.count, 1); XCTAssertEqual(k[.all]?.count, 2); XCTAssertEqual(k[.maybe]?.count, 1)
        XCTAssertEqual(WatchBrowse.siteKinds([s, maybe], hd: true, site: "RedTube")[.all]?.count, 0)
    }
}

final class SiteMatcherTests: XCTestCase {
    func testStrictSiteMatching() {
        let lib = [("mia", "Mia Malkova", ""), ("ana", "Ana Foxxx", ""), ("lily", "Lily Larimar", "=Lily"), ("jessa", "Jessa Rhodes", "Rhodes, Jessa Rhode")]
            .map { Performer(["id": .string($0.0), "name": .string($0.1), "aliases": .string($0.2)]) }
        let m = PerformerMatcher(lib, strictAliases: true)
        XCTAssertEqual(m.matchSite("Mia Malkova and Ana Foxxx share the couch", []), ["mia", "ana"])
        XCTAssertEqual(m.matchSite("Mia Malkova in the sun", ["Ana Foxxx", "Mia Malkova"]), ["ana", "mia"])
        for t in ["Mia gets wild", "Amiamalkova show", "Mia Malkovaa tribute", "Lily Rader Gets Wild", "lily rader gets wild", "Rhodes takes it"] { XCTAssertEqual(m.matchSite(t, []), [], t) }
        XCTAssertEqual(m.matchSite("Lily in the pool", ["Lily Rader"]), [])
        XCTAssertEqual(m.matchSite("Lily gets wild", []), ["lily"])
        XCTAssertEqual(m.matchSite("Jessa Rhode at home", []), ["jessa"])
    }
}

final class SiteSearchRulesTests: XCTestCase {
    func testFreeSearchNamesAndAges() {
        func p(_ id: String, _ n: String, _ birth: String) -> Performer { Performer(["id": .string(id), "name": .string(n), "birth": .string(birth)]) }
        let lib = [p("a", "Alina Vale", "1990-01-01"), p("y", "Nora Finch", ""), p("s", "Annabelle Rose", "1990-01-01")]
        XCTAssertEqual(SiteSearchRules.named("alina vale beach", lib).map(\.id), ["a"])
        XCTAssertEqual(SiteSearchRules.named("Nora Finch", lib).map(\.isMinor), [true])
        XCTAssertTrue(SiteSearchRules.named("Anna", lib).isEmpty)
        let m = PerformerMatcher(lib), by = Dictionary(uniqueKeysWithValues: lib.map { ($0.id, $0) })
        XCTAssertEqual(SiteSearchRules.who(SiteHit(siteId: "eporner", title: "Alina Vale at home", page: "1"), library: by, matcher: m), ["a"])
        XCTAssertNil(SiteSearchRules.who(SiteHit(siteId: "eporner", title: "Home", page: "1", weak: ["Nora Finch"]), library: by, matcher: m))
        XCTAssertEqual(SiteSearchRules.who(SiteHit(siteId: "eporner", title: "Home", page: "1"), library: by, matcher: m), [])
        XCTAssertEqual(SiteSearchRules.text("  a   b "), "a b")
    }
}
