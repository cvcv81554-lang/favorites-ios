import XCTest
@testable import FavCore

/// نفس tv/.../watch/WatchPlusTest.kt.
final class WatchPlusTests: XCTestCase {
    private let day: Int64 = 86_400_000

    // MARK: على قد وقتك

    private func it(_ id: String, _ min: Int, _ score: Double = 0.5, ready: Bool = true, who: [String] = []) -> SessionPlan.Item { .init(id: id, minutes: min, score: score, ready: ready, who: who) }

    func testSessionEndsNearTheTime() {
        let l = [it("a", 31), it("b", 22), it("c", 19), it("d", 12), it("e", 45)]
        XCTAssertEqual(SessionPlan.build(l, minutes: 60).reduce(0) { n, id in n + l.first { $0.id == id }!.minutes }, 62)
        XCTAssertEqual(SessionPlan.build(l, minutes: 20), ["b"])
        for t in SessionPlan.choices {
            let n = SessionPlan.build(l, minutes: t).reduce(0) { n, id in n + l.first { $0.id == id }!.minutes }
            XCTAssertLessThanOrEqual(n, t + t / 10); XCTAssertGreaterThanOrEqual(n, t * 3 / 4)
        }
    }
    func testReadyFirstThenTaste() {
        XCTAssertEqual(SessionPlan.build([it("far", 20, 1, ready: false), it("near", 20, 0.1)], minutes: 20), ["near"])
        XCTAssertEqual(SessionPlan.build([it("a", 20, 0.2), it("b", 20, 0.9)], minutes: 20), ["b"])
        XCTAssertEqual(SessionPlan.build([it("a", 20, 0.2), it("b", 20, 0.9)], minutes: 40), ["b", "a"])
    }
    func testAnotherSessionAndLimits() {
        let l = [it("a", 20, 0.9), it("b", 20, 0.5)]
        XCTAssertEqual(SessionPlan.build(l, minutes: 20, without: ["a"]), ["b"])
        XCTAssertEqual(SessionPlan.build(l, minutes: 20, without: ["a", "b"]), ["a"], "ما فيه غيرها")
        XCTAssertEqual(SessionPlan.build([it("long", 120)], minutes: 40), [])
        XCTAssertEqual(SessionPlan.build([], minutes: 40), [])
        let hers = (0..<6).map { it("h\($0)", 10, who: ["p"]) }
        XCTAssertEqual(SessionPlan.build(hers, minutes: 60).count, 2, "ثنتين لنفس الممثلة")
        XCTAssertLessThanOrEqual(SessionPlan.build((0..<40).map { it("s\($0)", 5) }, minutes: 90).count, SessionPlan.most)
        XCTAssertEqual(SessionPlan.build([it("a", 20), it("a", 20)], minutes: 40), ["a"])
    }

    // MARK: الأسئلة

    func testOneQuestionAVisitThreeADay() {
        var b = AskBudget()
        let t = 1000 * day
        XCTAssertTrue(b.take(now: t, visit: 1)); XCTAssertFalse(b.take(now: t + 10, visit: 1))
        XCTAssertTrue(b.take(now: t + 20, visit: 2)); XCTAssertTrue(b.take(now: t + 30, visit: 3))
        XCTAssertFalse(b.take(now: t + 40, visit: 4), "ثلاثة في اليوم")
        XCTAssertTrue(b.take(now: t + day + 25, visit: 5))
    }
    func testQuickExit() {
        XCTAssertTrue(QuickExit.left(open: 40, pos: 35, len: 1800))
        XCTAssertFalse(QuickExit.left(open: 130, pos: 35, len: 1800)); XCTAssertFalse(QuickExit.left(open: 40, pos: 300, len: 1800))
        XCTAssertFalse(QuickExit.left(open: 2, pos: 1, len: 1800), "ما اشتغل"); XCTAssertFalse(QuickExit.left(open: 40, pos: 5, len: 90), "مقطع")
        var q = QuickExit()
        XCTAssertTrue(q.may("a")); q.ask("a", now: 5); XCTAssertFalse(q.may("a"), "مرة وحدة للفيديو"); XCTAssertTrue(q.may("b")); XCTAssertFalse(q.may(""))
        for _ in 0..<4 { q.dismissed() }
        q.answered(); XCTAssertEqual(q.ignored, 0)
        for _ in 0..<5 { q.dismissed() }
        XCTAssertTrue(q.off); XCTAssertFalse(q.may("b"))
        for i in 0..<600 { q.ask("k\(i)", now: Int64(100 + i)) }
        XCTAssertEqual(q.asked.count, QuickExit.keep); XCTAssertNil(q.asked["a"])
        XCTAssertEqual(try JSONDecoder().decode(QuickExit.self, from: JSONEncoder().encode(q)), q)
    }

