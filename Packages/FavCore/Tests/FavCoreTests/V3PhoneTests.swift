import XCTest
@testable import FavCore

/// لحظاتي، كم مرة، ذكّرني، القصة، شكلها، الخريطة، الغلاف، والروابط. أسماء مخترعة.
final class V3PhoneTests: XCTestCase {
    private let hour: Int64 = 3_600_000
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    private func ms(_ s: String) -> Int64 { Int64(at(s).timeIntervalSince1970 * 1000) }

    private func person(_ id: String, _ name: String, birth: String = "1995-03-10", fav: Bool = false, rating: Double = 0, works: [JSONObject] = [], extra: JSONObject = [:]) -> Performer {
        var o: JSONObject = ["id": .string(id), "name": .string(name), "birth": .string(birth), "works": .array(works.map { .object($0) })]
        if fav { o["fav"] = true }
        if rating > 0 { o["rating"] = .double(rating) }
        for (k, v) in extra { o[k] = v }
        return Performer(o)
    }
    private func work(_ id: String, _ title: String, _ date: String, seen: String? = nil, studio: String = "Blue Lamp", r: Int = 0, cover: String = "") -> JSONObject {
        var w: JSONObject = ["is": .string(id), "t": .string(title), "d": .string(date), "s": .string(studio), "du": 30]
        if let seen { w["w"] = 1; w["wd"] = .string(seen) }
        if r > 0 { w["r"] = .int(Int64(r)) }
        if !cover.isEmpty { w["p"] = .string(cover) }
        return w
    }

    // MARK: لحظات

    func testMomentsReadTheOldStoreAndKeepItReadable() {
        let old: JSONValue = ["a": ["i": ["key": "a", "title": "T"], "m": [12, 90.0]]]
        var m = Moments(store: old)
        XCTAssertEqual(m.seconds("a"), [12, 90])
        XCTAssertEqual(m.entries["a"]?.marks[12]?.ts, 1)
        XCTAssertFalse(m.add("a", item: ["key": "a"], at: 13.4, now: 50))   // جنب لحظة محفوظة
        XCTAssertTrue(m.add("a", item: ["key": "a"], at: 40.2, now: 50))
        XCTAssertTrue(m.remove("a", at: 90, now: 60))
        XCTAssertEqual(m.store["a"]?["m"], [12.0, 40.0])                    // النسخ القديمة تقرا هذي
        XCTAssertEqual(Moments(store: m.store), m)
        XCTAssertEqual(m.store["a"]?["i"]?["title"], "T")
    }
    func testMomentsMergeNewestWinsTiesStay() {
        var a = Moments(), b = Moments()
        a.add("site:https://x.test/1", item: ["key": "k"], at: 10, now: 100)
        b = Moments(wire: a.wire)
        XCTAssertEqual(a, b)
        b.remove("site:https://x.test/1", at: 10, now: 200)
        XCTAssertTrue(a.merge(b)); XCTAssertEqual(a.seconds("site:https://x.test/1"), [])
        XCTAssertFalse(a.merge(b))
        let off = Moments(wire: ["k": ["i": ["key": "k"], "m": ["5": ["on": false, "ts": 7]]]])
        var on = Moments(wire: ["k": ["i": ["key": "k"], "m": ["5": ["on": true, "ts": 7, "t": "حلوة"]]]])
        on.merge(off)
        XCTAssertEqual(on.seconds("k"), [5]); XCTAssertEqual(on.label("k", 5), "حلوة")
        XCTAssertEqual(Moments(wire: ["k": ["m": ["5": ["on": true]]], "": ["i": [:], "m": ["1": [:]]], "z": ["i": ["key": "z"], "m": ["-4": [:], "x": [:]]]]).entries.count, 0)
    }
    func testMomentsCaps() {
        var m = Moments()
        for i in 0..<70 { m.add("k", item: ["key": "k"], at: Double(i * 10), now: Int64(i + 1)) }
        XCTAssertEqual(m.seconds("k").count, 60); XCTAssertEqual(m.seconds("k").first, 100)
        for i in 0..<405 { m.add("i\(i)", item: ["key": "i"], at: 5, now: Int64(1000 + i)) }
        XCTAssertEqual(m.entries.count, 400); XCTAssertNil(m.entries["k"])
    }

