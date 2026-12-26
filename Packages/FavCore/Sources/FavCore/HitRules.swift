import Foundation

// نتيجة الموقع وش هي فعلًا: لمين، جودتها، كاملة أو مقطع، وأي النتايج نفس الفيديو، وأي عمل في المكتبة هي.
// نفس قواعد التلفزيون tv/.../sites/HitRules.kt (ونفس اختباراته) — غيّر الاثنين.

/// اللي قالته صفحة الفيديو نفسه: أعلى دقة، الثواني، الطاقم. 0 / فاضي = الصفحة ما تقول. ‎d = -1‎: الفيديو انحذف.
public struct SiteFact: Codable, Hashable, Sendable {
    public var h: Int
    public var d: Int
    public var cast: [String]
    /// ملي ثانية.
    public var at: Int64
    /// الوسوم المعروفة ([SiteTags])، والقناة أو الاستديو ([SiteChannels]). nil = انقرت قبل ما نهتم فيها.
    public var tags: [String]?
    public var chan: String?
    public var chanName: String?
    public init(h: Int = 0, d: Int = 0, cast: [String] = [], at: Int64 = 0, tags: [String]? = nil, channel: SiteChannel? = nil) {
        self.h = h; self.d = d; self.cast = cast; self.at = at; self.tags = tags; chan = channel?.url; chanName = channel?.title
    }
    public var channel: SiteChannel? { chan.map { SiteChannel($0, chanName ?? "") } }
}

public enum HitRules {
    public enum Claim: Sendable { case yes, check, no }

    /// أسماؤها. [firm]: لها وحدها، تكفي دليل. [loose]: يستخدمها غيرها بعد (StashDB / المكتبة) أو كلمة وحدة: ندوّر فيها، بس النتيجة
    /// تحتاج اسم من [firm] في صفحة الفيديو نفسه.
    public struct Her: Sendable {
        public let firm: [String]
        public let loose: [String]
        public let oneWord: Bool
        private let sure: PerformerMatcher
        private let wide: PerformerMatcher
        private static let id = "her"

        private static func matcher(_ l: [String]) -> PerformerMatcher {
            PerformerMatcher([Performer(["id": .string(id), "name": .string(l.first ?? ""),
                                         "aliases": .string(l.dropFirst().map { "=" + $0.replacingOccurrences(of: ",", with: " ") }.joined(separator: ","))])], strictAliases: true)
        }
        public init(_ firm: [String], _ loose: [String] = []) {
            self.firm = firm; self.loose = loose
            sure = Self.matcher(firm)
            wide = loose.isEmpty ? sure : Self.matcher(firm + loose)
            oneWord = firm.allSatisfy { PerformerMatcher.tokens($0).count < 2 }
        }
        public func isFirm(_ title: String, _ cast: [String]) -> Bool { !sure.matchSite(title, cast).isEmpty }
        public func isAny(_ title: String, _ cast: [String]) -> Bool { !wide.matchSite(title, cast).isEmpty }
        public var all: [String] { firm + loose }
        /// مفتاح الكاش: يتغيّر لمن تتغيّر أسماؤها.
        public var key: String { firm.map(normTitle).joined(separator: "|") + "||" + loose.map(normTitle).joined(separator: "|") }
    }

    /// اسمها مكتوب عشان يبيع غيرها.
    static let bait = #"(?i)\b(?:look[- ]?a?likes?|looks? (?:just )?like|resembl\w+|similar to|deep ?fakes?|face ?swap|ai[- ]generated|cosplay(?:ing)? as)\b"#
    /// مو مشهد أصلًا: بعضهن ترفع ألعابها وسواليفها.
    static let game = #"(?i)\b(?:minecraft|roblox|fortnite|among us|call of duty|warzone|elden ring|pok[eé]mon|skyrim|valorant|overwatch|league of legends|world of warcraft|stardew|gta ?(?:v|5|online)|the sims|sims 4|resident evil|dark souls|zelda|mario kart|phasmophobia|baldur'?s gate|genshin|undertale|terraria|subnautica|game ?play|play ?through|walk ?through|speed ?run|unboxing|twitch (?:stream|vod)|(?:video )?game review)\b"#
    static let letsPlay = #"(?i)\blet.?s play\b.{0,60}\b(?:part|episode|ep|game|gaming|stream)\b|\b(?:part|episode|ep)\b.{0,60}\blet.?s play\b"#
    public static func offTopic(_ title: String) -> Bool { rxHas(game, title) || rxHas(letsPlay, title) }

