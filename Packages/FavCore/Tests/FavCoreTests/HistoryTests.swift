import XCTest
@testable import FavCore

final class HistoryTests: XCTestCase {
    private func p(_ o: JSONObject = [:]) -> Performer { Performer(["id": "a", "name": "Ana", "birth": "1990-01-01"].merging(o) { _, b in b }) }
    private func store() throws -> Store { try Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent("hist-\(UUID().uuidString)")) }

    func testDiffIgnoresNoise() {
        let a = p(["rating": 4, "works": [["t": "One", "is": "1", "s": "S"]]])
        XCTAssertTrue(History.diff(a, a.with(["views": 5, "lastView": 9, "rating": .double(4), "notes": ""]), by: .me).isEmpty)
        let d = History.diff(a, a.with(["fav": true, "country": "US"]), by: .enrich, at: 7)
        XCTAssertEqual(Set(d.map(\.field)), ["fav", "country"]); XCTAssertTrue(d.allSatisfy { $0.source == .enrich && $0.at == 7 })
        // تعبئة مدة ناقصة من المصدر ما تنكتب، وتغيير قيمة موجودة تنكتب
        let f = a.with(["works": [["t": "One", "is": "1", "s": "S", "du": 30, "ds": "x"]]])
        XCTAssertTrue(History.diff(a, f, by: .source).isEmpty)
        XCTAssertEqual(History.diff(f, f.with(["works": [["t": "One", "is": "1", "s": "Other", "du": 30]]]), by: .source).map(\.field), ["s"])
        XCTAssertEqual(History.diff(nil, a, by: .imported).map(\.field), ["+"])
    }

    func testUndoFieldOnlyIfUnchangedSince() {
        let a = p(["country": "US"]), b = a.with(["country": "CZ"])
        let e = History.diff(a, b, by: .me)[0]
        guard case .ok(let r) = History.undo(e, on: b) else { return XCTFail() }
        XCTAssertEqual(r.country, "US")
        XCTAssertEqual(History.undo(e, on: b.with(["country": "HU"])), .changedSince)
        XCTAssertEqual(History.undo(e, on: Performer(["id": "zz", "name": "Z"])), .cannot)
    }

    func testUndoWorkStateAndLists() {
        let a = p(["works": [["t": "One", "is": "1"], ["t": "Two", "is": "2", "r": 3]]])
        let b = a.with(["works": [["t": "Two", "is": "2", "r": 5], ["t": "One", "is": "1", "w": 1, "wd": "2026-01-01"], ["t": "Three", "is": "3"]]])
        let d = History.diff(a, b, by: .me)
        XCTAssertEqual(Set(d.map(\.field)), ["r", "w", "works+"])
        guard case .ok(let r) = History.undo(d.first { $0.field == "r" }!, on: b) else { return XCTFail() }
        XCTAssertEqual(r.works.first { $0["is"]?.string == "2" }?["r"]?.number, 3)
        guard case .ok(let w) = History.undo(d.first { $0.field == "w" }!, on: b) else { return XCTFail() }
        XCTAssertNil(w.works.first { $0["is"]?.string == "1" }?["wd"])
        guard case .ok(let n) = History.undo(d.first { $0.field == "works+" }!, on: b) else { return XCTFail() }
        XCTAssertEqual(n.works.count, 2)
        let gone = History.diff(b, a.with([:]), by: .me).first { $0.field == "works-" }!
        guard case .ok(let back) = History.undo(gone, on: a) else { return XCTFail() }
        XCTAssertEqual(back.works.count, 3)
    }

    func testBigUpdateIsOneLine() {
        let many = (0..<50).map { JSONValue.object(["t": .string("W\($0)"), "is": .string("\($0)")]) }
        let a = p(["works": .array(many)])
        let b = a.with(["works": .array(a.works.map { var w = $0; w["w"] = 1; return .object(w) })])
        XCTAssertEqual(History.diff(a, b, by: .me).map(\.field), ["works~"])
    }

    func testStoreKeepsNewestAndGoesIntoBackup() throws {
        let s = try store()
        try s.save([p()])
        let l = (1...(History.maxPerPerformer + 20)).map { ChangeEntry(at: Int64($0), pid: "a", field: "notes", old: .int(Int64($0)), new: .int(Int64($0 + 1)), source: .me) }
        for e in stride(from: 0, to: l.count, by: 60) { try s.logChanges(Array(l[e..<min(l.count, e + 60)])) }
        XCTAssertEqual(s.changes(performer: "a", limit: 9999).count, History.maxPerPerformer)
        XCTAssertEqual(s.changes(performer: "a").first?.at, l.last?.at)
        // عمل عند ممثلتين: سطر واحد
        try s.logChanges(["a", "b"].map { ChangeEntry(at: 9_000, pid: $0, work: "is:1", field: "r", old: .null, new: 5, source: .tv) })
        XCTAssertEqual(s.changes(works: ["ip:9", "is:1"]).count, 1)

        let text = try Backup.export(s.loadAll(), lists: [], wlists: [], prefs: [:], kv: s.backupKV()) { $0 }
        let t = try store()
        let file = try Backup.parse(text)
        _ = try t.apply(Backup.plan(file, current: [:]))
        XCTAssertEqual(t.changes(works: ["is:1"]).first?.source, .tv)
        let n = t.recentChanges(limit: 9999).count
        _ = try t.apply(Backup.plan(file, current: [:]))
        XCTAssertEqual(t.recentChanges(limit: 9999).count, n, "الاستيراد مرتين ما يكرر")
        XCTAssertTrue(t.recentChanges().contains { $0.field == "+" && $0.source == .imported })
    }
}
