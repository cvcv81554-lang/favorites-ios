import Foundation

// MARK: - أخبار الصحافة (خلاصات RSS الرسمية التي تنشرها مواقع أخبار الصناعة للمتابعة)
// قراءة الخلاصة فقط — لا استخراج من صفحات المواقع ولا نسخ للمقالات: العنوان والتاريخ والمصدر والرابط الأصلي.

public struct PressSource: Sendable, Hashable {
    public let id, name, url: String
    public init(id: String, name: String, url: String) { self.id = id; self.name = name; self.url = url }
}
public let pressSources: [PressSource] = [
    PressSource(id: "xbiz", name: "XBIZ", url: "https://www.xbiz.com/rss/all.xml"),
    PressSource(id: "avn", name: "AVN", url: "https://avn.com/feed/articles.rss"),
]

public struct FeedItem: Sendable, Hashable {
    public let title, link, date, summary, source: String
    public init(title: String, link: String, date: String, summary: String, source: String) { self.title = title; self.link = link; self.date = date; self.summary = summary; self.source = source }
}

/// يحوّل تاريخ RSS (RFC 822) أو Atom/ISO 8601 إلى yyyy-MM-dd (بتوقيت UTC). غير المفهوم ⇒ "".
public func feedDay(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return "" }
    func todayStr(_ d: Date) -> String {   // يوم UTC (ثابت مهما كانت منطقة الجهاز)
        let c = gregorian.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    let iso = ISO8601DateFormatter()
    let isoOptions: [ISO8601DateFormatter.Options] = [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds], [.withFullDate]]
    for opts in isoOptions {
        iso.formatOptions = opts
        if let d = iso.date(from: t) { return todayStr(d) }
    }
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
    for p in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm zzz", "dd MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd HH:mm:ss"] {
        f.dateFormat = p
        if let d = f.date(from: t) { return todayStr(d) }
    }
    if t.count >= 10, t.prefix(10).range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return String(t.prefix(10)) }
    return ""
}

final class FeedParserDelegate: NSObject, XMLParserDelegate {
    var items: [FeedItem] = []
    var inItem = false
    var cur: [String: String] = [:]
    var text = ""
    /// مسار العناصر الحالي — الحقول تُقبل فقط إن كانت أبناء مباشرين للخبر (لا عنوان صورة داخل الخبر مثلًا).
    var stack: [String] = []
    let source: String
    init(source: String) { self.source = source }
    /// العنصر الحالي ابن مباشر لـ item/entry؟ (يُقرأ قبل إضافة العنصر للمسار عند البداية، وبعد إزالته عند النهاية)
    var direct: Bool { stack.last == "item" || stack.last == "entry" }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String] = [:]) {
        let n = name.lowercased()
        if n == "item" || n == "entry" { inItem = true; cur = [:] }
        if inItem && n == "link" && direct, let h = a["href"], cur["link"] == nil { cur["link"] = h }
        stack.append(n)
        text = ""
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName q: String?) {
        let n = name.lowercased(), v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stack.isEmpty { stack.removeLast() }
        if inItem && (direct || n == "item" || n == "entry") {
            switch n {
            case "title": cur["title"] = v
            case "link": if !v.isEmpty && cur["link"] == nil { cur["link"] = v }
            case "pubdate", "published", "updated", "dc:date": if cur["date"] == nil { cur["date"] = v }
            case "description", "summary", "content:encoded": if cur["summary"] == nil { cur["summary"] = v }
            case "item", "entry":
                inItem = false
                let link = cur["link"] ?? ""
                if let t = cur["title"], !t.isEmpty, link.hasPrefix("https://") || link.hasPrefix("http://") {
                    items.append(FeedItem(title: stripTags(t), link: link, date: feedDay(cur["date"] ?? ""), summary: String(stripTags(cur["summary"] ?? "").prefix(400)), source: source))
                }
            default: break
            }
        }
        text = ""
    }
}

