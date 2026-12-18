import XCTest
@testable import FavCore

/// متصفّح المشاهدة: الفلاتر، الترتيب، الدمج، الثنائيات، العروض المحفوظة، واختيار المصدر (نفس اختبارات التلفزيون BrowseTest).
final class WatchBrowseTests: XCTestCase {
    let today: Date = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        return c.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
    }()

    func e(_ id: String, _ date: String = "", dur: Int = 0, q: Int = 0, who: [String] = [], studio: String = "", tags: [String] = [],
           r: Double = 0, seen: Bool = false, cached: Bool = false, src: Set<BrowseSrc> = [.library], match: Double = 0) -> BrowseEntry {
        var x = BrowseEntry(id: id, title: "T \(id)")
        x.date = date; x.durSec = dur * 60; x.quality = q; x.performerIds = who; x.studio = studio; x.tags = tags
        x.rating = r; x.seen = seen; x.cached = cached; x.sources = src; x.match = match
        return x
    }

    var all: [BrowseEntry] {
        [e("a", "2026-12-15", dur: 25, q: 2160, who: ["ava"], studio: "Blacked", tags: ["Romance"], r: 5, cached: true, src: [.addon, .rd], match: 0.2),
         e("b", "2026-11-30", dur: 45, q: 1080, who: ["ava", "bea"], studio: "Vixen", r: 3, src: [.addon], match: 0.9),
         e("c", "2025-06-01", dur: 70, q: 720, who: ["bea"], studio: "blacked", tags: ["romance"], seen: true, src: [.site], match: 0.5),
         e("d", who: ["cora"])]
    }

    func ids(_ f: BrowseFilter) -> [String] { WatchBrowse.apply(all, f, today: today).map(\.id) }
    func f(_ mod: (inout BrowseFilter) -> Void) -> BrowseFilter { var x = BrowseFilter(); mod(&x); return x }

    func testDefaultNewestFirst() { XCTAssertEqual(ids(BrowseFilter()), ["a", "b", "c", "d"]) }

    func testSource() {
        XCTAssertEqual(ids(f { $0.source = .rd }), ["a"])
        XCTAssertEqual(ids(f { $0.source = .addons }), ["a", "b"])
        XCTAssertEqual(ids(f { $0.source = .sites }), ["c"])
    }

    func testQualityDurationDate() {
        XCTAssertEqual(ids(f { $0.quality = 1080 }), ["a", "b"])
        XCTAssertEqual(ids(f { $0.dur = .mid }), ["a"])
        XCTAssertEqual(ids(f { $0.dur = .xl }), ["c"])
        XCTAssertEqual(ids(f { $0.date = .week }), ["a"])
        XCTAssertEqual(ids(f { $0.date = .month }), ["a", "b"])
        XCTAssertEqual(ids(f { $0.date = .year }), ["a", "b"])
        XCTAssertEqual(ids(f { $0.date = .older }), ["c"])
    }

    func testPerformersStudioTagsSeenCached() {
        XCTAssertEqual(ids(f { $0.performers = ["ava", "bea"] }), ["a", "b", "c"])
        XCTAssertEqual(ids(f { $0.performers = ["ava", "bea"]; $0.allPerformers = true }), ["b"])
        XCTAssertEqual(ids(f { $0.studio = "BLACKED" }), ["a", "c"])
        XCTAssertEqual(ids(f { $0.tags = ["Romance"] }), ["a", "c"])
        XCTAssertEqual(ids(f { $0.unseen = true }), ["a", "b", "d"])
        XCTAssertEqual(ids(f { $0.cached = true }), ["a"])
    }

    func testSorts() {
        XCTAssertEqual(ids(f { $0.sort = .rating }), ["a", "b", "c", "d"])
        XCTAssertEqual(ids(f { $0.sort = .length }), ["c", "b", "a", "d"])
        XCTAssertEqual(ids(f { $0.sort = .match }), ["b", "c", "a", "d"])
        XCTAssertEqual(WatchBrowse.apply(all, BrowseFilter(), today: today, cap: 2).count, 2)
    }

    func testMerge() {
        var lib = e("w:1", "2026-01-01", dur: 30, who: ["ava"]); lib.workKey = "1"; lib.tags = ["x"]
        var add = e("w:1", q: 1080, who: ["bea"], cached: true, src: [.addon]); add.itemKey = "w:1"
        let m = WatchBrowse.merge([[lib], [add, e("z")]])
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(m[0].date, "2026-01-01")
        XCTAssertEqual(m[0].quality, 1080)
        XCTAssertEqual(m[0].performerIds, ["ava", "bea"])
        XCTAssertEqual(m[0].sources, [.library, .addon])
        XCTAssertTrue(m[0].cached)
        XCTAssertEqual(m[0].workKey, "1"); XCTAssertEqual(m[0].itemKey, "w:1")
    }

    func testFacetsAndDuos() {
        XCTAssertEqual(WatchBrowse.studios(all).first, BrowseFacet(value: "Blacked", count: 2))
        XCTAssertEqual(WatchBrowse.tags(all).first, BrowseFacet(value: "Romance", count: 2))
        let d = WatchBrowse.duos(all + [e("e", who: ["bea", "ava"])], allowed: ["ava", "bea", "cora"])
        XCTAssertEqual(d, [WatchBrowse.Duo(a: "ava", b: "bea", count: 2)])
        XCTAssertTrue(WatchBrowse.duos(all, allowed: ["ava"]).isEmpty)
    }

    func testActiveCountAndNames() {
        XCTAssertEqual(BrowseFilter(sort: .rating).activeCount, 0)
        XCTAssertEqual(f { $0.quality = 720; $0.unseen = true; $0.performers = ["ava"] }.activeCount, 3)
        XCTAssertEqual(WatchBrowse.autoName(.forYou, BrowseFilter()), "لك")
        XCTAssertEqual(WatchBrowse.autoName(.performers, f { $0.quality = 2160; $0.unseen = true }), "ممثلاتي · 4K · ما شفته")
        XCTAssertEqual(WatchBrowse.defaultFilter(.forYou).sort, .match)
        XCTAssertEqual(WatchBrowse.defaultFilter(.studios).sort, .newest)
        XCTAssertEqual(BrowseTab.of("duos"), .duos)
        XCTAssertEqual(BrowseTab.of("nope"), .forYou)
    }

    func testSavedViews() {
        let v1 = WatchSavedView(name: "4K جديد", tab: .forYou, filter: f { $0.quality = 2160 })
        let list = WatchBrowse.save(WatchBrowse.save([], v1), WatchSavedView(name: "ثنائيات", tab: .duos, filter: BrowseFilter()))
        var v2 = v1; v2.name = " 4k جديد "; v2.filter = f { $0.unseen = true }
        let again = WatchBrowse.save(list, v2)
        XCTAssertEqual(again.map(\.name), ["4k جديد", "ثنائيات"])
        XCTAssertEqual(WatchBrowse.decode(WatchBrowse.encode(again)), again)
        XCTAssertEqual(WatchBrowse.decode(Data("not json".utf8)), [])
        // عرض قديم بحقول ناقصة أو غريبة يبقى يفتح
        let old = WatchBrowse.decode(Data(#"[{"name":"x","tab":"foryou","filter":{"quality":720,"sort":"weird","future":1}}]"#.utf8))
        XCTAssertEqual(old.first?.filter, f { $0.quality = 720 })
    }

    func testPick() {
        XCTAssertEqual(WatchBrowse.pick(hasPlayableStream: true, bestSiteScore: 0.9), .addon)
        XCTAssertEqual(WatchBrowse.pick(hasPlayableStream: false, bestSiteScore: 0.7), .site)
        XCTAssertEqual(WatchBrowse.pick(hasPlayableStream: false, bestSiteScore: 0.4), .choose)
        XCTAssertEqual(WatchBrowse.pick(hasPlayableStream: false, bestSiteScore: nil), .choose)
    }
}
