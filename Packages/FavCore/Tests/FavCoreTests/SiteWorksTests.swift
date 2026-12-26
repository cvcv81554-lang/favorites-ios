import XCTest
@testable import FavCore

/// نفس حالات tv/.../sites/SiteWorksTest.kt.
final class SiteWorksTests: XCTestCase {
    let day: Int64 = 86_400_000, t0: Int64 = 1_780_000_000_000   // 28 مايو 2026
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func person(_ id: String, _ name: String, birth: String = "1996-03-04", works: [JSONObject] = [], aliases: String = "") -> Performer {
        Performer(["id": .string(id), "name": .string(name), "birth": .string(birth), "aliases": .string(aliases), "works": .array(works.map { .object($0) })])
    }
    func hit(_ n: String, _ title: String, sec: Int = 1800, site: String = "eporner", others: [SiteHit] = []) -> SiteHit {
        SiteHit(siteId: site, title: title, page: "https://\(site).com/\(n)", thumb: "https://img.\(site).com/\(n).jpg", durSec: sec, others: others)
    }
    func build(_ d: SiteData, _ ps: [Performer], plays: Plays = Plays(), unverified: [Performer] = [], calendar: Calendar? = nil) async -> SiteWorkOutput {
        await SiteWorkBuilder().build(SiteWorkInput(data: d, plays: plays, performers: ps, unverified: unverified, works: groupWorks(ps), calendar: calendar ?? utc))
    }
    func watched(_ h: SiteHit, who: [String], at: Int64) -> SiteData {
        var d = SiteData()
        _ = d.setWork(h, who: who, at: at, now: at)
        _ = d.setWatched(h.page, true, at: at, now: at)
        return d
    }

    func testWatchedIsAWork() async {
        let d = watched(hit("1", "Alina Vale Rooftop Evening [1080p]", sec: 1810), who: ["a"], at: t0), o = await build(d, [person("a", "Alina Vale")])
        XCTAssertEqual(o.groups.count, 1)
        let g = o.groups[0]
        XCTAssertEqual(g.key, "site:https://eporner.com/1"); XCTAssertEqual(g.t, "Alina Vale Rooftop Evening"); XCTAssertEqual(g.du, 30)
        XCTAssertTrue(g.seen); XCTAssertEqual(g.wd, "2026-05-28"); XCTAssertEqual(g.who.map(\.id), ["a"]); XCTAssertTrue(g.fromSite); XCTAssertEqual(g.date, "")
    }

    func testDayInHisZone() async {
        var riyadh = utc; riyadh.timeZone = TimeZone(identifier: "Asia/Riyadh")!
        let late = t0 / day * day + 22 * 3_600_000, d = watched(hit("1", "Alina Vale Rooftop Evening"), who: ["a"], at: late)
        let here = await build(d, [person("a", "Alina Vale")], calendar: riyadh), there = await build(d, [person("a", "Alina Vale")])
        XCTAssertEqual(here.groups[0].wd, "2026-05-29"); XCTAssertEqual(there.groups[0].wd, "2026-05-28")
    }

    func testUnseenLeavesAndTheRatingWaits() async {
        let h = hit("1", "Alina Vale Rooftop Evening"), ps = [person("a", "Alina Vale")]
        var d = watched(h, who: ["a"], at: t0)
        _ = d.rate(h.page, 4.5, now: t0 + 1)
        _ = d.setWatched(h.page, false, at: 0, now: t0 + 2)
        var o = await build(d, ps)
        XCTAssertTrue(o.groups.isEmpty); XCTAssertEqual(d.stars(h.page), 4.5)
        // شافه مرة ثانية: يرجع بتقييمه
        var plays = Plays(); plays.add("site:" + h.page, at: t0 + day)
        o = await build(d, ps, plays: plays)
        XCTAssertEqual(o.groups.first?.stars, 4.5); XCTAssertEqual(o.groups.first?.wd, "2026-05-29")
    }

    func testRatingWithoutWatching() async {
        let h = hit("1", "Alina Vale Rooftop Evening")
        var d = SiteData()
        _ = d.setWork(h, who: ["a"], now: t0); _ = d.rate(h.page, 3.5, now: t0)
        let o = await build(d, [person("a", "Alina Vale")])
        XCTAssertEqual(o.groups.first?.stars, 3.5); XCTAssertEqual(o.groups.first?.seen, false)
        let b = WorkBrowser(o.groups); XCTAssertEqual(b.counts[.top], 1); XCTAssertEqual(b.counts[.seen], 0); XCTAssertEqual(b.counts[.unseen], 1)
    }

