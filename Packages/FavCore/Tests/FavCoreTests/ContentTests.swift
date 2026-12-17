import XCTest
@testable import FavCore

/// المحتوى الجديد: حالة المسيرة، الخط الزمني، أعمال فاتتك، المخرجون، الجديد، الاستوديو، الذوق، الأفلام.
final class ContentTests: XCTestCase {
    let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z")!

    func perf(_ id: String, fav: Bool = false, rating: Double = 0, birth: String = "1995-03-01", works: [[String: JSONValue]]) -> Performer {
        Performer(["id": .string(id), "name": .string("P\(id)"), "fav": .bool(fav), "rating": .double(rating), "birth": .string(birth),
                   "works": .array(works.map { .object($0) })])
    }
    func w(_ t: String, _ d: String, s: String = "StudioA", seen: Bool = false, r: Int = 0, tg: [String] = [], dr: String = "") -> [String: JSONValue] {
        var o: [String: JSONValue] = ["t": .string(t), "d": .string(d), "s": .string(s), "tg": .array(tg.map { .string($0) })]
        if seen { o["w"] = 1 }; if r > 0 { o["r"] = .int(Int64(r)) }; if !dr.isEmpty { o["dr"] = .string(dr) }
        return o
    }

    func testSiteIdentity() {
        let people = ["Demo One"]
        XCTAssertTrue(siteTitleMatches("Blue Sky", result: "Blue Sky - Demo One", people: people, cast: []))
        XCTAssertFalse(siteTitleMatches("Blue Sky", result: "Blue Sky - Demo One", people: people, cast: ["Demo Two"]))
        XCTAssertFalse(siteTitleMatches("Blue Sky", result: "Blue Skyline", people: people, cast: people))
        XCTAssertFalse(siteTitleMatches("Blue Sky", result: "Blue Sky", people: [], cast: []))
        XCTAssertFalse(siteTitleMatches("Blue Sky", result: "Blue Sky JAV", people: people, cast: people))
    }

    func testCareerStatus() {
        let active = perf("1", works: [w("a", "2026-10-01"), w("b", "2025-01-01")])
        XCTAssertEqual(careerStatus(active, now: now), .active)
        XCTAssertEqual(careerStatus(active, endYear: 2026, now: now).key, "active")
        XCTAssertEqual(careerStatus(active, activeFlag: "no", endYear: 0, now: now).key, "active")
        let recent = perf("recent", works: [w("a", "2026-10-01"), w("b", "2026-11-05")])
        XCTAssertEqual(careerStatus(recent, activeFlag: "no", endYear: 2024, now: now).key, "active")
        XCTAssertEqual(featuresOf(["career_start_year": 2021, "career_end_year": 0])["active"]?.str, "yes")
        XCTAssertEqual(careerStatus(active, activeFlag: "yes", endYear: 2025, now: now).key, "active")
        let quiet = perf("2", works: [w("a", "2025-06-01")])
        XCTAssertEqual(careerStatus(quiet, now: now).key, "quiet")
        let stopped = perf("3", works: [w("a", "2021-06-01"), w("b", "2020-01-01")])
        XCTAssertEqual(careerStatus(stopped, now: now).key, "stopped")
        XCTAssertEqual(careerStatus(quiet, activeFlag: "no", now: now).key, "stopped")
        let back = perf("4", works: [w("a", "2019-01-01"), w("b", "2020-02-01"), w("c", "2026-08-01"), w("d", "2026-11-01")])
        guard case .returned(let gap, _) = careerStatus(back, now: now) else { return XCTFail("expected returned") }
        XCTAssertGreaterThan(gap, 2000)
        XCTAssertEqual(careerStatus(perf("5", works: []), now: now), .unknown)
        // عمل واحد حديث بعد غياب طويل (إعادة نشر/تاريخ خاطئ) ⇒ ليست نشطة
        let rerelease = perf("6", works: [w("old", "2016-01-01"), w("old2", "2017-03-01"), w("Reupload", "2026-09-01")])
        XCTAssertEqual(careerStatus(rerelease, now: now).key, "stopped")
        XCTAssertEqual(careerStatus(rerelease, activeFlag: "yes", now: now).key, "returned")
        // نفس العنوان بتاريخين: يُحسب الأقدم
        let same = perf("7", works: [w("Scene X", "2017-01-01"), w("Scene X", "2026-10-01"), w("Other", "2016-06-01")])
        XCTAssertEqual(careerStatus(same, now: now).key, "stopped")
        // التجميعات لا تُحسب
        let comp = perf("8", works: [w("a", "2018-01-01"), w("Best of P8 Compilation", "2026-11-01")])
        XCTAssertEqual(careerStatus(comp, now: now).key, "stopped")
        // سنة نهاية المسيرة من المصدر
        XCTAssertEqual(careerStatus(quiet, endYear: 2025, now: now).key, "stopped")
    }

