import SwiftUI
import FavCore

/// يفتح صفحة كل عمل في موقعه الأصلي (موقع الاستديو) ويعرف عنوانه ومدته. لحاله، واحد ورا الثاني على الواي فاي، وكل صفحة مرة.
/// صفحة تطلب تحقق أو دخول ما نقراها، وموقعها يرتاح يوم.
@MainActor @Observable final class OriginalPages {
    static let shared = OriginalPages()
    private struct Book: Codable { var after: [String: Int64] = [:]; var tries: [String: Int] = [:]; var titles = 0, lengths = 0, read = 0 }
    @ObservationIgnored private var book = Book()
    @ObservationIgnored private var resting: [String: Date] = [:]
    @ObservationIgnored private var running = false
    private(set) var status = ""

    private var ready: Bool {
        let info = ProcessInfo.processInfo
        return UIApplication.shared.applicationState == .active && !DataSaver.expensive && !info.isLowPowerModeEnabled && info.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    func loop(_ m: AppModel) async {
        guard !running, !DemoData.enabled else { return }
        running = true; defer { running = false }
        book = WatchFiles.read("original_pages.json", Book.self) ?? Book()
        say()
        try? await Task.sleep(for: .seconds(90))
        while !Task.isCancelled {
            guard Enricher.on(m), ready else { try? await Task.sleep(for: .seconds(20)); continue }
            let works = m.works, after = book.after, now = nowMs(), today = todayStr()
            guard let g = await Task.detached(priority: .utility, operation: { OriginalPage.next(works, after: after, now: now, today: today) }).value else { try? await Task.sleep(for: .seconds(900)); continue }
            await one(g, m)
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func one(_ g: FavCore.WorkGroup, _ m: AppModel) async {
        let day: Int64 = 86_400_000
        var urls = [g.u].filter(OriginalPage.isOriginal)
        if urls.isEmpty, g.u.hasPrefix("https://stashdb.org/scenes/") {
            guard let raw = await SiteNames.ask(OriginalPage.stashQuery, ["id": String(g.u.dropFirst("https://stashdb.org/scenes/".count))]) else { later(g.key, 2 * day); return }
            urls = OriginalPage.stashURLs(raw)
        }
        guard let s = urls.first, let u = URL(string: s), let host = u.host?.lowercased() else { later(g.key, 120 * day); return }   // ما لها صفحة معروفة
        if let t = resting[host], t > Date() { later(g.key, day); return }
        var r = URLRequest(url: u, timeoutInterval: 20)
        r.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse else { failed(g.key); return }
        if [401, 403, 429, 451, 503].contains(h.statusCode) { resting[host] = Date().addingTimeInterval(86_400); failed(g.key); return }
        guard (200...299).contains(h.statusCode), d.count < 6_000_000 else { failed(g.key); return }
        let html = String(decoding: d.prefix(2_500_000), as: UTF8.self), names = g.who.map(\.name), known = g.t, studio = g.s
        let f = await Task.detached(priority: .utility) { OriginalPage.read(html, known: known, names: names, studio: studio) }.value
        book.read += 1
        if f != .init() {
            let cur = m.work(g.key) ?? g
            let lib = Dictionary(m.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            m.save(applyToGroup(cur, in: lib) { OriginalPage.apply(f, to: &$0) }, by: .enrich)
            if f.sec > 0 { book.lengths += 1 }
            if !f.title.isEmpty { book.titles += 1 }
        }
        later(g.key, (f.sec > 0 ? 400 : 90) * day)
    }
    private func failed(_ k: String) { let n = (book.tries[k] ?? 0) + 1; book.tries[k] = n; later(k, Int64(min(n * n, 60)) * 3 * 86_400_000) }
    private func later(_ k: String, _ ms: Int64) { book.after[k] = nowMs() + ms; WatchFiles.write("original_pages.json", book, delay: 4); say() }
    private func say() { status = book.read == 0 ? "ما بدا للحين" : "قريت \(book.read) صفحة: \(book.lengths) مدة و\(book.titles) عنوان" }
}
