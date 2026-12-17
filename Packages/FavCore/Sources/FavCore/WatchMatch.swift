import Foundation

// مطابقة نتائج إضافات المشاهدة مع مكتبتك: مين من ممثلاتك في العنوان، وأي عمل في مكتبتك هو نفسه.

/// مطابقة صارمة لأسماء الممثلات: الربط الغلط أسوأ من الربط الناقص (الناقص يتصلّح بـ«ربط غلط؟ → أضف»).
/// • كلمات كاملة فقط. • الاسم من كلمتين فأكثر: متجاور وبالترتيب و≥6 حروف؛ الأسماء الأخرى المكونة من كلمات عامة/أسماء أولى تُهمل.
/// • الاسم من كلمة وحدة: ≥5 حروف وليس كلمة عامة أو اسمًا أول شائعًا. الاسم الآخر «=Name» يُقبل دائمًا.
/// • الملتصق «EvaElfie»: ككلمة كاملة فقط، أو داخل عنوان بلا فواصل أصلًا.
/// • التداخل: الأطول يفوز. نفس الاسم لممثلتين: الاسم الأساسي يغلب الاسم الآخر، وإلا يُهمل.
/// • قائمة الممثلين تُقارن اسمًا اسمًا (مطابقة تامة)، ولا تُلصق بالعنوان أبدًا.
public struct PerformerMatcher: Sendable {
    struct Pat: Sendable, Equatable { let id: String; let tokens: [String]; let letters: Int }
    struct Hit { let start: Int; let end: Int; let pat: Pat }
    private struct Cand { let pat: Pat; let primary: Bool; let strong: Bool }

    let byFirst: [String: [Pat]]
    let byGlued: [String: Pat]
    /// أسماء أساسية قصيرة/شائعة لا تُقبل من العنوان، لكن تُقبل إذا جات حرفيًا في قائمة الممثلين.
    let castOnly: [String: Pat]
    public let isEmpty: Bool

    public init(_ ps: [Performer]) {
        var cands: [String: [Cand]] = [:]
        for p in ps where !p.id.isEmpty {
            let aliases = p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;/|\n"))
            for (i, raw) in ([p.name] + aliases).enumerated() {
                let s = raw.trimmingCharacters(in: .whitespaces)
                let toks = Self.tokens(s)
                guard !toks.isEmpty else { continue }
                let strong = s.hasPrefix("=") || Self.acceptable(toks, primary: i == 0)
                // الاسم الأساسي يُحفظ حتى لو ضعيف (للمطابقة الحرفية مع قائمة الممثلين)
                guard strong || (i == 0 && toks.joined().count >= 3) else { continue }
                let key = toks.joined(separator: " ")
                if cands[key]?.contains(where: { $0.pat.id == p.id }) == true { continue }
                cands[key, default: []].append(Cand(pat: Pat(id: p.id, tokens: toks, letters: toks.reduce(0) { $0 + $1.count }), primary: i == 0, strong: strong))
            }
        }
        var first: [String: [Pat]] = [:], glued: [String: Pat] = [:], clash = Set<String>(), weak: [String: Pat] = [:]
        for (key, l) in cands {
            let prim = l.filter { $0.primary }
            let winner: Cand? = prim.count == 1 ? prim[0] : (l.count == 1 ? l[0] : nil)
            guard let w = winner else { continue }
            guard w.strong else { weak[key] = w.pat; continue }
            first[w.pat.tokens[0], default: []].append(w.pat)
            guard w.pat.tokens.count >= 2, w.pat.letters >= 8 else { continue }
            let g = w.pat.tokens.joined()
            if let o = glued[g], o.id != w.pat.id { clash.insert(g) } else { glued[g] = w.pat }
        }
        for g in clash { glued[g] = nil }
        byFirst = first.mapValues { $0.sorted { $0.letters > $1.letters } }
        byGlued = glued
        castOnly = weak
        isEmpty = first.isEmpty && weak.isEmpty
    }

    /// المعرّفات بترتيب ظهورها في النص.
    public func match(_ text: String) -> [String] {
        var ids: [String] = []
        for h in hits(Self.tokens(text)) where !ids.contains(h.pat.id) { ids.append(h.pat.id) }
        return ids
    }