    /// هي لها؟ اسمها الأكيد في العنوان أو طاقم الموقع = نعم. وسم، أو صفحتها في الموقع (تعرض مقترحات بعد)، أو اسم يستخدمه غيرها = يمكن.
    public static func claim(_ her: Her, _ h: SiteHit) -> Claim {
        if rxHas(bait, h.title) || offTopic(h.title) { return .no }
        // اسم من كلمة وحدة في العنوان غالبًا لغيرها: لازم يكون في الطاقم
        if her.oneWord, !her.isFirm("", h.names), her.isAny(h.title, h.names + h.weak) { return .check }
        if her.isFirm(h.title, h.names) { return .yes }
        return h.credited || her.isAny(h.title, h.names + h.weak) ? .check : .no
    }

    /// نفسه بعد ما انقرت صفحة الفيديو: طاقمها يحسم، وبدون طاقم يبقى مفتوح.
    public static func settle(_ her: Her, _ f: SiteFact) -> Claim {
        if f.cast.isEmpty { return .check }
        if her.isFirm("", f.cast) { return .yes }
        return her.isAny("", f.cast) ? .check : .no
    }

    // MARK: من كود الصفحة

    /// شارة الجودة على البطاقة، 0 = ما فيه. «HD» لحالها = 720 على الأقل.
    public static func cardQuality(_ card: String) -> Int {
        let badge = #"(?i)>\s*(?:full\s*)?(4k|2160p?|1440p?|1080p?|720p?|480p?|360p?|240p?|uhd|fhd|qhd|hd)(?:\s*(?:hd|60\s*fps|\+))?\s*<"#
        switch (rx1(badge, card) ?? "").lowercased().replacingOccurrences(of: "p", with: "") {
        case "4k", "2160", "uhd": return 2160
        case "1440", "qhd": return 1440
        case "1080", "fhd": return 1080
        case "720", "hd": return 720
        case "480": return 480
        case "360": return 360
        case "240": return 240
        default:
            if rxHas(#"(?i)qlt_4k|class=["'][^"']*\b(?:is-4k|icon-4k|video-4k|ico-4k|flag-4k)\b"#, card) { return 2160 }
            return rxHas(#"(?i)qlt_(?:full_?)?hd|class=["'][^"']*\b(?:is-hd|hd-icon|icon-hd|video-hd|thumb-hd|ico-hd|flag-hd)\b"#, card) ? 720 : 0
        }
    }

    private static let castLink = #"(?is)<a\b[^>]{0,400}?href=["'][^"']*/(?:models?|pornstars?|porn-stars?|pornostars?|actress(?:es)?|stars?|performers?|cast|babes?|girls?)/([a-z0-9%._+-]{3,60})/?["'][^>]{0,400}>(.{0,300}?)</a>"#
    private static let related = #"(?i)(?:id|class)=["'][^"']*(?:related|recommended|suggested|suggestions(?!row)|similar|more-videos|also-like)[^"']*["']|>\s*(?:related|recommended|similar) (?:videos|porn)|you may also like"#
    private static let notAName: Set<String> = ["all", "top", "new", "popular", "top-rated", "most-viewed", "most-popular", "list", "a-z", "female", "male",
                                                "newest", "latest", "trending", "random"]

    /// الجزء اللي عن الفيديو نفسه من صفحته: من عنوانه ([before] حرف قبله) لين الفيديوهات المشابهة.
    static func about(_ html: String, before: Int = 0) -> String {
        let ns = html as NSString
        var h1 = ns.range(of: "<h1", options: .caseInsensitive).location
        if h1 == NSNotFound { h1 = titlePlace(html, ns) }
        let rest = ns.substring(with: NSRange(location: h1, length: min(60_000, ns.length - h1)))
        let end = rxFirst(related, rest)?.range.location ?? (rest as NSString).length
        let from = max(0, h1 - before)
        return ns.substring(with: NSRange(location: from, length: h1 - from + end))
    }
    /// صفحات بلا ‎<h1>‎: المكان اللي ينكتب فيه أول عنوان الصفحة مرة ثانية داخلها.
    private static func titlePlace(_ html: String, _ ns: NSString) -> Int {
        guard let t = rx1(#"(?is)<title[^>]*>\s*([^<]{12,300})"#, html)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return 0 }
        let body = ns.range(of: "<body", options: .caseInsensitive).location
        let from = body == NSNotFound ? 0 : body
        let at = ns.range(of: ">" + t.prefix(18), options: .caseInsensitive, range: NSRange(location: from, length: ns.length - from)).location
        return at == NSNotFound ? 0 : at
    }

    /// اللي تسميهم صفحة الفيديو: بياناتها المنظمة، وإلا روابط الممثلات حول عنوانها. فاضي = ما قالت.
    public static func cast(_ html: String) -> [String] {
        if let a = rx1(#"(?s)"actors?"\s*:\s*(\[.{0,2000}?\]|\{.{0,300}?\})"#, html) {
            var l: [String] = []
            for m in rxAll(#""name"\s*:\s*"([^"]{3,60})""#, a) {
                let n = SiteParse.unescape(SiteParse.jsonUnescape(m.groups[1]))
                if !l.contains(n) { l.append(n) }
            }
            if !l.isEmpty && l.count <= 12 { return l }
        }
        let region = about(html)
        var out: [String] = []
        for m in rxAll(castLink, region) {
            let slug = m.groups[1].lowercased()
            if notAName.contains(slug) || slug.allSatisfy(\.isNumber) { continue }
            let text = SiteParse.unescape(rxReplace("(?s)<[^>]*>", m.groups[2], " "))
            let fine = (3...40).contains(text.count) && text.filter({ $0 == " " }).count <= 4 && text.contains(where: \.isLetter) && !text.contains(where: \.isNumber)
            let name = fine ? text : rxReplace(#"\d+"#, rxReplace("[-_+]|%20", slug, " "), "").trimmingCharacters(in: .whitespaces)
            if name.count >= 3, !out.contains(name) { out.append(name) }
        }
        return out.count > 12 ? [] : out   // قائمة ممثلات، مو طاقم
    }

    public static func pageSeconds(_ html: String) -> Int {
        if let s = rx1(#"(?i)(?:video:duration|og:duration|og:video:duration)["'][^>]{0,40}content=["'](\d{2,5})"#, html) { return Int(s) ?? 0 }
        let iso = #"(?i)"duration"\s*:\s*"P(?:\d+D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)(?:\.\d+)?S)?"|(?:duration)["'][^>]{0,60}content=["']PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?"#
        // مشغّلات KVS: ‎duration: '2089'‎ في إعداداتها
        guard let g = rxFirst(iso, html)?.groups else { return Int(rx1(#"(?i)[\s,{]duration\s*:\s*["'](\d{2,5})["']"#, html) ?? "") ?? 0 }
        let p = g[1...3].contains { !$0.isEmpty } ? Array(g[1...3]) : Array(g[4...6])
        return (Int(p[0]) ?? 0) * 3600 + (Int(p[1]) ?? 0) * 60 + (Int(p[2]) ?? 0)
    }

    // MARK: كاملة أو مقطع

    /// الاستديوهات تنزّل مشاهدها مقصوصة ١٥–١٦ دقيقة على المواقع المجانية؛ الكاملة تبدأ فوقها بشوي.
    public static let fullSec = 18 * 60
    static let mixRx = #"(?i)\b(?:compilations?|compil\w*|cumpilation|[chp]mv|best of|top \d+|highlights?|montage|se(?:l)+ection|mega ?mix|trailers?|teasers?|previews?|promo|podcasts?|vlogs?|behind the scenes|bts|q ?& ?a|bloopers|music video|x?vr|vr ?180|180 ?vr|oculus|side by side|joi countdown)\b"#

    /// قطع من فيديوهات كثيرة أو إعلان أو نظارات VR: ما تنحسب عمل كامل مهما طالت.
    public static func mix(_ title: String) -> Bool { facts(title).mix }

    /// عمل كامل: ثلاثة أرباع عمل المكتبة اللي هو، وإلا [fullSec] وفوق. مدة مجهولة = ما ندري.
    public static func full(_ sec: Int, _ workSec: Int) -> Bool {
        if sec <= 0 { return false }
        return workSec >= 300 ? sec >= workSec * 3 / 4 : sec >= fullSec
    }

    /// أكيد هو [g]، يكفي عشان ينكتب عليه «شفته» وتقييم. الشارة على البطاقة يكفيها ``Works/find(_:)``، وهذي لا:
    /// مو تجميعة، مو جزء ثاني، ونفس المدة تقريبًا؛ مدة مختلفة أو مجهولة تحتاج الاستديو وعنوان من ثلاث كلمات.
    public static func certain(_ h: SiteHit, _ g: WorkGroup) -> Bool {
        let sec = workSeconds(g.du), t = facts(h.title), w = facts(g.t)
        guard full(h.durSec, sec), !t.mix || w.mix, t.numbers.isSubset(of: w.numbers) else { return false }
        if sec > 0, abs(h.durSec - sec) <= max(90, sec / 10) { return true }
        let names = Set(g.who.flatMap { SiteMatch.words($0.name) }), studio = SiteMatch.words(g.s).joined()
        return t.numbers == w.numbers && Set(SiteMatch.words(SiteMatch.cleanTitle(g.t))).subtracting(names).count >= 3
            && studio.count >= 4 && t.words.joined().contains(studio)
    }

    static let noise = #"(?i)[\[(]\s*[\])]|\.(?:mp4|mkv|wmv|avi)\b|[\[(]\s*(?:full ?hd|uhd|fhd|hd|4k|2160p?|1440p?|1080p?|720p?|480p?|60 ?fps|new|full|xxx|uncut|\d{4}|[\s,/|]+)+\s*[\])]|#\w+|https?://\S+|\b\S+\.(?:com|net|xxx|org)\b|\s[-|–]\s*(?:porn ?hub|xvideos|xhamster|eporner|spankbang|tnaflix|redtube|youporn)\s*$"#

    /// العنوان كما ينعرض: بلا وسوم ولا روابط ولا الجودة اللي تقولها الشارة.
    public static func display(_ title: String) -> String {
        let t = rxReplace(#"\s+"#, rxReplace(noise, title, " "), " ").trimmingCharacters(in: CharacterSet(charactersIn: " -|,·–."))
        return t.filter(\.isLetter).count < 4 ? title : t
    }

    // MARK: نفس الفيديو مرتين

    /// اللي ينقرا من العنوان مرة وحدة: القائمة تنرتب وتنجمع من جديد مع كل موقع يرد.
    final class TitleFacts {
        let words: [String]
        let bare: Set<String>
        let numbers: Set<String>
        let mix: Bool
        let pixels: Int
        init(_ title: String) {
            let quality = #"(?i)\b(4k|2160p?|1440p?|1080p?|720p?|480p?|360p?|uhd|fhd|hd|60\s*fps)\b"#
            let year = #"\b(?:19|20)\d{2}\b|\b\d{1,2}[./-]\d{1,2}[./-]\d{2,4}\b"#
            let b = rxReplace(year, rxReplace(quality, title, " "), " ")
            words = SiteMatch.words(title)
            bare = Set(SiteMatch.words(b)).filter { !$0.allSatisfy(\.isNumber) }
            numbers = Set(rxAll(#"\d+"#, b).map { String($0.groups[0].drop { $0 == "0" }) })
            mix = rxHas(mixRx, title)
            pixels = SiteChoice.readPixels(title)
        }
    }
    private static let titles: NSCache<NSString, TitleFacts> = { let c = NSCache<NSString, TitleFacts>(); c.countLimit = 8000; return c }()
    static func facts(_ title: String) -> TitleFacts {
        if let f = titles.object(forKey: title as NSString) { return f }
        let f = TitleFacts(title)
        titles.setObject(f, forKey: title as NSString)
        return f
    }

    struct Key {
        let h: SiteHit
        let picture: Bool
        let words: Set<String>
        let numbers: Set<String>
        init(_ h: SiteHit, noise: Set<String>, picture: Bool) {
            self.h = h; self.picture = picture
            let f = HitRules.facts(h.title)
            words = f.bare.subtracting(noise)
            numbers = f.numbers
        }
    }

    static func sameVideo(_ a: Key, _ b: Key) -> Bool {
        let x = a.h, y = b.h
        if x.page == y.page { return true }
        let d = abs(x.durSec - y.durSec), long = max(x.durSec, y.durSec)
        if x.durSec < 60 || y.durSec < 60 { return false }
        if let w = x.work, w == y.work { return d <= long / 10 }
        if a.picture && x.thumb == y.thumb && d <= long / 20 { return true }
        if !x.names.isEmpty && !y.names.isEmpty && !x.names.contains(where: { n in y.names.contains { $0.caseInsensitiveCompare(n) == .orderedSame } }) { return false }
        if a.numbers != b.numbers { return false }   // جزء ١ / جزء ٢
        let shared = a.words.intersection(b.words).count
        let least = min(a.words.count, b.words.count)
        // الإعلانات ومقاطع الاستديو تنقص على مدة مدوّرة: نفس المدة هناك ما تقول كثير
        let round = x.durSec % 60 == 0 || x.durSec % 60 == 30 || long < 1000
        if d <= 1 { return least == 0 ? d == 0 && !round : shared >= 1 && shared * (round ? 2 : 4) >= least }
        if d <= max(3, long / 100) { return least >= 1 && (shared >= 2 || shared == least) && shared * 2 >= least }
        if d <= long / 16 { return shared >= 3 && shared * 10 >= least * 8 }
        return false
    }

    /// كلمات في عناوين كثيرة من القائمة (اسمها، الاستديوهات): ما تقول أي فيديو هو.
    static func noise(_ hits: [SiteHit]) -> Set<String> {
        if hits.count < 6 { return [] }
        var n: [String: Int] = [:]
        for h in hits { for w in Set(facts(h.title).words) { n[w, default: 0] += 1 } }
        return Set(n.filter { $0.value >= 4 && $0.value * 14 >= hits.count }.keys)
    }

    /// القائمة مجموعات، كل مجموعة نفس الفيديو، بترتيب أول واحد من كل مجموعة.
    public static func groups(_ hits: [SiteHit]) -> [[SiteHit]] {
        let common = noise(hits)
        var thumbs: [String: Int] = [:]
        for h in hits { thumbs[h.thumb, default: 0] += 1 }
        var groups: [[Key]] = []
        var lengths: [Int] = [], byLength: [Int: [Int]] = [:]   // المدد مرتبة ← أرقام المجموعات
        func lower(_ v: Int) -> Int {
            var lo = 0, hi = lengths.count
            while lo < hi { let m = (lo + hi) / 2; if lengths[m] < v { lo = m + 1 } else { hi = m } }
            return lo
        }
        var pages = Set<String>()
        for h in hits where pages.insert(h.page).inserted {
            let k = Key(h, noise: common, picture: !h.thumb.isEmpty && (thumbs[h.thumb] ?? 0) < 4)   // صورة بديلة ما تقول شي
            var near: Int?
            if h.durSec >= 60 {
                let top = h.durSec * 114 / 100 + 3
                var i = lower(h.durSec * 88 / 100)
                while near == nil, i < lengths.count, lengths[i] <= top {
                    near = byLength[lengths[i]]?.first { sameVideo(groups[$0][0], k) }
                    i += 1
                }
            }
            if let near { groups[near].append(k); continue }
            groups.append([k])
            if h.durSec >= 60 {
                if byLength[h.durSec] == nil { lengths.insert(h.durSec, at: lower(h.durSec)) }
                byLength[h.durSec, default: []].append(groups.count - 1)
            }
        }
        return groups.map { $0.map(\.h) }
    }

    // MARK: أي عمل في المكتبة

    /// أعمالها في المكتبة، بكلمات عناوينها.
    public struct Works: Sendable {
        private struct W: Sendable { let key: String; let words: Set<String>; let sec: Int; let studio: String }
        private let list: [W]
        private var byWord: [String: [Int]] = [:]

        public init(_ works: [WorkGroup], names: [String]) {
            let own = Set(names.flatMap { SiteMatch.words($0) })
            list = works.map { g in
                W(key: g.key, words: Set(SiteMatch.words(SiteMatch.cleanTitle(g.t))).subtracting(own), sec: workSeconds(g.du), studio: SiteMatch.words(g.s).joined())
            }
            for (i, w) in list.enumerated() { for t in w.words { byWord[t, default: []].append(i) } }
        }

        /// العمل اللي عنوانه كامل داخل عنوان النتيجة، ومو أقصر منها بكثير. عنوان من كلمة يحتاج الاستديو، ومن كلمتين الاستديو أو نفس المدة.
        /// اثنين متساوين = ولا واحد.
        public func find(_ h: SiteHit) -> String? {
            let w = SiteMatch.words(h.title), have = Set(w), glued = w.joined()
            var best: W?, top = 0.0, tie = false
            var seen = Set<Int>()
            for i in have.sorted().flatMap({ byWord[$0] ?? [] }) where seen.insert(i).inserted {
                let x = list[i]
                if !x.words.isSubset(of: have) { continue }
                if x.sec > 0 && h.durSec > x.sec * 5 / 4 + 120 { continue }
                let studio = x.studio.count >= 4 && glued.contains(x.studio)
                let length = x.sec > 0 && h.durSec > 0 && abs(x.sec - h.durSec) <= max(75, x.sec / 25)
                if !studio && x.words.count < (length ? 2 : 3) { continue }
                let s = Double(x.words.count) + (studio ? 1.5 : 0) + (length ? 1 : 0)
                if s > top { best = x; top = s; tie = false } else if s == top && x.key != best?.key { tie = true }
            }
            return tie ? nil : best?.key
        }
    }
}

/// مدة العمل في المكتبة بالدقايق غالبًا، وبعض المصادر تعطيها ثواني.
public func workSeconds(_ du: Int) -> Int { du > 600 ? du : max(0, du) * 60 }

// MARK: نتايج ممثلة وحدة

/// يحكم على كل نتيجة في بحث ممثلة: اللي قاله الموقع + صفحة الفيديو + أعمالها + اللي علّمه صاحب التطبيق. بلا شبكة.
public struct SiteJudge: Sendable {
    public let pid: String
    public let her: HitRules.Her
    let works: HitRules.Works
    let marks: SiteMarks
    let blocked: PerformerMatcher?
    private let wrong: [String]
    private let good: [String]
    private let own: Set<String>

    /// [library]: كل المكتبة — ممثلة مو مؤكد عمرها فوق 18 في الفيديو = ما ينعرض.
    public init(pid: String, her: HitRules.Her, works: [WorkGroup], marks: SiteMarks, library: [Performer]) {
        self.pid = pid; self.her = her; self.marks = marks
        self.works = HitRules.Works(works.filter { g in g.who.contains { $0.id == pid } }, names: her.all)
        let minors = library.filter(\.isMinor)
        blocked = minors.isEmpty ? nil : PerformerMatcher(minors)
        wrong = marks.wrong[pid] ?? []
        good = wrong.isEmpty ? [] : marks.saved.filter { $0.who.contains(pid) }.map(\.title)
            + marks.played.filter { $0.who.contains(pid) && $0.watched > 300 }.map(\.title)
        own = Set(her.all.flatMap { SiteMatch.words($0) })
    }

    /// النتيجة بكل اللي نعرفه، أو nil: مو لها، أو أخفاها، أو انحذفت، أو فيها ممثلة مو مؤكد عمرها.
    public func judge(_ h: SiteHit, _ fact: SiteFact?) -> SiteHit? {
        if SiteMatch.isExcluded(h.title) || marks.hidden.contains(h.page) || marks.notHer.contains(pid + "|" + h.page) { return nil }
        // المحفوظ «نعم» ينسأل من جديد: القواعد أو أسماؤها تغيّرت يمكن
        let claim = h.sure ? HitRules.claim(her, h) : .check
        if claim == .no || HitRules.offTopic(h.title) { return nil }
        var x = h
        if claim != .yes { x.sure = false }
        if let f = fact {
            if f.d < 0 { return nil }
            x.q = max(x.q, f.h)
            if f.d > 0 { x.durSec = f.d }
            for n in f.cast where !x.names.contains(n) { x.names.append(n) }
            if let t = f.tags { x.tags = SiteTags.union(x.tags, t) }
            if !x.sure {
                switch HitRules.settle(her, f) {
                case .yes: x.sure = true
                case .no: return nil
                case .check: break
                }
            }
        }
        // عنوان عمل من أعمالها كامل دليل بعد
        if let w = works.find(x) { x.work = w; x.sure = true }
        if let b = blocked, !b.matchSite(x.title, x.names + x.weak).isEmpty { return nil }
        // مثل اللي قال إنها مو لها: تحت «غير مؤكدة»، إلا لو الموقع نفسه يسميها
        if !wrong.isEmpty, x.sure, x.work == nil, !x.names.contains(where: { her.isFirm("", [$0]) }), SiteTaste.rejected(x.title, wrong: wrong, good: good, own: own) { x.sure = false }
        return x
    }
}
