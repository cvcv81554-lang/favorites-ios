import XCTest
@testable import FavCore

final class RatingRegionsTests: XCTestCase {
    /// واقفة قدام: صورة 1000×2000.
    let front: [String: MediaPoint] = [
        "nose": .init(0.5, 0.12), "lEye": .init(0.52, 0.11), "rEye": .init(0.48, 0.11), "neck": .init(0.5, 0.2),
        "lSh": .init(0.62, 0.22), "rSh": .init(0.38, 0.22), "lHip": .init(0.57, 0.5), "rHip": .init(0.43, 0.5), "root": .init(0.5, 0.5),
        "lKnee": .init(0.56, 0.7), "rKnee": .init(0.44, 0.7), "lAnkle": .init(0.55, 0.92), "rAnkle": .init(0.45, 0.92),
    ]
    let face = MediaBox(x: 0.42, y: 0.07, w: 0.16, h: 0.08)

    func testStandingFront() {
        let m = bodyMap(joints: front, face: face, yaw: "F", aspect: 0.5)
        XCTAssertEqual(m.view, "front"); XCTAssertTrue(m.ankles && m.knees)
        XCTAssertEqual(Set(m.regions.keys), ["face", "hair", "chest", "waist", "hips", "legs", "figure"])
        let y = { (k: String) in m.regions[k]!.midY }
        XCTAssertTrue(y("face") < y("chest") && y("chest") < y("waist") && y("waist") < y("hips") && y("hips") < y("legs"))
        for (k, b) in m.regions { XCTAssertEqual(b, b.clamped, k); XCTAssertEqual(b.midX, 0.5, accuracy: 0.03, k) }
        XCTAssertGreaterThan(m.regions["figure"]!.h, 0.8)
    }

    func testBackAndSide() {
        var j = front; for k in ["nose", "lEye", "rEye"] { j[k] = nil }
        j["lSh"] = front["rSh"]; j["rSh"] = front["lSh"]; j["lHip"] = front["rHip"]; j["rHip"] = front["lHip"]
        XCTAssertEqual(bodyMap(joints: j, face: nil, yaw: "-", aspect: 0.5).view, "back")
        j["lSh"] = .init(0.51, 0.22); j["rSh"] = .init(0.49, 0.22); j["lHip"] = .init(0.51, 0.5); j["rHip"] = .init(0.49, 0.5)
        XCTAssertEqual(bodyMap(joints: j, face: nil, yaw: "P", aspect: 0.5).view, "side")
    }

    /// مفاصل ناقصة: الوجه بس، أو قص من تحت الصدر ⇒ المناطق الغايبة ما تنحسب.
    func testMissingJoints() {
        XCTAssertEqual(Set(bodyMap(joints: [:], face: face, yaw: "F", aspect: 0.7).regions.keys), ["face", "hair"])
        XCTAssertTrue(bodyMap(joints: [:], face: nil, yaw: "-", aspect: 0.7).regions.isEmpty)
        let bust: [String: MediaPoint] = ["neck": .init(0.5, 0.5), "lSh": .init(0.75, 0.55), "rSh": .init(0.25, 0.55)]
        let m = bodyMap(joints: bust, face: MediaBox(x: 0.35, y: 0.1, w: 0.3, h: 0.3), yaw: "F", aspect: 0.8)
        XCTAssertNil(m.regions["legs"]); XCTAssertNil(m.regions["hips"]); XCTAssertNil(m.regions["waist"]); XCTAssertNotNil(m.regions["chest"])
    }

    /// مستلقية: المناطق على طول الجسم مو تحت بعض.
    func testLyingDown() {
        let j: [String: MediaPoint] = ["lSh": .init(0.3, 0.45), "rSh": .init(0.3, 0.65), "lHip": .init(0.55, 0.48), "rHip": .init(0.55, 0.6), "lKnee": .init(0.72, 0.5), "lAnkle": .init(0.9, 0.52)]
        let m = bodyMap(joints: j, face: nil, yaw: "-", aspect: 1.5)
        XCTAssertLessThan(m.regions["chest"]!.midX, m.regions["hips"]!.midX)
        XCTAssertLessThan(m.regions["hips"]!.midX, m.regions["legs"]!.midX)
    }

    func testCropPlacement() {
        // المنطقة تظهر كاملة داخل الإطار، والصورة تغطيه
        let b = MediaBox(x: 0.3, y: 0.45, w: 0.4, h: 0.2)
        let p = cropPlacement(imageW: 1500, imageH: 2250, frameW: 360, frameH: 440, box: b, maxScale: 1.2)
        XCTAssertLessThanOrEqual(b.w * 1500 * p.scale, 360.01); XCTAssertLessThanOrEqual(b.h * 2250 * p.scale, 440.01)
        XCTAssertGreaterThanOrEqual(p.x + b.x * 1500 * p.scale, -0.01); XCTAssertGreaterThanOrEqual(p.y + b.y * 2250 * p.scale, -0.01)
        XCTAssertLessThanOrEqual(p.x, 0); XCTAssertGreaterThanOrEqual(p.x + 1500 * p.scale, 359.99)
        // صورة صغيرة ما تنكبّر زيادة، ومنطقة = الصورة كاملة ⇒ عرض كامل
        XCTAssertEqual(cropPlacement(imageW: 300, imageH: 400, frameW: 360, frameH: 440, box: MediaBox(x: 0.4, y: 0.4, w: 0.1, h: 0.1), maxScale: 1.2).scale, 1.2, accuracy: 0.001)
        XCTAssertEqual(cropPlacement(imageW: 1000, imageH: 1000, frameW: 360, frameH: 440, box: MediaBox(x: 0, y: 0, w: 1, h: 1), maxScale: 9).scale, 0.36, accuracy: 0.001)
    }
}