    func testCopiesAreOneWork() async {
        let h = hit("1", "Alina Vale Rooftop Evening", others: [hit("9", "Rooftop Evening Alina", site: "redtube")]), ps = [person("a", "Alina Vale")]
        var d = watched(h, who: ["a"], at: t0)
        // نفسه من الموقع الثاني بعدين
        _ = d.setWork(hit("9", "Rooftop Evening Alina", site: "redtube"), who: ["a"], at: t0 + day, now: t0 + day)
        XCTAssertEqual(d.works.count, 1)
        // وثالث ما نعرف إنه نفسه: نفس المدة والكلمات
        _ = d.setWork(hit("7", "Alina Vale - Rooftop Evening full", sec: 1801, site: "xvideos"), who: ["a"], at: t0 + 2 * day, now: t0 + 2 * day)
        _ = d.rate("https://xvideos.com/7", 5, now: t0 + 2 * day)
        let o = await build(d, ps)
        XCTAssertEqual(o.groups.count, 1); XCTAssertEqual(o.groups[0].site?.pages.count, 3); XCTAssertEqual(o.groups[0].stars, 5); XCTAssertEqual(o.groups[0].wd, "2026-05-30")
        // نفس المدة، فيديو ثاني
        _ = d.setWork(hit("8", "Alina Vale Garden Lunch", sec: 1800), who: ["a"], at: t0, now: t0)
        let two = await build(d, ps)
        XCTAssertEqual(two.groups.count, 2)
    }

    func testJoinsTheLibraryWorkOnce() async {
        let h = hit("1", "Alina Vale Golden Hour by the Sea", sec: 1790), at = t0
        var d = watched(h, who: ["a"], at: at)
        _ = d.rate(h.page, 4, now: at)
        // قبل ما يجي السجل الرسمي
        let before = await build(d, [person("a", "Alina Vale")])
        XCTAssertEqual(before.groups.count, 1); XCTAssertTrue(before.joins.isEmpty)
        // جا: ينضم بيومه وتقييمه
        let w: JSONObject = ["t": "Golden Hour by the Sea", "is": "x1", "d": "2026-05-01", "du": 30]
        let after = await build(d, [person("a", "Alina Vale", works: [w])])
        XCTAssertTrue(after.groups.isEmpty); XCTAssertEqual(after.joins.count, 1)
        XCTAssertEqual(after.joins[0].key, "is:x1"); XCTAssertEqual(after.joins[0].day, "2026-05-28"); XCTAssertEqual(after.joins[0].stars, 4)
        _ = d.linkWork(after.joins[0].pages, "is:x1", now: at + 1000)
        let done: JSONObject = w.merging(["w": 1, "wd": "2026-05-28", "r": 4]) { $1 }
        let ps = [person("a", "Alina Vale", works: [done])]
        var o = await build(d, ps)
        XCTAssertTrue(o.joins.isEmpty); XCTAssertEqual(o.linked["is:x1"], [h.page])
        // «ما شفته» على العمل يبقى
        o = await build(d, [person("a", "Alina Vale", works: [w])])
        XCTAssertTrue(o.joins.isEmpty)
        // تقييم جديد من التلفزيون على الفيديو يوصل للعمل
        _ = d.rate(h.page, 2.5, now: at + 5000)
        o = await build(d, ps)
        XCTAssertEqual(o.joins.first?.stars, 2.5); XCTAssertNil(o.joins.first?.day)
        // انحذفت ممثلته: يرجع عمل لحاله بتقييمه
        o = await build(d, [])
        XCTAssertEqual(o.groups.count, 1); XCTAssertEqual(o.groups[0].stars, 2.5); XCTAssertTrue(o.groups[0].who.isEmpty)
    }

    func testAClipIsNotTheWork() async {
        let w: JSONObject = ["t": "Golden Hour by the Sea", "is": "x1", "d": "2026-05-01", "du": 40]
        let o = await build(watched(hit("1", "Alina Vale Golden Hour by the Sea", sec: 600), who: ["a"], at: t0), [person("a", "Alina Vale", works: [w])])
        XCTAssertEqual(o.groups.count, 1); XCTAssertTrue(o.joins.isEmpty)
    }