    // MARK: كمّلها لي

    func testStale() {
        let now = 1000 * day
        func s(_ k: String, _ days: Int64, pos: Double = 300, done: Bool = false) -> StaleRules.Item { .init(key: k, pos: pos, len: 1800, done: done, updated: now - days * day) }
        XCTAssertEqual(StaleRules.stale([s("new", 20), s("a", 22), s("b", 90), s("done", 90, done: true), s("off", 90, pos: 0), s("end", 90, pos: 1790)], now: now), ["b", "a"])
        XCTAssertTrue(StaleRules.due(last: 0, now: now)); XCTAssertFalse(StaleRules.due(last: now - 6 * day, now: now)); XCTAssertTrue(StaleRules.due(last: now - 7 * day, now: now))
    }

    // MARK: نسخة أحسن

    private func hit(_ t: String, _ sec: Int, site: String = "xvideos", q: Int = 1080, names: [String] = []) -> SiteHit {
        SiteHit(siteId: site, title: t, page: "https://\(site).example/\(normTitle(t).replacingOccurrences(of: " ", with: "-"))-\(sec)-\(q)", durSec: sec, names: names, q: q)
    }
    func testWhenToLook() {
        let t = 1000 * day
        XCTAssertEqual(UpgradeRules.next(["a", "b"], ["a": UpgradeMark(at: t - 3 * day, tries: 1)], now: t), "b")
        XCTAssertNil(UpgradeRules.next(["a"], ["a": UpgradeMark(at: t - 6 * day, tries: 1)], now: t))
        XCTAssertEqual(UpgradeRules.next(["a"], ["a": UpgradeMark(at: t - 7 * day, tries: 1)], now: t), "a")
        XCTAssertNil(UpgradeRules.next(["a"], ["a": UpgradeMark(at: t - 50 * day, tries: 9)], now: t))
        XCTAssertNil(UpgradeRules.next(["a"], ["x": UpgradeMark(at: t, tries: 1), "y": UpgradeMark(at: t, tries: 1)], now: t), "ثنتين في اليوم")
        XCTAssertTrue(UpgradeRules.low(720)); XCTAssertFalse(UpgradeRules.low(1080)); XCTAssertFalse(UpgradeRules.low(0), "مجهولة")
    }
    func testOnlyTheSameVideo() {
        let have = hit("Alina Vale - Golden Hour by the Sea", 1805, site: "redtube", q: 480), her = HitRules.Her(["Alina Vale"])
        func find(_ l: SiteHit..., work: FavCore.WorkGroup? = nil) -> String? { UpgradeRules.better(have, l, work: work, hers: { her.isFirm($0.title, $0.names) }).first?.page }
        let good = hit("Golden Hour by the sea, Alina Vale", 1803), best = hit("Alina Vale Golden Hour by the Sea", 1806, site: "xnxx", q: 2160)
        XCTAssertEqual(find(good), good.page); XCTAssertEqual(find(good, best), best.page)
        XCTAssertNil(find(hit("Alina Vale - Golden Hour by the Sea", 1805, q: 720)), "مو 1080")
        XCTAssertNil(find(hit("Alina Vale - Golden Hour by the Sea", 1820)), "مدة ثانية")
        XCTAssertNil(find(hit("Alina Vale - Golden Hour by the Sea 2", 1805)), "جزء ثاني")
        XCTAssertNil(find(hit("Alina Vale - Blue Room", 1805))); XCTAssertNil(find(hit("Golden Hour by the Sea", 1805, names: ["Mona Reed"])), "مو هي")
        XCTAssertNil(find(hit("Alina Vale Golden Hour by the Sea compilation", 1805)))
        var g = FavCore.WorkGroup(key: "w"); g.t = "Golden Hour by the Sea"; g.du = 30
        XCTAssertEqual(find(good, work: g), good.page)
        g.du = 50; XCTAssertNil(find(good, work: g), "مو العمل كامل")
        XCTAssertEqual(UpgradeRules.better(have, [good], hers: { _ in true }, dead: { _ in true }), [])
        // مدة مدوّرة: كلمتين ما تكفي
        let short = hit("Alina Vale Golden Hour", 1800, site: "redtube", q: 480)
        XCTAssertEqual(UpgradeRules.better(SiteHit(siteId: "redtube", title: "Golden Hour", page: "x", durSec: 1800, q: 480), [hit("Golden Hour", 1800)], hers: { _ in true }), [])
        XCTAssertEqual(UpgradeRules.better(short, [hit("Alina Vale Golden Hour", 1801)], hers: { _ in true }).count, 1)
    }
    func testThePageItselfMustSayIt() {
        let have = hit("Golden Hour", 1805, q: 480), her = HitRules.Her(["Alina Vale"])
        func ok(_ f: SiteFact) -> Bool { UpgradeRules.proven(have, f) { her.isFirm("", $0) } }
        XCTAssertTrue(ok(SiteFact(h: 1080, d: 1804))); XCTAssertTrue(ok(SiteFact(h: 1080, d: 0, cast: ["Alina Vale"])))
        XCTAssertFalse(ok(SiteFact(h: 0, d: 1804))); XCTAssertFalse(ok(SiteFact(h: 720, d: 1804))); XCTAssertFalse(ok(SiteFact(h: 1080, d: 1700)))
        XCTAssertFalse(ok(SiteFact(h: 1080, d: 1804, cast: ["Mona Reed"]))); XCTAssertFalse(ok(SiteFact(h: 1080, d: -1)))
    }
    func testUpgradeKeepsPlaceStarsAndComesBack() {
        var d = SiteData()
        let old = SiteHit(siteId: "redtube", title: "Garden", page: "a", thumb: "ta", durSec: 1800, q: 480), new = SiteHit(siteId: "xvideos", title: "Garden HD", page: "b", thumb: "tb", durSec: 1801, q: 1080)
        _ = d.setSaved(old, true, who: ["p"], now: 10); _ = d.rate("a", 4.5, now: 20)
        _ = d.setSaved(SiteHit(siteId: "redtube", title: "Other", page: "z"), true, who: [], now: 30)
        XCTAssertNil(d.upgraded("a"))
        let peer = d
        let k = d.upgrade(old, who: ["p"], with: new, q: 1080, now: 100)
        XCTAssertTrue(k.isSuperset(of: ["v:a", "v:b", "w:a", "w:b"]))
        XCTAssertEqual(d.marks.saved.map(\.page), ["z", "b"], "مكانه في القائمة")
        XCTAssertEqual(d.stars("b"), 4.5); XCTAssertEqual(d.works["b"]?.also, ["a"]); XCTAssertEqual(d.works["b"]?.who, ["p"])
        XCTAssertEqual(d.upgraded("b"), SiteUpgrade(page: "b", was: "a", q: 1080, at: 101)); XCTAssertEqual(d.marks.upgraded["b"]?.q, 1080)
        // الجهاز الثاني يعرف من المزامنة
        var o = peer
        _ = o.merge(d.only(k)); XCTAssertEqual(o.upgraded("b"), d.upgraded("b")); XCTAssertEqual(o.stars("b"), 4.5)
        // «رجّع القديمة» من أي جهاز
        let u = o.undoUpgrade("b", now: 200)
        XCTAssertEqual(u.old?.page, "a"); XCTAssertEqual(u.old?.q, 480); XCTAssertEqual(u.old?.title, "Garden")
        _ = d.merge(o.only(u.keys))
        for x in [d, o] {
            XCTAssertEqual(Set(x.marks.saved.map(\.page)), ["a", "z"]); XCTAssertEqual(x.stars("a"), 4.5)
            XCTAssertEqual(x.works["a"]?.on, true); XCTAssertEqual(x.works["b"]?.on, false)
            XCTAssertNil(x.upgraded("b")); XCTAssertTrue(x.keepsOld("a"), "ما نبدّله مرة ثانية")
        }
        XCTAssertNil(o.undoUpgrade("b", now: 300).old)
        XCTAssertEqual(try JSONDecoder().decode(SiteData.self, from: JSONEncoder().encode(d)), d)
    }
    func testUpgradeOfAVideoOnlyInTheHistory() {
        var d = SiteData()
        _ = d.upgrade(SiteHit(siteId: "redtube", title: "Garden", page: "a", durSec: 1800, q: 480), who: ["p"], with: SiteHit(siteId: "xvideos", title: "Garden", page: "b", durSec: 1800, q: 1080), q: 1080, now: 100)
        XCTAssertTrue(d.saved.isEmpty); XCTAssertNil(d.seen["b"], "ما صار «شفته»"); XCTAssertEqual(d.upgraded("b")?.was, "a")
        XCTAssertEqual(d.undoUpgrade("b", now: 200).old?.page, "a"); XCTAssertTrue(d.keepsOld("a"))
    }
    func testUpgradeWhenTheRecordIsOnAnotherPage() {
        var d = SiteData()
        let a = SiteHit(siteId: "redtube", title: "Garden", page: "a", durSec: 1800, q: 480), c = SiteHit(siteId: "xnxx", title: "Garden", page: "c", durSec: 1800)
        var both = c; both.others = [a]
        _ = d.setWork(both, who: ["p"], at: 50, now: 50); _ = d.setWork(a, who: ["p"], now: 51)
        _ = d.setSaved(a, true, who: ["p"], now: 60)
        d.works["c"]?.also = ["a"]
        _ = d.upgrade(a, who: ["p"], with: SiteHit(siteId: "xvideos", title: "Garden", page: "b", durSec: 1800, q: 1080), q: 1080, now: 100)
        XCTAssertEqual(d.upgraded("b")?.was, "a"); XCTAssertEqual(d.works["b"]?.at, 50)
        XCTAssertEqual(d.undoUpgrade("b", now: 200).old?.page, "a"); XCTAssertEqual(d.works["a"]?.at, 50); XCTAssertEqual(d.marks.saved.map(\.page), ["a"])
    }
    func testRefusedTitlesTeachTheTaste() {
        var d = SiteData()
        d.ignored = ["w:site:x": .init(on: true, ts: 5, title: "Garden party"), "p:1": .init(on: true, ts: 6, title: "Alina Vale"), "w:y": .init(on: false, ts: 7, title: "Old")]
        XCTAssertEqual(d.marks.refused, ["Garden party"])
    }

