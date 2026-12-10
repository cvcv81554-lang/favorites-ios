import Foundation

// أدوات الديبريد والبصمة (منطق صافٍ قابل للاختبار).

/// يطلع مفتاح الريل ديبريد من رابط إضافة: إعدادات base64 (rdKey/rdToken/realdebrid…)
/// أو صيغة torrentio «realdebrid=KEY».
public func rdKeyCandidates(fromAddonURL url: String) -> [String] {
    var out: [String] = []
    func add(_ k: String) {
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 30, t.count <= 80, t.range(of: #"^[A-Za-z0-9]+$"#, options: .regularExpression) != nil, !out.contains(t) else { return }
        out.append(t)
    }
    func scan(_ v: JSONValue, keyHint: String = "") {
        switch v {
        case .object(let o):
            // صيغة {"debridService":"realdebrid","debridApiKey":"…"}
            let service = (o["debridService"]?.text ?? o["service"]?.text ?? o["provider"]?.text ?? "").lowercased()
            for (k, x) in o {
                let lk = k.lowercased()
                if let s = x.string {
                    let isRD = lk.contains("realdebrid") || lk.contains("real_debrid") || lk.hasPrefix("rd")
                        || (lk.contains("debrid") && (lk.contains("key") || lk.contains("token")) && (service.isEmpty || service.contains("real")))
                    if isRD && (lk.contains("key") || lk.contains("token") || lk == "realdebrid" || lk == "rd") { add(s) }
                } else { scan(x, keyHint: lk) }
            }
        case .array(let a): for x in a { scan(x, keyHint: keyHint) }
        default: break
        }
    }
    let decoded = url.removingPercentEncoding ?? url
    // torrentio وأشباهه
    if let re = try? NSRegularExpression(pattern: #"(?:realdebrid|real-debrid|rd)[=:]([A-Za-z0-9]{30,80})"#, options: .caseInsensitive) {
        let ns = decoded as NSString
        for m in re.matches(in: decoded, range: NSRange(location: 0, length: ns.length)) { add(ns.substring(with: m.range(at: 1))) }
    }
    // مقاطع المسار base64 / JSON
    let parts = decoded.split(whereSeparator: { "/?&|".contains($0) }).map(String.init)
    for p in parts where p.count >= 16 {
        if p.hasPrefix("{"), let v = try? JSONValue.parse(p) { scan(v); continue }
        var b = p.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        if let d = Data(base64Encoded: b), let s = String(data: d, encoding: .utf8), s.hasPrefix("{"), let v = try? JSONValue.parse(s) { scan(v) }
    }
    return out
}

/// هاش التورنت من رابط الإضافة (حقل infoHash أو 40 خانة hex داخل الرابط).
public func torrentHash(infoHash: String, url: String) -> String? {
    let h = infoHash.trimmingCharacters(in: .whitespaces).lowercased()
    if h.count == 40, h.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil { return h }
    let ns = url as NSString
    if let re = try? NSRegularExpression(pattern: #"(?:^|[^0-9A-Fa-f])([0-9A-Fa-f]{40})(?:[^0-9A-Fa-f]|$)"#),
       let m = re.firstMatch(in: url, range: NSRange(location: 0, length: ns.length)) {
        return ns.substring(with: m.range(at: 1)).lowercased()
    }
    return nil
}

public struct DebridFile: Sendable, Hashable {
    public let id: Int
    public let path: String
    public let bytes: Int64
    public init(id: Int, path: String, bytes: Int64) { self.id = id; self.path = path; self.bytes = bytes }
}

/// يختار ملف الفيديو: نفس اسم الملف المطلوب إن وُجد، وإلا الأكبر.
public func pickVideoFile(_ files: [DebridFile], hint: String = "") -> DebridFile? {
    let vids = files.filter { f in
        let e = (f.path as NSString).pathExtension.lowercased()
        return ["mp4", "mkv", "avi", "wmv", "mov", "m4v", "ts", "webm", "flv", "mpg", "mpeg"].contains(e) && !f.path.lowercased().contains("sample")
    }
    let pool = vids.isEmpty ? files : vids
    if !hint.isEmpty {
        let h = normTitle((hint as NSString).deletingPathExtension)
        if let f = pool.first(where: { normTitle(((($0.path as NSString).lastPathComponent) as NSString).deletingPathExtension) == h }) { return f }
    }
    return pool.max { $0.bytes < $1.bytes }
}

/// بصمة OSHASH (نفس Stash وOpenSubtitles): الحجم + مجموع كلمات 64 بت في أول وآخر 64KB.
public func oshash(size: UInt64, head: Data, tail: Data) -> String? {
    let chunk = 65536
    guard size >= UInt64(chunk * 2), head.count >= chunk, tail.count >= chunk else { return nil }
    var h = size
    func add(_ d: Data) {
        d.prefix(chunk).withUnsafeBytes { raw in
            for i in stride(from: 0, to: chunk, by: 8) {
                var v: UInt64 = 0
                for b in 0..<8 { v |= UInt64(raw[i + b]) << (8 * UInt64(b)) }
                h = h &+ v
            }
        }
    }
    add(head); add(tail.suffix(chunk))
    return String(format: "%016llx", h)
}
