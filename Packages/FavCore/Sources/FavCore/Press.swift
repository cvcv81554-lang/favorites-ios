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

// MARK: - تصنيف الخبر (قواعد ثابتة بالإنجليزي والعربي)
// نبقي الأخبار الحقيقية فقط: مقابلات، جوائز وترشيحات، اعتزال/عودة، توقيع عقود، انتقال، مشاريع خاصة، فعاليات وظهور، إعلانات.
// ونحذف إعلانات الأعمال (مشهد/فيلم جديد) وقوائم الكتالوج — تلك مكانها «الأعمال».

/// كلمة بنجمة في آخرها = بداية كلمة (nominat* ⇒ nominated). العربي يُطابق مع السوابق الشائعة (و، ال، ب…) وأي لاحقة.
struct NewsWords: Sendable {
    let en: [(String, Bool)]   // (الكلمة مطبّعة، بادئة؟)
    let ar: [String]
    init(_ en: [String], ar: [String] = []) {
        self.en = en.map { w in
            let star = w.hasSuffix("*")
            return (wordsPadded(star ? String(w.dropLast()) : w).trimmingCharacters(in: .whitespaces), star)
        }
        self.ar = ar.map { wordsPadded($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    static let arPrefixes = ["", "و", "ف", "ب", "ل", "ال", "وال", "بال", "لل", "فال", "وب", "ول"]
    /// [t] نص من wordsPadded.
    func hit(_ t: String) -> Bool {
        for (w, star) in en where !w.isEmpty && t.contains(star ? " \(w)" : " \(w) ") { return true }
        for w in ar { for p in NewsWords.arPrefixes where t.contains(" \(p)\(w)") { return true } }
        return false
    }
}

/// عبارات تُدمج قبل التصنيف حتى لا تخدع القواعد (award-winning صفة في إعلان مشهد، feature dancing فعالية لا «فيلم»).
let newsJoins: [(String, String)] = [
    ("multi award winning", "awardwinning"), ("award winning", "awardwinning"), ("award nominated", "awardnominated"),
    ("contract star", "contractstar"), ("feature dancing", "featuredancing"), ("feature dance", "featuredancing"),
    ("premiere party", "premiereparty"), ("signing session", "signingsession"), ("autograph signing", "signingsession"),
    ("q a", "qanda"), ("q and a", "qanda"),
]

func newsPrepared(_ s: String) -> String {
    var t = wordsPadded(s)
    for (a, b) in newsJoins { t = t.replacingOccurrences(of: " \(a) ", with: " \(b) ") }
    return t
}

/// القوية: تكفي حتى لو ذُكر عمل في العنوان («فازت بجائزة أفضل مشهد»).
let newsStrong: [(String, NewsWords)] = [
    ("award", NewsWords(["award", "awards", "nominat*", "nominee*", "wins", "winner*", "honored", "honoured", "hall of fame", "inducted", "inductee*",
                         "trophy", "of the year", "pet of the", "best new starlet"],
                        ar: ["جائزة", "جائزه", "جوائز", "ترشيح", "ترشيحات", "ترشحت", "رشحت", "فازت", "فوزها", "تكريم", "كرمت"])),
    ("career", NewsWords(["retire*", "retiring", "retirement", "comeback", "hiatus", "steps away", "stepping away", "unretire*", "un retire*",
                          "leaves the industry", "leaving the industry", "left the industry", "quits", "final scene", "last scene", "farewell",
                          "returns to the industry", "return to the industry", "back in the industry", "returns to adult", "return to adult",
                          "years in the industry", "year in the industry", "career anniversary"],
                         ar: ["اعتزال", "اعتزلت", "تعتزل", "عودتها", "عادت للعمل", "رجعت للعمل", "رجعت للمجال", "عودة للمجال", "انسحبت", "وداع", "توقفت عن"])),
    ("interview", NewsWords(["interview*", "podcast*", "qanda", "sits down", "sat down", "in conversation", "opens up", "speaks out", "speaks about",
                             "talks about", "chats with", "chats about", "spotlight on"],
                            ar: ["مقابلة", "مقابله", "حوار", "بودكاست", "لقاء مع", "تحدثت عن", "تتحدث عن"])),
    ("signing", NewsWords(["signs", "signed", "inks", "inked", "contract", "contracts", "exclusive deal", "exclusive agreement", "talent agency",
                           "agency", "representation", "management deal", "brand ambassador", "ambassador", "spokesmodel", "spokesperson", "face of"],
                          ar: ["توقيع عقد", "وقعت", "عقد حصري", "عقدها", "حصريا مع", "سفيرة", "وكالة"])),
    ("move", NewsWords(["parts ways", "part ways", "departs", "departure", "exits", "switches to", "moves to", "new home"],
                       ar: ["انتقلت", "انتقالها", "تركت", "غادرت", "انفصلت عن"])),
    ("venture", NewsWords(["directorial", "directs", "directing debut", "own studio", "own company", "own brand", "own site", "own website", "own label",
                           "production company", "clothing line", "fashion line", "toy line", "product line", "signature line", "signature toy",
                           "signature product", "merch", "merchandise", "memoir", "novel", "album", "music video", "mainstream", "skincare",
                           "cosmetics", "beauty brand", "founds", "co founds", "founder", "cofounder", "entrepreneur*", "business", "reality show",
                           "documentary", "tv show", "fan site", "official site", "mobile app", "debut single", "new single", "debut album"],
                          ar: ["اطلقت", "مشروعها", "شركتها", "علامتها", "علامة تجارية", "ماركتها", "كتابها", "مذكراتها", "اخراج", "مخرجة", "متجرها"])),
    ("event", NewsWords(["convention", "expo", "appearance", "appearances", "appears at", "autograph*", "signingsession", "meet and greet", "meet greet",
                         "red carpet", "festival", "ceremony", "gala", "booth", "panel", "panelist*", "keynote", "conference", "summit",
                         "featuredancing", "premiereparty", "exxxotica", "avn show", "xbiz show", "xbiz miami", "avn expo", "in person",
                         "live show", "livestream", "live stream", "cohost*", "co host*", "to host", "will host", "emcee"],
                        ar: ["معرض", "فعالية", "فعاليه", "حضورها", "ظهورها", "حفل", "مهرجان", "مؤتمر", "بث مباشر", "جولة"])),
]

/// الضعيفة: تُحسب فقط إن لم يكن الخبر إعلان عمل.
let newsWeak: [(String, NewsWords)] = [
    ("interview", NewsWords(["talks", "chats", "discusses", "reflects", "shares", "speaks", "conversation"], ar: ["تتحدث", "تحدثت", "تكشف"])),
    ("career", NewsWords(["returns", "return", "anniversary", "milestone"], ar: ["عودة", "عادت", "رجعت"])),
    ("signing", NewsWords(["joins", "joined", "partners", "partnership", "contractstar"], ar: ["انضمت", "عقد", "شراكة"])),
    ("move", NewsWords(["leaves", "moves", "switches"], ar: ["تنتقل"])),
    ("venture", NewsWords(["launch*", "opens", "book", "brand", "company", "store", "shop", "website", "app"], ar: ["مشروع", "شركة", "متجر", "كتاب"])),
    ("event", NewsWords(["event*", "hosts", "host", "party", "tour", "live"], ar: ["حضور", "ظهور", "حفلة"])),
    ("announce", NewsWords(["announce*", "unveil*", "reveal*", "statement", "confirms", "confirmed", "pregnan*", "engaged", "engagement", "married",
                            "wedding", "baby", "birthday", "health", "hospital*", "surgery", "recovery", "lawsuit", "sues", "sued", "court",
                            "responds", "addresses", "apolog*", "banned", "suspended", "hacked", "charity", "fundraiser", "donates"],
                           ar: ["اعلنت", "اعلان", "كشفت", "بيان", "تصريح", "حامل", "خطوبة", "خطوبتها", "زواج", "تزوجت", "ولادة", "مولود"])),
]

/// إعلان عمل أو كتالوج (يُحذف ما لم توجد كلمة قوية).
let newsRelease = NewsWords(
    ["scene", "scenes", "film", "films", "movie", "movies", "feature", "features", "title", "titles", "release*", "series", "episode*", "volume",
     "vol", "dvd", "vod", "bluray", "blu ray", "trailer*", "teaser*", "bts", "behind the scenes", "stars in", "star in", "starring", "stars alongside",
     "stars opposite", "co star*", "costar*", "headline*", "debut*", "drops", "dropped", "out now", "now available", "available now", "now streaming",
     "streets", "street date", "ships", "on sale", "showcase*", "compilation", "sequel", "parody", "pairs", "paired", "pair up", "pairs up",
     "teams up", "team up", "teamed up", "teams with", "teamed with", "shoots", "shot", "filmed", "latest", "new from", "premiere*", "chart*", "bestseller*", "best seller*",
     "best selling", "top sellers", "top 10", "top ten", "catalog", "catalogue", "lineup", "slate", "threesome", "anal", "gangbang", "pov", "solo",
     "lesbian", "girl girl", "boy girl", "interracial", "creampie", "squirt*", "milf", "stepmom", "stepsis*", "stepsister", "step sister", "taboo",
     "vignette*", "flick", "new video", "new clip", "clip", "clips", "photoset", "gallery", "photo shoot", "photoshoot"],
    ar: ["مشهد", "مشاهد", "فيلم", "افلام", "اصدار", "اصدارات", "اصدرت", "عمل جديد", "اعمال جديدة", "نزل لها", "متوفر الان", "متاح الان", "تريلر",
         "اعلان تشويقي", "مقطع جديد", "فيديو جديد", "تصوير"])

/// تصنيف خبر: نوعه (interview, award, career, signing, move, venture, event, announce, news) أو nil = إعلان عمل/كتالوج ⇒ لا يُعرض.
/// [strict] لمنشورات الحسابات: كلمة واضحة في النص نفسه فقط (بلا «خبر» عام).
public func classifyPress(_ title: String, summary: String = "", strict: Bool = false) -> String? {
    let t = newsPrepared(title)
    for (k, w) in newsStrong where w.hit(t) { return k }
    if newsRelease.hit(t) { return nil }
    for (k, w) in newsWeak where w.hit(t) { return k }
    if strict { return nil }
    let s = newsPrepared(summary)
    if s.count > 2 {
        for (k, w) in newsStrong where w.hit(s) { return k }
        if newsRelease.hit(s) { return nil }
    }
    return "news"
}

/// تصنيف من العنوان وحده؛ "release" = إعلان عمل (لا يُعرض). يبقى للتوافق مع السجلات القديمة.
public func pressCategory(_ title: String) -> String { classifyPress(title) ?? "release" }

public let pressCategoryNames: [String: String] = [
    "interview": "مقابلة", "award": "جوائز وترشيحات", "career": "اعتزال أو عودة", "signing": "عقد جديد", "move": "انتقال",
    "venture": "مشروع خاص", "event": "فعالية وظهور", "announce": "إعلان", "project": "مشروع جديد", "news": "خبر",
]

/// سطر عربي قصير بالخليجي يوضح نوع الخبر — بالقواعد، بلا ذكاء خارجي.
public func pressLineAr(_ category: String, names: [String]) -> String {
    let who = names.prefix(2).joined(separator: " و")
    let n = who.isEmpty ? "ممثلتك" : who
    switch category {
    case "interview": return "مقابلة أو حوار مع \(n)"
    case "award": return "\(n) في الجوائز والترشيحات"
    case "career": return "خبر عن مسيرة \(n): اعتزال أو رجعة"
    case "signing": return "\(n) وقّعت عقد أو شراكة جديدة"
    case "move": return "\(n) انتقلت أو تركت جهة كانت معها"
    case "venture": return "\(n) عندها مشروع خاص جديد"
    case "event": return "\(n) بتحضر فعالية أو ظهور"
    case "announce": return "إعلان جديد من \(n) أو عنها"
    default: return "خبر عن \(n)"
    }
}

/// يطابق الأخبار مع ممثلاتك (بالاسم الكامل أو اسم فني كامل، كلمات كاملة). القاصر لا تُطابق أبدًا.
/// اسم يشترك فيه أكثر من ممثلة لا يُستخدم، والاسم القصير داخل اسم أطول مطابق لا يُحسب («Ann Smith» داخل «Mary Ann Smith»).
/// [followOnly] = المفضلة أو تقييم 3.5+ فقط (لسجل الأخبار)، وإلا كل المكتبة.
public func matchPress(_ items: [FeedItem], lib: [Performer], since: String, followOnly: Bool = true) -> [(FeedItem, Performer)] {
    let adults = lib.filter { !$0.isMinor }.map { ($0, matchableNames($0)) }
    var nameOwners: [String: Set<String>] = [:]
    for (p, ns) in adults { for n in ns { nameOwners[n, default: []].insert(p.id) } }
    let follow = followOnly ? adults.filter { $0.0.fav || $0.0.rating >= 3.5 } : adults
    // أول كلمة من كل اسم: فحص سريع قبل البحث في النص (آلاف الأسماء × مئات الأخبار)
    var names: [(p: Performer, ns: [(name: String, first: Substring)])] = []
    for (p, all) in follow {
        let own = all.filter { nameOwners[$0]?.count == 1 }.map { n in (name: n, first: n.prefix(while: { c in c != " " })) }
        if !own.isEmpty { names.append((p: p, ns: own)) }
    }
    var out: [(FeedItem, Performer)] = []
    for it in items where it.date.isEmpty || it.date >= since {
        let text = wordsPadded(it.title + " " + it.summary)
        let words = Set(text.split(separator: " "))
        for (p, ns) in names {
            guard let n = ns.first(where: { words.contains($0.first) && text.contains(" \($0.name) ") })?.name else { continue }
            // اسم أطول لممثلة ثانية يحتوي هذا الاسم وموجود في النص ⇒ الخبر عنها لا عن هذي
            let shadowed = nameOwners.contains { long, ids in
                long.count > n.count && !ids.contains(p.id) && " \(long) ".contains(" \(n) ") && text.contains(" \(long) ")
            }
            if !shadowed { out.append((it, p)) }
        }
    }
    return out
}

/// مفتاح منع التكرار: نفس الخبر من مصدرين بعنوان متقارب يُعرض مرة.
public func pressKey(_ title: String) -> String { String(wordsPadded(title).trimmingCharacters(in: .whitespaces).prefix(60)) }

// MARK: - Google News (بحث RSS عام باسم الممثلة — أخبار حقيقية من مواقع كثيرة)

/// رابط RSS لأخبار ممثلة بالاسم الكامل مع كلمات تخص المجال (حتى لا يجي شخص عادي بنفس الاسم). بالإنجليزي فقط.
public func googleNewsURL(_ p: Performer) -> URL? {
    guard !p.isMinor, matchableNames(p).contains(wordsPadded(p.name).trimmingCharacters(in: .whitespaces)) else { return nil }
    var c = URLComponents(string: "https://news.google.com/rss/search")
    c?.queryItems = [URLQueryItem(name: "q", value: "\"\(p.name)\" (porn OR adult OR AVN OR XBIZ OR OnlyFans)"),
                     URLQueryItem(name: "hl", value: "en-US"), URLQueryItem(name: "gl", value: "US"), URLQueryItem(name: "ceid", value: "US:en")]
    return c?.url
}

/// عناوين Google News تنتهي بـ « - اسم الموقع»: نفصل الموقع ليصير هو المصدر. ونحذف أي خبر فيه حروف يابانية.
public func cleanGoogleNews(_ items: [FeedItem]) -> [FeedItem] {
    items.compactMap { it in
        guard it.title.range(of: #"[\u3040-\u30ff]"#, options: .regularExpression) == nil else { return nil }
        var title = it.title, src = it.source
        if let r = title.range(of: " - ", options: .backwards), title.distance(from: r.upperBound, to: title.endIndex) <= 40 {
            src = String(title[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            title = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        // ملخص Google News = العنوان نفسه + اسم الموقع ⇒ لا نعرضه
        return FeedItem(title: title, link: it.link, date: it.date, summary: "", source: src.isEmpty ? "Google News" : src)
    }
}

/// من يُسأل عنها في Google News هذه المرة: المتابَعات (مفضلة أو 3.5+) الأقدم فحصًا، كل واحدة مرة كل [every] ثانية، [max] في المرة.
public func googleNewsTargets(_ lib: [Performer], checked: [String: Double], now: Double = Date().timeIntervalSince1970,
                              every: Double = 12 * 3600, max: Int = 10) -> [Performer] {
    let ok = lib.filter { !$0.isMinor && ($0.fav || $0.rating >= 3.5) && googleNewsURL($0) != nil && (checked[$0.id].map { now - $0 >= every } ?? true) }
    return Array(ok.sorted { (checked[$0.id] ?? 0, $1.rating) < (checked[$1.id] ?? 0, $0.rating) }.prefix(max))
}

// MARK: - القصص: خبر واحد مهما تعددت مصادره

public struct PressStory: Identifiable, Sendable, Hashable {
    /// أول رابط (ثابت لنفس الخبر).
    public var id: String { links.first ?? title }
    public var title: String
    public var summary: String
    public var date: String
    public var category: String
    public var links: [String]
    public var sources: [String]
    public var performerIds: [String]
    public var names: [String]
    /// منشور من حسابها (X/انستقرام/Bluesky) لا مقال.
    public var social = false
    public init(title: String, summary: String, date: String, category: String, links: [String], sources: [String],
                performerIds: [String], names: [String], social: Bool = false) {
        self.title = title; self.summary = summary; self.date = date; self.category = category; self.links = links
        self.sources = sources; self.performerIds = performerIds; self.names = names; self.social = social
    }
}

let storyStop: Set<String> = ["the", "and", "for", "with", "from", "her", "his", "new", "into", "that", "this", "has", "have", "are", "was", "will",
                              "its", "about", "after", "over", "out", "how", "why", "who", "what", "xbiz", "avn"]

func storyTokens(_ title: String) -> Set<String> {
    Set(wordsPadded(title).split(separator: " ").map(String.init).filter { $0.count > 2 && !storyStop.contains($0) })
}

func dayIndex(_ d: String) -> Int? {
    let p = d.split(separator: "-").compactMap { Int($0) }
    return p.count == 3 ? p[0] * 372 + p[1] * 31 + p[2] : nil
}

/// نفس الخبر؟ نفس الرابط، أو عنوان شبه مطابق، أو نفس الممثلات ونفس النوع خلال 3 أيام بعنوان متقارب.
public func sameStory(_ a: PressStory, _ b: PressStory) -> Bool {
    sameStory(a, (pressKey(a.title), storyTokens(a.title)), b, (pressKey(b.title), storyTokens(b.title)))
}
func sameStory(_ a: PressStory, _ ka: (key: String, tokens: Set<String>), _ b: PressStory, _ kb: (key: String, tokens: Set<String>)) -> Bool {
    if !Set(a.links).isDisjoint(with: b.links) { return true }
    if ka.key == kb.key { return true }
    let ta = ka.tokens, tb = kb.tokens
    guard !ta.isEmpty, !tb.isEmpty else { return false }
    let j = Double(ta.intersection(tb).count) / Double(ta.union(tb).count)
    if j >= 0.6 { return true }
    let near: Bool = {
        guard let x = dayIndex(a.date), let y = dayIndex(b.date) else { return a.date.isEmpty || b.date.isEmpty }
        return abs(x - y) <= 3
    }()
    return j >= 0.35 && near && a.category == b.category && !Set(a.performerIds).isDisjoint(with: b.performerIds)
}

/// يدمج المكرر (الأحدث أولًا): الروابط والمصادر والممثلات تتجمع في قصة واحدة.
public func dedupeStories(_ list: [PressStory]) -> [PressStory] {
    var out: [PressStory] = []
    var keys: [(key: String, tokens: Set<String>)] = []   // كلمات كل عنوان تُحسب مرة (العنوان ما يتغير بالدمج)
    for s in list.sorted(by: { $0.date > $1.date }) {
        let k = (key: pressKey(s.title), tokens: storyTokens(s.title))
        if let i = out.indices.first(where: { sameStory(out[$0], keys[$0], s, k) }) {
            var m = out[i]
            for l in s.links where !m.links.contains(l) { m.links.append(l) }
            for src in s.sources where !m.sources.contains(src) { m.sources.append(src) }
            for (pid, n) in zip(s.performerIds, s.names) where !m.performerIds.contains(pid) { m.performerIds.append(pid); m.names.append(n) }
            if m.summary.count < s.summary.count { m.summary = s.summary }
            if m.category == "news" { m.category = s.category }
            out[i] = m
        } else { out.append(s); keys.append(k) }
    }
    return out
}

/// مقالات ⇒ قصص مصنفة ومطابقة (المكتبة كلها، بلا القاصرات) وبلا تكرار. إعلانات الأعمال تُحذف.
/// بلا ممثلة مطابقة تبقى القصة (لعرض «الكل») بـ performerIds فارغة.
public func pressStories(_ items: [FeedItem], lib: [Performer], since: String) -> [PressStory] {
    var who: [String: [Performer]] = [:]
    for (it, p) in matchPress(items, lib: lib, since: since, followOnly: false) { who[it.link, default: []].append(p) }
    var raw: [PressStory] = []
    var seenLink = Set<String>()
    for it in items where (it.date.isEmpty || it.date >= since) && seenLink.insert(it.link).inserted {
        guard let cat = classifyPress(it.title, summary: it.summary) else { continue }
        let ps = who[it.link] ?? []
        raw.append(PressStory(title: it.title, summary: it.summary, date: it.date, category: cat, links: [it.link], sources: [it.source],
                              performerIds: ps.map(\.id), names: ps.map(\.name)))
    }
    return dedupeStories(raw)
}

/// منشورات حساباتها (نص المنشور) ⇒ قصص، بتصنيف صارم: ما فيه كلمة خبر واضحة لا يظهر. RedGIFs (وسوم فقط) لا.
public func socialStories(_ posts: [(performerId: String, clip: SocialClip)], lib: [Performer], since: String) -> [PressStory] {
    let byId = Dictionary(lib.filter { !$0.isMinor }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var out: [PressStory] = []
    var seen = Set<String>()
    for (pid, c) in posts where c.platform != .rg {
        guard let p = byId[pid], c.text.count >= 12, c.day.isEmpty || c.day >= since, seen.insert(c.key).inserted,
              let cat = classifyPress(c.text, strict: true) else { continue }
        let link = c.link.hasPrefix("https://") ? c.link : (c.platform == .bsky ? "https://bsky.app/profile/\(c.handle)" : c.platform.mediaPage(c.handle).absoluteString)
        out.append(PressStory(title: String(c.text.prefix(280)), summary: "", date: c.day, category: cat, links: [link],
                              sources: ["\(c.platform.name) @\(c.handle)"], performerIds: [pid], names: [p.name], social: true))
    }
    return out
}

// MARK: - مخزن المقالات (kv: press_cache) — لعرض «كل أخبار المجال» وإعادة المطابقة بعد تعديل المكتبة

public func pressCacheJSON(_ items: [FeedItem]) -> JSONValue {
    .array(items.map { .object(["t": .string($0.title), "l": .string($0.link), "d": .string($0.date), "s": .string($0.summary), "src": .string($0.source)]) })
}

public func pressCacheItems(_ v: JSONValue?) -> [FeedItem] {
    (v?.array ?? []).compactMap { o in
        guard let t = o["t"]?.string, let l = o["l"]?.string, !t.isEmpty, !l.isEmpty else { return nil }
        return FeedItem(title: t, link: l, date: o["d"]?.text ?? "", summary: o["s"]?.text ?? "", source: o["src"]?.text ?? "")
    }
}

/// الجديد أولًا، بلا تكرار رابط، آخر [since] فقط (غير المؤرخ يبقى)، حد أقصى [max].
public func mergePressCache(_ old: [FeedItem], _ new: [FeedItem], since: String, max: Int = 400) -> [FeedItem] {
    var seen = Set<String>()
    let all = (new + old).filter { ($0.date.isEmpty || $0.date >= since) && seen.insert($0.link).inserted }
    return Array(all.sorted { $0.date > $1.date }.prefix(max))
}
