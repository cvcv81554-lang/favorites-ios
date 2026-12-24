import Foundation

// رابط من سفاري (زر المشاركة) أو ملصوق: وش هو، وكيف يوصل من الإضافة للتطبيق (بلا مجلد مشترك: رابط خاص بالتطبيق).

public enum SharedLink: Equatable, Sendable {
    /// [source]: `stash` أو `tpdb`.
    case performer(source: String, id: String)
    case scene(source: String, id: String)
    /// صفحة فيديو في موقع نعرفه.
    case video(site: String, page: String)
    /// موقع نعرفه، بس مو صفحة فيديو.
    case site(id: String)
    case unknown(host: String, page: String)
    /// ياباني أو شي ما نقبله.
    case refused
    case none

    public init(_ text: String) {
        guard let u = Self.address(text), let host = SiteFinder.host(u.absoluteString) else { self = .none; return }
        let parts = u.path.split(separator: "/").map(String.init)
        let source = host == "stashdb.org" ? "stash" : ["theporndb.net", "metadataapi.net"].contains(SiteCatalog.baseDomain(host)) ? "tpdb" : ""
        if !source.isEmpty {
            guard parts.count >= 2, rxHas(#"^[0-9A-Za-z_-]{1,200}$"#, parts[1]) else { self = .unknown(host: host, page: u.absoluteString); return }
            switch parts[0] {
            case "performers": self = .performer(source: source, id: parts[1])
            case "scenes": self = .scene(source: source, id: parts[1])
            default: self = .unknown(host: host, page: u.absoluteString)
            }
            return
        }
        if SiteFinder.refused(host, u.path.replacingOccurrences(of: "-", with: " ")) { self = .refused; return }
        guard let def = SiteCatalog.byHost(host) else { self = .unknown(host: host, page: u.absoluteString); return }
        self = Self.isVideo(def, u) ? .video(site: def.id, page: u.absoluteString) : .site(id: def.id)
    }

    /// أول رابط في النص، https دايم وبدون الجزء اللي بعد #.
    public static func address(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= 4000 else { return nil }
        let raw = rx1(#"(?i)(https?://[^\s<>"']+)"#, t) ?? (t.contains(" ") || !t.contains(".") ? nil : "https://" + t)
        guard let raw, var c = URLComponents(string: raw) ?? URLComponents(string: raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? ""), let h = c.host, h.contains("."),
              c.user == nil, c.password == nil else { return nil }
        c.scheme = "https"; c.fragment = nil
        if let all = c.queryItems {
            let kept = all.filter { !["fbclid", "gclid", "igshid"].contains($0.name) && !$0.name.hasPrefix("utm_") }
            if kept.count != all.count { c.queryItems = kept.isEmpty ? nil : kept }   // بدون سبب ما نعيد ترميز الرابط
        }
        return c.url
    }

    /// نفس نمط روابط الفيديو اللي يقراه البحث في الموقع؛ والمواقع اللي نقراها من واجهتها لها نمطها هنا.
    static func isVideo(_ d: SiteDef, _ u: URL) -> Bool {
        // المسار كما هو: `URL.path` يشيل الشرطة الأخيرة، وبعض الأنماط تحتاجها
        let path = URLComponents(url: u, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? u.path, q = u.query ?? ""
        switch d.id {
        case "eporner": return rxHas(#"^/(?:video-|hd-porn/|embed/)[A-Za-z0-9]+"#, path)
        case "pornhub": return (path.contains("view_video.php") && q.contains("viewkey=")) || path.hasPrefix("/embed/")
        case "redtube": return rxHas(#"^/[0-9]+/?$"#, path)
        default:
            guard !d.link.isEmpty else { return false }
            let host = (u.host ?? "").replacingOccurrences(of: "www.", with: "")
            return [path, "https://\(host)\(path)", "https://www.\(host)\(path)"].contains { rxHas(d.link, "href=\"\($0)\"") }
        }
    }

    // MARK: من إضافة المشاركة للتطبيق

    public static let scheme = "vktefav"
    /// الرابط الخاص اللي يفتح التطبيق.
    public static func open(_ address: String) -> URL? {
        var c = URLComponents(); c.scheme = scheme; c.host = "add"
        c.queryItems = [URLQueryItem(name: "u", value: String(address.prefix(4000)))]
        return c.url
    }
    /// nil = مو رابطنا.
    public static func incoming(_ u: URL) -> String? {
        guard u.scheme?.lowercased() == scheme, u.host == "add", let v = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "u" })?.value else { return nil }
        return String(v.prefix(4000))
    }
}

/// عنوان الصفحة وصورتها، للي جاء برابط وما نعرف عنه شي.
public struct PageCard: Equatable, Sendable {
    public var title = "", image = ""
    public init(html: String) {
        let head = String(html.prefix(200_000))
        func meta(_ name: String) -> String {
            let tag = rxFirst(#"(?is)<meta[^>]*(?:property|name)\s*=\s*["']"# + name + #"["'][^>]*>"#, head)?.groups.first ?? ""
            return SiteFinder.attr(tag, "content").map(SiteParse.unescape) ?? ""
        }
        title = String((meta("og:title").isEmpty ? SiteParse.unescape(rx1(#"(?is)<title[^>]*>(.*?)</title>"#, head) ?? "") : meta("og:title")).trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        let i = SiteParse.https(meta("og:image"))
        image = i.hasPrefix("https://") ? i : ""
    }
}

// MARK: من المصدرين

/// عمل من صفحته في المصدر، واللي فيه.
public struct SourceScene: Sendable {
    public let work: JSONObject
    public let people: [Candidate]
}

public enum SourcePage {
    /// nil = مو موجودة في المصدر.
    public static func performer(_ source: String, _ id: String) async throws -> Candidate? {
        if source == "stash" { return stashPerson(try await StashDB.performer(id)) }
        let d = try await TPDB.performer(id)
        return tpdbPerson(d.map { JSONValue.object($0) })
    }
    static func stashPerson(_ p: JSONObject?) -> Candidate? {
        guard let p, let id = p["id"]?.text, !id.isEmpty, let name = p["name"]?.text, !name.isEmpty else { return nil }
        return Candidate(source: "stash", id: id, name: name, aliases: (p["aliases"]?.array ?? []).map(\.text).joined(separator: ", "), birth: p["birth_date"]?.text ?? "",
                         country: p["country"]?.text ?? "", image: bestImage(p["images"]), height: p["height"]?.int, careerStart: p["career_start_year"]?.int)
    }
    /// صفحة أداء في موقع واحد لها سجل أب: هو المعتمد.
    static func tpdbPerson(_ v: JSONValue?) -> Candidate? {
        let p = v?["parent"]?.object != nil ? v?["parent"] : v
        guard let p, let id = p["id"]?.text, !id.isEmpty, let name = p["name"]?.text, !name.isEmpty else { return nil }
        let img = (p["image"] ?? p["thumbnail"])?.text ?? ""
        return Candidate(source: "tpdb", id: id, name: name, aliases: (p["aliases"]?.array ?? []).map(\.text).joined(separator: ", "), birth: v.flatMap(birthOf)?.text ?? "",
                         country: (p["extras"]?["birthplace_code"] ?? p["extras"]?["nationality"])?.text ?? "", image: safeHttps(.string(img)) ? img : "")
    }

    /// nil = مو موجود، أو فيه وحدة تاريخها ما يثبت 18+ (بوابة العمر).
    public static func scene(_ source: String, _ id: String) async throws -> SourceScene? {
        if source == "stash" {
            let q = "query($id:ID!){findScene(id:$id){id title release_date duration details director studio{name} images{url width height} tags{name} performers{performer{id name aliases gender birth_date country images{url width height}}}}}"
            return stashScene(try await StashDB.q(q, ["id": .string(id)])["findScene"]?.object)
        }
        let d = try await TPDB.get("/scenes/\(TPDB.enc(id))")
        return tpdbScene(d["data"]?.object ?? d)
    }
    static func stashScene(_ s: JSONObject?) -> SourceScene? {
        guard let s, let id = s["id"]?.text, !id.isEmpty else { return nil }
        let cast = (s["performers"]?.array ?? []).compactMap { $0["performer"]?.object }
        guard !knownMinor(cast.map { $0["birth_date"] }) else { return nil }
        var w = base(title: s["title"], studio: s["studio"]?["name"], date: s["release_date"], minutes: s["duration"], details: s["details"], tags: s["tags"])
        w["is"] = .string(id); w["u"] = .string("https://stashdb.org/scenes/\(id)")
        if let d = s["director"]?.text, !d.isEmpty { w["dr"] = .string(cut(d, 120)) }
        let img = bestImage(s["images"], wide: true); if !img.isEmpty { w["p"] = .string(img) }
        return SourceScene(work: w, people: cast.filter { ($0["gender"]?.text ?? "FEMALE") == "FEMALE" }.compactMap(stashPerson))
    }
    static func tpdbScene(_ s: JSONObject?) -> SourceScene? {
        guard let s, let id = s["id"]?.text, !id.isEmpty else { return nil }
        let cast = s["performers"]?.array ?? []
        guard !knownMinor(cast.map(birthOf)) else { return nil }
        var w = base(title: s["title"], studio: s["site"]?["name"], date: s["date"], minutes: s["duration"], details: s["description"], tags: s["tags"])
        w["ip"] = .string(id)
        if let u = s["url"], safeHttps(u) { w["u"] = u }
        let img = firstText([s["image"], s["background"]?["full"], s["background"]?["large"], s["poster"]])
        if safeHttps(.string(img)) { w["p"] = .string(img) }
        let tr = trailerOf(s); if !tr.isEmpty { w["tr"] = .string(tr) }
        return SourceScene(work: w, people: cast.filter { p in
            let g = (p["parent"]?["extras"]?["gender"] ?? p["extras"]?["gender"])?.text.lowercased() ?? ""
            return g.isEmpty || g == "female"
        }.compactMap(tpdbPerson))
    }
    private static func base(title: JSONValue?, studio: JSONValue?, date: JSONValue?, minutes: JSONValue?, details: JSONValue?, tags: JSONValue?) -> JSONObject {
        var w: JSONObject = ["t": .string((title?.text ?? "").trimmingCharacters(in: .whitespaces)), "s": .string(studio?.text ?? ""),
                             "tg": .array((tags?.array ?? []).prefix(8).compactMap { $0["name"].map { JSONValue.string($0.text) } })]
        for (k, v) in ydOf(date?.text ?? "") { w[k] = .string(v) }
        if let du = minutes?.number, du > 0 { w["du"] = .int(Int64((du > 180 ? du / 60 : du).rounded())) }
        if let ds = details?.text, !ds.isEmpty { w["ds"] = .string(cut(ds, 280)) }
        return w
    }
}