    func testGate() async {
        let mona = person("m", "Mona Reed", birth: "2015-01-01"), unknown = person("u", "Nora Quill", birth: "")
        func shown(_ title: String, _ who: [String]) async -> Bool {
            await !build(watched(hit("1", title), who: who, at: t0), [person("a", "Alina Vale")], unverified: [mona, unknown]).groups.isEmpty
        }
        var ok = await shown("Alina Vale Rooftop Evening", ["a"]); XCTAssertTrue(ok)
        ok = await shown("Rooftop Evening", ["m"]); XCTAssertFalse(ok)
        ok = await shown("Alina Vale and Nora Quill Rooftop", ["a"]); XCTAssertFalse(ok)
        ok = await shown("Rooftop Evening", []); XCTAssertTrue(ok)
        ok = await shown("Young Rooftop Evening", []); XCTAssertFalse(ok)
        ok = await shown("17 yo Alina Vale Rooftop", ["a"]); XCTAssertFalse(ok)
    }

    func testPerformerAddedLaterAndNotHer() async {
        var d = watched(hit("1", "Alina Vale Rooftop Evening"), who: [], at: t0)
        var o = await build(d, []); XCTAssertEqual(o.groups[0].who.count, 0)
        o = await build(d, [person("a", "Alina Vale")]); XCTAssertEqual(o.groups[0].who.map(\.id), ["a"])
        _ = d.notHer(hit("1", "Alina Vale Rooftop Evening"), pid: "a", now: t0 + 1)
        o = await build(d, [person("a", "Alina Vale")]); XCTAssertEqual(o.groups[0].who.count, 0)
        _ = d.hide(hit("1", "x"), now: t0 + 2)
        o = await build(d, [person("a", "Alina Vale")]); XCTAssertTrue(o.groups.isEmpty)
    }

    func testRescueKeepsEverything() async {
        let h = hit("1", "Alina Vale Rooftop Evening"), new = hit("5", "Alina Vale Rooftop Evening", site: "redtube")
        var d = watched(h, who: ["a"], at: t0), plays = Plays()
        _ = d.rate(h.page, 4, now: t0); plays.add("site:" + h.page, at: t0)
        _ = d.replace(h.page, with: new, now: t0 + 5 * day)
        let o = await build(d, [person("a", "Alina Vale")], plays: plays)
        XCTAssertEqual(o.groups.count, 1); XCTAssertEqual(o.groups[0].site?.page, new.page); XCTAssertEqual(o.groups[0].stars, 4); XCTAssertEqual(o.groups[0].wd, "2026-05-28")
        XCTAssertEqual(mostRepeated(o.groups, plays, min: 1, calendar: utc).first?.history.count, 1)
    }

    func testHarvestOnceWithTrueDates() async {
        var d = SiteData(), plays = Plays()
        let a = hit("1", "Alina Vale Rooftop Evening"), b = hit("2", "Alina Vale Garden Lunch")
        _ = d.setSeen([a.page], true, now: t0)
        _ = d.setSaved(a, true, who: ["a"], now: t0 - day)
        _ = d.addPlayed(.init(page: b.page, title: b.title, site: "eporner", watched: 1500, dur: 1800, who: ["a"], at: t0 - 3 * day))
        plays.add("site:https://eporner.com/3", at: t0 - 9 * day)
        let past = [SiteData.Past(page: "https://eporner.com/3", title: "Alina Vale Late Train", thumb: "", dur: 1700, pos: 0, done: true, at: t0 - 9 * day, who: []),
                    SiteData.Past(page: "https://eporner.com/4", title: "Alina Vale Half Seen", thumb: "", dur: 1700, pos: 300, done: false, at: t0, who: [])]
        let h = d.harvest(past, plays)
        XCTAssertEqual(Set(h.works.keys), [a.page, b.page, "https://eporner.com/3"])
        _ = d.merge(h)
        XCTAssertTrue(d.harvest(past, plays).works.isEmpty)
        let o = await build(d, [person("a", "Alina Vale")], plays: plays)
        XCTAssertEqual(o.groups.map(\.wd), ["2026-05-28", "2026-05-25", "2026-05-19"])
        // السجل الحقيقي يغلب المستورد
        var other = SiteData(); _ = other.setWork(a, who: ["a"], at: t0, now: t0)
        _ = d.merge(other); XCTAssertEqual(d.works[a.page]?.ts, t0)
    }

    func testHarvestRespectsUnseen() {
        var d = SiteData(); let a = hit("1", "Alina Vale Rooftop Evening")
        _ = d.addPlayed(.init(page: a.page, title: a.title, site: "eporner", watched: 1700, dur: 1800, at: t0))
        _ = d.setSeen([a.page], true, now: t0); _ = d.setSeen([a.page], false, now: t0 + day)
        XCTAssertTrue(d.harvest([], Plays()).works.isEmpty)
    }

