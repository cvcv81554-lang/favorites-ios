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
        XCTAssertEqual(pressCategory("Jane Doe Signs Exclusive Contract"), "signing")
        XCTAssertEqual(pressCategory("Weather report"), "news")
        XCTAssertEqual(pressCategory("Jane Doe Stars in New Scene for Studio X"), "release")
    }

    /// الأخبار الحقيقية تبقى، وإعلانات الأعمال والكتالوج تُحذف (عناوين مخترعة بأسلوب مواقع المجال).
    func testClassifierKeepsRealNewsDropsReleases() {
        let keep: [(String, String)] = [
            ("Jane Doe Nominated for Best Actress", "award"),
            ("Jane Doe Wins Award for Best Scene", "award"),                 // كلمة قوية تغلب «مشهد»
            ("Jane Doe Retires From Adult Entertainment", "career"),
            ("Jane Doe Makes Comeback After 3-Year Hiatus", "career"),
            ("Jane Doe Sits Down With Podcast Host", "interview"),
            ("Q&A: Jane Doe on Her First Year", "interview"),
            ("Jane Doe Inks Deal With Talent Agency", "signing"),
            ("Studio X Names Jane Doe Its Newest Contract Star", "signing"),
            ("Jane Doe Parts Ways With Studio X", "move"),
            ("Jane Doe Launches Clothing Line", "venture"),
            ("Jane Doe Makes Directorial Debut", "venture"),
            ("Jane Doe to Appear at Exxxotica Booth", "event"),
            ("Jane Doe Set for Feature Dancing Weekend in Vegas", "event"),
            ("Jane Doe Announces Engagement", "announce"),
            ("مقابلة مع جين دو عن بدايتها", "interview"),
            ("جين دو تعلن اعتزالها", "career"),
            ("جين دو فازت بجائزة أفضل ممثلة", "award"),
        ]
        for (t, k) in keep { XCTAssertEqual(classifyPress(t), k, t) }
        let drop = [
            "Jane Doe Stars in New Scene for Studio X",
            "Award-Winning Jane Doe Headlines Studio X Feature",
            "Studio X Releases 'Title 4' Starring Jane Doe",
            "Jane Doe, John Roe Pair Up in Latest Release",
            "Studio X Debuts New Series With Jane Doe",
            "Contract Star Jane Doe Stars in New Movie",
            "This Week's Top 10 Bestsellers",
            "Behind the Scenes With Jane Doe",
            "Trailer: Jane Doe in Title",
            "مشهد جديد لجين دو مع استوديو إكس",
            "فيلم جديد من بطولة جين دو",
        ]
        for t in drop { XCTAssertNil(classifyPress(t), t) }
        // عنوان محايد + نبذة عن مشهد ⇒ يُحذف؛ ونبذة فيها خبر حقيقي ⇒ يبقى بنوعه
        XCTAssertNil(classifyPress("Jane Doe Goes Big", summary: "Her new scene for Studio X is out now."))
        XCTAssertEqual(classifyPress("Jane Doe Goes Big", summary: "She was nominated for three awards."), "award")
        // منشورات الحسابات: صارم — بلا كلمة واضحة لا يظهر
        XCTAssertNil(classifyPress("Good morning everyone, love you all", strict: true))
        XCTAssertEqual(classifyPress("See you at the AVN Expo this week, booth 412!", strict: true), "event")
        XCTAssertNil(classifyPress("New scene out now with @studio", strict: true))
    }

    func testShorterNameInsideLongerNameDoesNotMatch() {
        let ann = Performer(["birth": "1990-01-01", "id": "a", "name": "Ann Smith", "fav": true])
        let mary = Performer(["birth": "1990-01-01", "id": "m", "name": "Mary Ann Smith", "fav": true])
        let item = FeedItem(title: "Mary Ann Smith Retires", link: "https://e.com/1", date: "2026-12-01", summary: "", source: "S")
        XCTAssertEqual(matchPress([item], lib: [ann, mary], since: "2026-11-01").map { $0.1.id }, ["m"])
        // الاسم الأول وحده لا يطابق
        let item2 = FeedItem(title: "Mary talks retirement", link: "https://e.com/2", date: "2026-12-01", summary: "", source: "S")
        XCTAssertTrue(matchPress([item2], lib: [ann, mary], since: "2026-11-01").isEmpty)
        // القاصر/بلا تاريخ ميلاد لا تُطابق أبدًا
        let noBirth = Performer(["id": "x", "name": "Kim Example", "fav": true])
        let item3 = FeedItem(title: "Kim Example Interview", link: "https://e.com/3", date: "2026-12-01", summary: "", source: "S")
        XCTAssertTrue(matchPress([item3], lib: [noBirth], since: "2026-11-01", followOnly: false).isEmpty)
    }

    func testStoriesDedupeAcrossSources() {
        let jane = Performer(["birth": "1990-01-01", "id": "j", "name": "Jane Doe", "rating": 2])
        let items = [
            FeedItem(title: "Jane Doe Wins Best Newcomer at Awards", link: "https://xbiz.example/1", date: "2026-12-02", summary: "", source: "XBIZ"),
            FeedItem(title: "Jane Doe wins Best Newcomer at the awards", link: "https://avn.example/9", date: "2026-12-03", summary: "", source: "AVN"),
            FeedItem(title: "Jane Doe Stars in New Scene", link: "https://avn.example/10", date: "2026-12-03", summary: "", source: "AVN"),
            FeedItem(title: "Industry Group Announces Safety Summit", link: "https://xbiz.example/2", date: "2026-12-01", summary: "", source: "XBIZ"),
        ]
        let s = pressStories(items, lib: [jane], since: "2026-11-01")
        XCTAssertEqual(s.count, 2)                               // المكرر اندمج، والمشهد انحذف
        let award = s.first { $0.category == "award" }
        XCTAssertEqual(Set(award?.sources ?? []), ["XBIZ", "AVN"])
        XCTAssertEqual(award?.performerIds, ["j"])             // المكتبة كلها (مو بس المفضلة)
        XCTAssertTrue(s.contains { $0.performerIds.isEmpty })   // خبر عام يبقى لعرض «الكل»
    }

    func testGoogleNewsCleaning() {
        let raw = [FeedItem(title: "Jane Doe Opens Up About Retirement - Example Times", link: "https://news.google.com/a", date: "2026-12-01", summary: "x", source: "Google News"),
                   FeedItem(title: "ジェーン 記事", link: "https://news.google.com/b", date: "2026-12-01", summary: "", source: "Google News")]
        let c = cleanGoogleNews(raw)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].title, "Jane Doe Opens Up About Retirement")
        XCTAssertEqual(c[0].source, "Example Times")
        let jane = Performer(["birth": "1990-01-01", "id": "j", "name": "Jane Doe", "fav": true])
        XCTAssertNotNil(googleNewsURL(jane))
        XCTAssertNil(googleNewsURL(Performer(["birth": "1990-01-01", "id": "m", "name": "Mononym", "fav": true])))
        XCTAssertEqual(googleNewsTargets([jane], checked: ["j": 1000], now: 2000).count, 0)   // فُحصت قريب
        XCTAssertEqual(googleNewsTargets([jane], checked: [:], now: 2000).map(\.id), ["j"])
    }

    func testDates() {
        XCTAssertEqual(feedDay("Tue, 01 Dec 2026 23:30:00 GMT"), "2026-12-01")
        XCTAssertEqual(feedDay("2026-11-05"), "2026-11-05")
        XCTAssertEqual(feedDay("garbage"), "")
    }
}