    /// المفضّل: العنوان يُفحص، وقائمة الممثلين تُقارن اسمًا اسمًا.
    public func match(title: String, cast: [String]) -> [String] {
        let castToks = cast.map(Self.tokens).filter { !$0.isEmpty }
        var ids: [String] = []
        for h in hits(Self.tokens(title)) where castToks.isEmpty && !ids.contains(h.pat.id) {
            // اسم جزء من اسم أطول في قائمة الممثلين (Anna Bell داخل Anna Bell Peaks) → ليست هي
            if castToks.contains(where: { $0.count > h.pat.tokens.count && $0.containsRun(h.pat.tokens) }) { continue }
            ids.append(h.pat.id)
        }
        for c in castToks {
            let key = c.joined(separator: " ")
            let pat = byFirst[c[0]]?.first(where: { $0.tokens == c }) ?? (c.count == 1 ? byGlued[c[0]] : nil) ?? castOnly[key]
            if let pat, !ids.contains(pat.id) { ids.append(pat.id) }
        }
        return ids
    }

    func hits(_ t: [String]) -> [Hit] {
        guard !t.isEmpty, !byFirst.isEmpty || !byGlued.isEmpty else { return [] }
        var found: [Hit] = []
        if t.count == 1 {                       // الوحدة = حرف
            let s = t[0], n = s.count
            for p in byFirst[s] ?? [] where p.tokens.count == 1 { found.append(Hit(start: 0, end: n, pat: p)) }
            if n >= 12 {
                for (g, p) in byGlued {
                    var from = s.startIndex
                    while from < s.endIndex, let r = s.range(of: g, range: from..<s.endIndex) {
                        found.append(Hit(start: s.distance(from: s.startIndex, to: r.lowerBound), end: s.distance(from: s.startIndex, to: r.upperBound), pat: p))
                        from = r.upperBound
                    }
                }
            } else if let p = byGlued[s] { found.append(Hit(start: 0, end: n, pat: p)) }
        } else {                                // الوحدة = كلمة
            for i in t.indices {
                for p in byFirst[t[i]] ?? [] where i + p.tokens.count <= t.count && t[i..<(i + p.tokens.count)].elementsEqual(p.tokens) {
                    found.append(Hit(start: i, end: i + p.tokens.count, pat: p))
                }
                if let p = byGlued[t[i]] { found.append(Hit(start: i, end: i + 1, pat: p)) }
            }
        }
        var taken = Set<Int>(), out: [Hit] = []
        let ordered = found.sorted { a, b in a.pat.letters != b.pat.letters ? a.pat.letters > b.pat.letters : a.start < b.start }
        for h in ordered where h.end > h.start && (h.start..<h.end).allSatisfy({ !taken.contains($0) }) {
            out.append(h); taken.formUnion(h.start..<h.end)
        }
        return out.sorted { $0.start < $1.start }
    }

    static func tokens(_ s: String) -> [String] { normTitle(s).split(separator: " ").map(String.init) }

    static func acceptable(_ t: [String], primary: Bool) -> Bool {
        if t.contains(where: { $0.allSatisfy(\.isNumber) }) { return false }
        let letters = t.reduce(0) { $0 + $1.count }
        if t.count >= 2 { return letters >= 6 && (primary || !t.allSatisfy { commonWords.contains($0) || firstNames.contains($0) }) }
        return letters >= 5 && !commonWords.contains(t[0]) && !firstNames.contains(t[0])
    }

