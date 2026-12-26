import XCTest
@testable import FavCore

/// قواعد المقاطع v5. نفس اختبارات التلفزيون (ClipRulesTest.kt). أسماء مخترعة.
final class ClipRulesTests: XCTestCase {
    private let names = ["Alina Vale", "Mira Stone"]
    private let photo: UInt64 = 0x0F0F_33CC_55AA_F00F
    /// 2026-06-10 12:00 UTC
    private let june = 1_781_092_800.0
    private let day = 86_400.0
    private func clip(_ text: String, who: [String] = ["a"], dur: Double = 20, ts: Double = 0, hash: UInt64? = nil) -> ClipFacts { ClipFacts(key: "c", text: text, who: who, dur: dur, ts: ts, hash: hash) }
    private func work(_ id: String, _ title: String, _ studio: String = "", who: [String] = ["a"], date: String = "", hash: UInt64? = nil, sec: Int = 1800) -> ClipMatch.Target {
        .init(id: id, title: title, studio: studio, who: who, date: date, hash: hash, sec: sec)
    }

    // MARK: العمل كامل

    func testFullTitleIsSure() {
        let l = [work("1", "Midnight Train Station"), work("2", "Golden Garden Party")]
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station with Alina Vale is out now!"), l, names: names), .sure("1"))
        XCTAssertEqual(ClipMatch.judge(clip("so happy #MidnightTrainStation"), l, names: names), .sure("1"), "وسم ملصوق")
        XCTAssertEqual(ClipMatch.judge(clip("the station had a train at midnight"), l, names: names), .near(["1"]), "نفس الكلمات مو ورا بعض: يختار هو")
        XCTAssertEqual(ClipMatch.judge(clip("good morning everyone"), l, names: names), .near([]))
    }

    func testShortTitleNeedsMore() {
        let l = [work("1", "Golden Hour", "Amber Gate", date: "2026-06-01")]
        XCTAssertEqual(ClipMatch.judge(clip("golden hour selfie"), l, names: names), .near(["1"]))
        XCTAssertEqual(ClipMatch.judge(clip("golden hour for @ambergate"), l, names: names), .sure("1"), "الاستديو في الحساب")
        XCTAssertEqual(ClipMatch.judge(clip("golden hour", ts: june), l, names: names), .sure("1"), "انتشر أيام صدوره")
        XCTAssertEqual(ClipMatch.judge(clip("golden hour", ts: june - 200 * day), l, names: names), .near(["1"]))
    }

    func testAnotherPerformerPartOrLengthIsNotSure() {
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station"), [work("1", "Midnight Train Station", who: ["b"])], names: names), .near([]))
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station", who: []), [work("1", "Midnight Train Station")], names: names), .near(["1"]), "ما نعرف مين في المقطع")
        let parts = [work("1", "Midnight Train Station"), work("2", "Midnight Train Station 2")]
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station 2 tonight"), parts, names: names), .sure("2"))
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station"), parts, names: names), .sure("1"))
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station 3"), parts, names: names), .near(["1", "2"]), "جزء ما عندنا")
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station", dur: 2400), [work("1", "Midnight Train Station")], names: names), .near([]), "المقطع أطول من العمل")
    }

    func testTwoSureIsNobody() {
        let l = [work("1", "Midnight Train Station", "Amber Gate"), work("2", "Midnight Train Station", "Old Mill"), work("3", "Midnight Garden"), work("4", "Train Ride")]
        XCTAssertEqual(ClipMatch.judge(clip("Midnight Train Station"), l, names: names), .near(["1", "2", "3"]), "ثلاثة بالكثير، الأقرب أول")
    }

