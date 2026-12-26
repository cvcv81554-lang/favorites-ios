import XCTest
@testable import FavCore

/// «شفته من زمان» وعلامات `fx`. نفس حالات tv/.../data/OldWatchTest.kt.
final class OldWatchTests: XCTestCase {
    let day: Int64 = 86_400_000, t0: Int64 = 1_780_000_000_000   // 28 مايو 2026
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    var now: Date { Date(timeIntervalSince1970: Double(t0) / 1000) }

    func person(_ id: String, _ works: [JSONObject]) -> Performer {
        Performer(["id": .string(id), "name": .string("Alina \(id)"), "birth": "1996-03-04", "works": .array(works.map { .object($0) })])
    }
    func work(_ t: String, _ more: JSONObject = [:]) -> JSONObject {
        let o: JSONObject = ["t": .string(t), "s": "Northlight", "d": "2019-04-02"]
        return o.merging(more) { _, x in x }
    }

    // MARK: القيم

    func testValues() {
        XCTAssertEqual(OldWatch.clean("old"), "old"); XCTAssertEqual(OldWatch.clean("2019"), "2019")
        for bad in ["", "new", "19", "0019", "3019", "2019-01-01", " 2019"] { XCTAssertEqual(OldWatch.clean(bad), "", bad) }
        XCTAssertEqual(OldWatch.better("old", "2019"), "2019"); XCTAssertEqual(OldWatch.better("2021", "2019"), "2019"); XCTAssertEqual(OldWatch.better("", "old"), "old")
        XCTAssertEqual(SeenWhen(wo: "2019"), .year(2019)); XCTAssertEqual(SeenWhen(wo: "old"), .old); XCTAssertNil(SeenWhen(wo: ""))
        XCTAssertEqual(OldWatch.label("old"), "شفته من زمان"); XCTAssertEqual(OldWatch.label("2019"), "شفته 2019")
        XCTAssertEqual(OldWatch.choices(now: now, count: 3), [2026, 2025, 2024])
    }

    func testWriteAndBack() {
        var w = work("A", ["q": 1])
        OldWatch.write(&w, .year(2019), today: "2026-05-28")
        XCTAssertEqual(w["w"]?.isOn, true); XCTAssertNil(w["wd"]); XCTAssertEqual(w["wo"]?.string, "2019"); XCTAssertNil(w["q"])
        OldWatch.write(&w, .today, today: "2026-05-28")
        XCTAssertEqual(w["wd"]?.string, "2026-05-28"); XCTAssertNil(w["wo"])
        OldWatch.write(&w, .old, today: "2026-05-28")
        XCTAssertNil(w["wd"])
        OldWatch.played(&w, today: "2026-05-29")
        XCTAssertEqual(w["wd"]?.string, "2026-05-29"); XCTAssertEqual(w["wo"]?.string, "old")
        OldWatch.played(&w, today: "2026-06-01")
        XCTAssertEqual(w["wd"]?.string, "2026-05-29")
        OldWatch.clear(&w)
        XCTAssertNil(w["w"]); XCTAssertNil(w["wd"]); XCTAssertNil(w["wo"])
    }

    func testWhichHistoryEntriesClose() {
        XCTAssertTrue(OldWatch.closes(pos: 300, len: 1800, done: false)); XCTAssertTrue(OldWatch.closes(pos: 0, len: 0, done: true))
        XCTAssertFalse(OldWatch.closes(pos: 0, len: 1800, done: true)); XCTAssertFalse(OldWatch.closes(pos: 0, len: 1800, done: false))
    }

    // MARK: السجلات

    func testGroupsAndTheDayWins() {
        let g = groupWorks([person("a", [work("A", ["w": 1, "wo": "old"])]), person("b", [work("A", ["w": 1, "wo": "2018"])])])
        XCTAssertEqual(g.count, 1); XCTAssertTrue(g[0].isOldWatch); XCTAssertEqual(g[0].seenLabel, "شفته 2018")
        let dated = groupWorks([person("a", [work("A", ["w": 1, "wo": "old", "wd": "2026-01-02"])])])[0]
        XCTAssertFalse(dated.isOldWatch); XCTAssertEqual(dated.seenLabel, "شفته 2 يناير 2026")
        XCTAssertEqual(groupWorks([person("a", [work("A", ["w": 1])])])[0].seenLabel, "شفته")   // قديم بلا تاريخ: كما هو
        XCTAssertFalse(groupWorks([person("a", [work("A", ["wo": "old"])])])[0].isOldWatch)      // جهاز أقدم شال «شفته» بس
    }