    static let commonWords: Set<String> = Set("""
    the and with her his for you she new hot sex sexy cute sweet baby babe babes girl girls lady teen teens young little petite busty blonde blond \
    brunette redhead latina ebony asian milf mom mommy step sister daddy family friend friends angel angels honey candy sugar kitty bunny cherry peach \
    summer autumn winter spring april august star stars storm crystal diamond amber daisy violet jasmine hazel pearl silver golden gold ruby jade rose \
    lily ivy sky rain sunny sunshine morning night evening party school college office hotel beach house home garden kitchen shower bedroom secret \
    dream dreams fantasy passion lover lovers love sensual desire bride nurse teacher student model models beauty beautiful pretty princess queen \
    goddess heaven paradise velvet satin venus magic lucky happy juicy creamy spicy foxy naughty dirty kinky wild tease solo lingerie erotic glamour \
    first again finally perfect double vacation holiday christmas exclusive compilation scene scenes video part episode volume special premium natural \
    fitness yoga workout massage casting audition private outdoor romantic intimate fresh debut
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static let firstNames: Set<String> = Set("""
    anna emma olivia sophia sophie mia ava emily ella chloe lily grace jessica jennifer ashley amanda sarah samantha nicole stephanie elizabeth rachel \
    megan lauren hannah victoria natalie alexa alexis alexandra alice amy angela ariana ariel bella bianca brooke candice carmen carla caroline \
    christina claire daniela diana elena elisa erica eve gabriela gina hailey heather isabella jenna jessie julia julie kate katie katerina kayla \
    kelly kira kristina lana laura leah lena lexi linda lisa lola lucy luna maria marie marina mary maya melissa michelle mila monica nadia naomi \
    natasha nikki nina paige rebecca riley sabrina sandra sara selena sienna sofia stella tanya tiffany tina valentina vanessa veronica zoe abigail \
    adriana aria camila carolina cindy eliza gloria harley holly irina jane jenny joanna karina katya kristen kylie lacey layla lilly lindsey mandy \
    melanie molly nancy olga penny sally scarlett serena skylar sydney tara taylor valerie wendy
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}

fileprivate extension Array where Element == String {
    func containsRun(_ r: [String]) -> Bool {
        guard !r.isEmpty, r.count <= count else { return false }
        return (0...(count - r.count)).contains { self[$0..<($0 + r.count)].elementsEqual(r) }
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

/// أي عمل في مكتبتك هو نفس نتيجة الإضافة؟ عنوان العمل كاملًا بكلمات كاملة، أو نفس التاريخ مع نفس الاستديو.
/// التاريخ وحده يُقبل فقط إذا الاستديو غير معروف وعندها عمل وحيد ذاك اليوم.
public func matchLibraryWork(title: String, date: String, performerIds: [String], works: [WorkGroup], studio: String = "") -> WorkGroup? {
    guard !performerIds.isEmpty else { return nil }
    let toks = normTitle(title).split(separator: " ").map(String.init)
    let spaced = " " + toks.joined(separator: " ") + " "
    let glued = Set(toks)
    let mine = works.filter { g in g.who.contains { performerIds.contains($0.id) } }
    let byTitle = mine.filter { g in
        let gt = normTitle(g.t); guard gt.count >= 8 else { return false }
        return (gt.contains(" ") && spaced.contains(" \(gt) ")) || glued.contains(gt.replacingOccurrences(of: " ", with: ""))
    }
    if let g = byTitle.max(by: { $0.t.count < $1.t.count }) { return g }
    guard !date.isEmpty else { return nil }
    let st = normTitle(studio).replacingOccurrences(of: " ", with: "")
    let same = mine.filter { $0.d == date }
    let studioHit = same.filter { g in
        let s = normTitle(g.s); guard s.count >= 3 else { return false }
        let sc = s.replacingOccurrences(of: " ", with: "")
        return (!st.isEmpty && sc == st) || spaced.contains(" \(s) ") || glued.contains(sc)
    }
    if studioHit.count == 1 { return studioHit[0] }
    if st.isEmpty && same.count == 1 && studioHit.isEmpty {
        // استديو الملف غير معروف: نقبل فقط إذا استديو العمل ما يناقض العنوان
        return same[0]
    }
    return nil
}

/// مفتاح دمج النتائج المكررة من عدة إضافات: التاريخ + الممثلات، وإلا العنوان المطبّع.
public func watchDedupKey(title: String, date: String, performerIds: [String]) -> String {
    if !date.isEmpty && !performerIds.isEmpty { return date + "|" + performerIds.sorted().joined(separator: ",") }
    return normTitle(watchCleanTitle(title))
}

/// Restrict external matches to a specific title and people verified in the local library.
public func siteTitleMatches(_ title: String, result: String, people: [String], cast: [String]) -> Bool {
    let q = normTitle(title), t = " " + normTitle(result) + " "
    guard q.count >= 6, q.split(separator: " ").count >= 2, t.contains(" " + q + " "),
          result.range(of: #"[\u3040-\u30ff]|\b(jav|japan|japanese)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return false }
    let names = Set(people.map(normTitle).filter { $0.contains(" ") })
    guard !names.isEmpty else { return false }
    if !cast.isEmpty { return Set(cast.map(normTitle)) == names }
    return names.allSatisfy { t.contains(" " + $0 + " ") }
}
