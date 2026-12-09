import Foundation

// مطابقة نتائج إضافات المشاهدة مع مكتبتك: مين من ممثلاتك في العنوان، وأي عمل في مكتبتك هو نفسه.

/// يطابق نصًا (عنوان ملف/مشهد) مع أسماء ممثلات المكتبة وأسمائهن الأخرى.
public struct PerformerMatcher: Sendable {
    struct Pat: Sendable { let id: String; let spaced: String; let compact: String }
    let pats: [Pat]
    public let isEmpty: Bool

    public init(_ ps: [Performer]) {
        var out: [Pat] = []
        for p in ps {
            var names = Set([normTitle(p.name)])
            for a in p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;/")) { names.insert(normTitle(a)) }
            for n in names where !n.isEmpty {
                let words = n.split(separator: " ")
                // اسم من كلمة واحدة يقبل فقط إذا كان طويلًا (حتى لا يطابق كلمات عامة)
                if words.count < 2 && n.count < 6 { continue }
                let compact = words.count >= 2 && n.count >= 9 ? n.replacingOccurrences(of: " ", with: "") : ""
                out.append(Pat(id: p.id, spaced: " \(n) ", compact: compact))
            }
        }
        pats = out; isEmpty = out.isEmpty
    }

    /// معرّفات الممثلات الموجودات في النص (بدون تكرار، بترتيب الظهور في القائمة).
    public func match(_ text: String) -> [String] {
        let t = normTitle(text)
        guard !t.isEmpty else { return [] }
        let spaced = " \(t) ", compact = t.replacingOccurrences(of: " ", with: "")
        var ids: [String] = []
        for p in pats where !ids.contains(p.id) {
            if spaced.contains(p.spaced) || (!p.compact.isEmpty && compact.contains(p.compact)) { ids.append(p.id) }
        }
        return ids
    }
}

/// تاريخ العمل من بيانات الإضافة: releaseInfo بصيغة yyyy-mm-dd، أو نمط اسم الملف «Studio.26.11.26.Name».
public func watchDate(title: String, releaseInfo: String) -> String {
    let r = releaseInfo.trimmingCharacters(in: .whitespaces)
    if r.count >= 10, r.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil { return String(r.prefix(10)) }
    let ns = title as NSString
    if let re = try? NSRegularExpression(pattern: #"(?:^|[^0-9])(\d{2})[.\-_ ](\d{2})[.\-_ ](\d{2})(?:[^0-9]|$)"#),
       let m = re.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)) {
        let y = Int(ns.substring(with: m.range(at: 1))) ?? 0, mo = Int(ns.substring(with: m.range(at: 2))) ?? 0, d = Int(ns.substring(with: m.range(at: 3))) ?? 0
        if (1...12).contains(mo), (1...31).contains(d), y >= 5 { return String(format: "20%02d-%02d-%02d", y, mo, d) }
    }
    if let re = try? NSRegularExpression(pattern: #"(20\d{2})[.\-_ ](\d{2})[.\-_ ](\d{2})"#),
       let m = re.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)) {
        return "\(ns.substring(with: m.range(at: 1)))-\(ns.substring(with: m.range(at: 2)))-\(ns.substring(with: m.range(at: 3)))"
    }
    return ""
}

/// عنوان مرتب للعرض: أسماء الملفات بالنقاط تصير بمسافات، وتُحذف لواحق الجودة.
public func watchCleanTitle(_ s: String) -> String {
    var t = s
    if !t.contains(" ") { t = t.replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression) }
    t = t.replacingOccurrences(of: #"(?i)\b(2160p|1080p|720p|480p|4k|uhd|hevc|x26[45]|h\.?26[45]|mp4|mkv|web[- ]?dl|xxx|split[s]?scenes?)\b.*$"#, with: "", options: .regularExpression)
    t = t.replacingOccurrences(of: #"[\[\(]\s*[\]\)]"#, with: "", options: .regularExpression)
    return t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—·|"))
}

/// أي عمل في مكتبتك هو نفس نتيجة الإضافة؟ (بالعنوان، أو بالتاريخ مع نفس الممثلة).
public func matchLibraryWork(title: String, date: String, performerIds: [String], works: [WorkGroup]) -> WorkGroup? {
    guard !performerIds.isEmpty else { return nil }
    let nt = normTitle(title), compact = nt.replacingOccurrences(of: " ", with: "")
    let mine = works.filter { g in g.who.contains { performerIds.contains($0.id) } }
    // 1) عنوان العمل موجود كاملًا داخل اسم الملف/المشهد
    if let g = mine.first(where: { let gt = normTitle($0.t); return gt.count >= 8 && (nt.contains(gt) || compact.contains(gt.replacingOccurrences(of: " ", with: ""))) }) { return g }
    // 2) نفس التاريخ (ونفس الاستديو إن وُجد)
    if !date.isEmpty {
        let same = mine.filter { $0.d == date }
        if let g = same.first(where: { let s = normTitle($0.s).replacingOccurrences(of: " ", with: ""); return s.count >= 3 && compact.contains(s) }) { return g }
        if same.count == 1 { return same[0] }
    }
    return nil
}

/// مفتاح دمج النتائج المكررة من عدة إضافات: التاريخ + الممثلات، وإلا العنوان المطبّع.
public func watchDedupKey(title: String, date: String, performerIds: [String]) -> String {
    if !date.isEmpty && !performerIds.isEmpty { return date + "|" + performerIds.sorted().joined(separator: ",") }
    return normTitle(watchCleanTitle(title))
}
