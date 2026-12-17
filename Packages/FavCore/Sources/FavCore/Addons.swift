import Foundation

// بروتوكول إضافات Stremio (نفس ما يستخدمه Nuvio): manifest → catalog → meta → stream.
// https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/README.md

public struct AddonCatalog: Sendable, Hashable {
    public let type: String, id: String, name: String
    public let searchable: Bool, searchRequired: Bool
    public let genres: [String]
    public var supportsSkip: Bool = false
    /// الإضافات الإجبارية (extraRequired / isRequired) — الكتالوج ما يرد بدونها.
    public var requiredExtras: [String] = []
    /// معرّف فريد داخل الإضافة (النوع + المعرّف).
    public var key: String { type + "/" + id }
    /// يصلح للتصفح بلا بحث (ما يطلب أي extra إجباري).
    public var browsable: Bool { requiredExtras.isEmpty && !searchRequired }
    /// يصلح للبحث: يدعم search وما يطلب غيره إجباريًا.
    public var searchUsable: Bool { searchable && requiredExtras.allSatisfy { $0 == "search" } }
}

public struct AddonManifest: Sendable, Hashable {
    public let id: String, name: String, version: String, logo: String, description: String
    public let types: [String]
    public let idPrefixes: [String]
    /// المورد → (الأنواع، بادئات المعرّفات) — فارغ يعني «كل شيء».
    public let resources: [String: (types: [String], prefixes: [String])]
    public let catalogs: [AddonCatalog]
    public static func == (a: AddonManifest, b: AddonManifest) -> Bool { a.id == b.id && a.version == b.version && a.name == b.name }
    public func hash(into h: inout Hasher) { h.combine(id); h.combine(version) }

    public init?(_ o: JSONObject) {
        guard let id = o["id"]?.text, !id.isEmpty else { return nil }
        self.id = id
        name = o["name"]?.text ?? id
        version = o["version"]?.text ?? ""
        logo = o["logo"]?.text ?? ""
        description = o["description"]?.text ?? ""
        types = (o["types"]?.array ?? []).compactMap(\.string)
        idPrefixes = (o["idPrefixes"]?.array ?? []).compactMap(\.string)
        var res: [String: (types: [String], prefixes: [String])] = [:]
        for r in o["resources"]?.array ?? [] {
            if let s = r.string { res[s] = ([], []) }
            else if let ro = r.object, let n = ro["name"]?.text {
                res[n] = ((ro["types"]?.array ?? []).compactMap(\.string), (ro["idPrefixes"]?.array ?? []).compactMap(\.string))
            }
        }
        resources = res
        catalogs = (o["catalogs"]?.array ?? []).compactMap { c -> AddonCatalog? in
            guard let co = c.object, let t = co["type"]?.text, let cid = co["id"]?.text else { return nil }
            let extras = (co["extra"]?.array ?? []).compactMap { $0.object }
            let search = extras.first { $0["name"]?.text == "search" }
            let legacy = (co["extraSupported"]?.array ?? []).compactMap(\.string).contains("search")
            let req = (co["extraRequired"]?.array ?? []).compactMap(\.string)
            var mustHave = req
            for x in extras where x["isRequired"]?.bool == true { if let n = x["name"]?.text, !mustHave.contains(n) { mustHave.append(n) } }
            let genres = (extras.first { $0["name"]?.text == "genre" }?["options"]?.array ?? co["genres"]?.array ?? []).compactMap(\.string)
            return AddonCatalog(type: t, id: cid, name: co["name"]?.text ?? cid,
                                searchable: search != nil || legacy,
                                searchRequired: search?["isRequired"]?.bool == true || req.contains("search"),
                                genres: genres,
                                supportsSkip: extras.contains { $0["name"]?.text == "skip" } || (co["extraSupported"]?.array ?? []).contains { $0.text == "skip" },
                                requiredExtras: mustHave)
        }
    }

    /// هل تدعم الإضافة هذا المورد لهذا النوع وهذا المعرّف؟
    public func supports(_ resource: String, type: String, id: String) -> Bool {
        guard let r = resources[resource] else { return false }
        let ts = r.types.isEmpty ? types : r.types
        let ps = r.prefixes.isEmpty ? idPrefixes : r.prefixes
        if !ts.isEmpty && !ts.contains(type) { return false }
        if !ps.isEmpty && !ps.contains(where: { id.hasPrefix($0) }) { return false }
        return true
    }
}

