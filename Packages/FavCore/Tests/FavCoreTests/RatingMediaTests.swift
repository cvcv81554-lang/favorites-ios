import XCTest
@testable import FavCore

/// نظام التقييم 2.0 — المرحلة الثانية: اختيار مراجع كل معيار، الرفض (العمر/الهوية/الصريح/الإعدادات)، الاستبعاد والتثبيت، التكرار، يوتيوب.
final class RatingMediaTests: XCTestCase {
    let subj = MediaSubject(id: "p", birth: "1996-03-01", careerStart: 2014)
    var st: RatingSettings { var s = RatingSettings(); s.photos = 4; s.videos = 2; return s }

    func photo(_ id: String, date: String = "2020-01-01", source: String = "stash", types: [String] = [], verified: Bool = true) -> MediaItem {
        var m = MediaItem(id: id, url: "https://stashdb.org/i/\(id).jpg", source: source)
        m.date = date; m.types = types; m.verified = verified
        return m
    }
    /// تحليل «وجه واضح» لكل صورة (بصمات مختلفة).
    func faces(_ ids: [String]) -> [String: MediaAnalysis] {
        var out: [String: MediaAnalysis] = [:]
        for (i, id) in ids.enumerated() { out[id] = ana(frame: "face", dh: UInt64(0x9E37_79B9_7F4A_7C15) &* UInt64(i + 1)) }
        return out
    }
    func ana(frame: String, faces: Int = 1, people: Int = 1, faceSize: Double = 0.3, sharp: Double = 800, dh: UInt64, yaw: String = "F") -> MediaAnalysis {
        var a = MediaAnalysis(); a.frame = frame; a.faces = faces; a.people = people; a.faceSize = faceSize; a.sharp = sharp
        a.w = 1200; a.h = 1600; a.dh = String(dh, radix: 16); a.dhm = String(~dh, radix: 16); a.yaw = yaw
        return a
    }

    func testAgeIdentityExplicitAndSettingRejected() {
        let items = [
            photo("ok"),
            photo("young", date: "2013-05-01"),          // قبل الـ18
            photo("undated", date: ""),                  // بدون تاريخ: بدأت 2014 (عمرها 18) ⇒ ما نقدر نتأكد ⇒ ما نقدر نتأكد
            photo("other", verified: false),             // مو مرتبط بسجلها
            photo("nude", types: ["nude"]),
            photo("work", source: "work"),               // صور الأعمال مطفية
        ]
        let an = faces(items.map(\.id))
        let g = selectGallery(items: items, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "beauty", settings: st)
        XCTAssertEqual(g.photos.map(\.id), ["ok"])
        XCTAssertEqual(g.rejected[.age], 2)
        XCTAssertEqual(g.rejected[.identity], 1)
        XCTAssertEqual(g.review.map(\.id), ["other"])
        XCTAssertEqual(g.rejected[.explicit], 1)
        XCTAssertEqual(g.rejected[.setting], 1)
        var on = st; on.workMedia = true
        XCTAssertTrue(selectGallery(items: items, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "beauty", settings: on).photos.contains { $0.id == "work" })
    }

    func testUndatedAcceptedWhenCareerStartedAfter18() {
        let s = MediaSubject(id: "p", birth: "1990-01-01", careerStart: 2012)
        let g = selectGallery(items: [photo("u", date: "")], analyses: faces(["u"]), subject: s, feedback: MediaFeedback(), criterion: "beauty", settings: st)
        XCTAssertEqual(g.photos.count, 1)
    }

    func testFramesPerCriterionAndGroups() {
        let items = [photo("face"), photo("full"), photo("group")]
        let an: [String: MediaAnalysis] = [
            "face": ana(frame: "face", dh: 0x0F0F_0F0F_0F0F_0F0F),
            "full": ana(frame: "full", faceSize: 0.05, dh: 0xF0F0_F0F0_F0F0_F0F0),
            "group": ana(frame: "half", faces: 2, people: 2, dh: 0x1234_5678_9ABC_DEF0),
        ]
        let legs = selectGallery(items: items, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "legs", settings: st)
        XCTAssertEqual(legs.photos.map(\.id), ["full"])          // معايير الجسم الكامل
        let face = selectGallery(items: items, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "face", settings: st)
        XCTAssertEqual(face.photos.first?.id, "face")
        XCTAssertFalse(face.photos.contains { $0.id == "group" })  // أكثر من شخص
        XCTAssertEqual(face.rejected[.group], 1)
    }