    func testTwoDevicesMeet() throws {
        let h = hit("1", "Alina Vale Rooftop Evening")
        var phone = watched(h, who: ["a"], at: t0), tv = phone
        var mine = SiteMine(); mine.note = "حلو"
        _ = phone.setMine(h.page, mine, now: t0 + 1); _ = phone.rate(h.page, 4, now: t0 + 2)
        _ = tv.setWork(h, who: ["a"], at: t0 + day, now: t0 + day)
        // على السلك: بدون ملاحظته
        let wire = try JSONDecoder().decode(SiteData.self, from: JSONEncoder().encode(phone.only(["w:" + h.page, "r:" + h.page])))
        XCTAssertNil(wire.works[h.page]?.mine); XCTAssertEqual(wire.rated[h.page]?.r, 4)
        _ = phone.merge(tv); _ = tv.merge(wire)
        XCTAssertEqual(phone.works[h.page]?.at, t0 + day); XCTAssertEqual(phone.works[h.page]?.mine?.note, "حلو"); XCTAssertEqual(phone.stars(h.page), 4); XCTAssertEqual(tv.stars(h.page), 4)
    }

    func testEditAndUndo() async {
        let h = hit("1", "Alina Vale Rooftop Evening"), ps = [person("a", "Alina Vale")]
        var d = watched(h, who: ["a"], at: t0)
        let before = await build(d, ps), g = before.groups[0]
        var rec = g.siteRecord
        rec["w"] = nil; rec["wd"] = nil; rec["r"] = 3; rec["fav"] = 1; rec["n"] = "ملاحظة"; rec["ls"] = ["l1"]; rec["q"] = 1
        let was = d.before(h.page)
        XCTAssertFalse(d.apply(g, g.siteEdited(rec), now: t0 + day).isEmpty)
        var o = await build(d, ps)
        XCTAssertTrue(o.groups.isEmpty); XCTAssertEqual(d.stars(h.page), 3); XCTAssertEqual(d.saved[h.page]?.on, true)
        _ = d.putBack(was, now: t0 + day + 5)
        o = await build(d, ps)
        XCTAssertEqual(o.groups.first?.wd, "2026-05-28"); XCTAssertEqual(o.groups.first?.stars, 0); XCTAssertEqual(o.groups.first?.fav, false); XCTAssertEqual(o.groups.first?.q, false)
    }

    func testCountsKeepHerOfficialNumber() async {
        let p = person("a", "Alina Vale", works: [["t": "Golden Hour", "is": "x1", "d": "2026-01-01", "w": 1, "wd": "2026-05-01"], ["t": "Blue Room", "is": "x2", "d": "2026-02-01"]])
        let o = await build(watched(hit("1", "Alina Vale Rooftop Evening"), who: ["a"], at: t0), [p])
        let all = groupWorks([p]) + o.groups, c = worksPerPerformer(all)[0]
        XCTAssertEqual(c.total, 2); XCTAssertEqual(c.seen, 1); XCTAssertEqual(c.unseen, 1); XCTAssertEqual(c.sites, 1)
        XCTAssertEqual(monthReview(all, [p], year: 2026, month: 5).watched, 2); XCTAssertEqual(monthReview(all, [p], year: 2026, month: 5).sites, 1)
        var f = WorkFilter(); f.source = .sites; XCTAssertEqual(WorkBrowser(all).run(f).items.map(\.key), o.groups.map(\.key))
        f.source = .library; XCTAssertEqual(WorkBrowser(all).run(f).items.count, 2)
    }

    func testThousandsAreQuick() async {
        func works(_ i: Int) -> [JSONObject] {
            (0..<50).map { n -> JSONObject in ["t": .string("Work \(i) number \(n) here"), "is": .string("s\(i)-\(n)"), "d": "2026-01-01", "du": 30] }
        }
        let ps = (0..<200).map { i in person("p\(i)", "Demo\(i) Surname\(i)", works: works(i)) }
        var d = SiteData()
        for n in 0..<3000 {
            let h = hit("\(n)", "Demo\(n % 200) Surname\(n % 200) clip about topic\(n)", sec: 900 + n)
            var m = SiteData.Mark(on: true, ts: t0 + Int64(n), title: h.title); m.site = "eporner"; m.dur = h.durSec; m.who = ["p\(n % 200)"]; m.at = t0 + Int64(n)
            d.works[h.page] = m; d.seen[h.page] = .init(on: true, ts: t0)
        }
        let start = Date(), o = await build(d, ps)
        XCTAssertEqual(o.groups.count, 3000); XCTAssertLessThan(Date().timeIntervalSince(start), 30)
    }
}