    func testTimeline() {
        var ws: [[String: JSONValue]] = []
        for i in 0..<12 { ws.append(w("w\(i)", String(format: "2022-%02d-10", i + 1), s: i < 6 ? "StudioA" : "StudioB")) }
        ws.append(w("future", "2027-02-01"))
        let p = perf("1", works: ws)
        let log: [JSONObject] = [["p": .string("1"), "at": .string("2022-05-01"), "kind": .string("look"), "txt": .string("شعر أحمر")]]
        let tl = performerTimeline(p, newsLog: log, now: now)
        XCTAssertEqual(tl.first?.kind, .first)
        XCTAssertTrue(tl.contains { $0.kind == .studio && $0.title.contains("StudioB") })
        XCTAssertTrue(tl.contains { $0.kind == .milestone && $0.title.contains("10") })
        XCTAssertTrue(tl.contains { $0.kind == .look })
        XCTAssertEqual(tl.last?.kind, .upcoming)
        XCTAssertEqual(tl.map(\.day), tl.map(\.day).sorted())
    }

    func testNumbers() {
        let p = perf("1", works: [w("a", "2024-01-01", seen: true, r: 4, tg: ["x", "y"]), w("b", "2025-01-01", tg: ["x"]), w("c", "2027-01-01")])
        let n = performerNumbers(p, now: now)
        XCTAssertEqual(n.total, 3); XCTAssertEqual(n.seen, 1); XCTAssertEqual(n.upcoming, 1)
        XCTAssertEqual(n.topTags.first?.0, "x")
    }

    func testMissedWorks() {
        let fav = perf("1", fav: true, rating: 5, works: [w("seen", "2026-01-01", seen: true, r: 5, tg: ["t1"]), w("missed", "2026-11-20", tg: ["t1"]), w("future", "2027-05-01")])
        let meh = perf("2", rating: 2, works: [w("meh", "2026-11-25")])
        let groups = groupWorks([fav, meh])
        let m = missedWorks(groups, now: now)
        XCTAssertEqual(m.map(\.g.t), ["missed"])
        XCTAssertFalse(m[0].why.isEmpty)
    }

    func testDirectorsAndStudio() {
        let p = perf("1", fav: true, works: [w("a", "2025-01-01", seen: true, r: 5, dr: "Dir One, Dir Two"), w("b", "2025-02-01", s: "StudioB", dr: "Dir One")])
        let groups = groupWorks([p])
        let ds = directorStats(groups)
        XCTAssertEqual(ds.first?.name, "Dir One"); XCTAssertEqual(ds.first?.works.count, 2)
        XCTAssertGreaterThan(ds.first!.affinity, 0)
        let st = studioStats("studioa", groups, now: now)
        XCTAssertEqual(st.works.count, 1); XCTAssertEqual(st.directors.count, 2)
    }