    func testPictureNeedsASecondClue() {
        let close = photo ^ 0b11
        XCTAssertEqual(ClipMatch.judge(clip("new one", hash: photo), [work("1", "Golden Garden Party", hash: close)], names: names), .near(["1"]))
        XCTAssertEqual(ClipMatch.judge(clip("party time", hash: photo), [work("1", "Golden Garden Party", hash: close)], names: names), .sure("1"))
        XCTAssertEqual(ClipMatch.judge(clip("new one", hash: 0), [work("1", "Golden Garden Party", hash: 0)], names: names), .near([]), "صورة سودا ما تقول شي")
    }

    func testSearchPhrase() {
        XCTAssertEqual(ClipText.query("Alina Vale in “Late Night Library” — full video https://x.example/a", names: names), "late night library")
        XCTAssertEqual(ClipText.query("Out now! Rainy window morning with @mira #new", names: names), "rainy window morning")
        XCTAssertEqual(ClipText.query("link in bio", names: names), "")
        XCTAssertEqual(ClipText.hashtags("hi #BeachDay #solo_time #solo_time"), ["beach day", "solo time"])
        XCTAssertEqual(Set(ClipText.known(ClipFacts(key: "k", text: "relax #OilMassage", tags: ["Outdoors"]))), ["massage", "outdoor"])
    }

    func testGateIsTheSameForEverySource() {
        var s = ReelSignals(); s.aff = ["pf:no": -2, "pf:meh": -1.5]; s.clips = ["gone": ["h": 1]]
        func ok(_ c: ClipFacts, words: [String] = [], focus: String? = nil) -> Bool { ClipGate.allows(c, sig: s, words: words, ignored: ["skip"], focus: focus) }
        XCTAssertTrue(ok(clip("Sunny day"))); XCTAssertTrue(ok(clip("x", who: ["meh"])))
        XCTAssertFalse(ok(clip("Sunny day"), words: [" ", "sunny "]))
        XCTAssertFalse(ok(clip("x", who: ["a", "no"]))); XCTAssertTrue(ok(clip("x", who: ["no"]), focus: "no"))
        XCTAssertFalse(ok(clip("x", who: ["skip"]))); XCTAssertFalse(ok(ClipFacts(key: "gone")))
        XCTAssertFalse(ok(clip("she is 17 years old"), focus: "a"))
    }

    // MARK: الخلط

    private func cards(_ lane: ClipLane, _ n: Int, who: (Int) -> [String] = { _ in [] }) -> [ClipMix.Card] { (0..<n).map { .init("\(lane.rawValue)\($0)", lane, who($0)) } }

    func testMixTakesTurnsAndKeepsEachOrder() {
        let out = ClipMix.order([.accounts: cards(.accounts, 8), .library: cards(.library, 6), .glimpse: cards(.glimpse, 6)])
        XCTAssertEqual(out.count, 20); XCTAssertEqual(Set(out.map(\.key)).count, 20)
        for l in [ClipLane.accounts, .library, .glimpse] { let k = out.filter { $0.lane == l }.map(\.key); XCTAssertEqual(k, k.indices.map { "\(l.rawValue)\($0)" }) }
        XCTAssertEqual(Set(out.prefix(3).map(\.lane)).count, 3, "كل مصدر من البداية")
        XCTAssertEqual(out.prefix(10).filter { $0.lane == .accounts }.count, 4)
        for i in 2..<out.count { XCTAssertFalse(out[i].lane == out[i - 1].lane && out[i].lane == out[i - 2].lane, "\(i)") }
    }

    func testMixSpreadsPerformers() {
        let out = ClipMix.order([.accounts: cards(.accounts, 6) { $0 < 3 ? ["a"] : ["b\($0)"] }])
        XCTAssertEqual(out.count, 6)
        XCTAssertEqual(out.prefix(4).map(\.key), ["accounts0", "accounts3", "accounts4", "accounts1"])
    }

