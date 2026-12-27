import XCTest
@testable import FavCore

/// نفس الأرقام في التلفزيون CaptionsTest.kt.
final class CaptionsTests: XCTestCase {
    func testTrack() {
        var t = CaptionTrack(key: "k", len: 100, lang: "en-US")
        XCTAssertEqual(t.gap(from: 10)?.from, 10)
        t.add([CaptionCue(12, 14, "b"), CaptionCue(10, 11, "a")], from: 10, to: 30)
        XCTAssertEqual(t.line(10.5), "a"); XCTAssertNil(t.line(11.5)); XCTAssertEqual(t.line(12), "b"); XCTAssertNil(t.line(5))
        XCTAssertEqual(t.gap(from: 10)?.from, 30); XCTAssertEqual(t.gap(from: 0)?.to, 10)
        t.add([CaptionCue(31, 32, "c")], from: 30, to: 98.5)
        XCTAssertEqual(t.heard, [[10, 98.5]]); XCTAssertNil(t.gap(from: 10))
        t.add([CaptionCue(12, 13, "new")], from: 11.5, to: 20)
        XCTAssertEqual(t.line(12.5), "new"); XCTAssertEqual(t.cues.count, 3)
        XCTAssertTrue(t.fits("k", 102)); XCTAssertFalse(t.fits("k", 110))
        t.add([], from: 0, to: 10)
        XCTAssertNil(t.gap(from: 0)); XCTAssertEqual(t.share, 0.985, accuracy: 0.001)
    }
    func testSentences() {
        let w = [CaptionWord("Do", 1, 1.2), CaptionWord("you", 1.3, 1.5), CaptionWord("want", 2.5, 2.8), CaptionWord("it?", 2.9, 3), CaptionWord("Oh.", 4, 4.2), CaptionWord("Yes", 6, 6.2)]
        XCTAssertEqual(CaptionCut.sentences(w).map(\.t), ["Do you want it?", "Yes"])
        let e = [CaptionWord("Good", 0, 0.4), CaptionWord("evening", 0.4, 1), CaptionWord("I", 1.7, 2), CaptionWord("was", 2, 2.3), CaptionWord("late", 2.3, 2.6), CaptionWord("Do", 3, 3.2), CaptionWord("you", 3.2, 3.4)]
        XCTAssertEqual(CaptionCut.sentences(e).map(\.t), ["Good evening I was late", "Do you"])
        let s = CaptionCut.spread([CaptionCue(0, 10, Array(repeating: "كلمة", count: 20).joined(separator: " ")), CaptionCue(12, 12.5, "نعم")])
        XCTAssertEqual(s.count, 3); XCTAssertEqual(s[0].s, 0); XCTAssertEqual(s[1].s, 5, accuracy: 0.6); XCTAssertEqual(s[2].e, 13.5, accuracy: 0.001)
        for i in 1..<s.count { XCTAssertLessThanOrEqual(s[i - 1].e, s[i].s + 0.001) }
        XCTAssertTrue(CaptionCut.spread([]).isEmpty)
    }
    func testPrompt() {
        XCTAssertTrue(CaptionPrompt.user(["Hi\nthere", "Go"], before: ["Before"]).hasSuffix("Translate these 2 lines:\n1|Hi there\n2|Go\n"))
        let r = CaptionPrompt.read("<think>1|لا</think>\nSure:\n1|أهلًا\n2. روح | الحين\n٣) نعم\n4|no\n9|زايد", count: 4)
        XCTAssertEqual(r, [0: "أهلًا", 1: "روح | الحين", 2: "نعم"])
        XCTAssertTrue(CaptionPrompt.read("", count: 3).isEmpty)
    }
    func testCut() {
        let w = [CaptionWord("Come", 1, 1.2), CaptionWord(" here.", 1.2, 1.5), CaptionWord(" Oh,", 2, 2.2), CaptionWord(" ah.", 2.3, 2.5), CaptionWord(" Are", 5, 5.2), CaptionWord(" you", 5.2, 5.4), CaptionWord(" ready", 7, 7.4)]
        let c = CaptionCut.cues(w)
        XCTAssertEqual(c.map(\.t), ["Come here.", "Are you", "ready"])
        XCTAssertEqual(c[0].e, 2.5, accuracy: 0.001); XCTAssertEqual(c[1].e, 6.5, accuracy: 0.001)
        XCTAssertTrue(CaptionCut.cues([]).isEmpty)
    }
}