/// رابط أساس الإضافة: بلا /manifest.json في آخره.
public func addonBase(_ manifestURL: String) -> String {
    var s = manifestURL.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("stremio://") { s = "https://" + s.dropFirst("stremio://".count) }
    if s.hasSuffix("/manifest.json") { s = String(s.dropLast("/manifest.json".count)) }
    while s.hasSuffix("/") { s.removeLast() }
    return s
}
private func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?&=#%+"))) ?? s }
/// قيم extra (search/genre) مثل encodeURIComponent في Stremio: «+» و«&» و«/» تُرمَّز (وإلا تنقلب «+» مسافة عند الإضافة).
private let extraAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
func encExtra(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: extraAllowed) ?? s }

public func addonCatalogURL(_ base: String, _ c: AddonCatalog, search: String? = nil, skip: Int = 0, genre: String? = nil) -> String {
    var extra: [String] = []
    if let search, !search.isEmpty { extra.append("search=" + encExtra(search)) }
    if let genre, !genre.isEmpty { extra.append("genre=" + encExtra(genre)) }
    if skip > 0 { extra.append("skip=\(skip)") }
    return "\(base)/catalog/\(enc(c.type))/\(enc(c.id))" + (extra.isEmpty ? "" : "/" + extra.joined(separator: "&")) + ".json"
}
public func addonMetaURL(_ base: String, type: String, id: String) -> String { "\(base)/meta/\(enc(type))/\(enc(id)).json" }
public func addonStreamURL(_ base: String, type: String, id: String) -> String { "\(base)/stream/\(enc(type))/\(enc(id)).json" }

public struct AddonMeta: Sendable, Hashable, Identifiable {
    public let id: String, type: String, name: String
    public var poster = "", background = "", logo = "", description = "", releaseInfo = "", posterShape = ""
    public var cast: [String] = [], genres: [String] = []
    public var runtime = ""
    public init(id: String, type: String, name: String) { self.id = id; self.type = type; self.name = name }
    public init?(_ v: JSONValue) { self.init(v, defaultType: "movie") }
    /// [defaultType]: نوع الكتالوج — بعض الإضافات ما تكتب «type» في كل عنصر، والرابط لازم يكون بنفس نوع الكتالوج (مو movie دائمًا).
    public init?(_ v: JSONValue, defaultType: String) {
        guard let o = v.object, let id = o["id"]?.text, !id.isEmpty else { return nil }
        let t = (o["type"]?.text ?? "").trimmingCharacters(in: .whitespaces)
        self.id = id; type = t.isEmpty ? (defaultType.isEmpty ? "movie" : defaultType) : t; name = (o["name"]?.text ?? id).trimmingCharacters(in: .whitespaces)
        poster = o["poster"]?.text ?? ""; background = o["background"]?.text ?? ""; logo = o["logo"]?.text ?? ""
        description = o["description"]?.text ?? ""; releaseInfo = o["releaseInfo"]?.text ?? o["released"]?.text.prefix(10).description ?? ""
        posterShape = o["posterShape"]?.text ?? ""
        cast = (o["cast"]?.array ?? []).compactMap(\.string)
        // Stremio الحديث: الممثلين في links (category = Cast) بدل cast المهجور
        for l in o["links"]?.array ?? [] where (l["category"]?.text ?? "").lowercased() == "cast" {
            let n = (l["name"]?.text ?? "").trimmingCharacters(in: .whitespaces)
            if !n.isEmpty, !cast.contains(n) { cast.append(n) }
        }
        genres = (o["genres"]?.array ?? o["genre"]?.array ?? []).compactMap(\.string)
        runtime = o["runtime"]?.text ?? ""
    }
}

public struct AddonStream: Sendable, Hashable, Identifiable {
    public let addon: String
    public let name: String, title: String
    public let url: String
    public let infoHash: String
    public let externalUrl: String
    public let notWebReady: Bool
    public let headers: [String: String]
    public let filename: String
    public let size: Int64
    /// رقم الملف داخل التورنت (fileIdx في Stremio، يبدأ من 0) — للحزم اللي فيها أكثر من عمل.
    public let fileIdx: Int?
    public var id: String { addon + "|" + (url.isEmpty ? infoHash + externalUrl : url) + "|" + title }