    // MARK: كم مرة

    func testPlaysSixHoursIsOnePlay() {
        var p = Plays()
        XCTAssertTrue(p.add("w", at: 10 * hour)); XCTAssertFalse(p.add("w", at: 15 * hour)); XCTAssertTrue(p.add("w", at: 16 * hour))
        var q = Plays(wire: ["w": [.int(13 * hour), .int(40 * hour)]]), r = p
        r.merge(q); q.merge(p)
        XCTAssertEqual(r.times, q.times)                                   // نفس النتيجة على الجهازين
        XCTAssertEqual(r.times["w"], [10 * hour, 16 * hour, 40 * hour])
        XCTAssertFalse(r.merge(q))
        XCTAssertEqual(Plays(store: r.store), r)
    }
    func testAWrongPlayStaysAway() {
        var p = Plays(); p.add("w", at: 10 * hour); p.add("w", at: 50 * hour)
        let tv = Plays(wire: p.wire)
        XCTAssertTrue(p.remove("w", at: 50 * hour))
        p.merge(tv)
        XCTAssertEqual(p.times["w"], [10 * hour])
        p.restore("w", at: 50 * hour)
        XCTAssertEqual(p.times["w"], [10 * hour, 50 * hour]); XCTAssertEqual(p.wrong, [:])
        p.remove("w", at: 50 * hour)
        XCTAssertTrue(p.add("w", at: 51 * hour))                           // شافه من جديد فعلًا
        XCTAssertEqual(p.times["w"], [10 * hour, 51 * hour])
    }
    func testPlaysKeepTheNewestFifty() {
        let l = (1...80).map { JSONValue.int(Int64($0) * 7 * hour) }
        let p = Plays(wire: ["w": .array(l)])
        XCTAssertEqual(p.times["w"]?.count, 50); XCTAssertEqual(p.times["w"]?.last, 560 * hour)
    }
    func testMeterCountsOnlyRealWatching() {
        func run(_ from: Double, _ to: Double, _ len: Double = 1000, jump: Double? = nil) -> Int {
            var m = PlayMeter(), n = 0
            for s in stride(from: from, through: to, by: 10) { if m.tick(pos: s, len: len) { n += 1 } }
            if let jump { for s in stride(from: jump, through: jump + 20, by: 10) where m.tick(pos: s, len: len) { n += 1 } }
            return n
        }
        XCTAssertEqual(run(0, 1000), 1)
        XCTAssertEqual(run(0, 500), 0)
        XCTAssertEqual(run(700, 1000), 0)              // كمّل اللي انحسب المرة اللي قبل
        XCTAssertEqual(run(550, 1000), 1)
        XCTAssertEqual(run(0, 30, jump: 900), 0)       // نط لآخره
        XCTAssertEqual(run(0, 40, 50), 0)              // مقطع قصير
    }
    func testPlayHistoryJoinsTheSeenDay() {
        let day = ms("2026-05-03T18:00:00Z")
        XCTAssertEqual(PlayHistory([day], seen: true, day: "2026-05-03", calendar: utc).count, 1)
        let two = PlayHistory([day], seen: true, day: "2026-01-02", calendar: utc)
        XCTAssertEqual(two.times.map(\.day), ["2026-05-03", "2026-01-02"]); XCTAssertEqual(two.times.last?.at, 0)
        XCTAssertEqual(PlayHistory([], seen: true, day: "", calendar: utc).label, "شفته مرة")
        XCTAssertEqual(PlayHistory([], seen: false, day: "", calendar: utc).count, 0)
    }
    func testMostRepeatedJoinsEveryKeyOfAWork() {
        var a = work("s1", "Slow Rain", "2024-02-01", seen: "2026-01-05"); a["ip"] = "t9"
        let p = person("p1", "Lina Vale", works: [a, work("s2", "Cold Tea", "2024-03-01")])
        let ws = groupWorks([p])
        var plays = Plays()
        plays.add("is:s1", at: ms("2026-02-01T10:00:00Z")); plays.add("ip:t9", at: ms("2026-03-01T10:00:00Z")); plays.add("w:is:s1", at: ms("2025-03-01T10:00:00Z"))
        plays.add("site:https://x.test/v", at: ms("2026-03-01T10:00:00Z")); plays.add("site:https://x.test/v", at: ms("2026-03-09T10:00:00Z"))
        let l = mostRepeated(ws, plays, calendar: utc)
        XCTAssertEqual(l.map(\.history.count), [4, 2])
        guard case .work(let g)? = l.first?.kind else { return XCTFail("work first") }
        XCTAssertEqual(g.t, "Slow Rain")
        XCTAssertEqual(mostRepeated(ws, plays, year: 2026, calendar: utc).first?.history.count, 3)
    }

