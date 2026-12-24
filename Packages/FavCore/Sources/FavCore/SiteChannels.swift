import Foundation

/// قناة أو استديو أو صاحب فيديوهات في موقع: صفحته واسمه.
public struct SiteChannel: Hashable, Sendable {
    public var url: String
    public var title: String
    public init(_ url: String, _ title: String) { self.url = url; self.title = title }
}

/// يطلع القناة من صفحة فيديو ومن رابط ملصوق. نفس tv/.../sites/Channels.kt.
public enum SiteChannels {
    /// أنواع الصفحات، الأحسن أول: صفحة الاستديو تقول أكثر من حساب اللي رفع.
    private static let kinds = ["channels", "channel", "studios", "studio", "paysites", "paysite", "sites", "site", "networks", "network", "producers", "producer", "sponsors", "sponsor", "series",
                                "creators", "creator", "model", "pornstar-channels", "profiles", "profile", "users", "user", "members", "member", "uploader", "uploaders"]
    private static let pathRx = "(?i)^/(?:[a-z]{2}/)?(" + kinds.joined(separator: "|") + ")/([A-Za-z0-9%._~+-]{2,80})(?:/([A-Za-z0-9%._~+-]{2,80}))?/?$"
    private static let link = #"(?is)<a\b[^>]{0,400}?href\s*=\s*["']([^"'\s]{4,300})["'][^>]{0,400}>(.{0,400}?)</a>"#
    private static let spank = #"(?i)^/[a-z0-9]{2,6}/(channel|creator)/([A-Za-z0-9%._~+-]{2,80})/?$"#
    private static let notOne: Set<String> = ["all", "top", "new", "popular", "top-rated", "most-viewed", "most-popular", "most-subscribed", "newest", "latest", "trending", "login", "signup", "sign-up", "register",
                                              "videos", "search", "upload", "a-z", "recent", "rating", "alphabetical", "categories", "country", "male", "female", "me", "home", "settings", "subscriptions", "favorites", "playlists", "history", "watch-history"]

    private static func kind(_ path: String) -> Int? {
        if let m = rxFirst(spank, path) { return m.groups[1].lowercased() == "channel" ? 0 : kinds.firstIndex(of: "creator") }
        guard let m = rxFirst(pathRx, path) else { return nil }
        if notOne.contains(m.groups[2].lowercased()) { return nil }
        if !m.groups[3].isEmpty, m.groups[3].lowercased() != "videos", !m.groups[2].allSatisfy(\.isNumber) { return nil }
        return kinds.firstIndex(of: m.groups[1].lowercased())
    }
    private static func path(_ url: String) -> String {
        guard let r = url.range(of: "://"), let s = url[r.upperBound...].firstIndex(of: "/") else { return "/" }
        return url[s...].components(separatedBy: CharacterSet(charactersIn: "?#"))[0]
    }

    /// الرابط بدون ذيوله و«/videos»: مفتاح واحد لكل قناة. nil = مو صفحة قناة في موقع معروف.
    public static func clean(_ url: String, own: (String) -> Bool) -> String? {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.hasPrefix("http://") { u = "https://" + u.dropFirst(7) } else if !u.contains("://") { u = "https://" + u }
        guard u.hasPrefix("https://"), u.count <= 300, own(SiteCapture.host(u)) else { return nil }
        var p = path(u)
        guard kind(p) != nil else { return nil }
        while p.hasSuffix("/") { p.removeLast() }
        if p.hasSuffix("/videos") { p.removeLast(7) }
        return "https://" + SiteCapture.host(u).lowercased() + p
    }

    /// قناة الفيديو أو استديوه أو اللي رفعه، مثل ما تربطها صفحته؛ nil = ما تذكر أحد.
    public static func read(_ html: String, page: String, own: (String) -> Bool) -> SiteChannel? {
        var best: SiteChannel?, rank = Int.max
        let base = "https://" + SiteCapture.host(page)
        for m in rxAll(link, HitRules.about(html, before: 4000)) {
            guard let a = SiteFinder.absolute(m.groups[1], base: base), let u = clean(a, own: own), let k = kind(path(u)), k < rank else { continue }
            let text = SiteParse.unescape(rxReplace("(?s)<[^>]*>", m.groups[2], " "))
            let fine = (2...50).contains(text.count) && text.contains(where: \.isLetter)
                && !rxHas(#"(?i)^(?:subscribe|follow|join|more|view all|visit|videos?|channel|studio|download|watch|full video|history)\b"#, text)
            best = SiteChannel(u, fine ? text : slug(u)); rank = k
        }
        return best
    }

    public static func slug(_ url: String) -> String {
        let last = path(url).split(separator: "/").last.map(String.init) ?? ""
        return rxReplace("[-_+]", last.removingPercentEncoding ?? last, " ").split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// وين تكون أجدد فيديوهاتها، بالترتيب.
    public static func lists(_ url: String) -> [String] {
        switch SiteCatalog.baseDomain(SiteCapture.host(url)) {
        case "pornhub.com", "pornhub.org": return [url + "/videos?o=da", url + "/videos", url]
        case "redtube.com": return [url, url + "/videos"]
        case "xvideos.com", "xnxx.com": return [url + "/videos/new/0", url]
        default: return [url + "/", url]
        }
    }
}

/// قاعدة العمر لنتايج ما انبحث فيها عن اسم («مثل هذا»، القنوات، «لمحات»): فيديو يسمي ممثلة من المكتبة مو مؤكد عمرها ينشال،
/// وفيديو ما يسمي أحد نعرفه ينشال لو فيه أي تلميح لصغر السن. نفس tv/.../sites/SiteGate.kt.
public struct SiteStranger: Sendable {
    private let library: [String: Performer]
    private let matcher: PerformerMatcher
    public init(_ library: [Performer]) {
        self.library = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        matcher = PerformerMatcher(library, strictAliases: true)
    }
    /// ممثلات المكتبة فيه (فاضي = ولا وحدة)، أو nil = ما ينعرض.
    public func who(_ h: SiteHit) -> [String]? {
        if SiteMatch.isExcluded(h.title) || HitRules.offTopic(h.title) || Self.minor(h.title) { return nil }
        guard let ids = SiteSearchRules.who(h, library: library, matcher: matcher) else { return nil }
        let any = ids.isEmpty ? matcher.match(title: "", cast: h.weak) : ids
        if any.isEmpty, Self.young(h.title + " | " + h.weak.joined(separator: " | ")) { return nil }
        return ids
    }
    public func adult(_ id: String) -> Bool { library[id]?.isMinor == false }

    private static let minorRx = #"(?i)\b(?:under ?age[dr]?|minors?|pre ?teens?|jail ?bait|lolit\w*|(?:[1-9]|1[0-7])[ -]?(?:yo|y/?o|years?[ -]old|year[ -]old))\b"#
    private static let youngRx = #"(?i)\b(?:teen\w*|young\w*|school ?girls?|schoolgirl\w*|high ?school|barely legal|18[ -]?(?:yo|y/?o|years?|year)|just turned|girl ?scouts?|babysitter|virgins?)\b"#
    public static func minor(_ s: String) -> Bool { rxHas(minorRx, s) }
    public static func young(_ s: String) -> Bool { rxHas(minorRx, s) || rxHas(youngRx, s) }
}
