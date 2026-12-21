import XCTest
@testable import FavCore

/// تكرار الصور والمقاطع بين الـ16 معيار في جلسة تقييم كاملة (صور تجريبية بلا روابط حقيقية).
final class RatingAuditTests: XCTestCase {
    struct RNG { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
    let subj = MediaSubject(id: "p", birth: "1990-01-01", careerStart: 2012)
    let body4 = ["figure", "waist", "hips", "legs"]

    func pool(face: Int, half: Int, full: Int, yt: Int = 5, trailers: Int = 0, seed: UInt64 = 42) -> ([MediaItem], [String: MediaAnalysis]) {
        var r = RNG(s: seed), items: [MediaItem] = [], an: [String: MediaAnalysis] = [:]
        let sides = ["front", "side", "back"]
        for (f, n) in [("face", face), ("half", half), ("full", full)] {
            for i in 0..<n {
                let id = "\(f)\(i)"
                var m = MediaItem(id: id, url: "https://example.com/\(id).jpg", source: "stash")
                m.date = "20\(15 + i % 9)-0\(1 + i % 9)-11"
                m.types = f == "face" ? ["headshot"] : f == "half" ? ["bust"] : ["full_body", sides[i % 3]]
                items.append(m)
                var a = MediaAnalysis(); a.frame = f; a.people = 1
                let noFace = f == "full" && i % 3 == 2
                a.faces = noFace ? 0 : 1; a.faceSize = noFace ? 0 : (f == "face" ? 0.4 : f == "half" ? 0.16 : 0.07)
                a.faceQ = 0.5; a.sharp = 300 + Double(r.next() % 500); a.w = 1000; a.h = 1500
                let h = r.next(); a.dh = String(h, radix: 16); a.dhm = String(r.next(), radix: 16); a.yaw = ["F", "T", "P"][i % 3]
                func box(_ y: Double, _ h: Double) -> MediaBox { MediaBox(x: 0.25, y: y, w: 0.5, h: h) }
                if !noFace { a.regions["face"] = box(0.05, a.faceSize * 1.6); a.regions["hair"] = box(0, min(1, a.faceSize * 2.8)) }
                if f == "half" { a.regions["chest"] = box(0.4, 0.3); a.regions["waist"] = box(0.65, 0.3); a.view = sides[i % 2] }
                if f == "full" {
                    a.regions["chest"] = box(0.2, 0.15); a.regions["waist"] = box(0.32, 0.14); a.regions["hips"] = box(0.42, 0.18)
                    a.regions["legs"] = box(0.5, 0.45); a.regions["figure"] = box(0.02, 0.95); a.view = sides[i % 3]; a.ankles = true
                }
                an[id] = a
            }
        }
        for i in 0..<yt { var m = MediaItem(id: "yt\(i)", url: "https://example.com/yt\(i)", source: "youtube"); m.kind = .youtube; m.date = "2020"; m.title = i % 2 == 0 ? "Interview" : "Behind the scenes"; items.append(m) }
        for i in 0..<trailers { var m = MediaItem(id: "tr\(i)", url: "https://example.com/tr\(i)", source: "trailer"); m.kind = .video; m.date = "2020-01-01"; items.append(m) }
        return (items, an)
    }

