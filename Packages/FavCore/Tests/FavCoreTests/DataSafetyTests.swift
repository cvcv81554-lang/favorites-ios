import XCTest
@testable import FavCore

/// سلامة البيانات: معاملات القاعدة، الكتابة بعد انتظار الشبكة، الاستيراد والتراجع، وفشل المصدر مقابل «ما فيه نتائج».
final class DataSafetyTests: XCTestCase {
    func store() throws -> Store {
        try Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ds-\(UUID().uuidString)"))
    }
    func person(_ id: String, _ extra: JSONObject = [:]) -> Performer {
        let base: JSONObject = ["id": .string(id), "name": .string("Demo \(id)"), "birth": "1990-01-01", "updated": 1000]
        return Performer(base.merging(extra) { _, x in x })
    }

    // MARK: القاعدة
    func testUpdateWritesOnTheStoredRecordAndNeverRevives() throws {
        let s = try store()
        let old = try s.save([person("a"), person("b")])
        _ = try s.save([person("a", ["rating": 5])])        // قيّمتها أثناء الجلب
        try s.delete("b")                                    // وحذفت الثانية
        let out = try s.update(old.map(\.id)) { $0.with(["career": ["st": "active"]], touch: false) }
        XCTAssertEqual(out.map(\.id), ["a"])
        let now = try XCTUnwrap(s.loadAll().first)
        XCTAssertEqual(now.rating, 5)
        XCTAssertEqual(now.raw["career"]?["st"], "active")
        XCTAssertEqual(s.loadAll().count, 1)
        // البوابة تنطبق على التعديل أيضًا
        XCTAssertTrue(try s.update(["a"]) { $0.with(["birth": "2015-01-01"]) }.isEmpty)
        XCTAssertEqual(s.loadAll().first?.birth, "1990-01-01")
    }

    func testErrorInsideUpdateDoesNotBlockLaterSaves() throws {
        let s = try store()
        _ = try s.save([person("a"), person("b")])
        _ = try s.save([person("a", ["height": .double(.nan)])])   // كان يفجّر الترميز
        XCTAssertNil(s.loadAll().first { $0.id == "a" }?.height)
        XCTAssertEqual(try s.save([person("c")]).count, 1)
        XCTAssertEqual(s.loadAll().count, 3)
    }

