import Foundation

/// اللي نعرفه عن صفحة محفوظة: آخر نظرة، متى لقيناها محذوفة أول مرة، ومتى يئسنا منها (ما لها نسخة ثانية).
public struct RescueMark: Codable, Hashable, Sendable {
    public var at: Int64
    public var dead: Int64
    public var lost: Int64
    public init(at: Int64 = 0, dead: Int64 = 0, lost: Int64 = 0) { self.at = at; self.dead = dead; self.lost = lost }
}

/// متى ننظر لفيديو محفوظ، ومتى ينحسب محذوف، ووش يحل محله. نفس tv/.../sites/Rescue.kt (RescueRules).
public enum RescueRules {
    private static let day: Int64 = 24 * 3_600_000
    public static let perDay = 6
    public enum Look: Sendable { case alive, gone, unknown }

    public static func due(_ m: RescueMark?, now: Int64) -> Bool {
        guard let m else { return true }
        if m.lost > 0 { return now - m.at > 14 * day }
        if m.dead > 0 { return now / day != m.at / day }
        return now - m.at > 12 * day
    }

    /// أول واحد جا دوره: اللي كان محذوف آخر مرة، ثم اللي ما نظرنا له، ثم الأقدم. كم واحد في اليوم بس.
    public static func next(_ pages: [String], _ marks: [String: RescueMark], now: Int64) -> String? {
        if marks.values.filter({ $0.at / day == now / day }).count >= perDay { return nil }
        func doubtful(_ p: String) -> Bool { marks[p].map { $0.dead > 0 && $0.lost == 0 } ?? false }
        return pages.enumerated().filter { due(marks[$0.element], now: now) }.min { a, b in
            let x = doubtful(a.element), y = doubtful(b.element)
            if x != y { return x }
            let p = marks[a.element]?.at ?? 0, q = marks[b.element]?.at ?? 0
            return p != q ? p < q : a.offset < b.offset
        }?.element
    }

    /// بعد النظرة: العلامة الجديدة، وهل ندوّر له نسخة الحين (محذوف مرتين في يومين مختلفين).
    public static func seen(_ m: RescueMark?, _ look: Look, now: Int64) -> (mark: RescueMark, search: Bool) {
        var o = m ?? RescueMark()
        switch look {
        case .alive: return (RescueMark(at: now), false)
        case .unknown: o.at = o.dead == 0 ? now - 11 * day : now; return (o, false)   // بكرا مرة ثانية، وما يوقف اللي بعده
        case .gone:
            let again = o.dead > 0 && o.dead / day != now / day
            o.at = now
            if o.dead == 0 { o.dead = now }
            return (o, again)
        }
    }

    private static let goneRx = #"(?i)\b(?:video|content|page|movie|clip)\b[^.<]{0,60}\b(?:has been|was|is|been)\b[^.<]{0,30}\b(?:removed|deleted|disabled|no longer available|unavailable|not available|not found|inactive|taken down)\b|\b(?:video|page) not found\b|\bthis video (?:does not|doesn.t) exist\b|\berror 404\b|\b404 not found\b"#
    private static let elsewhere = #"(?i)not available in your (?:country|region|location)|verify your age|log ?in to|sign ?in to|premium|members only|private video"#

    /// صفحة انفتحت وفيديوها انحذف (ما لقينا فيها رابط تشغيل): تقولها، أو الموقع رجّعنا للرئيسية. جدار الدولة أو العمر أو الحساب مو حذف.
    public static func removed(asked: String, final: String, html: String) -> Bool {
        let title = rx1(#"(?is)<title[^>]*>(.*?)</title>"#, html) ?? ""
        let bare = rxReplace(#"(?is)<script\b.*?</script>|<style\b.*?</style>|<!--.*?-->|<[^>]+>"#, String(html.prefix(400_000)), " ")
        let text = String(rxReplace(#"\s+"#, bare, " ").prefix(4000))
        if rxHas(elsewhere, title) || rxHas(elsewhere, String(text.prefix(1500))) { return false }
        if !SiteParse.path(asked).isEmpty, SiteParse.path(final).isEmpty, !final.isEmpty,
           SiteCatalog.baseDomain(SiteCapture.host(asked)) == SiteCatalog.baseDomain(SiteCapture.host(final)) { return true }
        return rxHas(goneRx, title) || rxHas(goneRx, text)
    }

    /// نفس الفيديو أكيد: نفس الطول، لها، ونفس العنوان. الأوضح أول.
    public static func replacement(_ lost: SiteHit, _ hits: [SiteHit], hers: (SiteHit) -> Bool, dead: (String) -> Bool = { _ in false }) -> SiteHit? {
        if lost.durSec < 60 { return nil }
        var seen = Set<String>()
        let all = hits.flatMap(\.copies).filter { seen.insert($0.page).inserted }
        let noise = HitRules.noise(all), key = HitRules.Key(lost, noise: noise, picture: false)
        let slack = max(3, lost.durSec / 100)
        var ok: [SiteHit] = []
        for h in all {
            if h.page == lost.page || dead(h.page) || h.durSec <= 0 || abs(h.durSec - lost.durSec) > slack { continue }
            if HitRules.mix(h.title) || !hers(h) { continue }
            if sameTitle(key, HitRules.Key(h, noise: noise, picture: false)) { ok.append(h) }
        }
        var best = ok.max { a, b in
            let x = SiteChoice.quality(a), y = SiteChoice.quality(b)
            return x != y ? x < y : a.score < b.score
        }
        best?.others = []
        return best
    }
    /// أشد من [HitRules.sameVideo]: كلمتين تخصه على الأقل وثلاثة أرباعها.
    private static func sameTitle(_ a: HitRules.Key, _ b: HitRules.Key) -> Bool {
        let least = min(a.words.count, b.words.count)
        return a.numbers == b.numbers && least >= 2 && a.words.intersection(b.words).count * 4 >= least * 3
    }
}
