import XCTest
@testable import FavCore

final class StoreCacheTests: XCTestCase {
    func testKVCacheAndInvalidation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kvc-\(UUID().uuidString)")
        let a = try Store(directory: dir), b = try Store(directory: dir)
        XCTAssertNil(a.kv("x"))
        try a.setKV("x", .int(1)); XCTAssertEqual(a.kv("x"), .int(1))
        try b.setKV("x", .int(2))                 // نسخة أخرى (مثل مهمة الخلفية)
        XCTAssertEqual(a.kv("x"), .int(1))        // من الذاكرة
        a.clearCache(); XCTAssertEqual(a.kv("x"), .int(2))
        // الحفظ يعيد السجل كما خُزّن (مع added/updated)
        let s = try a.save([Performer(["id": "p1", "name": "P"])])
        XCTAssertNotNil(s.first?.raw["updated"]); XCTAssertNotNil(s.first?.raw["added"])
    }
}