/// متى نعيد طلب كل مصدر، ووش يبقى لما يفشل.
final class RatingSourceStateTests: XCTestCase {
    let day: Int64 = 86_400_000, t0: Int64 = 1_800_000_000_000
    func item(_ id: String, rec: String? = nil) -> MediaItem { var m = MediaItem(id: id, url: "https://example.com/\(id)", source: "stash"); m.rec = rec; return m }

    func testFailureIsNotNoResults() {
        var s = MediaSourceState()
        XCTAssertTrue(s.due(sig: "a", now: t0))
        s.apply(MediaFetch(failed: true), sig: "a", now: t0)
        XCTAssertFalse(s.due(sig: "a", now: t0 + 60_000))
        XCTAssertTrue(s.due(sig: "a", now: t0 + 2 * 60_000))         // مو بعد أسبوع
        s.retryNow(); XCTAssertTrue(s.due(sig: "a", now: t0 + 1000))  // الشبكة رجعت
        s.apply(MediaFetch(items: []), sig: "a", now: t0)             // «ما فيه نتائج» فعلًا
        XCTAssertFalse(s.failing)
        XCTAssertFalse(s.due(sig: "a", now: t0 + 6 * day)); XCTAssertTrue(s.due(sig: "a", now: t0 + 7 * day))
        XCTAssertTrue(s.due(sig: "a", now: t0 + 1, force: true)); XCTAssertTrue(s.due(sig: "b", now: t0 + 1))
    }

    func testFailureKeepsLastGoodItems() throws {
        var s = MediaSourceState()
        s.apply(MediaFetch(items: [item("1", rec: "x"), item("2", rec: "y")], done: ["x", "y"]), sig: "a", now: t0)
        s.apply(MediaFetch(failed: true), sig: "a", now: t0 + 8 * day)
        XCTAssertEqual(s.items.map(\.id), ["1", "2"])
        // سجل نجح وسجل فشل: الناجح يتبدّل والفاشل يبقى
        s.apply(MediaFetch(items: [item("3", rec: "x")], failed: true, done: ["x"]), sig: "a", now: t0 + 9 * day)
        XCTAssertEqual(s.items.map(\.id), ["3", "2"])
        XCTAssertTrue(s.retain(["x"]))                                // «y» تعلّم مو لها
        XCTAssertEqual(s.items.map(\.id), ["3"])
        XCTAssertEqual(try JSONDecoder().decode(MediaSourceState.self, from: JSONEncoder().encode(s)), s)
    }

    func testPlansFollowSettingsAndRecords() {
        let p = Performer(["id": "1", "name": "Test Person", "aliases": "Solo, Other Name", "stashIds": .array(["s1", "s2"])])
        var st = RatingSettings()
        let a = mediaSourcePlans(p, settings: st)
        XCTAssertEqual(a.map(\.name), ["stash", "tpdb", "work", "youtube"])
        XCTAssertEqual(a[3].recs, ["Test Person", "Other Name"])
        XCTAssertFalse(a[2].enabled); XCTAssertTrue(a[3].enabled)
        st.workMedia = true; st.youtube = false
        let b = mediaSourcePlans(p, settings: st)
        XCTAssertTrue(b[2].enabled); XCTAssertFalse(b[3].enabled)
        let wrong = mediaSourcePlans(p.with(["notHer": .array(["s:s1"])]), settings: st)
        XCTAssertNotEqual(wrong[0].sig, a[0].sig); XCTAssertEqual(wrong[0].recs, ["s2"])
    }

    /// صورة بمكتبتك وموجودة في المصدر: تبقى مكتبتك وتاخذ تاريخه (حماية العمر أدق).
    func testLibraryTakesSourceDate() {
        var l = MediaItem(id: "l:1", url: "https://example.com/1", source: "library"); l.origin = "lib"
        var r = item("1"); r.url = l.url; r.date = "2010-01-01"; r.types = ["front"]; r.width = 900; r.height = 1200
        let m = mergeMedia(library: [l], remote: [r, item("2")])
        XCTAssertEqual(m.map(\.id), ["l:1", "2"])
        XCTAssertEqual(m[0].date, "2010-01-01"); XCTAssertEqual(m[0].types, ["front"]); XCTAssertEqual(m[0].width, 900)
    }
}