    // MARK: ذكّرني

    func testPresetsAreAlwaysAhead() {
        let wed = at("2026-12-23T15:00:00Z")   // الأربعاء
        XCTAssertEqual(ReminderPreset.tonight.date(now: wed, calendar: utc), at("2026-12-23T21:00:00Z"))
        XCTAssertEqual(ReminderPreset.tomorrow.date(now: wed, calendar: utc), at("2026-12-24T20:00:00Z"))
        XCTAssertEqual(ReminderPreset.weekend.date(now: wed, calendar: utc), at("2026-12-25T20:00:00Z"))
        XCTAssertEqual(ReminderPreset.weekend.date(now: at("2026-12-25T21:00:00Z"), calendar: utc), at("2026-12-26T20:00:00Z"))
        XCTAssertEqual(ReminderPreset.weekend.date(now: at("2026-12-26T21:00:00Z"), calendar: utc), at("2027-01-01T20:00:00Z"))
        let late = at("2026-12-23T22:30:00Z")
        XCTAssertEqual(ReminderPreset.tonight.date(now: late, calendar: utc), late.addingTimeInterval(3600))
    }
    func testQuietHoursMoveOnlyThePresets() {
        var cfg = AlertSettings(); cfg.quietFrom = 0; cfg.quietTo = 9
        let t = ms("2026-12-24T01:00:00Z")
        XCTAssertEqual(Reminder(target: "w:a", title: "", at: t, exact: true).fires(cfg, calendar: utc), at("2026-12-24T01:00:00Z"))
        XCTAssertEqual(Reminder(target: "w:a", title: "", at: t, exact: false).fires(cfg, calendar: utc), at("2026-12-24T09:00:00Z"))
    }
    func testReminderBook() {
        var b = Reminders(json: nil)
        b.add(Reminder(id: "1", target: "w:a", title: "A", at: 5000, exact: true)); b.add(Reminder(id: "2", target: "w:a", title: "A", at: 5100, exact: true))
        XCTAssertEqual(b.all.map(\.id), ["2"])
        b.add(Reminder(id: "3", target: "p:x", title: "X", at: 1000, exact: false))
        XCTAssertEqual(Reminders(json: b.json), b)
        XCTAssertEqual(b.coming(now: 2000).map(\.id), ["2"]); XCTAssertEqual(b.past(now: 2000).map(\.id), ["3"])
        b.purge(now: 1000 + 8 * 86_400_000); XCTAssertTrue(b.all.isEmpty)
        XCTAssertNil(Reminder(id: "9", json: ["to": "https://x.test", "at": 5]))
        for i in 0..<110 { b.add(Reminder(target: "w:\(i)", title: "", at: Int64(i + 1) * 100_000, exact: true)) }
        XCTAssertEqual(b.all.count, Reminders.max)
    }

    // MARK: النسخ الاحتياطية

    func testBackupMergesTheNewStores() {
        var here = Plays(); here.add("w", at: 10 * hour)
        var file = Plays(); file.add("w", at: 30 * hour)
        var m = Moments(); m.add("k", item: ["key": "k", "poster": "https://a.test/key.jpg"], at: 10, now: 100)
        var gone = Moments(store: m.store); gone.remove("k", at: 10, now: 200); gone.add("k", item: [:], at: 50, now: 200)
        let out = Backup.mergeKV(["plays": here.store, "watch_moments": m.store], ["plays": file.store, "watch_moments": gone.store, "reminders": ["1": ["to": "w:a", "at": 5]]])
        XCTAssertEqual(Plays(store: out["plays"]).times["w"], [10 * hour, 30 * hour])
        XCTAssertEqual(Moments(store: out["watch_moments"]).seconds("k"), [50])
        XCTAssertEqual(Moments(store: out["watch_moments"]).entries["k"]?.item["poster"], "https://a.test/key.jpg")
        XCTAssertNotNil(out["reminders"])
        XCTAssertEqual(Backup.exportable("watch_moments", m.store)["k"]?["i"]?["poster"], "")
    }

