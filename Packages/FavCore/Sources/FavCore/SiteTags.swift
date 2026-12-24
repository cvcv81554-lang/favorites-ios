import Foundation

/// وش موضوع فيديو الموقع، كقائمة وسوم معروفة: من وسوم الموقع نفسه (الواجهة، البطاقة، صفحة الفيديو) ومن كلمات عنوانه.
/// نفس القائمة والقواعد في tv/.../sites/SiteTags.kt: غيّر الاثنين. وسوم العمر والقرابة مو هنا بقصد.
public enum SiteTags {
    public struct Tag: Sendable {
        public let id: String
        public let title: String
        let phrases: [[String]]
        /// اللي ينبحث فيه في المواقع.
        public let query: String
        init(_ id: String, _ title: String, _ words: String...) {
            self.id = id; self.title = title; query = words[0]
            phrases = words.map { $0.split(separator: " ").map(String.init) }
        }
    }

    public static let all: [Tag] = [
        Tag("lesbian", "سحاق", "lesbian", "lesbians", "girl on girl", "girl girl", "scissoring", "tribbing"),
        Tag("threesome", "ثلاثي", "threesome", "threesomes", "ffm", "mmf", "three way", "3some"),
        Tag("group", "جماعي", "gangbang", "gang bang", "orgy", "group sex", "foursome", "group"),
        Tag("anal", "شرجي", "anal", "anal sex", "double anal"),
        Tag("oral", "فموي", "blowjob", "blowjobs", "bj", "deepthroat", "deep throat", "oral", "oral sex", "cunnilingus", "pussy licking", "face sitting", "facesitting"),
        Tag("solo", "لحالها", "solo", "masturbation", "masturbating", "fingering", "solo girl", "solo female"),
        Tag("pov", "من عينه", "pov", "point of view"),
        Tag("massage", "تدليك", "massage", "masseuse", "oil massage"),
        Tag("romantic", "رومانسي", "romantic", "sensual", "passionate", "erotic", "erotica", "for women", "female friendly"),
        Tag("rough", "عنيف", "rough", "rough sex", "hard rough"),
        Tag("bdsm", "تقييد", "bdsm", "bondage", "femdom", "domination", "submissive", "tied up"),
        Tag("creampie", "إنزال داخل", "creampie", "creampies", "internal cumshot"),
        Tag("cumshot", "إنزال برا", "cumshot", "cumshots", "facial", "facials", "cum on tits", "cum in mouth"),
        Tag("squirt", "قذفها", "squirt", "squirting", "squirts"),
        Tag("toys", "ألعاب", "toys", "sex toys", "toy", "dildo", "vibrator", "strapon", "strap on"),
        Tag("milf", "ناضجة", "milf", "milfs", "mature", "cougar", "cougars"),
        Tag("blonde", "شقراء", "blonde", "blondes", "blond"),
        Tag("brunette", "شعرها غامق", "brunette", "brunettes", "black hair", "dark hair"),
        Tag("redhead", "شعرها أحمر", "redhead", "redheads", "red head", "ginger"),
        Tag("latina", "لاتينية", "latina", "latinas", "latin"),
        Tag("ebony", "سمراء", "ebony", "black girl", "black woman"),
        Tag("asian", "آسيوية", "asian", "asians", "thai", "korean", "filipina"),
        Tag("indian", "هندية", "indian", "desi"),
        Tag("arab", "عربية", "arab", "arabic", "arabian"),
        Tag("euro", "أوروبية", "european", "euro", "czech", "russian", "german", "french", "italian", "spanish", "british", "hungarian", "ukrainian"),
        Tag("interracial", "أعراق مختلفة", "interracial", "bbc", "blacked"),
        Tag("bigtits", "صدر كبير", "big tits", "big boobs", "busty", "huge tits", "big natural tits", "big breasts", "huge boobs", "big fake tits"),
        Tag("smalltits", "صدر صغير", "small tits", "small boobs", "tiny tits", "flat chested"),
        Tag("natural", "طبيعي", "natural tits", "natural boobs", "all natural", "natural", "real tits"),
        Tag("bigass", "مؤخرة كبيرة", "big ass", "big butt", "big booty", "pawg", "bubble butt", "huge ass", "booty", "round ass"),
        Tag("curvy", "ممتلئة", "curvy", "bbw", "chubby", "thick", "voluptuous"),
        Tag("tattoo", "وشم", "tattoo", "tattoos", "tattooed", "inked"),
        Tag("glasses", "نظارة", "glasses"),
        Tag("lingerie", "لانجري", "lingerie", "panties", "corset"),
        Tag("stockings", "جوارب", "stockings", "pantyhose", "nylons", "nylon", "fishnet"),
        Tag("outdoor", "برا البيت", "outdoor", "outdoors", "outside", "beach", "pool", "poolside", "public", "nature"),
        Tag("shower", "في الحمّام", "shower", "bathroom", "bath", "bathtub"),
        Tag("office", "في المكتب", "office", "secretary", "boss", "workplace"),
        Tag("uniform", "زي رسمي", "uniform", "nurse", "maid", "police", "stewardess"),
        Tag("cosplay", "تنكّر", "cosplay", "costume"),
        Tag("feet", "أقدام", "feet", "foot fetish", "footjob"),
        Tag("casting", "تجربة أداء", "casting", "audition"),
        Tag("story", "فيه قصة", "story", "storyline", "parody", "feature film", "full movie", "vintage", "retro", "classic"),
        Tag("amateur", "هواة", "amateur", "amateurs", "homemade", "home made"),
    ]
    private static let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    public static func title(_ id: String) -> String { byId[id]?.title ?? id }
    public static func query(_ id: String) -> String { byId[id]?.query ?? "" }

