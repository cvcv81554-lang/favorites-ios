import XCTest
@testable import FavCore

final class AlertsTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-23T12:00:00Z")!
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func p(_ id: String, birth: String = "1995-01-01", fav: Bool = true, works: [JSONValue] = []) -> Performer {
        Performer(["id": .string(id), "name": .string("Name \(id)"), "birth": .string(birth), "fav": .bool(fav), "works": .array(works)])
    }
    private func item(_ id: String, _ k: AlertKind = .work, who: String = "Ana", at: Int64? = nil) -> AlertItem {
        AlertItem(id: id, kind: k, who: who, text: "T\(id)", target: "w:\(id)", at: at ?? Int64(now.timeIntervalSince1970 * 1000))
    }

    func testFirstRunIsQuietThenOneDigestAndNeverTwice() {
        var cfg = AlertSettings(); cfg.quiet = false
        let first = planAlerts([item("1"), item("2")], scanned: [.work], state: AlertState(), cfg: cfg, now: now, calendar: cal)
        XCTAssertTrue(first.digests.isEmpty, "القديم وقت التشغيل الأول مو خبر")
        let second = planAlerts([item("1"), item("2"), item("3"), item("4")], scanned: [.work], state: first.state, cfg: cfg, now: now, calendar: cal)
        XCTAssertEqual(second.digests.count, 1)
        XCTAssertEqual(second.digests[0].count, 2)
        XCTAssertEqual(second.digests[0].target, "sec:notify")
        let third = planAlerts([item("3"), item("4")], scanned: [.work], state: second.state, cfg: cfg, now: now, calendar: cal)
        XCTAssertTrue(third.digests.isEmpty)
        XCTAssertEqual(AlertState(json: third.state.json), third.state)
        XCTAssertEqual(third.state.log.count, 2)
    }

    func testPrivateTextHidesNamesAndMergesKinds() {
        var cfg = AlertSettings(); cfg.quiet = false
        let base = planAlerts([], scanned: Set(AlertKind.allCases), state: AlertState(), cfg: cfg, now: now, calendar: cal).state
        let l = [item("1", who: "Secret Name"), item("2", .site, who: "Secret Name"), item("a", .app, who: "")]
        let r = planAlerts(l, scanned: [], state: base, cfg: cfg, now: now, calendar: cal).digests
        XCTAssertEqual(r.count, 2, "واحد لكل المحتوى وواحد للنسخة")
        XCTAssertEqual(r[0].body, "عندك جديد في التطبيق")
        XCTAssertFalse(r.contains { $0.title.contains("Secret") || $0.body.contains("Secret") || $0.body.contains("T1") })
        cfg.details = true
        let d = planAlerts(l, scanned: [], state: base, cfg: cfg, now: now, calendar: cal).digests
        XCTAssertEqual(d.count, 3)
        XCTAssertTrue(d[0].title.contains("Secret Name")); XCTAssertEqual(d[0].target, "w:1")
    }

    func testTurnedOffKindDoesNotFloodLater() {
        var cfg = AlertSettings(); cfg.quiet = false; cfg.off = [.work]
        let base = planAlerts([], scanned: [.work], state: AlertState(), cfg: cfg, now: now, calendar: cal).state
        let off = planAlerts([item("1")], scanned: [.work], state: base, cfg: cfg, now: now, calendar: cal)
        XCTAssertTrue(off.digests.isEmpty)
        cfg.off = []
        XCTAssertTrue(planAlerts([item("1")], scanned: [.work], state: off.state, cfg: cfg, now: now, calendar: cal).digests.isEmpty)
    }

    func testQuietHoursWaitForTheirEnd() {
        var cfg = AlertSettings(); cfg.quietFrom = 23; cfg.quietTo = 9
        func at(_ s: String) -> Date? { cfg.quietEnd(ISO8601DateFormatter().date(from: s)!, calendar: cal) }
        XCTAssertNil(at("2026-12-23T12:00:00Z"))
        XCTAssertEqual(at("2026-12-23T23:30:00Z"), ISO8601DateFormatter().date(from: "2026-12-24T09:00:00Z"))
        XCTAssertEqual(at("2026-12-24T03:00:00Z"), ISO8601DateFormatter().date(from: "2026-12-24T09:00:00Z"))
        cfg.quiet = false
        XCTAssertNil(at("2026-12-24T03:00:00Z"))
        XCTAssertEqual(AlertSettings(json: cfg.json), cfg)
    }

    func testWorkAlertsFollowGateAndIgnored() {
        func w(_ t: String, _ d: String, _ id: String) -> JSONValue { ["t": .string(t), "s": "Studio", "d": .string(d), "is": .string(id)] }
        let ana = p("a", works: [w("New One", "2026-12-20", "1"), w("Old", "2025-01-01", "2"), w("Later", "2027-02-01", "3")])
        let other = p("b", fav: false, works: [w("Not followed", "2026-12-21", "4")])
        let minor = p("m", birth: "2012-01-01", works: [w("Hidden", "2026-12-21", "5")])
        let nobirth = p("n", birth: "", works: [w("Unknown", "2026-12-21", "6")])
        var works = groupWorks([ana, other])
        var g = WorkGroup(key: "x"); g.t = "Mixed"; g.d = "2026-12-21"; g.who = [ana, minor]; works.append(g)
        var h = WorkGroup(key: "y"); h.t = "Mixed 2"; h.d = "2026-12-21"; h.who = [ana, nobirth]; works.append(h)
        XCTAssertEqual(workAlerts(works, studios: [], now: now).map(\.text), ["New One"])
        XCTAssertEqual(Set(workAlerts(works, studios: ["studio"], now: now).map(\.text)), ["New One", "Not followed"])
        var ig = Ignored(); ig.set("p:a", on: true)
        XCTAssertTrue(workAlerts(works, studios: [], ignored: ig, now: now).isEmpty)
        // نفس العمل من المصدر الثاني بمفتاح وتاريخ قريب: نفس المعرّف
        XCTAssertEqual(alertWorkId(title: "New One!", date: "2026-12-21", key: "ip:9"), alertWorkId(title: "new one", date: "2026-12-20", key: "is:1"))
    }

    func testTVAlertsNeedAKnownAdult() {
        let ana = p("a"), kid = p("k", birth: "2011-01-01")
        let lib = ["a": ana, "k": kid]
        func alert(_ o: JSONObject) -> TVAlert { TVAlert(json: .object(o))! }
        let l = [alert(["id": "1", "kind": "siteNew", "pid": "a", "page": "https://site.example/v/1", "title": "T", "at": 5]),
                 alert(["id": "2", "kind": "siteNew", "pid": "k", "title": "T"]), alert(["id": "3", "kind": "siteNew", "pid": "gone", "title": "T"]), alert(["id": "4", "kind": "found", "title": "T"])]
        let r = tvAlertItems(l, performer: { lib[$0] }, work: { _ in nil })
        XCTAssertEqual(r.map(\.id), ["tv|1"]); XCTAssertEqual(r[0].target, "site:https://site.example/v/1")
        XCTAssertNil(TVAlert(json: ["id": "9", "kind": "other"]))
    }

    func testStudioFeedNeedsPeople() {
        let feed: [String: [JSONObject]] = ["Blue Room": [["t": "A", "d": "2026-12-20", "is": "1", "who": ["X"]], ["t": "B", "d": "2026-12-20", "is": "2", "who": []]], "Other": [["t": "C", "d": "2026-12-20", "who": ["X"]]]]
        XCTAssertEqual(studioAlerts(feed, studios: ["blue room"], now: now).map(\.text), ["A"])
    }

    func testReleaseVersions() {
        let v = releaseVersion(["name": "Favorites native · 3.0.256", "body": "Build 3.0.256"])
        XCTAssertEqual(v?.version, "3.0.256"); XCTAssertEqual(v?.build, 256)
        XCTAssertNil(releaseVersion(["name": "latest"]))
        XCTAssertTrue(isNewer("3.0.256", than: "3.0.99")); XCTAssertFalse(isNewer("3.0.256", than: "3.0.256")); XCTAssertFalse(isNewer("1.0.2", than: "dev"))
    }
}
