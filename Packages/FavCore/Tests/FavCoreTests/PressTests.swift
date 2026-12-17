import XCTest
@testable import FavCore

/// أخبار الصحافة: قراءة RSS وAtom، التواريخ، المطابقة بالاسم الكامل فقط، والتصنيف. (عناوين مخترعة محايدة.)
final class PressTests: XCTestCase {
    let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel><title>Feed</title><link>https://example.com</link><description>d</description>
    <item><title>Jane Doe Wins Best Newcomer Award</title><link>https://example.com/a</link>
      <description><![CDATA[<p>Jane Doe was honored &amp; thanked fans.</p>]]></description>
      <pubDate>2026-12-02T18:34:00-08:00</pubDate><image><url>https://example.com/i.jpg</url><title>Image title</title></image><guid>1</guid></item>
    <item><title>Studio Launches New Line</title><link>https://example.com/b</link><description>Nothing about her.</description>
      <pubDate>Wed, 02 Dec 2026 18:34:00 GMT</pubDate></item>
    </channel></rss>
    """
    let atom = """
    <?xml version="1.0" encoding="utf-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom"><title>A</title>
    <entry><title>An Interview With Mary Ann Smith</title><link href="https://example.org/x"/><updated>2026-11-30T10:00:00Z</updated><summary>Talk.</summary></entry>
    </feed>
    """

    func testParseRSSAndAtom() {
        let r = parseFeed(Data(rss.utf8), source: "S")
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].title, "Jane Doe Wins Best Newcomer Award")   // لا يُستبدل بعنوان الصورة
        XCTAssertEqual(r[0].link, "https://example.com/a")
        XCTAssertEqual(r[0].date, "2026-12-03")   // 18:34 بتوقيت المحيط الهادئ = 3 ديسمبر UTC
        XCTAssertEqual(r[0].summary, "Jane Doe was honored & thanked fans.")
        XCTAssertEqual(r[1].date, "2026-12-02")
        let a = parseFeed(Data(atom.utf8), source: "A")
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a[0].link, "https://example.org/x")
        XCTAssertEqual(a[0].date, "2026-11-30")
    }

    func testMatchingIsWholeNameOnly() {
        let jane = Performer(["birth": "1990-01-01", "id": .string("j"), "name": .string("Jane Doe"), "fav": .bool(true)])
        let short = Performer(["birth": "1990-01-01", "id": .string("s"), "name": .string("Doe"), "fav": .bool(true)])   // اسم قصير واحد ⇒ لا يُطابق
        let janet = Performer(["birth": "1990-01-01", "id": .string("t"), "name": .string("Jane Do"), "fav": .bool(true)])  // جزء من كلمة ⇒ لا
        let notFollowed = Performer(["birth": "1990-01-01", "id": .string("n"), "name": .string("Mary Ann Smith"), "rating": .double(2)])
        let items = parseFeed(Data(rss.utf8), source: "S") + parseFeed(Data(atom.utf8), source: "A")
        let duplicate = notFollowed.with(["aliases": "Another Name،Jane Doe"])
        XCTAssertTrue(matchPress(items, lib: [jane, duplicate], since: "2026-11-01").isEmpty)
        let m = matchPress(items, lib: [jane, short, janet, notFollowed], since: "2026-11-01")
        XCTAssertEqual(m.map { $0.1.id }, ["j"])
        XCTAssertTrue(matchPress(items, lib: [jane], since: "2026-12-10").isEmpty)   // أقدم من الحد ⇒ لا
    }

    func testCategories() {
        XCTAssertEqual(pressCategory("Jane Doe Wins Best Newcomer Award"), "award")
        XCTAssertEqual(pressCategory("An Interview With Mary Ann Smith"), "interview")
        XCTAssertEqual(pressCategory("Jane Doe Announces Retirement"), "career")
        XCTAssertEqual(pressCategory("Jane Doe Signs Exclusive Contract"), "project")
        XCTAssertEqual(pressCategory("Weather report"), "news")
    }

    func testDates() {
        XCTAssertEqual(feedDay("Tue, 01 Dec 2026 23:30:00 GMT"), "2026-12-01")
        XCTAssertEqual(feedDay("2026-11-05"), "2026-11-05")
        XCTAssertEqual(feedDay("garbage"), "")
    }
}