    func testDuplicatesKeepOneAndMirrorCounts() {
        let h: UInt64 = 0xAAAA_5555_AAAA_5555
        var mirror = ana(frame: "face", dh: 0x1111_2222_3333_4444); mirror.dhm = String(h, radix: 16)
        let an = ["a": ana(frame: "face", dh: h), "b": ana(frame: "face", sharp: 300, dh: h ^ 0b11), "c": mirror]
        let g = selectGallery(items: [photo("a"), photo("b"), photo("c")], analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "face", settings: st)
        XCTAssertEqual(g.photos.count, 1)
        XCTAssertEqual(g.rejected[.duplicate], 2)
    }

    func testPinsFirstAndExclusionScopes() {
        var fb = MediaFeedback()
        fb.pin("b", "beauty")
        fb.exclude("c", .notForCriterion, criterion: "beauty")
        fb.exclude("d", .notHer, criterion: "beauty", hash: "ff")
        let items = ["a", "b", "c", "d"].map { photo($0) }
        let an = faces(["a", "b", "c", "d"])
        let g = selectGallery(items: items, analyses: an, subject: subj, feedback: fb, criterion: "beauty", settings: st)
        XCTAssertEqual(g.photos.first?.id, "b")
        XCTAssertTrue(g.photos.first!.pinned)
        XCTAssertFalse(g.photos.contains { $0.id == "c" || $0.id == "d" })
        // «مو مناسب للمعيار» يخص معياره بس
        let other = selectGallery(items: items, analyses: an, subject: subj, feedback: fb, criterion: "hair", settings: st)
        XCTAssertTrue(other.photos.contains { $0.id == "c" })
        XCTAssertFalse(other.photos.contains { $0.id == "d" })
        // نفس الصورة «مو لها» من مصدر ثاني ما ترجع (بالبصمة)
        let twin = photo("e")
        let g2 = selectGallery(items: [twin], analyses: ["e": ana(frame: "face", dh: 0xff)], subject: subj, feedback: fb, criterion: "beauty", settings: st)
        XCTAssertTrue(g2.photos.isEmpty)
        // التراجع
        fb.restore("d", hash: "ff")
        XCTAssertFalse(fb.isExcluded("d", criterion: "beauty"))
        // الحفظ والقراءة
        XCTAssertEqual(MediaFeedback(raw: fb.json), fb)
    }

    func testDiversityAndSeenPenalty() {
        // 3 صور من نفس الجلسة (نفس التاريخ) وصورة من جلسة ثانية: الثانية تطلع بين أول اثنين
        let items = [photo("s1", date: "2021-02-02"), photo("s2", date: "2021-02-02"), photo("s3", date: "2021-02-02"), photo("x", date: "2019-07-07")]
        var one = st; one.photos = 2
        let g = selectGallery(items: items, analyses: faces(items.map(\.id)), subject: subj, feedback: MediaFeedback(), criterion: "beauty", settings: one)
        XCTAssertTrue(g.photos.contains { $0.id == "x" })
        // اللي انعرض أمس ينزل
        let now: Int64 = 1_800_000_000_000
        let seen = ["x": now - 86_400_000]
        let g2 = selectGallery(items: [photo("x"), photo("y")], analyses: faces(["x", "y"]), subject: subj, feedback: MediaFeedback(), criterion: "beauty", settings: one, seen: seen, now: now)
        XCTAssertEqual(g2.photos.first?.id, "y")
    }

