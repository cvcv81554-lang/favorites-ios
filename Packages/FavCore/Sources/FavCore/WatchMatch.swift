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

    /// [strictAliases] (نتائج المواقع): الاسم الثاني من كلمة وحدة ينحسب بس لو «=Name» — عناوين المواقع فوضى واللقب لحاله يلقط غيرها.
    public init(_ ps: [Performer], strictAliases: Bool = false) {
        var cands: [String: [Cand]] = [:]
        for p in ps where !p.id.isEmpty {
            let aliases = p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;/|\n"))
            for (i, raw) in ([p.name] + aliases).enumerated() {
                let s = raw.trimmingCharacters(in: .whitespaces)
                let toks = Self.tokens(s)
                guard !toks.isEmpty else { continue }
                if strictAliases, i > 0, toks.count == 1, !s.hasPrefix("=") { continue }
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
        let rt = Self.rich(text)
        for h in hits(rt.map(\.low)) where !ids.contains(h.pat.id) && Self.plausible(h, rt) { ids.append(h.pat.id) }
        return ids
    }

    /// المفضّل: إذا الإضافة عطت قائمة ممثلين، هي المرجع (اسمًا اسمًا، مطابقة تامة) والعنوان ما يُفحص؛ وإلا يُفحص العنوان.
    public func match(title: String, cast: [String]) -> [String] {
        let castToks = cast.map(Self.tokens).filter { !$0.isEmpty }
        var ids: [String] = []
        let rt = castToks.isEmpty ? Self.rich(title) : []
        for h in hits(rt.map(\.low)) where castToks.isEmpty && !ids.contains(h.pat.id) && Self.plausible(h, rt) {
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

    /// نتيجة موقع: قائمة الموقع والعنوان مع بعض (قوائم المواقع ناقصة غالبًا)، والاسم القصير داخل اسم أطول مو هي.
    public func matchSite(_ title: String, _ cast: [String]) -> [String] {
        let castToks = cast.map(Self.tokens).filter { !$0.isEmpty }
        var ids: [String] = []
        for c in castToks where !castToks.contains(where: { $0.count > c.count && $0.containsRun(c) }) {
            let pat = byFirst[c[0]]?.first(where: { $0.tokens == c }) ?? (c.count == 1 ? byGlued[c[0]] : nil) ?? castOnly[c.joined(separator: " ")]
            if let pat, !ids.contains(pat.id) { ids.append(pat.id) }
        }
        let rt = Self.rich(title)
        let noCase = rt.filter(\.cap).count <= 1
        for h in hits(rt.map(\.low)) where !ids.contains(h.pat.id) && Self.plausible(h, rt, noCase: noCase) {
            if castToks.contains(where: { $0.count > h.pat.tokens.count && $0.containsRun(h.pat.tokens) }) { continue }
            ids.append(h.pat.id)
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

    /// كلمة من النص مع شكلها الأصلي (للحكم على السياق).
    struct Tok { let low: String; let cap: Bool; let gapAfter: String }

    /// كلمات النص: بلا تشكيل (Zoë = Zoe)، الفواصل والنقاط تفصل، والفاصلة العليا تلصق (D'Angelo = DAngelo).
    /// تُبنى مرة وحدة (كانت تنبني مع كل عنوان).
    private static let wordRx = try? NSRegularExpression(pattern: #"[\p{L}\p{N}]+"#)
    private static let dotsRx = try? NSRegularExpression(pattern: #"[._]+"#)

    static func rich(_ s: String) -> [Tok] {
        var f = watchFold(s)
        if !f.contains(" "), let d = dotsRx { f = d.stringByReplacingMatches(in: f, range: NSRange(location: 0, length: (f as NSString).length), withTemplate: " ") }
        guard let re = wordRx else { return [] }
        let ns = f as NSString
        let ms = re.matches(in: f, range: NSRange(location: 0, length: ns.length))
        let allCaps = f.rangeOfCharacter(from: .lowercaseLetters) == nil
        var out: [Tok] = []
        for (i, m) in ms.enumerated() {
            let w = ns.substring(with: m.range)
            let end = m.range.location + m.range.length
            let next = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
            let gap = ns.substring(with: NSRange(location: end, length: max(0, next - end)))
            let first = w.first.map { String($0) } ?? ""
            let cap = w.count >= 2 && !w.allSatisfy(\.isNumber) && (allCaps || (first == first.uppercased() && first != first.lowercased() && w.contains(where: \.isLowercase)))
            out.append(Tok(low: w.lowercased(), cap: cap, gapAfter: gap))
        }
        return out
    }

    static func tokens(_ s: String) -> [String] { rich(s).map(\.low) }

    /// اسم من كلمة وحدة («Jessa») داخل اسم أطول لممثلة ثانية («Jessa Rhodes»، «Anna Jessa») ليس هي:
    /// يُرفض إذا قبله اسم أول شائع، أو بعده مباشرة (بمسافة فقط) كلمة بحرف كبير مو كلمة عامة.
    static func plausible(_ h: Hit, _ rt: [Tok], noCase: Bool = false) -> Bool {
        guard h.pat.tokens.count == 1, h.end - h.start == 1, rt.count > 1, h.start < rt.count else { return true }
        func spaceOnly(_ g: String) -> Bool { !g.isEmpty && g.allSatisfy { $0 == " " || $0 == "\u{00A0}" } }
        let i = h.start
        if i > 0, spaceOnly(rt[i - 1].gapAfter), firstNames.contains(rt[i - 1].low) { return false }
        if i + 1 < rt.count, spaceOnly(rt[i].gapAfter) {
            let n = rt[i + 1]
            if (n.cap || (noCase && n.low.contains(where: \.isLetter))) && !commonWords.contains(n.low) && !titleWords.contains(n.low) { return false }
        }
        return true
    }

    /// كلمات تجي بحرف كبير في العناوين (Title Case) وما هي أسماء.
    static let titleWords: Set<String> = Set("""
    in at on of is it to by from vs feat ft featuring gets takes loves fucks has have does wants needs tries likes makes plays shows \
    rides sucks enjoys finds meets goes comes returns is xxx hd uhd fhd full
    """.split(whereSeparator: \.isWhitespace).map(String.init))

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
    let scene = watchSceneNumber(title)
    let byTitle = mine.filter { g in
        // «Scene 2» غير «Scene 3»
        if let a = watchSceneNumber(g.t), let scene, a != scene { return false }
        let gt = normTitle(g.t)
        if gt.count >= 8, (gt.contains(" ") && spaced.contains(" \(gt) ")) || glued.contains(gt.replacingOccurrences(of: " ", with: "")) { return true }
        return watchTitlesMatch(library: g.t, result: title, studio: g.s, names: g.who.map(\.name))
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

// MARK: مطابقة عناوين متسامحة (وصحيحة)

/// بلا تشكيل ولا حروف عريضة: «Zoë» = «Zoe».
private let foldApostropheRx = try? NSRegularExpression(pattern: #"(?<=\p{L})['’`´](?=\p{L})"#)
private let foldLocale = Locale(identifier: "en_US_POSIX")

public func watchFold(_ s: String) -> String {
    let f = s.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: foldLocale)
    guard let re = foldApostropheRx else { return f }
    return re.stringByReplacingMatches(in: f, range: NSRange(location: 0, length: (f as NSString).length), withTemplate: "")
}

/// رقم المشهد/الجزء من العنوان: «Scene 3»، «Part 2»، «Ep.4»، «#5».
public func watchSceneNumber(_ s: String) -> Int? {
    let t = watchFold(s).replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
    guard let re = try? NSRegularExpression(pattern: #"(?i)(?:\b(?:scene|sc|part|pt|ep|episode|chapter)\s*\.?\s*#?\s*|#)(\d{1,3})\b"#) else { return nil }
    let ns = t as NSString
    guard let m = re.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return Int(ns.substring(with: m.range(at: 1)))
}

private let coreNoise: Set<String> = ["xxx", "hd", "uhd", "fhd", "4k", "1080p", "720p", "2160p", "480p", "mp4", "mkv", "web", "dl", "hevc", "x264", "x265", "h264", "h265",
                                      "and", "with", "feat", "ft", "featuring", "x", "vs", "the", "a", "an", "starring", "new", "full", "video", "movie", "scene", "sc", "part", "pt",
                                      "ep", "episode", "chapter"]

/// العنوان الأساسي كلمات: بلا استديو في أوله، بلا تاريخ، بلا أسماء الممثلات، بلا «Scene 3» ولواحق الجودة.
public func watchCoreTokens(_ s: String, studio: String = "", names: [String] = []) -> [String] {
    var t = PerformerMatcher.tokens(watchCleanTitle(s.replacingOccurrences(of: "&", with: " and ")))
    // التواريخ: 26 11 26 / 2026 11 26 / 26 11 2026 / سنة لحالها
    var i = 0
    while i + 2 < t.count {
        let a = t[i], b = t[i + 1], c = t[i + 2]
        if [a, b, c].allSatisfy({ $0.allSatisfy(\.isNumber) }), (a.count == 2 || a.count == 4), b.count <= 2, (c.count == 2 || c.count == 4),
           let mo = Int(b), (1...12).contains(mo) { t.removeSubrange(i...(i + 2)); continue }
        i += 1
    }
    t.removeAll { $0.count == 4 && $0.allSatisfy(\.isNumber) && ($0.hasPrefix("19") || $0.hasPrefix("20")) }
    // الاستديو في الأول (منفصل أو ملتصق)
    let st = PerformerMatcher.tokens(studio)
    if !st.isEmpty {
        if t.count > st.count, Array(t.prefix(st.count)) == st { t.removeFirst(st.count) }
        else if t.count > 1, t[0] == st.joined() { t.removeFirst() }
    }
    // أسماء الممثلات (منفصلة أو ملتصقة)
    for n in names {
        let nt = PerformerMatcher.tokens(n)
        guard !nt.isEmpty else { continue }
        var j = 0
        while j + nt.count <= t.count {
            if Array(t[j..<(j + nt.count)]) == nt { t.removeSubrange(j..<(j + nt.count)) } else { j += 1 }
        }
        let g = nt.joined()
        if nt.count >= 2 { t.removeAll { $0 == g } }
    }
    // رقم المشهد ينقارن لحاله (watchSceneNumber)
    var out: [String] = []
    var k = 0
    while k < t.count {
        let w = t[k]
        if ["scene", "sc", "part", "pt", "ep", "episode", "chapter"].contains(w), k + 1 < t.count, t[k + 1].allSatisfy(\.isNumber) { k += 2; continue }
        if !coreNoise.contains(w) { out.append(w) }
        k += 1
    }
    return out
}

/// نفس العمل بالعنوان؟ متسامح مع الاستديو والتاريخ والأسماء والترقيم والتشكيل، وصارم في الباقي:
/// العنوان الأساسي كاملًا بكلمات كاملة (≥6 حروف)، رقم مشهد مختلف = لا، ورقم بعد العنوان («Slow Burn 2») = جزء ثاني = لا.
public func watchTitlesMatch(library lt: String, result rt: String, studio: String = "", names: [String] = []) -> Bool {
    if let a = watchSceneNumber(lt), let b = watchSceneNumber(rt), a != b { return false }
    let a = watchCoreTokens(lt, studio: studio, names: names)
    let b = watchCoreTokens(rt, studio: studio, names: names)
    let letters = a.reduce(0) { $0 + $1.count }
    guard !a.isEmpty, !b.isEmpty, letters >= 6 else { return false }
    if a == b { return true }
    guard a.count >= 2, letters >= 8, a.count <= b.count else {
        // كلمة وحدة طويلة: لازم تكون العنوان كامل
        return false
    }
    for s in 0...(b.count - a.count) where Array(b[s..<(s + a.count)]) == a {
        let after = s + a.count < b.count ? b[s + a.count] : ""
        let roman: Set<String> = ["ii", "iii", "iv", "v", "vi", "two", "three", "2", "3", "4", "5"]
        if !after.isEmpty && (after.allSatisfy(\.isNumber) || roman.contains(after)) { return false }
        let before = s > 0 ? b[s - 1] : ""
        if !before.isEmpty && before.allSatisfy(\.isNumber) { return false }
        return true
    }
    return false
}

/// عبارات البحث عن عمل من مكتبتك في الإضافات: العنوان، الاستديو + العنوان، الممثلة + العنوان (بدون تكرار).
public func watchWorkQueries(title: String, studio: String, names: [String]) -> [String] {
    let clean = watchCleanTitle(title).trimmingCharacters(in: .whitespaces)
    guard normTitle(clean).count >= 4 else { return names.prefix(1).map { $0 } }
    var out: [String] = [clean]
    if !studio.isEmpty, !normTitle(clean).hasPrefix(normTitle(studio)) { out.append(studio + " " + clean) }
    if let n = names.first, !n.isEmpty, !normTitle(clean).contains(normTitle(n)) { out.append(n + " " + clean) }
    var seen = Set<String>()
    return out.filter { seen.insert(normTitle($0)).inserted }
}

/// عبارات البحث عن ممثلة: الاسم، وأول اسم آخر قوي (≥5 حروف، «=Name» يُقبل).
public func watchPerformerQueries(name: String, aliases: String) -> [String] {
    var out = [name.trimmingCharacters(in: .whitespaces)]
    for raw in aliases.components(separatedBy: CharacterSet(charactersIn: ",،;/|\n")) {
        let a = raw.trimmingCharacters(in: .whitespaces)
        let forced = a.hasPrefix("=")
        let v = forced ? String(a.dropFirst()).trimmingCharacters(in: .whitespaces) : a
        let toks = PerformerMatcher.tokens(v)
        guard !toks.isEmpty, normTitle(v) != normTitle(name) else { continue }
        if forced || PerformerMatcher.acceptable(toks, primary: false) { out.append(v); break }
    }
    return out.filter { !$0.isEmpty }
}

/// أسماء البحث في المواقع: الاسم وكل أسمائها الثانية المقبولة (بدون ألقاب كلمة وحدة إلا «=Name»)، لين [max].
public func siteSearchNames(name: String, aliases: String, max: Int = 5) -> [String] {
    var out: [String] = [], seen = Set<String>()
    func add(_ v: String) { let t = v.trimmingCharacters(in: .whitespaces); if !t.isEmpty, seen.insert(normTitle(t)).inserted { out.append(t) } }
    add(name)
    for raw in aliases.components(separatedBy: CharacterSet(charactersIn: ",،;/|\n")) {
        if out.count >= max { break }
        let a = raw.trimmingCharacters(in: .whitespaces)
        let forced = a.hasPrefix("=")
        let v = forced ? String(a.dropFirst()).trimmingCharacters(in: .whitespaces) : a
        let toks = PerformerMatcher.tokens(v)
        if !toks.isEmpty, forced || PerformerMatcher.acceptable(toks, primary: false) { add(v) }
    }
    return out
}

/// دمج نتائج من عدة كتالوجات/إضافات: نفس المعرّف ونفس النوع مرة وحدة (الأغنى بيانات يبقى).
public func dedupMetas(_ l: [AddonMeta]) -> [AddonMeta] {
    var idx: [String: Int] = [:]
    var out: [AddonMeta] = []
    for m in l {
        let k = m.type + "|" + m.id
        if let i = idx[k] {
            var cur = out[i]
            if cur.cast.isEmpty && !m.cast.isEmpty { cur.cast = m.cast }
            if cur.poster.isEmpty { cur.poster = m.poster }
            if cur.releaseInfo.isEmpty { cur.releaseInfo = m.releaseInfo }
            if cur.description.isEmpty { cur.description = m.description }
            out[i] = cur
        } else { idx[k] = out.count; out.append(m) }
    }
    return out
}