    func plan(_ p: ([MediaItem], [String: MediaAnalysis]), fb: MediaFeedback = MediaFeedback(), st: RatingSettings = RatingSettings(), _ edit: (inout GalleryRequest) -> Void = { _ in }) -> [String: Gallery] {
        var rq = GalleryRequest(); rq.now = 1_800_000_000_000; edit(&rq)
        return allocateGalleries(items: p.0, analyses: p.1, subject: subj, feedback: fb, settings: st, request: rq)
    }
    func ids(_ g: Gallery?) -> [String] { (g?.photos ?? []).map(\.id) }
    /// كم مرة ظهرت كل صورة في المعايير كلها.
    func counts(_ o: [String: Gallery]) -> [String: Int] { o.values.flatMap { ids($0) }.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
    func report(_ label: String, _ o: [String: Gallery]) {
        for c in ratingCriteriaOrder { print("AUDIT \(label) \(c) photos=\(o[c]!.photos.count) reused=\(o[c]!.reused) videos=\(o[c]!.videos.map(\.id).joined(separator: ",")) \(ids(o[c]).joined(separator: " "))") }
    }

    /// صور كثيرة: ولا صورة تتكرر بين أي معيارين.
    func testLargePoolHasNoRepeats() {
        let p = pool(face: 40, half: 40, full: 60)
        let t = Date(); let o = plan(p); print("AUDIT plan seconds=\(Date().timeIntervalSince(t))")
        report("large", o)
        XCTAssertEqual(counts(o).values.max(), 1)
        for c in ratingCriteriaOrder { XCTAssertGreaterThanOrEqual(ids(o[c]).count, 5, c) }
    }

    /// ٣٦ صورة: معارض أقصر، والتكرار محدود، والقوام/الخصر/الأرداف/الأرجل ما تتطابق.
    func testMediumPool() {
        let o = plan(pool(face: 12, half: 12, full: 12)); report("medium", o)
        XCTAssertLessThanOrEqual(counts(o).values.max()!, 3)
        XCTAssertEqual(counts(o).count, 36)   // كل صورها تنعرض
        for c in ratingCriteriaOrder {
            XCTAssertGreaterThanOrEqual(ids(o[c]).count, 4, c)
            if o[c]!.reused > 0 { XCTAssertLessThanOrEqual(ids(o[c]).count, 6, c) }
        }
        assertBodyDiffers(o, maxShared: 2)
    }

    /// ١٨ صورة: ٤ صور لكل معيار بدل ١٠ مكررة، مع ملاحظة.
    func testSmallPool() {
        let o = plan(pool(face: 6, half: 6, full: 6)); report("small", o)
        for c in ratingCriteriaOrder { XCTAssertTrue((3...4).contains(ids(o[c]).count), "\(c) \(ids(o[c]).count)") }
        assertBodyDiffers(o, maxShared: 3)
        XCTAssertTrue(ratingCriteriaOrder.contains { galleryNote(o[$0]!, settings: RatingSettings()).contains("معيار ثاني") })
    }

    func assertBodyDiffers(_ o: [String: Gallery], maxShared: Int) {
        for i in 0..<4 { for k in (i + 1)..<4 {
            let a = Set(ids(o[body4[i]])), b = Set(ids(o[body4[k]]))
            XCTAssertLessThanOrEqual(a.intersection(b).count, maxShared, "\(body4[i])/\(body4[k])")
            XCTAssertNotEqual(a, b, "\(body4[i])/\(body4[k])")
        } }
    }

    /// صورة وحدة مناسبة ⇒ ما يطلع معرض فاضي لأي معيار تناسبه، وكل معيار يقرّب على منطقته.
    func testNeverEmptyAndFocusPerCriterion() {
        let p = pool(face: 0, half: 0, full: 1)
        let o = plan(p)
        for c in ["figure", "chest", "waist", "hips", "legs", "body"] { XCTAssertEqual(ids(o[c]), ["full0"], c); XCTAssertNotNil(o[c]!.photos[0].focus, c) }
        XCTAssertEqual(o["waist"]!.photos[0].focus, p.1["full0"]!.regions["waist"])
        XCTAssertNil(o["perf"]!.photos[0].focus)
        // مغبّشة وما فيه غيرها: تنعرض
        var blur = p; blur.1["full0"]!.sharp = 20
        XCTAssertEqual(ids(plan(blur)["legs"]), ["full0"])
        var both = pool(face: 0, half: 0, full: 2); both.1["full0"]!.sharp = 20
        XCTAssertEqual(ids(plan(both)["legs"]), ["full1"])
    }

    /// القاعدة نفسها تفرّق حتى لو كل معيار لحاله: الأرداف من الخلف والجنب، والخصر من قدام.
    func testRulesDifferAlone() {
        let p = pool(face: 0, half: 12, full: 12)
        var st = RatingSettings(); st.photos = 4
        func alone(_ c: String) -> [String] { selectGallery(items: p.0, analyses: p.1, subject: subj, feedback: MediaFeedback(), criterion: c, settings: st).photos.map(\.id) }
        XCTAssertTrue(alone("hips").allSatisfy { p.1[$0]!.view == "back" }, "\(alone("hips"))")
        XCTAssertEqual(alone("waist").first.map { p.1[$0]!.view }, "front")
        XCTAssertFalse(alone("waist").contains { p.1[$0]!.view == "back" }, "\(alone("waist"))")
        XCTAssertTrue(Set(alone("waist")).isDisjoint(with: alone("hips")))
        XCTAssertFalse(selectGallery(items: p.0, analyses: p.1, subject: subj, feedback: MediaFeedback(), criterion: "chest", settings: RatingSettings()).photos.contains { p.1[$0.id]!.view == "back" })
        XCTAssertEqual(Set(alone("figure").map { p.1[$0]!.view }).count, 3)   // القوام من كل الجهات
    }

    func testStableWhileAnalysisProgresses() {
        let full = pool(face: 12, half: 12, full: 12)
        XCTAssertEqual(ratingCriteriaOrder.map { ids(plan(full)[$0]) }, ratingCriteriaOrder.map { ids(plan(full)[$0]) })
        // ترتيب المدخلات ما يغيّر النتيجة
        XCTAssertEqual(ids(plan((full.0.reversed(), full.1))["hips"]), ids(plan(full)["hips"]))
        // نص الصور انفحصت والمستخدم فتح «الجمال»: صورها تبقى مكانها بعد ما يكمّل الفحص
        let half = (full.0, full.1.filter { Int($0.key.filter(\.isNumber))! < 4 })
        let first = ids(plan(half)["beauty"])
        XCTAssertFalse(first.isEmpty)
        let later = plan(full) { $0.locked = ["beauty": first] }
        XCTAssertEqual(Array(ids(later["beauty"]).prefix(first.count)), first)
        XCTAssertGreaterThan(plan(half)["beauty"]!.pendingAnalysis, 0)
        XCTAssertEqual(later["beauty"]!.pendingAnalysis, 0)
    }

    func testShuffleBringsOtherPhotos() {
        let p = pool(face: 12, half: 12, full: 12)
        let cur = Set(ids(plan(p)["legs"]))
        let next = ids(plan(p) { $0.avoid = ["legs": cur] }["legs"])
        XCTAssertFalse(next.isEmpty)
        XCTAssertTrue(cur.isDisjoint(with: next), "\(cur) \(next)")
        // ما فيه غيرها ⇒ ترجع نفسها، مو فاضي
        let one = pool(face: 0, half: 0, full: 1)
        XCTAssertEqual(ids(plan(one) { $0.avoid = ["legs": ["full0"]] }["legs"]), ["full0"])
    }

    func testPinsAndExclusionsRespected() {
        let p = pool(face: 12, half: 12, full: 12)
        var fb = MediaFeedback()
        fb.pin("full3", "legs"); fb.pin("face1", "legs")
        fb.exclude("full5", .notForCriterion, criterion: "hips"); fb.exclude("full8", .never, criterion: "hips")
        let o = plan(p, fb: fb)
        XCTAssertEqual(Array(ids(o["legs"]).prefix(2)), ["full3", "face1"])
        XCTAssertTrue(o["legs"]!.photos[0].pinned)
        XCTAssertFalse(ids(o["hips"]).contains("full5"))
        XCTAssertNil(counts(o)["full8"])
        // المستبعد يفوز على «معروض الحين»
        XCTAssertFalse(ids(plan(p, fb: fb) { $0.locked = ["hips": ["full5", "full8"]] }["hips"]).contains { ["full5", "full8"].contains($0) })
        // المثبتة تبقى حتى لو نسختها الثانية أوضح
        var twin = p; twin.1["face2"]!.dh = twin.1["face1"]!.dh; twin.1["face2"]!.sharp = 5000
        XCTAssertTrue(ids(plan(twin, fb: fb)["legs"]).contains("face1"))
        // «رجّعها» بعد استبعاد بالبصمة
        var back = MediaFeedback(); back.hashes = [p.1["full1"]!.dh]
        XCTAssertNil(counts(plan(p, fb: back))["full1"])
        back.confirm("full1")
        XCTAssertNotNil(counts(plan(p, fb: back))["full1"])
    }

    func testClipsSpreadBeforeRepeating() {
        var st = RatingSettings(); st.workMedia = true
        for (yt, tr) in [(5, 0), (12, 0), (5, 6)] {
            let o = plan(pool(face: 2, half: 2, full: 2, yt: yt, trailers: tr), st: st)
            let want = ratingCriteriaOrder.filter { CriterionProfile.of($0).videos.contains("youtube") || (tr > 0 && !CriterionProfile.of($0).videos.isEmpty) }
            var n: [String: Int] = [:]
            for c in ratingCriteriaOrder { for v in o[c]!.videos { n[v.id, default: 0] += 1 } }
            print("AUDIT clips \(yt)/\(tr) \(want.map { "\($0)=" + o[$0]!.videos.map(\.id).joined(separator: ",") })")
            for c in want { XCTAssertFalse(o[c]!.videos.isEmpty, c) }
            XCTAssertLessThanOrEqual(n.values.max()!, yt + tr >= want.count ? 1 : 2, "\(yt)/\(tr)")
        }
        // نوع المقطع يناسب المعيار
        let o = plan(pool(face: 1, half: 0, full: 0, yt: 12))
        XCTAssertEqual(o["charisma"]!.videos.first?.item.title, "Interview")
        XCTAssertEqual(o["bold"]!.videos.first?.item.title, "Behind the scenes")
    }
}