    func testFreshAndTaste() {
        let p = perf("1", fav: true, works: [w("new", "2026-12-05", s: "Fol"), w("old", "2026-01-01", seen: true, r: 5, tg: ["t"])])
        let groups = groupWorks([p])
        let f = freshInLibrary(groups, followedStudios: ["fol"], now: now)
        XCTAssertEqual(f.map(\.g.t), ["new"]); XCTAssertTrue(f[0].why.contains("استوديو"))
        let te = tasteExtras(groups)
        XCTAssertEqual(te.basis, 1); XCTAssertEqual(te.ageBuckets.first?.0, "27–30")
    }

    func testMovieParsingAndAdultGate() throws {
        let ok: JSONObject = try JSONValue.parse("""
        {"id":"m1","title":"Big Movie","date":"2025-04-01","site":{"name":"Studio"},"posters":{"large":"https://x/p.jpg"},
         "duration":7200,"performers":[{"id":"a","name":"Jane","parent":{"id":"pa"},"extras":{"birthday":"1990-01-01"}}],"directors":[{"name":"Dir"}]}
        """).object!
        let m = try XCTUnwrap(MovieItem(tpdb: ok))
        XCTAssertEqual(m.duration, 120); XCTAssertEqual(m.performerIds, ["pa"]); XCTAssertEqual(m.directors, ["Dir"])
        XCTAssertEqual(MovieItem(m.json), m)
        let minor: JSONObject = try JSONValue.parse("""
        {"id":"m2","title":"X","performers":[{"name":"Kid","extras":{"birthday":"2015-01-01"}}]}
        """).object!
        XCTAssertNil(MovieItem(tpdb: minor))
    }
}

final class Content2Tests: XCTestCase {
    let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z")!
    func perf(_ id: String, fav: Bool = true, rating: Double = 5, birth: String = "1998-06-15", country: String = "US", added: Double = 0, works: [[String: JSONValue]]) -> Performer {
        Performer(["id": .string(id), "name": .string("P\(id)"), "fav": .bool(fav), "rating": .double(rating), "birth": .string(birth), "country": .string(country),
                   "added": .double(added), "photos": .array([.string("img:\(id)")]), "works": .array(works.map { .object($0) })])
    }
    func w(_ t: String, _ d: String, s: String = "S", seen: Bool = false, r: Int = 0, tg: [String] = [], du: Int = 0) -> [String: JSONValue] {
        var o: [String: JSONValue] = ["t": .string(t), "d": .string(d), "s": .string(s), "tg": .array(tg.map { .string($0) })]
        if seen { o["w"] = 1 }; if r > 0 { o["r"] = .int(Int64(r)) }; if du > 0 { o["du"] = .int(Int64(du)) }
        return o
    }

    func testAge() {
        XCTAssertEqual(ageAtWork(birth: "1998-06-15", workDate: "2020-06-14"), 21)
        XCTAssertEqual(ageAtWork(birth: "1998-06-15", workDate: "2020-06-15"), 22)
        XCTAssertNil(ageAtWork(birth: "", workDate: "2020-01-01"))
    }

    func testFirstTime() {
        let p = perf("1", works: (1...6).map { w("w\($0)", "2020-0\($0)-01", tg: $0 == 6 ? ["a", "new"] : ["a"]) })
        let ft = firstTimeTags(groupWorks([p]))
        XCTAssertEqual(ft.count, 1)
        XCTAssertEqual(ft.values.first?.first?.tag, "new")
    }

    func testSeries() {
        XCTAssertEqual(seriesKey("Big Adventure Part 2")?.n, 2)
        XCTAssertEqual(seriesKey("Big Adventure II")?.n, 2)
        XCTAssertEqual(seriesKey("Big Adventure - Vol. 3")?.base, "Big Adventure")
        XCTAssertNil(seriesKey("Just A Title"))
        let p = perf("1", works: [w("Big Adventure", "2020-01-01"), w("Big Adventure Part 2", "2020-02-01"), w("Big Adventure Part 4", "2020-04-01", seen: true)])
        let ss = workSeries(groupWorks([p]))
        XCTAssertEqual(ss.count, 1); XCTAssertEqual(ss[0].parts.map(\.n), [1, 2, 4]); XCTAssertEqual(ss[0].missing, [3]); XCTAssertEqual(ss[0].seenCount, 1)
    }

