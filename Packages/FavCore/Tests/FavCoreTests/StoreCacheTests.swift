import XCTest
@testable import FavCore

final class StoreCacheTests: XCTestCase {
    func testUndatedLegacyRecordStaysHiddenAfterRestore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try Store(directory: dir)
        let file = try Backup.parse(#"{"items":[{"id":"undated","name":"Unknown"}]}"#)
        let plan = Backup.plan(file, current: [:])
        _ = try store.apply(plan)
        let retained = try XCTUnwrap(store.loadAll().first)
        XCTAssertTrue(retained.isMinor)
        XCTAssertTrue(try store.save([retained]).isEmpty)
    }

    func testKVCacheAndInvalidation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kvc-\(UUID().uuidString)")
        let a = try Store(directory: dir), b = try Store(directory: dir)
        XCTAssertNil(a.kv("x"))
        try a.setKV("x", .int(1)); XCTAssertEqual(a.kv("x"), .int(1))
        try b.setKV("x", .int(2))                 // نسخة أخرى (مثل مهمة الخلفية)
        XCTAssertEqual(a.kv("x"), .int(1))        // من الذاكرة
        a.clearCache(); XCTAssertEqual(a.kv("x"), .int(2))
        // الحفظ يعيد السجل كما خُزّن (مع added/updated)
        let s = try a.save([Performer(["id": "p1", "name": "P", "birth": "1990"])])
        XCTAssertNotNil(s.first?.raw["updated"]); XCTAssertNotNil(s.first?.raw["added"])
    }
}