    // MARK: أعمالها بالترتيب

    private let her = Performer(["id": .string("p"), "name": .string("Alina Vale"), "birth": .string("1995-01-01")])
    private func work(_ k: String, _ d: String = "", year: String = "") -> FavCore.WorkGroup { var g = FavCore.WorkGroup(key: k); g.t = k; g.d = d; g.y = year; g.who = [her]; return g }

    func testLineWithMissingDates() {
        XCTAssertEqual(Timeline.order(day: "2020-05-01", year: "2020"), "2020-05-01"); XCTAssertEqual(Timeline.order(day: "2020-05", year: ""), "2020-05-99")
        XCTAssertEqual(Timeline.order(day: "", year: "2020"), "2020-99"); XCTAssertEqual(Timeline.order(day: "2020", year: ""), "2020-99"); XCTAssertEqual(Timeline.order(day: "", year: ""), "9999")
        var other = work("other", "2019-01-01"); other.who = []
        var soon = work("soon", "2027-01-01"); soon.upc = true
        let l = Timeline.line([work("none"), work("c", "2021-02-01"), work("year", year: "2020"), work("a", "2020-05-01"), work("b", "2020-12-31"), work("month", "2020-05"), other, soon], pid: "p",
                              now: Date(timeIntervalSince1970: 1_780_000_000))
        XCTAssertEqual(l.map(\.key), ["a", "month", "b", "year", "c", "none"])
    }
    func testThePlaceIsKept() {
        let l = [work("a", "2020-01-01"), work("b", "2020-02-01"), work("c", "2020-03-01"), work("d", "2020-04-01")]
        var r = SeriesRuns()
        r.start("p", after: nil, now: 100)
        func next(_ played: [String: Int64] = [:]) -> Int { SeriesRuns.next(l, r.runs["p"]!) { played[$0.key] ?? 0 } }
        XCTAssertEqual(next(), 0); XCTAssertEqual(next(["a": 50]), 0, "شافه قبل ما يبدأ"); XCTAssertEqual(next(["a": 150, "b": 160]), 2)
        XCTAssertEqual(next(["d": 150]), 0, "قفز لواحد بعيد ما يغيّر المكان"); XCTAssertEqual(next(["a": 150, "b": 150, "c": 150, "d": 150]), 4)
        r.start("p", after: l[1], now: 200); XCTAssertEqual(next(), 2)
        XCTAssertEqual(SeriesRuns.next([l[0], l[3]], r.runs["p"]!) { _ in 0 }, 1, "راح من المكتبة: بعد تاريخه")
        // «من زمان» على الجاي يعدّيه، وعلى واحد بعيد لا
        func passed(_ m: Set<String>) -> String? { SeriesRuns.passed(l, r.runs["p"]!, marked: m) { _ in 0 }?.key }
        XCTAssertEqual(passed(["c"]), "c"); XCTAssertEqual(passed(["c", "d"]), "d"); XCTAssertNil(passed(["d"])); XCTAssertNil(passed([]))
        XCTAssertEqual(r.running.map(\.pid), ["p"]); r.stop("p", now: 150); XCTAssertTrue(r.running.isEmpty); XCTAssertEqual(r.runs["p"]?.ts, 201)
    }
    func testRunsMergeTheSameBothWays() {
        var a = SeriesRuns(), b = SeriesRuns()
        a.start("p", after: work("a", "2020-01-01"), now: 100); b.start("p", after: work("b", "2020-02-01"), now: 200); b.start("q", after: nil, now: 50); a.stop("p", now: 150)
        var x = a, y = b
        XCTAssertTrue(x.merge(b)); y.merge(a); XCTAssertEqual(x, y); XCTAssertEqual(x.runs["p"]?.key, "b"); XCTAssertFalse(x.merge(b))
        XCTAssertEqual(SeriesRuns(wire: x.wire), x); XCTAssertEqual(SeriesRuns(wire: ["p": ["k": "z"], "": ["ts": 5]]).runs.count, 0)
    }
}
