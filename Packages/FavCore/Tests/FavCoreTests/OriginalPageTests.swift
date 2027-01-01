import XCTest
@testable import FavCore

final class OriginalPageTests: XCTestCase {
    func testReadsTitleAndLength() {
        let html = """
        <html><head><title>Golden Hour - Blue Room Official</title><meta property="og:title" content="Join now"/>
        <script type="application/ld+json">{"@context":"x","@graph":[{"@type":"VideoObject","name":"Golden Hour by the Sea","duration":"PT0H34M12S"}]}</script></head><body></body></html>
        """
        XCTAssertEqual(OriginalPage.read(html, known: "golden hour by sea", names: ["Ana Vale"], studio: "Blue Room"), .init(title: "Golden Hour by the Sea", sec: 2052))
        let plain = "<title>Golden Hour | Blue Room</title><h1>Golden Hour</h1><p>Length: <b>41:07</b></p>"
        XCTAssertEqual(OriginalPage.read(plain, known: "Golden Hour", names: [], studio: "Blue Room"), .init(title: "Golden Hour", sec: 2467))
        XCTAssertEqual(OriginalPage.seconds("<div>Runtime 28 min</div>"), 1680)
        XCTAssertEqual(OriginalPage.seconds(#"<meta property="og:video:duration" content="62">"#), 0, "إعلان")
    }
    func testWrongTitlesAreNotBelieved() {
        XCTAssertFalse(OriginalPage.believable("Join Blue Room today", known: "Golden Hour", names: ["Ana Vale"]))
        XCTAssertFalse(OriginalPage.believable("Our newest videos", known: "Golden Hour", names: ["Ana Vale"]))
        XCTAssertTrue(OriginalPage.believable("Ana Vale meets the sea", known: "Ana Vale", names: ["Ana Vale"]))
        XCTAssertEqual(OriginalPage.clean("Golden Hour &amp; Co - Blue Room", studio: "BlueRoom"), "Golden Hour & Co")
        XCTAssertEqual(OriginalPage.clean("Part One - Part Two", studio: "Blue Room"), "Part One - Part Two")
    }
    func testOnlyOriginalPages() {
        XCTAssertFalse(OriginalPage.isOriginal("https://stashdb.org/scenes/1")); XCTAssertFalse(OriginalPage.isOriginal("https://studio.example/"))
        XCTAssertFalse(OriginalPage.isOriginal("http://studio.example/scene/1")); XCTAssertTrue(OriginalPage.isOriginal("https://www.studio.example/scene/1"))
        XCTAssertEqual(OriginalPage.stashURLs(#"{"data":{"findScene":{"urls":[{"url":"https://www.iafd.com/title/1"},{"url":"https://studio.example/v/2"}]}}}"#), ["https://studio.example/v/2"])
    }
    func testTheKeyStaysAndHisOwnTitleIsKept() {
        var w: JSONObject = ["t": "golden hour", "s": "Blue Room", "d": "2025-02-03", "du": 30, "u": "https://studio.example/v/2"]
        let p0 = Performer(["id": "a", "name": "Ana Vale", "birth": "1995-02-03", "works": .array([.object(w)])])
        let before = groupWorks([p0])[0]
        OriginalPage.apply(.init(title: "Golden Hour by the Sea", sec: 2052), to: &w)
        let after = groupWorks([Performer(["id": "a", "name": "Ana Vale", "birth": "1995-02-03", "works": .array([.object(w)])])])[0]
        XCTAssertEqual(before.key, after.key); XCTAssertEqual(after.t, "Golden Hour by the Sea"); XCTAssertEqual(after.du, 34); XCTAssertEqual(after.od, 2052)
        XCTAssertEqual(w["t"]?.text, "golden hour")
        XCTAssertEqual(OriginalPage.next([before], after: [:], now: 5, today: "2026-01-01")?.key, before.key)
        XCTAssertNil(OriginalPage.next([before], after: [before.key: 9], now: 5, today: "2026-01-01"))
    }
}