    func testUncheckedPhotosWaitAndFrameMustFit() {
        let items = [photo("a"), photo("b")]
        let g = selectGallery(items: items, analyses: [:], subject: subj, feedback: MediaFeedback(), criterion: "beauty", settings: st)
        XCTAssertTrue(g.photos.isEmpty)          // ما انفحصت ⇒ ما تنعرض
        XCTAssertEqual(g.pendingAnalysis, 2)
        var fb = MediaFeedback(); fb.pin("a", "beauty")
        XCTAssertEqual(selectGallery(items: items, analyses: [:], subject: subj, feedback: fb, criterion: "beauty", settings: st).photos.map(\.id), ["a"])   // المثبتة تبقى
        // صورة جسم كامل ما تطلع للوجه، وصورة وجه ما تطلع للأرجل، وصورة بدون شخص ما تطلع أبدًا
        var none = ana(frame: "none", faces: 0, people: 0, dh: 7)
        none.faceSize = 0
        let an = ["a": ana(frame: "full", faceSize: 0.06, dh: 0x1234_5678_9ABC_DEF0), "b": ana(frame: "face", dh: 0x5A5A_3C3C_C3C3_A5A5), "c": none]   // بصمات مختلفة (مو نفس الصورة)
        let all = items + [photo("c")]
        XCTAssertEqual(selectGallery(items: all, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "face", settings: st).photos.map(\.id), ["b"])
        XCTAssertEqual(selectGallery(items: all, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "legs", settings: st).photos.map(\.id), ["a"])
        XCTAssertEqual(selectGallery(items: all, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: "perf", settings: st).photos.count, 2)
    }

    func testVideosOnlyForCriteriaThatWantThem() {
        var yt = MediaItem(id: "yt:abcdefghijk", url: "https://www.youtube.com/watch?v=abcdefghijk", source: "youtube")
        yt.kind = .youtube; yt.date = "2022"
        XCTAssertEqual(selectGallery(items: [yt], analyses: [:], subject: subj, feedback: MediaFeedback(), criterion: "charisma", settings: st).videos.count, 1)
        XCTAssertEqual(selectGallery(items: [yt], analyses: [:], subject: subj, feedback: MediaFeedback(), criterion: "legs", settings: st).videos.count, 0)
        var off = st; off.youtube = false
        XCTAssertEqual(selectGallery(items: [yt], analyses: [:], subject: subj, feedback: MediaFeedback(), criterion: "charisma", settings: off).videos.count, 0)
    }

    func testYouTubeParseAndAccept() {
        let html = #"var ytInitialData = {"videoRenderer":{"videoId":"abcdefghijk","thumbnail":{},"title":{"runs":[{"text":"Jane Doe Interview \u0026 Q\u0026A"}]},"ownerText":{"runs":[{"text":"Some Show"}]},"publishedTimeText":{"simpleText":"3 years ago"},"lengthText":{"accessibility":{"accessibilityData":{"label":"12 minutes"}},"simpleText":"12:05"}}},{"videoRenderer":{"videoId":"zzzzzzzzzzz","title":{"runs":[{"text":"Jane compilation"}]},"publishedTimeText":{"simpleText":"Streamed 2 years ago"}}}"#
        let now = ISO8601DateFormatter().date(from: "2026-06-01T00:00:00Z")!
        let hits = parseYouTubeResults(html, now: now)
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits[0].title, "Jane Doe Interview & Q&A")
        XCTAssertEqual(hits[0].published, "2022")
        XCTAssertEqual(hits[0].seconds, 725)
        XCTAssertEqual(hits[1].published, "2023")
        let items = youtubeItems(hits, names: ["Jane Doe"])
        XCTAssertEqual(items.map(\.id), ["yt:abcdefghijk"])      // الثاني بدون اسمها كامل ولا «مقابلة»
        XCTAssertEqual(items.first?.kind, .youtube)
    }

    func testSettingsRoundTrip() {
        var s = RatingSettings(); s.photos = 12; s.workMedia = true; s.slideSeconds = 5; s.youtube = false
        XCTAssertEqual(RatingSettings(s.json), s)
        XCTAssertFalse(RatingSettings().workMedia)   // مطفية من البداية
        XCTAssertEqual(RatingSettings().slideSeconds, 6)
        XCTAssertEqual(RatingSettings(["ss": 3]).slideSeconds, 6)   // حفظ قديم للافتراضي ⇒ الجديد
    }

    func testCriteriaOrderCoversAll16Once() {
        let all = Set((Performer.criteria + Performer.bodyDetails).map(\.0))
        XCTAssertEqual(Set(ratingCriteriaOrder), all)
        XCTAssertEqual(ratingCriteriaOrder.count, 16)
    }
}
