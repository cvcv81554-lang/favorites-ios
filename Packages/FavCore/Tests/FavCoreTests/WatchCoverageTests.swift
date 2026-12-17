import XCTest
@testable import FavCore

/// «المشاهدة»: بروتوكول الإضافات، مطابقة العناوين المتسامحة، نسب الممثلات الصارم، وروابط الديبريد.
final class WatchCoverageTests: XCTestCase {
    func p(_ id: String, _ name: String, aliases: String = "", works: [[String: JSONValue]] = []) -> Performer {
        Performer(["id": .string(id), "name": .string(name), "aliases": .string(aliases), "birth": .string("1995-01-01"), "works": .array(works.map { .object($0) })])
    }

    func testManifestCatalogExtras() throws {
        let j = try JSONValue.parse("""
        {"id":"x","name":"X","types":["movie","Porn"],"resources":["catalog",{"name":"stream","types":["Porn"],"idPrefixes":["px:"]}],
         "catalogs":[
          {"type":"Porn","id":"new","extra":[{"name":"skip"},{"name":"search"}]},
          {"type":"Porn","id":"bygenre","extra":[{"name":"genre","options":["A"],"isRequired":true}]},
          {"type":"movie","id":"find","extra":[{"name":"search","isRequired":true}]},
          {"type":"movie","id":"old","extraSupported":["search","skip"],"extraRequired":["search"]}
         ]}
        """)
        let m = try XCTUnwrap(AddonManifest(j.object ?? [:]))
        XCTAssertEqual(m.catalogs.map(\.browsable), [true, false, false, false])
        XCTAssertEqual(m.catalogs.map(\.searchUsable), [true, false, true, true])
        XCTAssertTrue(m.catalogs[0].supportsSkip && m.catalogs[3].supportsSkip)
        XCTAssertTrue(m.supports("stream", type: "Porn", id: "px:1"))
        XCTAssertFalse(m.supports("stream", type: "movie", id: "px:1"))
        XCTAssertFalse(m.supports("stream", type: "Porn", id: "tt1"))
        // «+» و«&» في البحث تترمّز (encodeURIComponent)
        let u = addonCatalogURL("https://a.b", m.catalogs[0], search: "A+B & C/D", skip: 100)
        XCTAssertEqual(u, "https://a.b/catalog/Porn/new/search=A%2BB%20%26%20C%2FD&skip=100.json")
    }