    func testMomentsNowAndThen() {
        let out = ClipMix.order([.accounts: cards(.accounts, 30), .moment: cards(.moment, 5)])
        let at = out.indices.filter { out[$0].lane == .moment }
        XCTAssertEqual(at, [5, 18, 31])
        XCTAssertEqual(ClipMix.order([.moment: cards(.moment, 2)]).count, 2, "ما فيه غيرها")
        let more = ClipMix.order([.accounts: cards(.accounts, 40), .moment: cards(.moment, 5)], before: Array(out.prefix(10)))
        XCTAssertFalse(more.contains { out.prefix(10).contains($0) }, "ما يعيد اللي قدامه")
        XCTAssertEqual(more.firstIndex { $0.lane == .moment }, 8, "يكمل العدّ من آخر لحظة")
    }

    // MARK: لحظات

    func testMomentClips() {
        var m = Moments()
        let now = june
        for (k, s) in [("x", 100.0), ("x", 900), ("y", 2), ("z", 50)] { m.add(k, item: ["key": .string(k)], at: s, label: s == 100 ? "بداية" : "", now: 5) }
        var l = MomentClips.pick(m, shown: [:], now: now)
        XCTAssertEqual(Set(l.map(\.item)), ["x", "y", "z"]); XCTAssertEqual(l.count, 3, "وحدة من كل فيديو")
        XCTAssertEqual(l.first { $0.item == "y" }?.start, 0); XCTAssertEqual(l.first { $0.item == "z" }?.start, 46); XCTAssertEqual(l[0].len, 20)
        XCTAssertEqual(l, MomentClips.pick(m, shown: [:], now: now + 60), "ثابت لليوم")
        l = MomentClips.pick(m, shown: ["mom:x@100": now - 86_400, "mom:z@50": now - 6 * 86_400], now: now)
        XCTAssertEqual(l.map(\.item), ["y", "z"], "طلعت أمس ترتاح، واللي ما طلعت أول")
        l = MomentClips.pick(m, shown: ["mom:x@100": now - 9 * 86_400], now: now) { $0 == "x" }
        XCTAssertEqual(l.map(\.second), [900])
    }

    // MARK: ذوق واحد

    func testClipTasteIsSmallAndNotCountedTwice() {
        var s = ReelSignals(); s.aff = ["pf:a": 2, "pf:b": 0.1, "pf:c": -2, "pf:soc:x:who": 2, "d1|pf:a": 2, "st:old mill": 2]
        XCTAssertEqual(OneTaste.clips(s), ["a": 0.2, "c": -0.2])
        XCTAssertEqual(OneTaste.joined(0.15, 0.1), 0.15); XCTAssertEqual(OneTaste.joined(-0.1, -0.2), -0.2); XCTAssertEqual(OneTaste.joined(0.2, -0.1), 0.1, accuracy: 1e-9)
        let p = Performer(["id": "a", "name": "Alina Vale", "birth": "1990-01-01"])
        var m = SiteMarks()
        for i in 0..<9 { m.played.append(.init(page: "p\(i)", title: "x", site: "s", watched: 1500, dur: 1800, who: ["a"], at: 1)) }
        let h = SiteHit(siteId: "q", title: "zzz", page: "z")
        let plain = SiteTaste(performers: [p], works: [], marks: m).of(h, who: ["a"]).score
        XCTAssertEqual(SiteTaste(performers: [p], works: [], marks: m, clips: ["a": 0.2]).of(h, who: ["a"]).score, plain, accuracy: 1e-9, "شافه كامل من المقطع: مرة وحدة")
        XCTAssertGreaterThan(SiteTaste(performers: [p], works: [], marks: SiteMarks(), clips: ["a": 0.2]).of(h, who: ["a"]).score, 0)
    }