    public init?(_ v: JSONValue, addon: String) {
        guard let o = v.object else { return nil }
        self.addon = addon
        name = (o["name"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        title = (o["title"]?.text ?? o["description"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        url = o["url"]?.text ?? ""
        infoHash = o["infoHash"]?.text ?? ""
        externalUrl = o["externalUrl"]?.text ?? ""
        let bh = o["behaviorHints"]?.object ?? [:]
        notWebReady = bh["notWebReady"]?.bool ?? false
        var h: [String: String] = [:]
        // بعض الإضافات (Nuvio) تحط الرؤوس مباشرة في headers
        for src in [o["headers"]?.object, bh["headers"]?.object, bh["proxyHeaders"]?["request"]?.object] {
            for (k, val) in src ?? [:] { let s = val.text; if !s.isEmpty { h[k] = s } }
        }
        headers = h
        filename = bh["filename"]?.text ?? ""
        size = Int64(bh["videoSize"]?.number ?? 0)
        if let n = o["fileIdx"]?.number, n.isFinite, n >= 0, n < 100_000 { fileIdx = Int(n) } else { fileIdx = nil }
        if url.isEmpty && externalUrl.isEmpty && infoHash.isEmpty { return nil }
    }

    /// قابل للتشغيل داخل التطبيق: رابط http(s) مباشر (التورنت الخام بلا ديبريد لا يُشغَّل).
    public var playable: Bool { url.hasPrefix("http://") || url.hasPrefix("https://") }
    /// الدقة من الاسم/الوصف.
    public var resolution: Int {
        let s = (name + " " + title + " " + filename).lowercased()
        if s.contains("2160") || s.contains("4k") || s.contains("uhd") { return 2160 }
        if s.contains("1440") { return 1440 }
        if s.contains("1080") || s.contains("fhd") || s.contains("full hd") { return 1080 }
        if s.contains("720") { return 720 }
        if s.contains("480") || s.contains("sd") { return 480 }
        return 0
    }
    /// الحجم بالبايت: من behaviorHints أو من نص مثل «💾 2.4 GB».
    public var bytes: Int64 {
        if size > 0 { return size }
        let s = title + " " + name
        guard let re = try? NSRegularExpression(pattern: #"(\d+(?:[.,]\d+)?)\s*(GB|MB|GiB|MiB)"#, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s),
              let n = Double(s[r1].replacingOccurrences(of: ",", with: ".")) else { return 0 }
        let unit = s[r2].lowercased()
        return Int64(n * (unit.hasPrefix("g") ? 1_073_741_824 : 1_048_576))
    }
    /// «جاهز» على الديبريد (نصوص الإضافات الشائعة: ⚡ / [RD+] / Instant / Cached).
    public var cached: Bool {
        let s = name + " " + title
        let l = s.lowercased()
        if l.contains("uncached") || l.contains("not cached") { return false }
        return s.contains("⚡") || s.contains("RD+") || s.contains("[RD]") || l.contains("instant") || l.contains("cached") || s.contains("✅")
    }
    /// يحتاج تنزيل على الديبريد أولًا (الإضافة تعطي فيديو «Caching on your debrid» بدل العمل).
    public var notCached: Bool {
        if cached { return false }
        let s = (name + " " + title).lowercased()
        for k in ["download", "⬇", "⏬", "⏳", "uncached", "not cached", "[rd-]", "rd-dl"] where s.contains(k) { return true }
        return false
    }
    /// صيغة يشغّلها مشغّل iOS الأصلي مباشرة (وإلا: مشغّل VLC).
    public var nativePlayable: Bool {
        let p = (URL(string: url)?.path ?? url).lowercased(), f = filename.lowercased()
        if notWebReady { return false }
        for ext in [".mkv", ".avi", ".wmv", ".flv", ".webm", ".ts", ".mpg", ".mpeg", ".rmvb"] where p.hasSuffix(ext) || f.hasSuffix(ext) { return false }
        return true
    }
}

/// ترتيب الروابط: الجاهز أولًا، ثم الدقة الأعلى (حتى [maxRes])، ثم الحجم الأكبر.
/// [keepTorrents]: يبقي التورنت الخام (هاش بلا رابط) — مرّره true فقط إذا الريل ديبريد متصل (هو اللي يشغّله).
public func rankStreams(_ s: [AddonStream], maxRes: Int = 2160, keepTorrents: Bool = false) -> [AddonStream] {
    s.filter { $0.playable || !$0.externalUrl.isEmpty || (keepTorrents && torrentHash(infoHash: $0.infoHash, url: $0.url) != nil) }.sorted { a, b in
        if a.playable != b.playable { return a.playable }
        if a.cached != b.cached { return a.cached }
        let ra = a.resolution > maxRes ? 0 : a.resolution, rb = b.resolution > maxRes ? 0 : b.resolution
        if ra != rb { return ra > rb }
        return a.bytes > b.bytes
    }
}

/// ملف استيراد الإضافات: {"format":"favorites-addons","addons":[{"url":…,"on":true}]} أو قائمة روابط (سطر لكل رابط).
public func parseAddonImport(_ text: String) -> [(url: String, on: Bool)] {
    if let v = try? JSONValue.parse(text) {
        let arr = v["addons"]?.array ?? v.array ?? []
        let out = arr.compactMap { a -> (url: String, on: Bool)? in
            if let s = a.string { return (s, true) }
            guard let u = a["url"]?.text ?? a["transportUrl"]?.text ?? a["manifestUrl"]?.text else { return nil }
            return (u, a["on"]?.bool ?? true)
        }
        if !out.isEmpty { return out.filter { $0.url.contains("manifest.json") || $0.url.hasPrefix("http") } }
    }
    return text.components(separatedBy: .whitespacesAndNewlines).filter { $0.hasPrefix("http") && $0.contains("manifest.json") }.map { ($0, true) }
}

/// ترتيب الروابط حسب تفضيلاتك: أعلى جودة مسموحة، حجم أقل من الحد، الجاهز على الديبريد أولًا،
/// ثم الإضافة الأنجح سابقًا ([addonScore] من 0 إلى 1)، ثم الترتيب العادي. الرابط المباشر قبل التورنت الخام دائمًا.
public func smartOrder(_ s: [AddonStream], maxRes: Int = 0, maxBytes: Int64 = 0, cachedFirst: Bool = true, addonScore: [String: Double] = [:], keepTorrents: Bool = false) -> [AddonStream] {
    let cap = maxRes > 0 ? maxRes : 100_000
    func fits(_ x: AddonStream) -> Bool { (maxBytes <= 0 || x.bytes == 0 || x.bytes <= maxBytes) && x.resolution <= cap }
    return rankStreams(s, maxRes: cap, keepTorrents: keepTorrents).enumerated().sorted { a, b in
        let x = a.element, y = b.element
        if x.playable != y.playable { return x.playable }
        if fits(x) != fits(y) { return fits(x) }
        if x.notCached != y.notCached { return !x.notCached }
        if cachedFirst, x.cached != y.cached { return x.cached }
        let rx = x.resolution > cap ? 0 : x.resolution, ry = y.resolution > cap ? 0 : y.resolution
        if rx != ry { return rx > ry }
        let sx = addonScore[x.addon] ?? 0.5, sy = addonScore[y.addon] ?? 0.5
        if abs(sx - sy) > 0.15 { return sx > sy }
        return a.offset < b.offset
    }.map(\.element)
}

/// توزيع الطلبات على عدد محدود بنفس الوقت (حتى لا تعلق الواجهة ولا يُغرق الشبكة).
public func boundedMap<T: Sendable, R: Sendable>(_ xs: [T], limit: Int, _ f: @escaping @Sendable (T) async -> R) async -> [R] {
    await withTaskGroup(of: R.self) { g in
        var it = xs.makeIterator()
        var out: [R] = []
        for _ in 0..<max(1, limit) { if let x = it.next() { g.addTask { await f(x) } } }
        while let r = await g.next() {
            out.append(r)
            if let x = it.next() { g.addTask { await f(x) } }
        }
        return out
    }
}