    func testRollbackRestoresAndKeepsWorking() throws {
        let s = try store()
        _ = try s.save([person("a", ["rating": 4])]); try s.setKV("my_studios", ["One"])
        let f = try Backup.parse(#"{"items":[{"id":"a","name":"Demo a","birth":"1990-01-01","rating":1,"updated":9999},{"id":"n","name":"New","birth":"1991-01-01"}],"kv":{"my_studios":["Two"]}}"#)
        let r = try s.apply(Backup.plan(f, current: Dictionary(uniqueKeysWithValues: s.loadAll().map { ($0.id, $0) })))
        XCTAssertTrue(r.ok, "\(r.problems)")
        XCTAssertEqual(s.kv("my_studios"), ["One", "Two"])
        try s.rollback()
        XCTAssertEqual(s.loadAll().map(\.rating), [4])
        XCTAssertEqual(s.kv("my_studios"), ["One"])
        XCTAssertEqual(try s.save([person("z")]).count, 1)
    }

    func testImportRespectsEditsMadeAfterThePreview() throws {
        let s = try store()
        _ = try s.save([person("a", ["rating": 2])])
        let f = try Backup.parse(#"{"items":[{"id":"a","name":"Demo a","birth":"1990-01-01","rating":1,"updated":2000}]}"#)
        let preview = Backup.plan(f, current: ["a": s.loadAll()[0]])
        XCTAssertEqual(preview.updated, 1)
        _ = try s.save([person("a", ["rating": 5, "updated": 3000])])
        let r = try s.apply(preview)
        XCTAssertTrue(r.ok)
        XCTAssertEqual(s.loadAll().first?.rating, 5)
    }

    func testHugeNumbersInAFileDoNotCrash() throws {
        let f = try Backup.parse(#"{"items":[{"id":"a","name":"A","birth":"1990-01-01","updated":1e300,"views":1e300,"added":-1e300}]}"#)
        let p = Performer(f.items[0])
        XCTAssertEqual(p.updated, 0); XCTAssertEqual(p.views, 0); XCTAssertEqual(p.added, 0)
        XCTAssertEqual(Backup.plan(f, current: ["a": person("a")]).kept, 1)
    }

    // MARK: النسخة الاحتياطية تشمل ما سويته أنت
    func testOwnerDataSurvivesBackupWithoutKeys() throws {
        let item: JSONValue = ["key": "k", "title": "T", "poster": "https://addon.test/SECRET/p.jpg", "metas": [["id": "m1", "poster": "https://x.test/?apikey=SECRET", "background": "https://x.test/SECRET"]]]
        let kv: [String: JSONValue] = ["watch_moments": ["k": ["i": item, "m": [12, 40]]], "rec_hidden": ["c1"], "my_studios": ["Studio"], "social_cfg": ["x": 1]]
        let text = try Backup.export([person("a")], lists: [], wlists: [], prefs: [:], kv: kv) { $0 }
        XCTAssertFalse(text.contains("SECRET"))
        let f = try Backup.parse(text)
        XCTAssertNil(f.kv["social_cfg"])
        XCTAssertEqual(Backup.mergeKV([:], f.kv)["rec_hidden"], ["c1"])
        let m = Backup.mergeKV(["watch_moments": ["k": ["i": item, "m": [12, 90]]], "my_studios": ["studio"]], f.kv)
        XCTAssertEqual(m["watch_moments"]?["k"]?["m"], [12, 90, 40])
        XCTAssertEqual(m["watch_moments"]?["k"]?["i"], item)     // نسخة الجهاز بصورها تبقى
        XCTAssertNil(m["my_studios"])                            // نفس الاستوديو ⇒ بلا تغيير
    }

    func testNewerFixWinsAndLikesFillIn() {
        let m = Backup.mergeKV(["watch_fix": ["a": ["updated": 5], "b": ["updated": 9]], "reels_sig": ["c": ["x": ["l": 1]], "a": ["st:one": 1], "d": 20]],
                               ["watch_fix": ["a": ["updated": 7], "b": ["updated": 1], "z": ["updated": 1]], "reels_sig": ["c": ["x": ["s": 1], "y": ["l": 1]], "a": ["st:one": -1, "st:two": 1], "d": 10]])
        XCTAssertEqual(m["watch_fix"], ["a": ["updated": 7], "b": ["updated": 9], "z": ["updated": 1]])
        XCTAssertEqual(m["reels_sig"], ["c": ["x": ["l": 1], "y": ["l": 1]], "a": ["st:one": 1, "st:two": 1], "d": 20])
    }

    // MARK: الدوال السريعة = نفس نتيجة القديمة
    func testFastPathsMatchTheOldRules() {
        for s in ["Anna  Bell", " anna", "ANNA Bell", "Émilie\u{00a0}X", "a\tb", "", " ", "نورة  علي", "x "] {
            let old = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            XCTAssertEqual(norm(s), old, s)
        }
        for s in ["The Best, Part-2!", "  --x ", "Émilie's №5", "قصة: ٣", "", "!!!", "a_b"] {
            let old = s.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            XCTAssertEqual(normTitle(s), old, s)
        }
        let now = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!
        for d in ["2008-12-21", "2008-12-23", "2008-02-30", "2008-02-29", "2007-02-29", "2030-01-01", "0000-01-01", "2000-00-10", "2000-13-01", "2000-01-00", "20-001-011", "٢٠٠٠-01-1"] {
            XCTAssertEqual(sdAge(d, now: now), sdAge(d.count == 10 ? d + "T00:00" : d, now: now), d)   // اللاحقة تمر من القراءة الكاملة
        }
        XCTAssertEqual(sdAge("2008-12-21", now: now).age, 18)
        XCTAssertEqual(sdAge("2008-12-24", now: now).age, 17)
    }

    func testEditTimeFromAWrongTVClock() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(saneEditTime(1_799_999_000_000, now: now), 1_799_999_000_000)
        XCTAssertEqual(saneEditTime(1000, now: now), 1_800_000_000_000)
        XCTAssertEqual(saneEditTime(1_900_000_000_000, now: now), 1_800_000_000_000)
    }

    // MARK: فشل المصدر مو «ما فيه نتائج»
    func testUnreadableSourceReplyIsAnError() async throws {
        let oldKeys = Net.shared.keys, oldSession = Net.shared.session
        defer { Net.shared.keys = oldKeys; Net.shared.use(oldSession); StubURL.body = "" }
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubURL.self]
        Net.shared.use(URLSession(configuration: c)); Net.shared.keys = { _ in "k" }
        for body in ["<html>login</html>", #"{"errors":[{"message":"boom"}],"data":{"findPerformer":null}}"#] {
            StubURL.body = body
            do { _ = try await StashDB.performer("11111111-aaaa"); XCTFail("StashDB: \(body)") } catch {}
        }
        StubURL.body = "<html>blocked</html>"
        do { _ = try await TPDB.scenes("1"); XCTFail("TPDB") } catch {}
        StubURL.body = #"{"data":{"findPerformer":null}}"#
        let none = try await StashDB.performer("11111111-aaaa")
        XCTAssertNil(none)
        // خطأ مؤقت ما يمسح ربطها، ومشهد فيه مشاركة قاصر ما يدخل
        StubURL.body = "<html/>"
        let d = await fetchBoth(stashIds: ["S1", "S2"], pdbIds: ["7"])
        XCTAssertEqual(d.stashIds, ["S1", "S2"]); XCTAssertEqual(d.pdbIds, ["7"]); XCTAssertFalse(d.errors.isEmpty)
        StubURL.body = #"{"data":[{"id":1,"title":"Ok","performers":[{"name":"x"}]},{"id":2,"title":"No","performers":[{"extras":{"birthday":"2015-01-01"}}]}]}"#
        let w = try await TPDB.scenes("1")
        XCTAssertEqual(w.compactMap { $0["t"]?.string }, ["Ok"])
    }
}

final class StubURL: URLProtocol {
    nonisolated(unsafe) static var body = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(StubURL.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