    // MARK: القصة

    func testYearExtras() {
        let a = person("a", "Lina Vale", fav: true, rating: 4.5, works: [work("1", "One", "2024-01-01", seen: "2026-02-01", r: 5), work("2", "Two", "2024-01-02", seen: "2026-02-02"), work("3", "Three", "2024-01-03", seen: "2026-02-03", studio: "Green Door")])
        let b = person("b", "Mara Stone", rating: 3, works: [work("4", "Four", "2023-01-01", seen: "2025-05-05"), work("5", "Five", "2023-01-02", seen: "2026-02-03")])
        let ws = groupWorks([a, b])
        let y = yearExtras(ws, plays: Plays(), year: 2026)
        XCTAssertEqual(y.performers.map(\.p.id), ["a", "b"]); XCTAssertEqual(y.performers.first?.count, 3)
        XCTAssertEqual(y.studio?.name, "Blue Lamp"); XCTAssertEqual(y.studio?.count, 3)
        XCTAssertEqual(y.discovery?.p.id, "a")                              // b شافها من السنة اللي قبل
        XCTAssertEqual(y.streak, 3); XCTAssertEqual(y.activeDays, 3); XCTAssertEqual(y.bestDay, "2026-02-03"); XCTAssertEqual(y.bestDayCount, 2)
        XCTAssertTrue(y.badges.contains { $0.icon == "flame.fill" })
        XCTAssertEqual(storyYears(ws), [2026, 2025])
        XCTAssertTrue(yearExtras(ws, plays: Plays(), year: 2020).performers.isEmpty)
    }
    func testStorySeason() {
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { Calendar(identifier: .gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
        XCTAssertNil(storySeason(day(2026, 12, 19))); XCTAssertEqual(storySeason(day(2026, 12, 20)), 2026)
        XCTAssertEqual(storySeason(day(2027, 1, 15)), 2026); XCTAssertNil(storySeason(day(2027, 1, 16)))
    }

    // MARK: شكلها عبر السنين

    func testLooksTakeOnlySureAdultDates() {
        let p = person("a", "Lina Vale", birth: "2000-06-15", works: [
            work("1", "Early", "2018-07-01", cover: "https://i.test/1.jpg"), work("2", "Later", "2021-07-01", cover: "https://i.test/2.jpg"), work("3", "Year only", "2022", cover: "https://i.test/3.jpg")])
        var m = MediaItem(id: "s:1", url: "https://i.test/a.jpg", source: "stash"); m.date = "2020-01-01"
        var vague = MediaItem(id: "s:2", url: "https://i.test/b.jpg", source: "stash"); vague.date = "2020"
        var young = MediaItem(id: "s:3", url: "https://i.test/c.jpg", source: "stash"); young.date = "2018-01-01"
        let l = lookYears(p, works: groupWorks([p]), media: [m, vague, young])
        XCTAssertEqual(l.map(\.year), [2020, 2021])                         // 2018: يمكن انصوّر قبل ما تكمل 18
        XCTAssertEqual(l.first?.shots.first?.age, 19); XCTAssertEqual(l.last?.ages, "21")
        XCTAssertTrue(lookYears(person("b", "No Date", birth: "1999"), works: [], media: [m]).isEmpty)
    }

    // MARK: الخريطة

    func testStarMapIsStableAndCapped() {
        // كل وحدة لها ثلاث أعمال مع اللي قبلها وثلاث مع اللي بعدها
        var people: [Performer] = []
        for i in 0..<30 {
            var works: [JSONObject] = []
            for j in [i, (i + 1) % 30] { for k in 0..<3 { works.append(work("s\(j)-\(k)", "W \(j)-\(k)", "2024-01-01")) } }
            people.append(person("p\(i)", "Star \(i)", fav: i < 3, works: works))
        }
        let pairs = pairings(groupWorks(people))
        let a = StarMap(pairs, cap: 12).laidOut()!, b = StarMap(pairs.reversed(), cap: 12).laidOut()!
        XCTAssertEqual(a.nodes.count, 12); XCTAssertTrue(a.nodes.contains { $0.id == "p0" })
        XCTAssertEqual(a.nodes.map(\.id), b.nodes.map(\.id)); XCTAssertEqual(a.nodes.map(\.x), b.nodes.map(\.x))
        XCTAssertEqual(a.hidden, 30 - a.edges.count)
        for n in a.nodes { XCTAssertTrue((-0.001...1.001).contains(n.x) && (-0.001...1.001).contains(n.y), n.id) }
        for i in a.nodes.indices {
            for j in a.nodes.indices where i < j {
                let dx: Double = a.nodes[i].x - a.nodes[j].x, dy: Double = a.nodes[i].y - a.nodes[j].y
                XCTAssertGreaterThan((dx * dx + dy * dy).squareRoot(), 0.08)
            }
        }
        let one = StarMap(pairs, focus: "p5")
        XCTAssertEqual(Set(one.nodes.map(\.id)), ["p4", "p5", "p6"])
        let five = one.nodes.firstIndex { $0.id == "p5" } ?? 0
        XCTAssertEqual(one.neighbours(five).count, 2)
        XCTAssertTrue(StarMap(pairs, min: 9).nodes.isEmpty)
        XCTAssertNil(StarMap(pairs).laidOut(cancelled: { true }))
    }

    // MARK: الغلاف

    private func facts(_ sharp: Double, faces: Int = 1, q: Double = 0.7, size: Int = 1200, look: Double? = nil, dh: String = "f0f0f0f0f0f0f0f0") -> CoverFacts {
        var f = CoverFacts(); f.sharp = sharp; f.faces = faces; f.people = faces; f.faceQ = q; f.faceSize = 0.3; f.w = size * 2 / 3; f.h = size; f.look = look; f.dh = dh; f.dhm = ""
        return f
    }
    func testBetterCover() {
        let f = ["now": facts(90, faces: 0), "good": facts(600, dh: "0f0f0f0f0f0f0f0f"), "group": facts(600, faces: 3, dh: "00ff00ff00ff00ff"), "small": facts(600, size: 400, dh: "ff00ff00ff00ff00")]
        XCTAssertEqual(CoverPick.better(current: "now", f, candidates: ["good", "group", "small", "missing"])?.ref, "good")
        XCTAssertNil(CoverPick.better(current: "good", f, candidates: ["now", "group"]))
        XCTAssertNil(CoverPick.better(current: "missing", f, candidates: ["good"]))
        XCTAssertGreaterThan(facts(600, look: 0.8).score, facts(600, look: -0.5).score)
        var shot = facts(600); shot.utility = true; XCTAssertEqual(shot.score, 0)
    }
    func testWeakPhotosKeepTheClearerCopyAndTheCover() {
        let f = ["cover": facts(40), "a": facts(300, dh: "0f0f0f0f0f0f0f0f"), "a2": facts(500, dh: "0f0f0f0f0f0f0f0e"), "b": facts(30, dh: "00ff00ff00ff00ff"), "c": facts(300, size: 300, dh: "3333cccc3333cccc")]
        let w = Dictionary(uniqueKeysWithValues: CoverPick.weak(["cover", "a", "a2", "b", "c", "new"], cover: "cover", f).map { ($0.ref, $0.why) })
        XCTAssertEqual(w, ["a": .double, "b": .blurry, "c": .tiny])
    }
    func testNewCoverOrderNeverDropsHisPhotos() {
        let many = (0..<35).map { "https://i.test/\($0).jpg" }
        let p = person("a", "Lina Vale", extra: ["photos": .array(many.map { .string($0) })])
        let auto = CoverPick.set(p, many[34], by: "auto")
        XCTAssertEqual(auto.cover, many[34]); XCTAssertEqual(Set(auto.photos), Set(many))
        XCTAssertEqual(CoverPick.undo(auto)?.cover, many[0]); XCTAssertEqual(CoverPick.undo(auto)?.photos.count, 35)
    }
    func testUndoOfADeletedMomentKeepsItsName() {
        var m = Moments()
        m.add("k", item: ["key": "k"], at: 40, now: 1); m.rename("k", at: 40, "البداية", now: 2)
        let name = m.label("k", 40)
        m.remove("k", at: 40, now: 3)
        XCTAssertTrue(m.add("k", item: ["key": "k"], at: 40, label: name, now: 3))
        XCTAssertEqual(m.seconds("k"), [40]); XCTAssertEqual(m.label("k", 40), "البداية")
    }
    func testCoverHeChoseIsNeverTouched() {
        let p = person("a", "Lina Vale", extra: ["photos": ["https://i.test/1.jpg", "https://i.test/2.jpg"]])
        XCTAssertFalse(CoverPick.chosen(p)); XCTAssertTrue(CoverPick.chosen(p, history: ["a"]))
        XCTAssertTrue(CoverPick.chosen(person("b", "B", extra: ["photos": ["file:x.jpg"]])))
        let auto = CoverPick.set(p, "https://i.test/2.jpg", by: "auto")
        XCTAssertEqual(auto.cover, "https://i.test/2.jpg"); XCTAssertEqual(auto.photos.count, 2); XCTAssertFalse(CoverPick.chosen(auto))
        let back = CoverPick.undo(auto)
        XCTAssertEqual(back?.cover, "https://i.test/1.jpg"); XCTAssertTrue(CoverPick.chosen(back!)); XCTAssertNil(CoverPick.undo(back!))
    }

    // MARK: الروابط

    func testSharedLinks() {
        let id = "0a1b2c3d-1111-2222-3333-444455556666"
        XCTAssertEqual(SharedLink("https://stashdb.org/performers/\(id)?x=1"), .performer(source: "stash", id: id))
        XCTAssertEqual(SharedLink("شوف http://www.stashdb.org/scenes/\(id)#edits"), .scene(source: "stash", id: id))
        XCTAssertEqual(SharedLink("https://theporndb.net/performers/lina-vale"), .performer(source: "tpdb", id: "lina-vale"))
        XCTAssertEqual(SharedLink("https://www.eporner.com/video-AbC123/some-title/"), .video(site: "eporner", page: "https://www.eporner.com/video-AbC123/some-title/"))
        XCTAssertEqual(SharedLink("https://www.eporner.com/search/x/"), .site(id: "eporner"))
        XCTAssertEqual(SharedLink("https://www.pornhub.com/view_video.php?viewkey=abc1&utm_source=x"), .video(site: "pornhub", page: "https://www.pornhub.com/view_video.php?viewkey=abc1"))
        XCTAssertEqual(SharedLink("https://www.porntrex.com/video/123/a-title"), .video(site: "porntrex", page: "https://www.porntrex.com/video/123/a-title"))
        XCTAssertEqual(SharedLink("https://www.pornhat.com/video/some-long-title/"), .video(site: "pornhat", page: "https://www.pornhat.com/video/some-long-title/"))
        XCTAssertEqual(SharedLink("example-tube.com/watch"), .unknown(host: "example-tube.com", page: "https://example-tube.com/watch"))
        XCTAssertEqual(SharedLink("https://some-jav.com/x"), .refused)
        XCTAssertEqual(SharedLink("كلام بدون رابط"), .none); XCTAssertEqual(SharedLink("https://user:pw@x.test/"), .none); XCTAssertEqual(SharedLink("http://192.168.1.4/x"), .none)
    }
    func testPrivateAddressRoundTrip() {
        let a = "https://x.test/v?a=1&b=%D8%B9 ة"
        XCTAssertEqual(SharedLink.open(a).flatMap(SharedLink.incoming), a)
        XCTAssertNil(SharedLink.incoming(URL(string: "https://add/?u=x")!))
    }
    func testPageCard() {
        let c = PageCard(html: #"<head><title>Site &amp; more</title><meta content="//i.test/a.jpg" property="og:image"><meta property='og:title' content='Slow &amp; Rain'></head>"#)
        XCTAssertEqual(c, PageCard(html: #"<meta name="og:title" content="Slow &amp; Rain"/><meta name="og:image" content="https://i.test/a.jpg"/>"#))
        XCTAssertEqual(c.title, "Slow & Rain"); XCTAssertEqual(PageCard(html: "<title> Only\n this </title>").title, "Only this")
    }
    func testLockCommand() { XCTAssertEqual(TVRemoteCommand.lock.json, ["cmd": "lock"]) }
}