/// قارئ RSS 2.0 وAtom بسيط (XMLParser من Foundation — بلا مكتبات).
public func parseFeed(_ data: Data, source: String) -> [FeedItem] {
    let p = FeedParserDelegate(source: source)
    let x = XMLParser(data: data)
    x.delegate = p
    x.shouldResolveExternalEntities = false
    _ = x.parse()
    return p.items
}

/// يزيل وسوم HTML والكيانات الشائعة من نص الخلاصة.
public func stripTags(_ s: String) -> String {
    var t = s.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
    for (k, v) in ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&#8217;": "’", "&#8216;": "‘", "&#8220;": "“", "&#8221;": "”", "&#8211;": "–", "&#8212;": "—"] {
        t = t.replacingOccurrences(of: k, with: v)
    }
    return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
}

/// كلمات مطبّعة مفصولة بمسافة واحدة، محاطة بمسافتين — للمطابقة بكلمات كاملة فقط.
func wordsPadded(_ s: String) -> String {
    let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
    let parts = folded.split { !($0.isLetter || $0.isNumber) }
    return " " + parts.joined(separator: " ") + " "
}

/// أسماء صالحة للمطابقة: كلمتان على الأقل و6 أحرف فأكثر (الاسم الواحد القصير يلتبس بكلمات عادية).
public func matchableNames(_ p: Performer) -> [String] {
    let all = [p.name] + p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;"))
    var out: [String] = []
    for n in all {
        let w = wordsPadded(n).trimmingCharacters(in: .whitespaces)
        if w.count >= 6 && w.contains(" ") && !out.contains(w) { out.append(w) }
    }
    return out
}

/// تصنيف الخبر من عنوانه.
public func pressCategory(_ title: String) -> String {
    let t = wordsPadded(title)
    func has(_ ws: [String]) -> Bool { ws.contains { t.contains(" \($0)") } }
    if has(["interview", "podcast", "sits down", "talks", "q a", "chats", "conversation"]) { return "interview" }
    if has(["award", "awards", "nominat", "wins", "winner", "honored", "honoured"]) { return "award" }
    if has(["retire", "retirement", "returns", "comeback", "hiatus"]) { return "career" }
    if has(["convention", "expo", "appearance", "signing", "event", "party", "premiere", "festival", "live"]) { return "event" }
    if has(["debut", "launch", "launches", "stars in", "joins", "signs", "exclusive", "contract", "new scene", "release", "releases", "directorial", "headlines", "cover"]) { return "project" }
    if has(["announce", "announces", "unveils", "reveals", "statement"]) { return "announce" }
    return "news"
}

public let pressCategoryNames: [String: String] = ["interview": "مقابلة", "award": "جوائز", "career": "مسيرة", "event": "فعالية", "project": "مشروع جديد", "announce": "إعلان", "news": "خبر"]

/// يطابق الأخبار مع ممثلاتك (بالاسم الكامل أو اسم فني كامل). القاصر لا تُطابق أبدًا.
public func matchPress(_ items: [FeedItem], lib: [Performer], since: String) -> [(FeedItem, Performer)] {
    let follow = lib.filter { !$0.isMinor && ($0.fav || $0.rating >= 3.5) }
    let owners = Dictionary(grouping: lib.filter { !$0.isMinor }.flatMap { matchableNames($0) }, by: { $0 })
    let names = follow.map { ($0, matchableNames($0).filter { owners[$0]?.count == 1 }) }.filter { !$0.1.isEmpty }
    var out: [(FeedItem, Performer)] = []
    for it in items where it.date.isEmpty || it.date >= since {
        let text = wordsPadded(it.title + " " + it.summary)
        for (p, ns) in names where ns.contains(where: { text.contains(" \($0) ") }) { out.append((it, p)) }
    }
    return out
}

/// مفتاح منع التكرار: نفس الخبر من مصدرين بعنوان متقارب يُعرض مرة.
public func pressKey(_ title: String) -> String { String(wordsPadded(title).trimmingCharacters(in: .whitespaces).prefix(60)) }