    func testSourcesAndSanitizeKeepIt() {
        let cur = safeWorks([.object(work("A", ["w": 1, "wo": "2019", "is": "s1"])), .object(work("B", ["w": 1, "wo": "yesterday"]))]).compactMap(\.object)
        XCTAssertEqual(cur[0]["wo"]?.string, "2019"); XCTAssertNil(cur[1]["wo"])
        let m = mergeWorks(cur, [work("A", ["is": "s1", "ds": "more", "du": 30])])
        XCTAssertEqual(m.added, 0); XCTAssertEqual(m.list[0]["wo"]?.string, "2019"); XCTAssertEqual(m.list[0]["du"]?.int, 30)
    }

    func testMergingRecords() {
        let a = person("a", [work("A", ["w": 1, "wo": "old"])]), b = person("b", [work("A", ["w": 1, "wd": "2026-02-03"])])
        let p = mergePerformers(a, b)!
        XCTAssertEqual(groupWorks([p])[0].wd, "2026-02-03")   // اليوم المعروف ما يضيع
        let lib = [person("a", [work("A", ["w": 1, "wo": "old"]), work("A again", ["w": 1, "wo": "2017"])])]
        let g = groupWorks(lib), out = mergeWorkGroups(g[0], g[1], in: ["a": lib[0]])!
        XCTAssertEqual(out[0].works.count, 1); XCTAssertEqual(out[0].works[0]["wo"]?.string, "2017"); XCTAssertNil(out[0].works[0]["wd"])
    }

    // MARK: وين تنحسب

    func testCountsInTotalsOnly() {
        let lib = [person("a", [work("Old", ["w": 1, "wo": "old", "r": 4]), work("Year", ["w": 1, "wo": "2026"]), work("New", ["w": 1, "wd": "2026-05-27"])])]
        let ws = groupWorks(lib)
        XCTAssertEqual(ws.filter(\.seen).count, 3); XCTAssertEqual(lib[0].watchedCount, 3)
        let r = monthReview(ws, lib, year: 2026, month: 5)
        XCTAssertEqual(r.watched, 1); XCTAssertEqual(r.activeDays, 1); XCTAssertTrue(r.firstTime.isEmpty)   // شافها من زمان: مو أول مرة
        XCTAssertEqual(streaks(ws.map(\.wd), now: now).best, 1); XCTAssertEqual(watchStreak(ws, now: now).best, 1)
        XCTAssertEqual(watchHeatmap(ws, now: now).values.reduce(0, +), 1)
        XCTAssertEqual(storyYears(ws), [2026])
        let y = yearExtras(ws, plays: Plays(), year: 2026)
        XCTAssertEqual(y.performers.first?.count, 1); XCTAssertNil(y.discovery)
        XCTAssertTrue(onThisDay(ws, now: now).watched.isEmpty)
        XCTAssertEqual(achievements(lib, ws, lists: 0).first { $0.title == "مشاهد" }?.value, 3)
    }

    func testOrderAndSections() {
        let ws = groupWorks([person("a", [work("Old", ["w": 1, "wo": "old"]), work("Y18", ["w": 1, "wo": "2018"]), work("Y21", ["w": 1, "wo": "2021"]), work("New", ["w": 1, "wd": "2026-05-27"])])])
        let l = sortWorks(ws, .recentlySeen, shelf: .seen)
        XCTAssertEqual(l.map(\.t), ["New", "Y21", "Y18", "Old"])
        XCTAssertEqual(workSections(l, .month, seenDate: true, now: now).map(\.title), ["هالشهر", "من زمان"])
    }