    /// أول كلمة ← العبارات اللي تبدا فيها.
    private static let index: [String: [(words: [String], id: String)]] = {
        var out: [String: [(words: [String], id: String)]] = [:]
        for t in all { for p in t.phrases { out[p[0], default: []].append((p, t.id)) } }
        return out
    }()
    /// كلمة ما تقول شي في عنوان: تنحسب بس لو كانت وسم من الموقع.
    private static let onlyTag: Set<String> = ["group", "natural", "feature", "classic", "story", "nature", "toy", "toys", "thick", "public", "boss", "bath", "costume", "latin", "outside", "ginger", "erotic", "pool", "glasses", "french"]

    private static func words(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    private static func find(_ text: String, tag: Bool, _ out: inout [String]) {
        let w = words(text)
        for i in w.indices {
            for (p, id) in index[w[i]] ?? [] {
                if i + p.count > w.count || Array(w[i..<(i + p.count)]) != p { continue }
                if !tag, p.count == 1, onlyTag.contains(p[0]) { continue }
                if !out.contains(id) { out.append(id) }
            }
        }
    }

    /// الوسوم المعروفة في [tags] الموقع وفي العنوان؛ [names] (الطاقم) مو كلمات عن الفيديو.
    public static func of(_ title: String, tags: [String] = [], names: [String] = []) -> [String] {
        var out: [String] = []
        for t in tags where t.count <= 40 { find(t, tag: true, &out) }
        var plain = title
        for n in names where n.count >= 4 { plain = plain.replacingOccurrences(of: n, with: " | ", options: .caseInsensitive) }
        find(plain, tag: false, &out)
        return out
    }
    /// كل المعروف عن نتيجة: وسوم موقعها وعنوانها.
    public static func of(_ h: SiteHit) -> [String] { union(h.tags, of(h.title, names: h.names)) }
    public static func union(_ a: [String], _ b: [String]) -> [String] { var out = a; for x in b where !out.contains(x) { out.append(x) }; return out }

    // MARK: من صفحة الفيديو

    private static let link = #"(?is)<a\b[^>]{0,400}?href=["'][^"']*/(?:tags?|categor(?:y|ies)|cats?|c|keywords?|k|channels/category)/([a-z0-9%+_.-]{2,60})/?["'][^>]{0,400}>(.{0,200}?)</a>"#
    private static let meta = #"(?i)<meta\b[^>]{0,80}(?:video:tag|article:tag)["'][^>]{0,40}content=["']([^"']{2,400})["']"#
    private static let ld = #""keywords"\s*:\s*(?:"([^"]{3,1500})"|\[([^\]]{3,1500})\])"#
    private static let head = #"(?i)<meta\b[^>]{0,40}name=["']keywords["'][^>]{0,40}content=["']([^"']{3,1500})["']"#

    /// وسوم الصفحة: بياناتها المنظمة وروابط الوسوم حول العنوان، وإلا كلمات رأسها (مو كلمات الموقع العامة). فوق ٦٠ = قائمة، مو وسومه.
    public static func read(_ html: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) {
            let t = SiteParse.unescape(s.trimmingCharacters(in: CharacterSet(charactersIn: " \"\n\t")))
            if !t.isEmpty, !out.contains(t) { out.append(t) }
        }
        for m in rxAll(meta, html).prefix(60) { m.groups[1].components(separatedBy: ",").forEach(add) }
        if let m = rxFirst(ld, html) { (m.groups[1] + m.groups[2]).components(separatedBy: ",").prefix(60).forEach(add) }
        if out.count >= 3 { return out }
        for m in rxAll(link, HitRules.about(html)) {
            let t = SiteParse.unescape(rxReplace("(?s)<[^>]*>", m.groups[2], " "))
            add((2...40).contains(t.count) ? t : rxReplace("[-_+]|%20", m.groups[1], " "))
        }
        if (1...60).contains(out.count) { return out }
        out = []
        let h = rx1(head, html) ?? ""
        if rxHas("(?i)free porn|porn ?tube|free sex|xxx videos", h) { return [] }
        h.components(separatedBy: ",").prefix(60).forEach(add)
        return out
    }

    // MARK: الفلتر

    /// فيه كل [want] وما فيه ولا واحد من [without].
    public static func fits(_ have: [String], want: [String], without: [String]) -> Bool {
        want.allSatisfy(have.contains) && !have.contains(where: without.contains)
    }
    /// الوسم ← كم قائمة فيها، الأكثر أول؛ اللي اختاره يبقى لو صار صفر.
    public static func counts(_ lists: [[String]], chosen: [String] = []) -> [(id: String, n: Int)] {
        var n: [String: Int] = [:], order: [String] = []
        for c in chosen where n[c] == nil { n[c] = 0; order.append(c) }
        for l in lists { for t in Set(l) where byId[t] != nil { if n[t] == nil { order.append(t) }; n[t, default: 0] += 1 } }
        return order.sorted().map { ($0, n[$0] ?? 0) }.sorted { $0.n > $1.n }
    }
}
