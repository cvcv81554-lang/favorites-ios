import XCTest
@testable import FavCore

/// قاعدة القوائم: اللي شافه ما يتحرك. نفس حالات tv/.../watch/ListHoldTest.kt.
final class ListHoldTests: XCTestCase {
    private func e(_ p: String, _ others: String...) -> BrowseEntry {
        var x = BrowseEntry(id: "site:" + p, title: p)
        x.page = p
        x.siteHit = SiteHit(siteId: "eporner", title: p, page: p, others: others.map { SiteHit(siteId: "redtube", title: $0, page: $0) })
        return x
    }
    private func pages(_ l: [BrowseEntry]) -> String { l.map { String($0.id.dropFirst(5)) }.joined(separator: " ") }
    private func held(_ l: [BrowseEntry]) -> ListHold { var h = ListHold(); h.take(l, key: "k", moving: false); return h }

    func testBestOrderUntilHeMoves() {
        var h = held([e("a"), e("b")])
        h.take([e("x"), e("b"), e("a")], key: "k", moving: false)
        XCTAssertEqual(pages(h.shown), "x b a"); XCTAssertEqual(h.fresh, 0)
    }

    func testWavesGoAfterWhatHeSaw() {
        var h = held([e("a"), e("b"), e("c")])
        h.take([e("x"), e("c"), e("a"), e("b")], key: "k", moving: true)
        XCTAssertEqual(pages(h.shown), "a b c x"); XCTAssertEqual(h.fresh, 1)
        h.take([e("y"), e("x"), e("c"), e("a"), e("b"), e("z")], key: "k", moving: true)
        XCTAssertEqual(pages(h.shown), "a b c x y z"); XCTAssertEqual(h.fresh, 2)
        // يطلبها هو
        h.take([e("y"), e("x"), e("c"), e("a"), e("b"), e("z")], key: "k", moving: false)
        XCTAssertEqual(pages(h.shown), "y x c a b z"); XCTAssertEqual(h.fresh, 0)
    }

    func testMoreAtTheEndIsNotWorthReordering() {
        var h = held([e("a"), e("b")])
        h.take([e("a"), e("b"), e("c")], key: "k", moving: true)
        XCTAssertEqual(pages(h.shown), "a b c"); XCTAssertEqual(h.fresh, 0)
    }

    func testCopyMergesIntoTheCardHeSaw() {
        var h = held([e("a"), e("b"), e("c")])
        h.take([e("y", "b"), e("a"), e("c")], key: "k", moving: true)
        XCTAssertEqual(pages(h.shown), "a b c"); XCTAssertEqual(h.shown[1].page, "y")
        // بطاقتين شافهم صاروا فيديو واحد: ولا وحدة تختفي من تحته
        h.take([e("a", "c"), e("y", "b")], key: "k", moving: true)
        XCTAssertEqual(pages(h.shown), "a b c")
        h.take([e("a", "c"), e("y", "b")], key: "k", moving: true, hidden: ["c"])
        XCTAssertEqual(pages(h.shown), "a b")
    }

    func testHiddenCardGivesItsPlaceToANewOne() {
        var h = held([e("a"), e("b"), e("c")])
        h.take([e("a"), e("c")], key: "k", moving: true, all: [e("a"), e("c")])
        XCTAssertEqual(pages(h.shown), "a c")
        h = held([e("a"), e("b"), e("c")])
        h.take([e("n"), e("a"), e("c"), e("m")], key: "k", moving: true)
        XCTAssertEqual(pages(h.shown), "a n c m")
    }

    func testCardThatNoLongerFitsTheFilterStays() {
        var h = held([e("a"), e("b"), e("c")])
        var b = e("b"); b.seen = true
        h.take([e("a"), e("c")], key: "k", moving: true, all: [e("a"), b, e("c")])
        XCTAssertEqual(pages(h.shown), "a b c"); XCTAssertTrue(h.shown[1].seen)
    }

    func testAnotherChoiceStartsOver() {
        var h = held([e("a"), e("b"), e("c")])
        h.take([e("c"), e("a")], key: "other", moving: true)
        XCTAssertEqual(pages(h.shown), "c a"); XCTAssertEqual(h.key, "other")
    }

    func testNeverTwiceTheSameCard() {
        var h = held([e("a"), e("b")])
        h.take([e("b", "a"), e("a"), e("x", "b")], key: "k", moving: true)
        XCTAssertEqual(Set(h.shown.map(\.id)).count, h.shown.count)
    }

    func testSteadyOrder() {
        XCTAssertEqual(Steady.order([3, 1, 2], [1, 2, 9, 3, 8]) { $0 }, [3, 1, 2, 9, 8])
        XCTAssertEqual(Steady.order([3, 1, 2], [9, 2]) { $0 }, [2, 9])
        XCTAssertEqual(Steady.order([Int](), [2, 1]) { $0 }, [2, 1])
    }
}