    func testNotAPlay() {
        let ws = groupWorks([person("a", [work("A", ["w": 1, "wo": "2019", "is": "s1"])])])
        let h = PlayHistory([], seen: true, day: "", old: "2019", calendar: utc)
        XCTAssertEqual(h.count, 0); XCTAssertEqual(h.label, "شفته 2019")
        var plays = Plays(); plays.add("is:s1", at: t0)
        XCTAssertTrue(mostRepeated(ws, plays, calendar: utc).isEmpty)   // مرة وحدة مسجلة، والقديمة ما تنحسب ثانية
        plays.add("is:s1", at: t0 + day)
        XCTAssertEqual(mostRepeated(ws, plays, calendar: utc).first?.history.count, 2)
    }

    // MARK: فيديوهات المواقع

    let page = "https://eporner.com/1"
    func hit() -> SiteHit { SiteHit(siteId: "eporner", title: "Alina Vale Golden Hour by the Sea", page: page, thumb: "", durSec: 1800) }
    func vale(_ works: [JSONObject] = []) -> Performer { Performer(["id": "a", "name": "Alina Vale", "birth": "1996-03-04", "works": .array(works.map { .object($0) })]) }
    func build(_ d: SiteData, plays: Plays = Plays(), works: [JSONObject] = []) async -> SiteWorkOutput {
        let ps = [vale(works)]
        return await SiteWorkBuilder().build(SiteWorkInput(data: d, plays: plays, performers: ps, unverified: [], works: groupWorks(ps), calendar: utc))
    }

    func testSiteVideoSeenLongAgo() async {
        var d = SiteData()
        _ = d.setWork(hit(), who: ["a"], now: t0); _ = d.rate(page, 4, now: t0)
        XCTAssertEqual(d.setOld(page, "2019", now: t0), ["w:" + page, "s:" + page])
        XCTAssertEqual(d.seen[page]?.ts, 1)   // جهاز أقدم: شافه وما ندري متى
        var g = await build(d).groups[0]
        XCTAssertTrue(g.isOldWatch); XCTAssertEqual(g.seenLabel, "شفته 2019"); XCTAssertEqual(g.stars, 4)
        // شافه فعلًا بعدها
        var plays = Plays(); plays.add("site:" + page, at: t0 + day)
        g = await build(d, plays: plays).groups[0]
        XCTAssertEqual(g.wd, "2026-05-29"); XCTAssertEqual(g.wo, "2019")
        // «ما شفته»
        _ = d.setWatched(page, false, at: 0, now: t0 + 5)
        let o = await build(d)
        XCTAssertTrue(o.groups.isEmpty)
    }

    func testSiteDayToOldAndBack() async {
        var d = SiteData()
        _ = d.setWork(hit(), who: ["a"], at: t0, now: t0); _ = d.setWatched(page, true, at: t0, now: t0)
        let a = await build(d).groups[0]
        XCTAssertEqual(a.wd, "2026-05-28")
        var o = a.siteRecord; OldWatch.write(&o, .old, today: "")
        let b = a.siteEdited(o), before = d.before(page)
        XCTAssertTrue(b.isOldWatch)
        _ = d.apply(a, b, now: t0 + 10)
        var g = await build(d).groups[0]
        XCTAssertTrue(g.isOldWatch)
        // تراجع: اليوم يرجع، ويوصل لجهاز ثاني عنده «من زمان»
        var tv = d
        _ = d.putBack(before, now: t0 + 20)
        g = await build(d).groups[0]
        XCTAssertEqual(g.wd, "2026-05-28")
        _ = tv.merge(d)
        g = await build(tv).groups[0]
        XCTAssertEqual(g.wd, "2026-05-28")
        // وبعدها «من زمان» مرة ثانية ثم «اليوم»
        _ = d.setOld(page, "old", now: t0 + 30); _ = d.setWatched(page, true, at: t0 + day, now: t0 + day)
        g = await build(d).groups[0]
        XCTAssertEqual(g.wd, "2026-05-29")
    }

