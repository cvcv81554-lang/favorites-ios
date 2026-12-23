import XCTest
@testable import FavCore

/// مزامنة v3، تغيّرات المصادر، المكرر، الإحصائيات، «عمرها وقت العمل»، وإشارة المواقع في الذوق.
final class PhoneNextTests: XCTestCase {
    private func p(_ id: String, _ o: JSONObject = [:]) -> Performer { Performer(["id": .string(id), "name": .string("Name \(id)"), "birth": "1995-05-05"].merging(o) { _, b in b }) }

    // MARK: التلفزيون

    func testTVBackupKeepsOnlyKnownNamesAndTravelsInBackups() throws {
        let b = TVBackup(json: ["updated": 50, "data": ["rows": "[1]", "vpn": "secret", "pin": "1234"]])
        XCTAssertEqual(b?.data, ["rows": "[1]"])
        XCTAssertNil(TVBackup(json: ["updated": 50, "data": ["vpn": "secret"]])); XCTAssertNil(TVBackup(json: nil))
        var all = TVBackups(json: nil)
        XCTAssertTrue(all.keep("tv1", b!)); XCTAssertFalse(all.keep("tv1", b!)); XCTAssertEqual(all.have("tv1"), 50); XCTAssertEqual(all.have("new"), 0); XCTAssertEqual(all.copy(for: "new")?.updated, 50); XCTAssertNil(TVBackups(json: nil).copy(for: "new"))
        XCTAssertEqual(all.newest, b)

        func store() throws -> Store { try Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent("tvb-\(UUID().uuidString)")) }
        let s = try store(); try s.save([p("a")]); try s.setTVBackups(all)
        let text = try Backup.export(s.loadAll(), lists: [], wlists: [], prefs: [:], kv: s.backupKV()) { $0 }
        XCTAssertFalse(text.contains("secret"))
        let t = try store()
        _ = try t.apply(Backup.plan(Backup.parse(text), current: [:]))
        XCTAssertEqual(t.tvBackups, all); XCTAssertNil(t.kv("tv_backup"))
    }

    func testSmartListsForTVAreAdultsOnly() {
        let a = p("a", ["rating": 5, "lists": ["L"]]), b = p("b", ["rating": 3, "lists": ["L"]]), kid = p("k", ["birth": "2012-01-01", "rating": 5, "lists": ["L"]])
        var g = WorkGroup(key: "w1"); g.ls = ["W"]; g.who = [a]
        var h = WorkGroup(key: "w2"); h.ls = ["W"]; h.who = [a, kid]
        let l = tvSmartLists(performers: [a, b, kid], works: [g, h], feats: [:], smart: [("Top", "تقييمها 4 فما فوق"), ("Empty", "")],
                             lists: [["id": "L", "name": "Mine"], ["id": "Z", "name": "Nobody"]], wlists: [["id": "W", "name": "Works"]])
        XCTAssertEqual(l.map(\.id), [smartListId(name: "Top", rule: "تقييمها 4 فما فوق"), "list:L", "wlist:W"])
        XCTAssertEqual(l.map(\.ids), [["a"], ["a", "b"], ["w1"]]); XCTAssertEqual(l.map(\.kind), ["performers", "performers", "works"])
    }

    func testRemoteCommandsMatchTheContract() {
        XCTAssertEqual(TVRemoteCommand.key(.okLong).json, ["cmd": "key", "key": "okLong"])
        XCTAssertEqual(TVRemoteCommand.seek(-4).json, ["cmd": "seek", "to": 0]); XCTAssertEqual(TVRemoteCommand.seek(.nan).json, ["cmd": "seek", "to": 0])
        XCTAssertEqual(TVRemoteCommand.blackout(true).json, ["cmd": "blackout", "on": true]); XCTAssertEqual(TVRemoteCommand.open(.watch).json, ["cmd": "open", "route": "watch"])
        XCTAssertEqual(TVRemoteCommand.text("ab\n\tج").json, ["cmd": "text", "text": "abج"])
        XCTAssertEqual(TVRemoteCommand.text(String(repeating: "x", count: 300)).json["text"]?.string?.count, 200)
    }

    func testSwipePadStepsOnTheStrongAxis() {
        var s = SwipePad(step: 40)
        XCTAssertEqual(s.move(dx: 30, dy: 5), [])
        XCTAssertEqual(s.move(dx: 45, dy: 5), [.right])
        XCTAssertEqual(s.move(dx: 60, dy: 8), [])
        XCTAssertEqual(s.move(dx: 125, dy: 10), [.right, .right])
        XCTAssertEqual(s.move(dx: 125, dy: -75), [.up, .up])
        s.reset(); XCTAssertEqual(s.move(dx: -41, dy: 0), [.left])
    }

    func testLivePositionMovesOnlyWhilePlaying() {
        let t = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(livePosition(pos: 10, len: 100, playing: true, receivedAt: t, now: t.addingTimeInterval(5)), 15)
        XCTAssertEqual(livePosition(pos: 10, len: 100, playing: false, receivedAt: t, now: t.addingTimeInterval(5)), 10)
        XCTAssertEqual(livePosition(pos: 98, len: 100, playing: true, receivedAt: t, now: t.addingTimeInterval(50)), 100)
    }

    // MARK: تغيّرات المصادر

    func testPerformerDiffsAcceptAndIgnore() {
        let a = p("a", ["country": "US", "height": 170, "aliases": "Anna"])
        let shown: JSONObject = ["hair_color": "BLONDE", "eye_color": "BLUE"]
        let src: [(name: String, facts: JSONObject)] = [
            ("StashDB", ["birth_date": "1995-05-06", "country": "CZ", "height": 171, "hair_color": "BLONDE", "name": "Ana Newname"]),
            ("IAFD", ["birth_date": "1995", "country": "cz", "hair_color": "BRUNETTE", "ethnicity": "LATIN"]),
            ("Wikidata", ["birth_date": "2015-01-01", "country": "FR"])]
        let d = performerDiffs(a, shown: shown, sources: src)
        XCTAssertEqual(Set(d.map(\.field)), ["birth", "country", "hair_color", "name"], "الطول فرق سنتي، والعرق فاضي عندك، والقاصر ما نأخذ منه")
        XCTAssertEqual(d.first { $0.field == "country" }?.sources, ["StashDB", "IAFD"])
        XCTAssertFalse(d.contains { $0.theirs == "FR" })
        XCTAssertEqual(FieldDiff(json: d[0].json), d[0])
        let left = performerDiffs(a, shown: shown, sources: src, ignored: [d.first { $0.field == "country" }!.id])
        XCTAssertFalse(left.contains { $0.field == "country" })

        let named = acceptDiff(d.first { $0.field == "name" }!, on: a)
        XCTAssertEqual(named?.name, "Ana Newname"); XCTAssertEqual(named?.aliases, "Anna, Name a")
        let hair = acceptDiff(d.first { $0.field == "hair_color" }!, on: a)!
        XCTAssertEqual(applyOwn(shown, hair)?["hair_color"], "BRUNETTE")
        XCTAssertFalse(performerDiffs(hair, shown: applyOwn(shown, hair)!, sources: [src[1]]).contains { $0.field == "hair_color" })
        XCTAssertNil(acceptDiff(FieldDiff(pid: "a", field: "birth", mine: "1995-05-05", theirs: "2014-01-01", sources: ["X"]), on: a), "بوابة +18")
        XCTAssertTrue(performerDiffs(p("k", ["birth": "2013-01-01"]), shown: [:], sources: src).isEmpty)
    }

    func testWorkDiffs() {
        let a = p("a", ["works": [["t": "Blue Night", "s": "Studio X", "d": "2020-01-01", "du": 30, "is": "1"], ["t": "Other", "ip": "5", "du": 30]]])
        let d = workDiffs(a, incoming: [["t": "blue night!", "s": "StudioX Network", "d": "2020-01-03", "du": 32, "is": "1"], ["t": "Renamed", "ip": "5", "du": 55], ["t": "New", "is": "9"]])
        XCTAssertEqual(d.map(\.field), ["t", "du"]); XCTAssertEqual(d[0].work, "ip:5"); XCTAssertEqual(d[0].sources, ["ThePornDB"])
        var w = a.works[1]; acceptWorkDiff(d[0], &w)
        XCTAssertEqual(w["t"], "Renamed")
        XCTAssertEqual(liveWorkDiffs(d, works: { $0 == "ip:5" ? w : nil }, ignored: []).map(\.field), ["du"], "المقبول يختفي")
        XCTAssertEqual(mergeWorkDiffs(d, d).count, 2)
    }

    // MARK: المكرر

    func testRepeatedPerformers() {
        let works: [JSONValue] = (0..<4).map { ["t": .string("W\($0)"), "is": .string("\($0)")] }
        let a = p("a", ["name": "Mia Lane", "works": .array(works)]), b = p("b", ["name": "Maria L", "works": .array(works)])
        let c = p("c", ["name": "Mia Lame"]), d = p("d", ["name": "Mia Lane", "birth": "1990-01-01"]), e = p("e", ["name": "Zoe Hart"])
        let r = repeatedPerformers([a, b, c, d, e], works: groupWorks([a, b, c, d, e]))
        XCTAssertEqual(Set(r.map(\.id)), ["a|b", "a|c"], "ميلاد مختلف = شخص ثاني، ونفس الميلاد وحده ما يكفي")
        XCTAssertTrue(repeatedPerformers([a, b], works: groupWorks([a, b]), notSame: ["a|b"]).isEmpty)
        let f = repeatedPerformers([c, e], works: [], faces: ["c": [1, 0], "e": [0.9, 0.43]])
        XCTAssertEqual(f.map(\.id), ["c|e"], "نفس الميلاد والوجه")
    }

    func testRepeatedWorksAndMerge() {
        let one: JSONObject = ["t": "Summer in Rome", "s": "Studio X", "d": "2021-03-01", "du": 40, "is": "1", "r": 4]
        let two: JSONObject = ["t": "Summer In Rome - Director's Cut", "s": "Studio X", "d": "2021-03-02", "du": 41, "ip": "7", "w": 1, "wd": "2022-01-01", "q": 1]
        let part: JSONObject = ["t": "Summer in Rome 2", "s": "Studio X", "d": "2021-03-02", "du": 40, "ip": "8"]
        let clash: JSONObject = ["t": "Summer in Rome", "s": "Studio Y", "d": "2021-03-02", "du": 40, "is": "2"]
        let a = p("a", ["works": .array([one, two, part, clash].map { .object($0) })]), b = p("b", ["works": [.object(two)]])
        let lib = [a, b], gs = groupWorks(lib), by = Dictionary(uniqueKeysWithValues: lib.map { ($0.id, $0) })
        let r = repeatedWorks(gs, library: lib)
        XCTAssertEqual(r.map(\.id), [repeatKey("is:1", "ip:7")])
        let x = gs.first { $0.key == "is:1" }!, y = gs.first { $0.key == "ip:7" }!
        let out = mergeWorkGroups(x, y, in: by)!
        let merged = groupWorks(out)
        XCTAssertEqual(merged.count, 3)
        let m = merged.first { $0.key == "is:1" }!
        XCTAssertEqual(m.who.map(\.id).sorted(), ["a", "b"]); XCTAssertTrue(m.seen); XCTAssertFalse(m.q); XCTAssertEqual(m.r, 4)
        XCTAssertNil(mergeWorkGroups(x, gs.first { $0.key == "is:2" }!, in: by), "رقمين مختلفين في StashDB")
    }

    func testEditDistance() {
        XCTAssertEqual(editDistance("kitten", "sitting", max: 5), 3); XCTAssertEqual(editDistance("ab", "ba", max: 2), 1)
        XCTAssertEqual(editDistance("", "ab", max: 5), 2); XCTAssertEqual(editDistance("abcdef", "uvwxyz", max: 2), 3)
    }

    // MARK: الإحصائيات والعمر

    func testListStats() {
        let a = p("a", ["rating": 4.5, "country": "US", "works": [["t": "A", "s": "X", "d": "2020-01-01", "is": "1", "w": 1, "r": 5, "du": 30], ["t": "B", "s": "x", "d": "2021-01-01", "is": "2"]]])
        let b = p("b", ["rating": 0, "works": [["t": "A", "s": "X", "d": "2020-01-01", "is": "1", "w": 1, "r": 5, "du": 30]]]), kid = p("k", ["birth": "2012-02-02"])
        let gs = groupWorks([a, b])
        let s = listStats([a, b, kid], works: gs)
        XCTAssertEqual(s.count, 2); XCTAssertEqual(s.rated, 1); XCTAssertEqual(s.average, 4.5); XCTAssertEqual(s.works, 2); XCTAssertEqual(s.seen, 1); XCTAssertEqual(s.unseen, 1)
        XCTAssertEqual(s.studios, [ListStats.Row("X", 2)]); XCTAssertEqual(s.years.map(\.label), ["2021", "2020"]); XCTAssertEqual(s.bestWorks.map(\.key), ["is:1"])
        let w = listStats(works: gs)
        XCTAssertEqual(w.count, 2); XCTAssertEqual(w.average, 5); XCTAssertEqual(w.ages.reduce(0) { $0 + $1.n }, 3); XCTAssertEqual(w.minutes, 30)
    }

    func testAgeThenNeedsExactDatesAndAdults() {
        XCTAssertTrue(AgeThen.to25.fits(birth: "1995-05-05", workDate: "2018-05-05")); XCTAssertFalse(AgeThen.to21.fits(birth: "1995-05-05", workDate: "2018-05-05"))
        for (b, d) in [("1995", "2018-05-05"), ("1995-05-05", "2018"), ("1995-05-05", "2018-05"), ("1995-13-05", "2018-05-05"), ("", "")] { XCTAssertFalse(AgeThen.to25.fits(birth: b, workDate: d)) }
        XCTAssertNil(exactAgeAtWork(birth: "2000-01-02", workDate: "2018-01-01"), "17 ما تطلع")
        var g = WorkGroup(key: "1"); g.d = "2018-01-01"; g.who = [p("a"), p("b", ["birth": "2000-06-01"])]
        XCTAssertFalse(AgeThen.to25.fits(g), "وحدة منهن كانت 17"); XCTAssertTrue(AgeThen.any.fits(g))
        g.who = [p("a"), p("c", ["birth": "1980-01-01"])]
        XCTAssertTrue(AgeThen.to25.fits(g)); XCTAssertTrue(AgeThen.over35.fits(g)); XCTAssertFalse(AgeThen.over35.fits(g, performerId: "a"))
        var f = WorkFilter(); f.ageThen = .over35
        XCTAssertTrue(f.hasFacets); XCTAssertEqual(WorkBrowser([g]).run(f).items.count, 1)
        f.performerId = "a"; XCTAssertTrue(WorkBrowser([g]).run(f).items.isEmpty)
    }

    // MARK: الذوق

    func testPlayedIsBoundedAndNeverBeatsRatings() {
        let now = Date()
        let lots = (0..<500).map { _ in TastePlayed(who: ["low"], watched: 1800, dur: 1800, at: now.timeIntervalSince1970) }
        XCTAssertEqual(playedBonus(lots, now: now)["low"], 0.15)
        XCTAssertEqual(playedBonus([TastePlayed(who: ["x"], watched: 5, dur: 1800, at: now.timeIntervalSince1970)], now: now)["x"]!, -0.02, accuracy: 0.001)
        let low = p("low", ["rating": 1]), high = p("high", ["rating": 5])
        var i = TasteInputs(performers: [low, high, p("new")], works: [], feats: [:], now: now)
        let before = buildTasteModel(i)
        i.played = lots + [TastePlayed(who: ["new"], watched: 1800, dur: 1800, at: now.timeIntervalSince1970), TastePlayed(who: ["new"], watched: 1800, dur: 1800, at: now.timeIntervalSince1970)]
        let after = buildTasteModel(i)
        XCTAssertLessThan(after.signals["low"]!, 0, "تقييمه المنخفض يبقى منخفض")
        XCTAssertLessThanOrEqual(after.signals["low"]! - before.signals["low"]!, 0.0751)
        XCTAssertEqual(after.signals["high"], before.signals["high"]); XCTAssertGreaterThan(after.signals["new"] ?? 0, 0.05)
        XCTAssertEqual(TastePlayed.list([["page": "https://x.example/1", "watched": 60, "dur": 120, "who": ["a"], "at": 5000], ["watched": 9]]), [TastePlayed(who: ["a"], watched: 60, dur: 120, at: 5)])
    }
}
