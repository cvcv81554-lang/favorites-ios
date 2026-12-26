import XCTest
@testable import FavCore

final class UsualStartTests: XCTestCase {
    func testLearnsAfterFourSimilar() {
        XCTAssertNil(UsualStart.place([60, 62, 58]))
        XCTAssertEqual(UsualStart.place([60, 62, 58, 65]), 62)
        XCTAssertEqual(UsualStart.place([0, 60, 62, 58, 65, 0]), 62)
        XCTAssertNil(UsualStart.place([10, 60, 120, 200]))
        XCTAssertNil(UsualStart.place([60, 62, 58, 65, 0, 0, 0]))   // بطّل يقدّم
    }
    func testStudioBeforeSiteAndShortVideos() {
        var u = UsualStart()
        for _ in 0..<4 { u.note(["s:a"], 40); u.note(["t:b"], 90) }
        XCTAssertEqual(u.start(["t:b", "s:a"], length: 1800), 90)
        XCTAssertEqual(u.start(["t:none", "s:a"]), 40)
        XCTAssertNil(u.start(["s:a"], length: 300))
        XCTAssertEqual(UsualStart(json: u.json), u)
        XCTAssertEqual(UsualStart.studio("Blue Room"), UsualStart.studio("blue room"))
        XCTAssertNil(UsualStart.studio(" "))
    }
    private func run(_ w: StartWatch, _ times: [Double]) -> Int? {
        var w = w
        for t in times { if let r = w.tick(t) { return r } }
        return nil
    }
    private func play(_ from: Double, _ n: Int) -> [Double] { (1...n).map { from + Double($0) } }

    func testWatchFindsWhereHeSettles() {
        XCTAssertEqual(run(StartWatch(at: 0, usual: false), play(0, 25)), 0)
        XCTAssertEqual(run(StartWatch(at: 0, usual: false), play(0, 5) + play(40, 3) + play(74, 25)), 75)
        XCTAssertNil(run(StartWatch(at: 75, usual: true), play(75, 60)))
        XCTAssertEqual(run(StartWatch(at: 75, usual: true), play(75, 4) + play(0, 25)), 0)   // «من البداية»
        XCTAssertEqual(run(StartWatch(at: 0, usual: false), play(0, 3) + play(1500, 25)), 0)   // راح للنص: مو مقدمة
        XCTAssertNil(run(StartWatch(at: 0, usual: false), play(0, 10)))
    }
}