    func testOlderDeviceDropsTheField() async {
        var d = SiteData()
        _ = d.setWork(hit(), who: ["a"], now: t0); _ = d.setOld(page, "old", now: t0)
        var back = d; back.works[page]?.wo = nil; back.works[page]?.woAt = nil; back.works[page]?.ts = t0 + 50; back.works[page]?.title = "New title"
        _ = d.merge(back)
        XCTAssertEqual(d.works[page]?.wo, "old"); XCTAssertEqual(d.works[page]?.title, "New title")
        let json = try! JSONDecoder().decode(SiteData.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(json.works[page]?.woAt, d.works[page]?.woAt)
    }

    /// السجل الثاني أحدث، و«من زمان» أحدث في الأقدم: توصل للجهازين.
    func testOldReachesTheSideWithTheNewerRecord() {
        var a = SiteData()
        _ = a.setWork(hit(), who: ["a"], now: t0)
        var b = a
        _ = a.setOld(page, "2019", now: t0 + 10)
        b.works[page]?.title = "New title"; b.works[page]?.ts = t0 + 50
        var x = a, y = b
        XCTAssertEqual(y.merge(a), ["w:" + page, "s:" + page]); _ = x.merge(b)
        XCTAssertEqual(y.works[page]?.wo, "2019"); XCTAssertEqual(y.works[page]?.title, "New title")
        XCTAssertEqual(x.works[page], y.works[page])
        XCTAssertTrue(y.merge(x).isEmpty)
    }

    func testJoinGivesOldToTheLibraryWork() async {
        var d = SiteData()
        _ = d.setWork(hit(), who: ["a"], now: t0); _ = d.setOld(page, "2020", now: t0)
        let w: JSONObject = ["t": "Golden Hour by the Sea", "d": "2019-04-02", "s": "Northlight", "du": 30]
        let o = await build(d, works: [w])
        XCTAssertTrue(o.groups.isEmpty); XCTAssertEqual(o.joins.first?.day, ""); XCTAssertEqual(o.joins.first?.old, "2020")
        // العمل له يومه: يبقى
        let had = await build(d, works: [w.merging(["w": 1, "wd": "2026-01-01"]) { _, x in x }])
        XCTAssertNil(had.joins.first?.day)
    }

    // MARK: علامات fx

    func testFxAddRemoveAndGap() {
        var m = FxMarks()
        XCTAssertFalse(m.used)
        XCTAssertTrue(m.add("is:s1", t0, now: t0)); XCTAssertFalse(m.add("is:s1", t0 + 60_000, now: t0 + 60_000)); XCTAssertTrue(m.add("is:s1", t0 + day, now: t0 + day))
        XCTAssertTrue(m.add("is:s1", FxMarks.undated, now: t0)); XCTAssertFalse(m.add("is:s1", FxMarks.undated, now: t0 + 1))
        XCTAssertEqual(m.times(["is:s1"]), [1, t0, t0 + day]); XCTAssertTrue(m.used)
        XCTAssertTrue(m.remove(["is:s1"], t0, now: t0 + 2 * day)); XCTAssertEqual(m.times(["is:s1"]), [1, t0 + day])
        XCTAssertEqual(FxMarks(m.json), m)
        m.remove(["is:s1"], 1, now: t0 + 2 * day); m.remove(["is:s1"], t0 + day, now: t0 + 2 * day)
        XCTAssertFalse(m.used)
    }

    func testBrokenStampsAreDropped() {
        let o: JSONValue = .object(["k": .object(["5000000000000": .int(Int64.max), "6000000000000": .int(-Int64.max), "1780000000000": .int(t0)])])
        var m = FxMarks(o)
        XCTAssertEqual(m.times(["k"]), [t0]); XCTAssertTrue(m.remove(["k"], t0, now: t0 + 1))
        var t = Takes(.object(["k": .object(["redo": .array(["1", .int(Int64.max)]), "her": .array(["a", .int(t0)])])]))
        XCTAssertNil(t.redo(["k"])); XCTAssertEqual(t.her(["k"]), "a")
        t.set(["k"], Takes.Field.redo, "0", now: t0); XCTAssertEqual(t.redo(["k"]), false)
    }

    func testFxUnionBothWays() {
        var a = FxMarks(), b = FxMarks()
        a.add("k", t0, now: t0); b.add("k", t0 + 30_000, now: t0 + 30_000); b.add("k", t0 + day, now: t0 + day)
        var x = a, y = b
        x.merge(b); y.merge(a)
        XCTAssertEqual(x, y); XCTAssertEqual(x.times(["k"]), [t0, t0 + day])   // نفس المشاهدة على الجهازين = وحدة
        // شالها من التلفزيون: ما ترجع من الجوال، ومعها اللي انحسبت معها
        y.remove(["k"], t0, now: t0 + 2 * day)
        x.merge(y); y.merge(x)
        XCTAssertEqual(x, y); XCTAssertEqual(x.times(["k"]), [t0 + day])
        XCTAssertFalse(x.merge(y))
    }

    func testFxWhen() {
        XCTAssertEqual(FxMarks.when(old: "", had: [], now: t0), t0)
        XCTAssertEqual(FxMarks.when(old: "old", had: [], now: t0), 1); XCTAssertEqual(FxMarks.when(old: "2019", had: [], now: t0), 2019)
        XCTAssertEqual(FxMarks.when(old: "old", had: [1], now: t0), t0)
        var m = FxMarks(); m.add("k", t0, now: t0)
        m.move(["k"], from: t0, to: 2019, now: t0 + 1)
        XCTAssertEqual(m.times(["k"]), [2019])
    }

    func testFxCountsAWorkOnce() {
        let w = work("A", ["w": 1, "wo": "old", "is": "s1", "ip": "p1", "r": 5, "tg": ["Beach"]]), other = work("B", ["w": 1, "wd": "2026-05-01", "tg": ["Beach"]])
        let ws = groupWorks([person("a", [w, other]), person("b", [w])])
        var m = FxMarks()
        m.add("is:s1", 1, now: t0); m.add("ip:p1", t0, now: t0)   // انكتبت بمفتاح ثاني قبل ما ينربط
        m.add(wKeyOf(other), t0 - 40 * day, now: t0); m.add("gone", t0, now: t0)
        let rows = fxRows(ws, m), s = fxStats(rows, seen: ws.filter(\.seen).count, now: now, calendar: utc)
        XCTAssertEqual(rows.count, 2); XCTAssertEqual(rows.first { $0.g.t == "A" }?.times, [1, t0])
        XCTAssertEqual(s.total, 3); XCTAssertEqual(s.works, 2); XCTAssertEqual(s.month, 1); XCTAssertEqual(s.share, 1); XCTAssertEqual(s.months.map(\.count).reduce(0, +), 2)
        XCTAssertEqual(s.performers.map(\.count), [3, 2]); XCTAssertEqual(s.tags.first?.count, 3); XCTAssertEqual(s.studios.first?.count, 3)
        XCTAssertEqual(fxSorted(rows, .most).map(\.g.t), ["A", "B"]); XCTAssertEqual(fxSorted(rows, .best).map(\.g.t), ["A", "B"])
        XCTAssertEqual(ws.filter { $0.wd.hasPrefix("2026-05") }.count, 1)   // العلامة ما تسوي يوم مشاهدة
    }

    func testFxKeyBeforeTheWorkWasLinked() {
        let before = groupWorks([person("a", [work("A")])])[0]
        var m = FxMarks(); m.add(before.key, t0, now: t0)
        let ws = groupWorks([person("a", [work("A", ["is": "s9"])])])
        XCTAssertEqual(ws[0].key, "is:s9"); XCTAssertEqual(fxRows(ws, m).first?.times, [t0]); XCTAssertEqual(m.times(fxKeys(ws[0])), [t0])
        XCTAssertEqual(m.copy(["w:is:s9", before.key], to: "is:s9", now: t0), [t0])
        XCTAssertEqual(m.times(fxKeys(ws[0])), [t0])
    }

    func testFxStaysOutOfRecordsAndHistoryButInTheBackup() {
        XCTAssertTrue(Backup.kvKeys.contains("fx"))
        var a = FxMarks(), b = FxMarks(); a.add("k", t0, now: t0); b.add("k", t0 + day, now: t0 + day)
        let out = Backup.mergeKV(["fx": a.json], ["fx": b.json])
        XCTAssertEqual(FxMarks(out["fx"]).times(["k"]), [t0, t0 + day])
        XCTAssertNil(History.workState.first { $0.key == "fx" })
        // نسخة قديمة بدونها: ما تمسح شي
        XCTAssertTrue(Backup.mergeKV(["fx": a.json], [:]).isEmpty)
    }
}