    func testRaceMemoriesPairsStart() {
        let a = perf("a", works: [w("x1", "2026-02-01", s: "S1"), w("x2", "2025-12-12", s: "S1"), w("x3", "2026-05-01", s: "S2", seen: true, r: 5, tg: ["t"], du: 40)])
        let b = perf("b", works: [w("y1", "2026-03-01", s: "S1")])
        let race = yearRace([a, b], year: 2026)
        XCTAssertEqual(race.first?.p.id, "a"); XCTAssertEqual(race.first?.now, 2)
        let mem = memories([a], days: 7, now: now)
        XCTAssertTrue(mem.contains { $0.kind == "debut" && $0.text.contains("سنة") })
        let groups = groupWorks([a, b])
        let dp = dreamPairs([a, b], groups: groups, now: now)
        XCTAssertEqual(dp.count, 1)
        let sh = startHere("a", groups, now: now)
        XCTAssertTrue(sh.contains { $0.label == "أول عمل لها" })
        XCTAssertTrue(sh.contains { $0.label == "الأطول" || $0.label == "الأقرب لذوقك" })
    }

    func testMixesAndGuess() {
        var ws: [[String: JSONValue]] = []
        for i in 1...12 { ws.append(w("m\(i)", String(format: "2024-%02d-05", i), s: "S1", seen: i % 2 == 0, r: i % 2 == 0 ? 5 : 0, tg: ["tagA"])) }
        let p = perf("1", works: ws)
        let mixes = weeklyMixes(groupWorks([p]), seed: 202650, now: now)
        XCTAssertFalse(mixes.isEmpty)
        XCTAssertEqual(weeklyMixes(groupWorks([p]), seed: 202650, now: now).map { $0.works.map(\.key) }, mixes.map { $0.works.map(\.key) })
        let lib = (1...5).map { perf("\($0)", works: []) }
        let r = guessRound(lib, seed: 7)
        XCTAssertNotNil(r); XCTAssertEqual(r?.options.count, 4); XCTAssertTrue(r!.options.contains { $0.id == r!.answer.id })
    }
}

final class AddonTests: XCTestCase {
    func testManifestAndURLs() throws {
        let m = try XCTUnwrap(AddonManifest(JSONValue.parse("""
        {"id":"org.x","name":"X","version":"1.0","types":["movie"],"idPrefixes":["tpb:"],
         "resources":["catalog",{"name":"stream","types":["movie"],"idPrefixes":["tpb:","tt"]},"meta"],
         "catalogs":[{"type":"movie","id":"top","name":"Top","extra":[{"name":"search"},{"name":"genre","options":["a","b"]}]},
                     {"type":"movie","id":"find","extraSupported":["search"],"extraRequired":["search"]}]}
        """).object!))
        XCTAssertEqual(m.catalogs.count, 2)
        XCTAssertTrue(m.catalogs[0].searchable); XCTAssertFalse(m.catalogs[0].searchRequired); XCTAssertEqual(m.catalogs[0].genres, ["a", "b"])
        XCTAssertTrue(m.catalogs[1].searchRequired)
        XCTAssertTrue(m.supports("stream", type: "movie", id: "tt123"))
        XCTAssertFalse(m.supports("stream", type: "series", id: "tt123"))
        XCTAssertTrue(m.supports("meta", type: "movie", id: "tpb:1"))
        XCTAssertFalse(m.supports("meta", type: "movie", id: "tt1"))
        let base = addonBase("https://a.b/eyJx/manifest.json")
        XCTAssertEqual(base, "https://a.b/eyJx")
        XCTAssertEqual(addonCatalogURL(base, m.catalogs[0], search: "jane doe"), "https://a.b/eyJx/catalog/movie/top/search=jane%20doe.json")
        XCTAssertEqual(addonStreamURL(base, type: "movie", id: "tpb:1"), "https://a.b/eyJx/stream/movie/tpb:1.json")
    }

