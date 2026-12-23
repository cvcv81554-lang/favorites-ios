import XCTest
import CoreGraphics
@testable import FavCore

final class ClipSearchTests: XCTestCase {
    func testTokenizerMergesByRank() {
        // دمج صغير: «r e»، «re d</w>»، «a b»
        let t = ClipTokenizer(text: "#version: 0.2\nr e\nre d</w>\na b\n")
        let out = t.encode("  RED ab ")
        XCTAssertEqual(out.count, 77)
        XCTAssertEqual(out[0], ClipTokenizer.start)
        XCTAssertEqual(out[1], 512 + 1)              // red</w>
        XCTAssertEqual(out[2], 97 - 33)              // a (أول 256 بترتيب CLIP)
        XCTAssertEqual(out[3], Int32(256 + 98 - 33)) // b</w>
        XCTAssertEqual(out[4], ClipTokenizer.end)
        XCTAssertEqual(out[5], 0)
        XCTAssertNil(ClipTokenizer(merges: "a b\n"), "ملف ناقص ما ينقبل")
    }

    func testLongTextIsCutWithAnEnd() {
        let out = ClipTokenizer(text: "").encode(String(repeating: "x ", count: 200))
        XCTAssertEqual(out.count, 77); XCTAssertEqual(out.last, ClipTokenizer.end)
    }

    func testIndexRoundTripAndSearch() throws {
        var ix = PhotoIndex(dim: 4)
        ix.add("file:a.jpg", [1, 0, 0, 0]); ix.add("file:b.jpg", [0, 0.5, 0.5, 0]); ix.add("file:bad.jpg", [])
        ix.add("file:a.jpg", [0, 0, 0, 1])   // موجودة: ما تتبدل
        XCTAssertEqual(ix.count, 3)
        let hits = ix.search([0.9, 0.1, 0, 0])
        XCTAssertEqual(hits.map(\.key), [PhotoIndex.key("file:a.jpg"), PhotoIndex.key("file:b.jpg")], "الصورة اللي ما انقرت ما تطلع")
        XCTAssertGreaterThan(hits[0].score, 0.98)
        let back = try XCTUnwrap(PhotoIndex(data: ix.data))
        XCTAssertEqual(back, ix)
        XCTAssertEqual(ix.data.count, 12 + 3 * (8 + 4))
        XCTAssertNil(PhotoIndex(data: ix.data.dropLast()))
        XCTAssertNil(PhotoIndex(data: Data()))
        ix.keep([PhotoIndex.key("file:b.jpg")])
        XCTAssertEqual(ix.count, 1); XCTAssertTrue(ix.has("file:b.jpg")); XCTAssertFalse(ix.has("file:a.jpg"))
        XCTAssertEqual(ix.search([0, 1, 1, 0]).first?.key, PhotoIndex.key("file:b.jpg"))
    }

    func testArabicDescriptionBecomesACaption() {
        XCTAssertEqual(clipPrompt("شقراء بفستان أحمر على الشاطئ")?.prompt, "a photo of a blonde woman, red dress, beach")
        XCTAssertEqual(clipPrompt("واقفة قدام المراية")?.prompt, "a photo of a standing woman, mirror")
        XCTAssertEqual(clipPrompt("شعر أشقر طويل")?.prompt, "a photo of a woman, long blonde hair")
        XCTAssertEqual(clipPrompt("نظارة شمسية وقبعة سوداء")?.prompt, "a photo of a woman, sunglasses, black hat")
        XCTAssertEqual(clipPrompt("red dress")?.prompt, "a photo of a woman, red, dress")
        XCTAssertNil(clipPrompt("بدون نظارات"), "النفي ما ينقلب إثبات")
        XCTAssertNil(clipPrompt("   "))
        XCTAssertEqual(clipPrompt("فستان خزعبلي")?.unknown, ["خزعبلي"])
    }

    /// النموذج الحقيقي: يشتغل فقط لما CLIP_DIR يأشر على مجلد فيه الملفات (فحص يدوي على CI، مو كل مرة).
    func testRealModel() async throws {
        guard let path = ProcessInfo.processInfo.environment["CLIP_DIR"] else { throw XCTSkip("CLIP_DIR غير محدد") }
        let src = URL(fileURLWithPath: path)
        for f in ClipFiles.all { XCTAssertTrue(ClipFiles.check(f, at: src.appendingPathComponent(f.path)), f.path) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clip-test")
        try await ClipFiles.compile(from: src, into: dir)
        XCTAssertTrue(ClipFiles.ready(dir))
        let t = try XCTUnwrap(ClipTokenizer(merges: String(contentsOf: src.appendingPathComponent("merges.txt"), encoding: .utf8)))
        XCTAssertEqual(Array(t.encode("a photo of a woman in a red dress").prefix(12)), [49406, 320, 1125, 539, 320, 2308, 530, 320, 736, 2595, 49407, 0])
        XCTAssertEqual(Array(t.encode("blonde hair, blue eyes!").prefix(8)), [49406, 10711, 2225, 267, 1746, 3095, 256, 49407])
        XCTAssertEqual(Array(t.encode("it's 2024 café").prefix(9)), [49406, 585, 568, 273, 271, 273, 275, 15304, 49407])
        let m = ClipModel(dir: dir)
        var ix = PhotoIndex()
        for (name, r, g, b) in [("red", 0.9, 0.05, 0.05), ("green", 0.05, 0.7, 0.1), ("blue", 0.05, 0.1, 0.9)] {
            let c = CGContext(data: nil, width: 400, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
            ix.add(name, try XCTUnwrap(try m.embed(try XCTUnwrap(c.makeImage()))))
        }
        for name in ["red", "green", "blue"] {
            let q = try XCTUnwrap(try m.embed("a plain \(name) background"))
            let hits = ix.search(q)
            print("clip", name, hits.map(\.score))
            XCTAssertEqual(hits.first?.key, PhotoIndex.key(name))
        }
    }
}