    func testRatingsLiftClips() {
        var g = WorkGroup(key: "w"); g.r = 5; g.who = [Performer(["id": "a", "name": "A"])]
        var bad = WorkGroup(key: "v"); bad.r = 1; bad.who = [Performer(["id": "b", "name": "B"])]
        let t = OneTaste.works(buildWorkTaste([g, bad]))
        XCTAssertGreaterThan(t["a"] ?? 0, 0); XCTAssertLessThan(t["b"] ?? 0, 0); XCTAssertLessThanOrEqual(t["a"] ?? 9, 0.4)
        func c(_ k: String, _ v: Double) -> SocialCandidate { SocialCandidate(clip: SocialClip(key: k, platform: .x, handle: k, video: "https://v.example/\(k).mp4", ts: june), whoId: k, taste: v) }
        XCTAssertEqual(rankSocial([c("b", t["b"]!), c("a", t["a"]!)], sig: ReelSignals(), now: june, explore: 0).map(\.cand.whoId), ["a", "b"])
    }

    // MARK: المكرر

    private func copy(_ k: String, h: Int = 720, dur: Double = 12, hash: UInt64?, lib: Bool = false, video: String = "") -> ClipDupes.Copy {
        .init(ClipFacts(key: k, dur: dur, hash: hash, height: h), video: video, inLibrary: lib)
    }
    func testSameClipOnce() {
        let g = ClipDupes.groups([copy("low", h: 480, hash: photo), copy("best", h: 1080, dur: 12.8, hash: photo ^ 1), copy("other", hash: ~photo), copy("long", dur: 40, hash: photo)])
        XCTAssertEqual(g.map { $0.map(\.facts.key) }, [["best", "low"], ["other"], ["long"]])
        XCTAssertEqual(ClipDupes.groups([copy("hd", h: 1080, hash: photo), copy("hers", h: 720, hash: photo, lib: true)])[0].map(\.facts.key), ["hers", "hd"], "اللي نعرف إنه لها أول")
        XCTAssertEqual(ClipDupes.groups([copy("a", hash: 0), copy("b", hash: 0)]).count, 2, "صورة سودا")
        XCTAssertEqual(ClipDupes.groups([copy("a", dur: 0, hash: photo), copy("b", hash: photo ^ 7)]).count, 2, "مدة مجهولة تحتاج صورة أقرب")
        XCTAssertEqual(ClipDupes.groups([copy("a", hash: nil, video: "u"), copy("b", hash: nil, video: "u"), copy("c", hash: nil)]).count, 2)
    }

    func testCopySeenOrHiddenCountsForAll() {
        func c(_ k: String) -> SocialCandidate { SocialCandidate(clip: SocialClip(key: k, platform: .x, handle: k, video: "https://v.example/\(k).mp4", ts: june, dur: 9), whoId: "who") }
        let l = dedupeSocial([c("a"), c("b")], hashes: ["a": photo, "b": photo])
        XCTAssertEqual(l.count, 1); XCTAssertEqual(l[0].copies.map(\.key), ["b"])
        var s = ReelSignals(); s.clips["b"] = ["n": 1]
        XCTAssertEqual(rankSocial(l, sig: s, now: june).map(\.seen), [true]); XCTAssertTrue(socialStories(l, sig: s).isEmpty)
        s.clips["b"] = ["h": 1]
        XCTAssertTrue(rankSocial(l, sig: s, now: june).isEmpty)
    }

    // MARK: حول الصدور، المجموعات، الخلاصة، الجلسة

    func testAroundRelease() {
        let w = work("1", "Midnight Train Station", date: "2026-06-10")
        func c(_ k: String, _ d: Double, _ text: String = "", who: [String] = ["a"]) -> ClipFacts { ClipFacts(key: k, text: text, who: who, ts: d == 0 ? 0 : june + d * day) }
        let l = [c("far", -46), c("edge", 45), c("near", -3), c("named", 300, "Midnight Train Station again"), c("hers", 1, who: ["b"]), c("undated", 0)]
        XCTAssertEqual(ClipsAround.shelf(w, l, names: names), ["named", "near", "edge"])
        XCTAssertEqual(ClipsAround.shelf(work("1", "Midnight Train Station", date: "2026"), l, names: names), ["named"], "سنة بس: العنوان وحده")
        XCTAssertEqual(ClipsAround.shelf(w, l, names: names, limit: 1), ["named"])
    }