    func testStreamsRanking() throws {
        let raw = try JSONValue.parse("""
        {"streams":[
          {"name":"RD 720p","title":"x 💾 1.2 GB","url":"https://rd/a.mp4"},
          {"name":"[RD+] 1080p","title":"y 💾 3 GB","url":"https://rd/b.mkv","behaviorHints":{"notWebReady":true,"filename":"b.mkv"}},
          {"name":"Torrent 2160p","infoHash":"abc"},
          {"name":"4K","title":"z","url":"https://rd/c.mp4","behaviorHints":{"proxyHeaders":{"request":{"Referer":"https://r"}}}}
        ]}
        """)
        let s = (raw["streams"]?.array ?? []).compactMap { AddonStream($0, addon: "A") }
        XCTAssertEqual(s.count, 4)
        let r = rankStreams(s)
        XCTAssertEqual(r.count, 3)                       // التورنت الخام يُستبعد (بدون ديبريد)
        XCTAssertEqual(rankStreams(s, keepTorrents: true).count, 3)   // هاش غير صالح ما ينفع حتى مع الديبريد
        XCTAssertEqual(r.first?.name, "[RD+] 1080p")     // الجاهز أولًا
        XCTAssertFalse(r.first!.nativePlayable)          // MKV ⇒ VLC
        XCTAssertEqual(s[3].headers["Referer"], "https://r")
        XCTAssertEqual(s[0].bytes, Int64(1.2 * 1_073_741_824))
        XCTAssertEqual(parseAddonImport(#"{"addons":[{"url":"https://a/manifest.json","on":false}]}"#).first?.on, false)
        XCTAssertEqual(parseAddonImport("https://a/manifest.json\nhttps://b/manifest.json").count, 2)
    }
}

final class Content3Tests: XCTestCase {
    let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z")!
    func perf(_ id: String, fav: Bool = true, birth: String = "1995-01-01", country: String = "US", works: [[String: JSONValue]]) -> Performer {
        Performer(["id": .string(id), "name": .string("P\(id)"), "fav": .bool(fav), "rating": .double(5), "birth": .string(birth), "country": .string(country), "works": .array(works.map { .object($0) })])
    }
    func w(_ t: String, _ d: String, s: String = "S", wd: String = "") -> [String: JSONValue] {
        var o: [String: JSONValue] = ["t": .string(t), "d": .string(d), "s": .string(s)]
        if !wd.isEmpty { o["w"] = 1; o["wd"] = .string(wd) }
        return o
    }
    func testRecordsGridNext() {
        let a = perf("a", works: (1...8).map { w("a\($0)", String(format: "2026-%02d-01", $0), s: "Big", wd: $0 >= 7 ? "2026-12-0\($0)" : "") })
        let b = perf("b", birth: "2000-01-01", country: "BR", works: [w("b1", "2019-03-01"), w("b2", "2023-03-01")])
        let groups = groupWorks([a, b])
        let rec = libraryRecords([a, b], groups: groups, now: now)
        XCTAssertTrue(rec.contains { $0.id == "works" && $0.p?.id == "a" })
        XCTAssertTrue(rec.contains { $0.id == "gap" && $0.p?.id == "b" })
        let grid = activityGrid(a)
        XCTAssertEqual(grid.first?.year, 2026); XCTAssertEqual(grid.first?.months.reduce(0, +), 8)
        let nr = nextRelease(a, now: now)
        XCTAssertNotNil(nr); XCTAssertTrue(nr!.overdue)
        XCTAssertEqual(countryCounts([a, b]).count, 2)
        XCTAssertEqual(debuts(groups, now: now).count, 2)
        let titles = performerTitles([a, b], groups: groups, now: now)
        XCTAssertTrue(titles["a"]?.contains { $0.contains("نجمة Big") } == true)
        let st = watchStreak(groups, now: now)
        XCTAssertEqual(st.best, 2)
        XCTAssertEqual(weeklyChallenges([a, b], groups: groups, now: now).count, 3)
        XCTAssertFalse(studiosOfMonth(groups, days: 400, now: now).isEmpty)
    }
}

final class WatchMatchTests: XCTestCase {
    func p(_ id: String, _ name: String, aliases: String = "", works: [[String: JSONValue]] = []) -> Performer {
        Performer(["id": .string(id), "name": .string(name), "aliases": .string(aliases), "works": .array(works.map { .object($0) })])
    }
    func testMatcher() {
        let m = PerformerMatcher([p("a", "Nikki Hareniks"), p("b", "Eva Elfie", aliases: "Eva Elf"), p("c", "Ann"), p("d", "Divinaa")])
        XCTAssertEqual(m.match("WowGirls.26.11.26.Nikki.Hareniks.XXX.1080p"), ["a"])
        XCTAssertEqual(m.match("WOWGIRLS, Eva Elfie Finds a Stunning"), ["b"])
        XCTAssertEqual(m.match("EvaElfie and NikkiHareniks"), ["b", "a"])
        XCTAssertEqual(m.match("evaelfienikkihareniks"), ["b", "a"])
        XCTAssertEqual(m.match("Annie and friends"), [])
        XCTAssertEqual(m.match("Beautiful Divinaa today"), ["d"])
        XCTAssertEqual(m.match("Divinaas"), [])
        XCTAssertEqual(m.match("Evangeline Elfiesta"), [])
    }
    func testNoCrossWordGlue() {
        let m = PerformerMatcher([p("a", "Anna Belle")])
        XCTAssertEqual(m.match("Joanna Belle Night"), [])
        XCTAssertEqual(m.match("Anna Belle Night"), ["a"])
    }
    func testCommonWordsAndAliases() {
        let m = PerformerMatcher([p("a", "Ariana"), p("b", "Jia Lissa", aliases: "Sunshine, Kristina, Pretty Girl"), p("e", "Mila", aliases: "=Milana")])
        XCTAssertEqual(m.match("Ariana Marie hotel"), [])
        XCTAssertEqual(m.match("Morning Sunshine with Kristina"), [])
        XCTAssertEqual(m.match("Pretty Girl Morning"), [])
        XCTAssertEqual(m.match("Milana solo"), ["e"])
        XCTAssertEqual(m.match("Jia Lissa"), ["b"])
        // اسم شائع يُقبل إذا جا حرفيًا في قائمة الممثلين
        XCTAssertEqual(m.match(title: "Hotel Morning", cast: ["Ariana"]), ["a"])
        XCTAssertEqual(m.match(title: "Hotel Morning", cast: ["Ariana Marie"]), [])
    }
    func testLongestWinsAndAmbiguity() {
        let m = PerformerMatcher([p("x", "Eva Elf"), p("b", "Eva Elfie"), p("l", "Lily Rose"), p("k", "Lily Rose Kelly"),
                                  p("n", "Kira Noir"), p("kb", "Kira Black", aliases: "Kira Noir"), p("c", "Lena X", aliases: "Lena Love"), p("d", "Tia Y", aliases: "Lena Love")])
        XCTAssertEqual(m.match("Eva Elfie solo"), ["b"])
        XCTAssertEqual(m.match("Eva Elf solo"), ["x"])
        XCTAssertEqual(m.match("Lily Rose Kelly at home"), ["k"])
        XCTAssertEqual(m.match("Kira Noir scene"), ["n"])
        XCTAssertEqual(m.match("Lena Love scene"), [])
    }
    func testCast() {
        let m = PerformerMatcher([p("l", "Lily Rose"), p("b", "Eva Elfie"), p("a", "Anna Bell")])
        XCTAssertEqual(m.match(title: "Hot Night", cast: ["Lily", "Rose Kelly"]), [])
        XCTAssertEqual(m.match(title: "Morning", cast: ["Eva Elfie"]), ["b"])
        XCTAssertEqual(m.match(title: "Anna Bell Peaks - Big Day", cast: ["Anna Bell Peaks"]), [])
        XCTAssertEqual(m.match(title: "Anna Bell Pool Day", cast: []), ["a"])
        XCTAssertEqual(m.match(title: "Anna Bell Pool Day", cast: ["Eva Elfie"]), ["b"])
    }
    func testDateAndTitle() {
        XCTAssertEqual(watchDate(title: "WowGirls.26.11.26.Nikki.Hareniks", releaseInfo: ""), "2026-11-26")
        XCTAssertEqual(watchDate(title: "x", releaseInfo: "2026-12-03"), "2026-12-03")
        XCTAssertEqual(watchDate(title: "Studio 2025.01.09 Name", releaseInfo: "2025"), "2025-01-09")
        XCTAssertEqual(watchDate(title: "Scene 4K", releaseInfo: ""), "")
        XCTAssertEqual(watchCleanTitle("WowGirls.26.11.26.Nikki.Hareniks.XXX.1080p.HEVC"), "WowGirls 26 11 26 Nikki Hareniks")
        XCTAssertEqual(watchCleanTitle("Morning Wetness - 2160p"), "Morning Wetness")
    }
    func testLibraryMatchAndDedup() {
        let a = p("a", "Nikki Hareniks", works: [["t": .string("Slow Burn"), "s": .string("WowGirls"), "d": .string("2026-11-26")],
                                                ["t": .string("Morning Wetness Again"), "s": .string("Other"), "d": .string("2026-12-03")]])
        let works = groupWorks([a])
        XCTAssertEqual(matchLibraryWork(title: "WowGirls.26.11.26.Nikki.Hareniks.1080p", date: "2026-11-26", performerIds: ["a"], works: works)?.t, "Slow Burn")
        XCTAssertEqual(matchLibraryWork(title: "Nikki Hareniks - Morning Wetness Again", date: "", performerIds: ["a"], works: works)?.t, "Morning Wetness Again")
        XCTAssertNil(matchLibraryWork(title: "Nikki Hareniks other", date: "2020-01-01", performerIds: ["a"], works: works))
        XCTAssertNil(matchLibraryWork(title: "Slow Burn", date: "", performerIds: [], works: works))
        // تاريخ نفسه لكن استديو ثاني → مو نفس العمل
        XCTAssertNil(matchLibraryWork(title: "Vixen.26.11.26.Nikki.Hareniks", date: "2026-11-26", performerIds: ["a"], works: works, studio: "Vixen"))
        // عنوان أطول يحتوي الكلمات بس مو كلمات كاملة
        XCTAssertNil(matchLibraryWork(title: "Nikki Hareniks Morning Wetness Againx", date: "", performerIds: ["a"], works: works))
        XCTAssertEqual(watchDedupKey(title: "A", date: "2026-11-26", performerIds: ["b", "a"]), "2026-11-26|a,b")
        XCTAssertEqual(watchDedupKey(title: "Some.Scene.1080p", date: "", performerIds: []), "some scene")
    }
}

final class SmartOrderTests: XCTestCase {
    func s(_ name: String, _ url: String, size: Double = 0, addon: String = "a") -> AddonStream {
        var o: [String: JSONValue] = ["name": .string(name), "title": .string(name), "url": .string(url)]
        if size > 0 { o["behaviorHints"] = .object(["videoSize": .double(size)]) }
        return AddonStream(.object(o), addon: addon)!
    }
    func testOrder() async {
        let l = [s("[RD+] 2160p", "https://x/4k.mkv", size: 20e9), s("[RD+] 1080p", "https://x/hd.mkv", size: 3e9), s("720p", "https://x/sd.mp4", size: 1e9, addon: "b")]
        XCTAssertEqual(smartOrder(l).first?.url, "https://x/4k.mkv")
        XCTAssertEqual(smartOrder(l, maxRes: 1080).first?.url, "https://x/hd.mkv")
        XCTAssertEqual(smartOrder(l, maxBytes: 5_000_000_000).first?.url, "https://x/hd.mkv")
        XCTAssertEqual(smartOrder(l, maxRes: 720, cachedFirst: false).first?.url, "https://x/sd.mp4")
        let u = [s("RD download 2160p", "https://x/wait.mkv"), s("1080p", "https://x/ok.mp4")]
        XCTAssertTrue(u[0].notCached); XCTAssertFalse(u[1].notCached)
        XCTAssertEqual(smartOrder(u).first?.url, "https://x/ok.mp4")
        // تورنت خام (هاش صالح بلا رابط): يظهر فقط مع keepTorrents (الريل ديبريد متصل)، وبعد الروابط المباشرة
        let hash = String(repeating: "ab", count: 20)
        let t = AddonStream(.object(["name": .string("Torrent 2160p"), "infoHash": .string(hash)]), addon: "t")!
        XCTAssertFalse(t.playable)
        XCTAssertFalse(smartOrder(u + [t]).contains { $0.infoHash == hash })
        let kept = smartOrder(u + [t], keepTorrents: true)
        XCTAssertEqual(kept.count, 3)
        XCTAssertEqual(kept.last?.infoHash, hash)
        XCTAssertEqual(rankStreams([t], keepTorrents: true).count, 1)
        let r = await boundedMap(Array(1...20), limit: 3) { $0 * 2 }
        XCTAssertEqual(r.sorted(), (1...20).map { $0 * 2 })
    }
}

final class DebridTests: XCTestCase {
    let key = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFGHIJKLMNOP"
    func testKeyDiscovery() {
        let b64 = "eyJyZEtleSI6ICJBQkNERUZHSElKS0xNTk9QUVJTVFVWV1hZWjAxMjM0NTY3ODlBQkNERUZHSElKS0xNTk9QIiwgInRwZGJLZXkiOiAieCJ9"
        XCTAssertEqual(rdKeyCandidates(fromAddonURL: "https://tpb-adult-addon.click/\(b64)/manifest.json"), [key])
        XCTAssertEqual(rdKeyCandidates(fromAddonURL: "https://torrentio.strem.fun/sort=qualitysize|realdebrid=\(key)/manifest.json"), [key])
        XCTAssertEqual(rdKeyCandidates(fromAddonURL: "https://x.y/manifest.json"), [])
    }
    func testHashAndFile() {
        let h = "0123456789abcdef0123456789abcdef01234567"
        XCTAssertEqual(torrentHash(infoHash: "", url: "https://a.b/resolve/realdebrid/KEY/\(h.uppercased())/2"), h)
        XCTAssertEqual(torrentHash(infoHash: h, url: ""), h)
        XCTAssertNil(torrentHash(infoHash: "", url: "https://a.b/play/123"))
        let files = [DebridFile(id: 1, path: "/a/sample.mp4", bytes: 9_000_000_000), DebridFile(id: 2, path: "/a/Scene.One.mp4", bytes: 2_000_000_000),
                     DebridFile(id: 3, path: "/a/Scene.Two.mkv", bytes: 3_000_000_000), DebridFile(id: 4, path: "/a/cover.jpg", bytes: 1)]
        XCTAssertEqual(pickVideoFile(files)?.id, 3)
        XCTAssertEqual(pickVideoFile(files, hint: "Scene.One.mp4")?.id, 2)
    }
    func testOSHash() {
        let head = Data((0..<65536).map { UInt8($0 % 256) })
        let tail = Data((0..<65536).map { UInt8(($0 * 7) % 256) })
        XCTAssertEqual(oshash(size: 200000, head: head, tail: tail), "2020202020220d40")
        XCTAssertNil(oshash(size: 1000, head: head, tail: tail))
    }
}