    func testMetaDefaultTypeAndLinksCast() throws {
        let j = try JSONValue.parse(#"{"id":"px:9","name":"Hot","links":[{"name":"Eva Elfie","category":"Cast","url":"stremio:///search?search=Eva"},{"name":"Drama","category":"Genres","url":"x"}]}"#)
        let m = try XCTUnwrap(AddonMeta(j, defaultType: "Porn"))
        XCTAssertEqual(m.type, "Porn")
        XCTAssertEqual(m.cast, ["Eva Elfie"])
        XCTAssertEqual(AddonMeta(j)?.type, "movie")
    }

    func testStreamHeadersAndFileIdx() throws {
        let j = try JSONValue.parse(#"{"name":"RD","infoHash":"ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD","fileIdx":3,"headers":{"Referer":"https://r"},"behaviorHints":{"proxyHeaders":{"request":{"User-Agent":"UA"}}}}"#)
        let s = try XCTUnwrap(AddonStream(j, addon: "a"))
        XCTAssertEqual(s.fileIdx, 3)
        XCTAssertEqual(s.headers["Referer"], "https://r")
        XCTAssertEqual(s.headers["User-Agent"], "UA")
    }

    func testTorrentHashBase32AndFilePick() {
        // base32 لنفس الهاش
        let hex = "0123456789abcdef0123456789abcdef01234567"
        XCTAssertEqual(base32ToHex("AERUKZ4JVPG66AJDIVTYTK6N54ASGRLH"), hex)
        XCTAssertEqual(torrentHash(infoHash: "", url: "magnet:?xt=urn:btih:AERUKZ4JVPG66AJDIVTYTK6N54ASGRLH&dn=x"), hex)
        XCTAssertEqual(torrentHash(infoHash: hex.uppercased(), url: ""), hex)
        let files = [DebridFile(id: 1, path: "/Pack/a.mp4", bytes: 9_000), DebridFile(id: 2, path: "/Pack/b.mp4", bytes: 1_000), DebridFile(id: 3, path: "/Pack/c.nfo", bytes: 10)]
        XCTAssertEqual(pickVideoFile(files, fileIdx: 1)?.id, 2)
        XCTAssertEqual(pickVideoFile(files)?.id, 1)
        XCTAssertEqual(pickVideoFile(files, fileIdx: 2)?.id, 1)          // رقم يشير لملف مو فيديو → الأكبر
        XCTAssertEqual(pickVideoFile(files, hint: "a.mp4", fileIdx: 1)?.id, 1)   // الاسم يغلب رقم غلط
        XCTAssertEqual(rdJobKey("h", fileIdx: 2), "h#2")
        XCTAssertEqual(rdHash(fromJobKey: "h#2"), "h")
        XCTAssertEqual(rdJobKey("h", fileIdx: nil), "h")
    }

    func testFoldedAndContextualPerformerMatch() {
        let m = PerformerMatcher([p("z", "Zoë Doll"), p("j", "Jessa"), p("b", "Belle Wyatt"), p("d", "D'Angelo Rae")])
        XCTAssertEqual(m.match("Zoe Doll - Morning"), ["z"])
        XCTAssertEqual(m.match("Studio - DAngelo Rae solo"), ["d"])
        // اسم من كلمة وحدة داخل اسم أطول لممثلة ثانية
        XCTAssertEqual(m.match("Jessa Rhodes Pool Day"), [])
        XCTAssertEqual(m.match("Studio.24.01.01.Jessa.Rhodes.XXX.1080p"), [])
        XCTAssertEqual(m.match("Anna Jessa at home"), [])
        XCTAssertEqual(m.match("Jessa - Pool Day"), ["j"])
        XCTAssertEqual(m.match("Studio.24.01.01.Jessa.XXX.1080p"), ["j"])
        XCTAssertEqual(m.match("lovely jessa today"), ["j"])
        // قائمة الممثلين هي المرجع: اسم في العنوان مو في القائمة ما ينحسب
        XCTAssertEqual(m.match(title: "Jessa - Pool Day", cast: ["Jessa Rhodes"]), [])
        XCTAssertEqual(m.match(title: "Pool Day", cast: ["Jessa"]), ["j"])
    }

    func testTolerantTitleMatching() {
        XCTAssertTrue(watchTitlesMatch(library: "Slow Burn", result: "WowGirls - Slow Burn (2026)", studio: "WowGirls"))
        XCTAssertTrue(watchTitlesMatch(library: "Don't Stop Me", result: "Nikki Hareniks - Dont Stop Me", names: ["Nikki Hareniks"]))
        XCTAssertTrue(watchTitlesMatch(library: "Café Créme", result: "cafe creme"))
        XCTAssertTrue(watchTitlesMatch(library: "Morning & Night", result: "Morning and Night [1080p]"))
        XCTAssertTrue(watchTitlesMatch(library: "Slow Burn - Scene 3", result: "Slow Burn Scene 3"))
        XCTAssertFalse(watchTitlesMatch(library: "Slow Burn - Scene 3", result: "Slow Burn Scene 2"))
        XCTAssertFalse(watchTitlesMatch(library: "Slow Burn", result: "Slow Burn 2"))
        XCTAssertFalse(watchTitlesMatch(library: "Hot", result: "Hot"))                 // قصير جدًا
        XCTAssertFalse(watchTitlesMatch(library: "Slow Burn", result: "Slow Burner"))
        XCTAssertFalse(watchTitlesMatch(library: "Burning", result: "Burning Desire Tonight"))   // كلمة وحدة لازم تكون العنوان كامل
        XCTAssertEqual(watchSceneNumber("Big Day Pt.4"), 4)
        XCTAssertNil(watchSceneNumber("Scene 4K"))
    }

    func testLibraryMatchUsesTolerantTitles() {
        let a = p("a", "Nikki Hareniks", works: [["t": .string("Don't Stop Me"), "s": .string("WowGirls"), "d": .string("2026-11-20")],
                                                ["t": .string("Big Day - Scene 2"), "s": .string("Other"), "d": .string("2026-10-01")]])
        let works = groupWorks([a])
        XCTAssertEqual(matchLibraryWork(title: "WOWGIRLS - Dont Stop Me", date: "", performerIds: ["a"], works: works)?.t, "Don't Stop Me")
        XCTAssertNil(matchLibraryWork(title: "Big Day - Scene 3", date: "", performerIds: ["a"], works: works))
    }

    func testQueriesAndDedup() {
        XCTAssertEqual(watchWorkQueries(title: "Slow Burn", studio: "WowGirls", names: ["Nikki Hareniks"]),
                       ["Slow Burn", "WowGirls Slow Burn", "Nikki Hareniks Slow Burn"])
        XCTAssertEqual(watchPerformerQueries(name: "Jia Lissa", aliases: "Kristina, Jia Lisa"), ["Jia Lissa", "Jia Lisa"])
        XCTAssertEqual(watchPerformerQueries(name: "Mila", aliases: "=Milana"), ["Mila", "Milana"])
        var a = AddonMeta(id: "1", type: "movie", name: "A"); a.cast = []
        var b = AddonMeta(id: "1", type: "movie", name: "A"); b.cast = ["X Y"]
        let c = AddonMeta(id: "1", type: "Porn", name: "A")
        let d = dedupMetas([a, b, c])
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(d[0].cast, ["X Y"])
    }
}