    func testSavedGroups() {
        func c(_ k: String, _ who: String, _ text: String) -> ClipFacts { ClipFacts(key: k, text: text, who: who.isEmpty ? [] : [who]) }
        let l = [c("1", "a", "#massage"), c("2", "b", "#massage #outdoor"), c("3", "b", "rough"), c("4", "", "hello"), c("5", "a", "#massage")]
        XCTAssertEqual(ClipGroups.make(l, by: .who), [.init(id: "a", keys: ["1", "5"]), .init(id: "b", keys: ["2", "3"]), .init(id: "", keys: ["4"])])
        XCTAssertEqual(ClipGroups.make(l, by: .tag), [.init(id: "massage", keys: ["1", "2", "5"]), .init(id: "", keys: ["3", "4"])], "وسم مرة وحدة مو مجموعة")
        XCTAssertEqual(ClipGroups.make(l, by: .mood, filed: ["5"]), [.init(id: "calm", keys: ["1", "2"]), .init(id: "wild", keys: ["3"]), .init(id: "", keys: ["4"])])
        XCTAssertNil(ClipGroups.mood([]))
    }

    func testDigestDay() {
        let zone = TimeZone(identifier: "Asia/Riyadh")!
        func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
        XCTAssertEqual(ClipDigest.week(at("2026-12-25T10:00:00Z"), zone: zone), "2026-12-25")
        XCTAssertEqual(ClipDigest.week(at("2026-12-26T10:00:00Z"), zone: zone), "2026-12-25", "السبت = خلاصة أمس")
        XCTAssertNil(ClipDigest.week(at("2026-12-24T20:00:00Z"), zone: zone)); XCTAssertEqual(ClipDigest.week(at("2026-12-24T21:30:00Z"), zone: zone), "2026-12-25", "بتوقيته هو")
        XCTAssertNil(ClipDigest.week(at("2026-12-27T10:00:00Z"), zone: zone))
    }

    func testDigestPick() {
        func i(_ k: String, _ who: String, _ s: Double, dur: Double = 60, ago: Double = 1) -> ClipDigest.Item { .init(ClipFacts(key: k, who: [who], dur: dur, ts: june - ago * day), score: s) }
        let l = [i("a1", "a", 9), i("a2", "a", 8), i("a3", "a", 7), i("b1", "b", 6), i("old", "b", 5, ago: 8), i("seen", "b", 5), i("long", "b", 5, dur: 400), i("z", "z", 5), i("b2", "b", 1), i("a4", "a", 0.5)]
        let out = ClipDigest.pick(l, hers: ["a", "b"], seen: ["seen"], now: june)
        XCTAssertEqual(Set(out), ["a1", "a2", "b1", "b2", "a3"], "خمس دقايق، واثنين لكل وحدة قبل الثالث")
        XCTAssertEqual(out.prefix(2), ["a1", "b1"], "مو نفسها ورا بعض")
        XCTAssertEqual(ClipDigest.pick(Array(l.prefix(2)), hers: ["a"], seen: [], now: june), [], "أقل من ثلاثة")
    }

    func testSession() {
        let c = ClipFacts(key: "k", text: "relax #OilMassage", who: ["a"], studio: "Old Mill", tags: ["Outdoors"])
        XCTAssertTrue(ClipSession.fits(c, kind: "pf", value: "a")); XCTAssertFalse(ClipSession.fits(c, kind: "pf", value: "b"))
        for v in ["massage", "#oil massage", "outdoors", "outdoor"] { XCTAssertTrue(ClipSession.fits(c, kind: "tg", value: v), v) }
        XCTAssertFalse(ClipSession.fits(c, kind: "tg", value: "solo"))
        XCTAssertEqual(ClipSession.stay(4), 12); XCTAssertEqual(ClipSession.stay(30), 30); XCTAssertEqual(ClipSession.stay(1800), 90); XCTAssertEqual(ClipSession.stay(.nan), 90)
    }
}
