import Foundation

// المقاطع v5: قواعد بلا شبكة ولا واجهة. نفسها على التلفزيون tv/.../clips/ClipRules.kt بنفس الاختبارات (ClipRulesTests): غيّر الاثنين.

/// اللي نعرفه عن مقطع، من أي مصدر كان.
public struct ClipFacts: Sendable, Equatable {
    public var key: String
    /// وصفه كما هو (بروابطه ووسومه).
    public var text: String
    /// معرّفات ممثلات المكتبة فيه.
    public var who: [String]
    public var studio: String
    /// وسوم مصدره، غير اللي في الوصف.
    public var tags: [String]
    /// ثواني، 0 = ما ندري.
    public var dur: Double
    /// وقت نشره بالثواني، 0 = ما ندري.
    public var ts: Double
    /// بصمة صورته (dHash 64).
    public var hash: UInt64?
    /// الضلع الأقصر بالبكسل، 0 = ما ندري.
    public var height: Int
    public init(_ c: SocialClip, who: [String], hash: UInt64? = nil) {
        self.init(key: c.key, text: c.text, who: who, dur: c.dur.isFinite ? max(0, c.dur) : 0, ts: c.ts, hash: hash, height: min(c.w, c.h))
    }
    public init(key: String, text: String = "", who: [String] = [], studio: String = "", tags: [String] = [], dur: Double = 0, ts: Double = 0, hash: UInt64? = nil, height: Int = 0) {
        self.key = key; self.text = text; self.who = who; self.studio = studio; self.tags = tags; self.dur = dur; self.ts = ts; self.hash = hash; self.height = height
    }
}

/// بصمة صورة المقطع: متى تقول شي.
public enum ClipPicture {
    /// صورة سادة (سودا، تحميل): بصمتها نفسها لأي فيديو، ما تنحسب.
    public static func flat(_ h: UInt64) -> Bool { h.nonzeroBitCount <= 3 || h.nonzeroBitCount >= 61 }
    /// الفرق بين بصمتين تقولان شي، وإلا nil.
    public static func distance(_ a: UInt64?, _ b: UInt64?) -> Int? {
        guard let a, let b, !flat(a), !flat(b) else { return nil }
        return hamming(a, b)
    }
}

/// كلام المقطع: وسومه وعبارة البحث عنه.
public enum ClipText {
    /// ‎«#BeachDay #solo»‎ ← ‎["beach day", "solo"]‎
    public static func hashtags(_ text: String) -> [String] {
        var out: [String] = []
        for m in rxAll(#"#([\p{L}\p{N}_]{2,40})"#, text) {
            let t = rxReplace(#"(?<=[a-z])(?=[A-Z])"#, m.groups[1].replacingOccurrences(of: "_", with: " "), " ").lowercased()
            if !out.contains(t) { out.append(t) }
        }
        return out
    }
    /// وسومه المعروفة ([SiteTags]): من مصدره، ومن وصفه.
    public static func known(_ c: ClipFacts, names: [String] = []) -> [String] { SiteTags.of(plain(c.text), tags: c.tags + hashtags(c.text), names: names) }

    /// الوصف بلا روابط ولا حسابات ولا وسوم.
    static func plain(_ text: String) -> String { rxReplace(#"https?://\S+|\b[\w-]+\.(?:com|net|xxx|org|tv)\S*|[@#][\p{L}\p{N}_.]+"#, text, " ") }

    private static let promo: Set<String> = ["out", "now", "today", "tonight", "tomorrow", "watch", "link", "bio", "clip", "trailer", "teaser", "preview", "subscribe", "follow", "live", "check", "available",
                                             "coming", "soon", "just", "dropped", "release", "released", "exclusive", "here", "this", "our", "your", "get", "join", "free", "site", "page", "more", "see"]

    /// عبارة تنبحث في المواقع: اللي بين علامتي تنصيص، وإلا أول جملة بلا الأسماء وكلام الدعاية. فاضي = ما في الوصف شي ينبحث.
    public static func query(_ text: String, names: [String]) -> String {
        let own = Set(names.flatMap { SiteMatch.words($0) })
        func words(_ s: String) -> [String] { SiteMatch.words(s).filter { !own.contains($0) && !promo.contains($0) } }
        if let q = rx1(#"["“«]([^"”»\n]{4,80})["”»]"#, text) { let w = words(q); if w.count >= 2 { return w.prefix(8).joined(separator: " ") } }
        for part in plain(text).components(separatedBy: CharacterSet(charactersIn: "\n.!?|•–—:")) { let w = words(part); if w.count >= 2 { return w.prefix(6).joined(separator: " ") } }
        return ""
    }
}

// MARK: «العمل كامل»

/// أي عمل (من المكتبة) أو فيديو كامل (من المواقع) هو اللي منه المقطع.
public enum ClipMatch {
    public struct Target: Sendable, Equatable {
        public var id, title, studio: String
        public var who: [String]
        /// ‎YYYY-MM-DD‎، غيره ما ينحسب.
        public var date: String
        public var hash: UInt64?
        public var sec: Int
        public init(id: String, title: String, studio: String = "", who: [String] = [], date: String = "", hash: UInt64? = nil, sec: Int = 0) {
            self.id = id; self.title = title; self.studio = studio; self.who = who; self.date = date; self.hash = hash; self.sec = sec
        }
        public init(_ g: WorkGroup, hash: UInt64? = nil) { self.init(id: g.key, title: g.t, studio: g.s, who: g.who.map(\.id), date: g.d, hash: hash, sec: workSeconds(g.du)) }
        /// نتيجة موقع: [who] = اللي تأكدنا إنهن فيها.
        public init(_ h: SiteHit, who: [String]) { self.init(id: h.page, title: h.title, who: who, sec: h.durSec) }
    }
    /// [sure]: يفتح ويشتغل. [near]: يختار هو، ثلاثة بالكثير، ممكن فاضي.
    public enum Verdict: Sendable, Equatable { case sure(String), near([String]) }

    /// ما يقول «أكيد» إلا بدليلين: ممثلة منه، ومعها عنوان كامل ورا بعض من ثلاث كلمات، أو كلمتين ومعها دليل ثاني، أو نفس الصورة ومعها دليل ثاني؛ والأرقام (الجزء) نفسها.
    /// اثنين أكيدين = ولا واحد أكيد.
    public static func judge(_ c: ClipFacts, _ targets: [Target], names: [String]) -> Verdict {
        let said = Said(c, names)
        var sure: [String] = [], close: [(n: Int, id: String, s: Double)] = []
        for (n, t) in targets.enumerated() where !(t.sec > 0 && c.dur > 0 && Double(t.sec) < c.dur) {
            let r = weigh(said, c, t)
            if r.sure { sure.append(t.id) }
            if r.score > 0 { close.append((n, t.id, r.score + (r.sure ? 10 : 0))) }
        }
        if sure.count == 1 { return .sure(sure[0]) }
        close.sort { $0.s != $1.s ? $0.s > $1.s : $0.n < $1.n }
        return .near(Array(close.prefix(3).map(\.id)))
    }

    private struct Said {
        let list: [String], set: Set<String>, glued: String, numbers: Set<String>, own: Set<String>
        init(_ c: ClipFacts, _ names: [String]) {
            own = Set(names.flatMap { SiteMatch.words($0) })
            list = SiteMatch.words(ClipText.plain(c.text) + " " + ClipText.hashtags(c.text).joined(separator: " "))
            set = Set(list)
            glued = (SiteMatch.words(c.text) + SiteMatch.words(c.studio)).joined()
            numbers = HitRules.facts(ClipText.plain(c.text)).numbers
        }
        func inARow(_ l: [String]) -> Bool {
            guard !l.isEmpty, list.count >= l.count else { return false }
            return (0...(list.count - l.count)).contains { Array(list[$0..<($0 + l.count)]) == l }
        }
    }

    private static func weigh(_ said: Said, _ c: ClipFacts, _ t: Target) -> (sure: Bool, score: Double) {
        let hers = !Set(c.who).isDisjoint(with: t.who)
        if !hers && !(c.who.isEmpty || t.who.isEmpty) { return (false, 0) }
        let title = SiteMatch.words(SiteMatch.cleanTitle(t.title)).filter { !said.own.contains($0) && !$0.allSatisfy(\.isNumber) }
        let shared = Set(title).intersection(said.set).count, studioWord = SiteMatch.words(t.studio).joined()
        let studio = studioWord.count >= 4 && said.glued.contains(studioWord)
        let apart = ClipPicture.distance(c.hash, t.hash), picture = apart.map { $0 <= 4 } ?? false
        let near = days(c.ts, t.date).map { abs($0) <= 45 } ?? false
        if shared == 0 && !studio && !picture { return (false, 0) }
        let row = said.inARow(title), all = shared == Set(title).count
        let numbers = said.numbers == HitRules.facts(t.title).numbers
        let sure = hers && ((numbers && ((row && title.count >= 3) || (row && title.count == 2 && (studio || picture || near)) || (all && title.count >= 3 && studio)))
                            || (picture && (studio || shared >= 1 || near)))
        var s = title.isEmpty ? 0 : 2 * Double(shared) / Double(Set(title).count) + 0.5 * Double(min(3, shared))
        if studio { s += 1.5 }
        if picture { s += 3 } else if let apart, apart <= 8 { s += 1.5 }
        if near { s += 0.75 }
        if !hers { s -= 1 }
        return (sure, s >= 1 ? s : 0)
    }

    /// كم يوم بعد صدوره انتشر (سالب = قبله)؛ nil لو واحد منهم مجهول.
    static func days(_ ts: Double, _ date: String) -> Int? {
        guard ts > 0, matches(date, #"^\d{4}-\d{2}-\d{2}$"#) else { return nil }
        let p = date.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = gregorian.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return nil }
        return Int((ts / 86_400).rounded(.down)) - Int((d.timeIntervalSince1970 / 86_400).rounded(.down))
    }
}

// MARK: وش ما ينعرض

/// نفس المنع لكل المصادر: اللي أخفاه، كلماته، «أقل منها» و«لا تقترح لي»، وأي وصف فيه عمر تحت 18.
public enum ClipGate {
    /// [ignored]: معرّفات اللي قال لا تقترحهن. [focus]: ممثلة فتح مقاطعها هو بنفسه، ما نمنعها عنه (إلا العمر والمخفي).
    public static func allows(_ c: ClipFacts, sig: ReelSignals, words: [String], ignored: Set<String> = [], focus: String? = nil) -> Bool {
        if SiteStranger.minor(c.text) || sig.clips[c.key]?["h"] == 1 { return false }
        let t = c.text.lowercased()
        if words.contains(where: { let w = $0.trimmingCharacters(in: .whitespaces).lowercased(); return !w.isEmpty && t.contains(w) }) { return false }
        return !c.who.contains { $0 != focus && (ignored.contains($0) || (sig.aff["pf:\($0)"] ?? 0) <= -1.99) }
    }
}

// MARK: خلاصة وحدة

/// من وين جا المقطع في الخلاصة.
public enum ClipLane: String, Sendable, CaseIterable { case accounts, library, glimpse, moment }

/// يخلط المصادر بالدور، كل مصدر بترتيبه هو.
public enum ClipMix {
    public struct Card: Sendable, Equatable {
        public let key: String, lane: ClipLane, who: [String]
        public init(_ key: String, _ lane: ClipLane, _ who: [String] = []) { self.key = key; self.lane = lane; self.who = who }
    }
    public static let share: [ClipLane: Double] = [.accounts: 4, .library: 3, .glimpse: 3]
    /// أول لحظة بعد كذا مقطع، وبعدها كل كذا.
    public static let firstMoment = 5, everyMoment = 12

    /// [before]: اللي قدامه في الخلاصة أصلًا (نكمل بعده). ما يتكرر مقطع، ولا مصدر ثلاث مرات ورا بعض، ولا ممثلة من آخر مقطعين، ما دام فيه غيره.
    public static func order(_ lanes: [ClipLane: [Card]], before: [Card] = []) -> [Card] {
        var left: [ClipLane: [Card]] = [:], used = Set(before.map(\.key)), out: [Card] = []
        for l in ClipLane.allCases { left[l] = (lanes[l] ?? []).filter { used.insert($0.key).inserted } }
        var took: [ClipLane: Double] = [:]
        var since = before.lastIndex { $0.lane == .moment }.map { before.count - 1 - $0 } ?? before.count
        var hadMoment = before.contains { $0.lane == .moment }
        func last(_ n: Int) -> [Card] { out.count >= n ? Array(out.suffix(n)) : Array(before.suffix(n - out.count)) + out }
        while true {
            if let m = left[.moment]?.first, since >= (hadMoment ? everyMoment : firstMoment) {
                left[.moment]!.removeFirst(); out.append(m); since = 0; hadMoment = true
                continue
            }
            let recent = Set(last(2).flatMap(\.who)), two = last(2)
            let open = ClipLane.allCases.filter { $0 != .moment && !(left[$0] ?? []).isEmpty }
                .sorted { a, b in (took[a] ?? 0) / share[a]! < (took[b] ?? 0) / share[b]! }
            if open.isEmpty { break }
            let tired = two.count == 2 && two[0].lane == two[1].lane ? two[0].lane : nil
            let turns = open.count > 1 ? open.filter { $0 != tired } : open
            var pick: (lane: ClipLane, at: Int)?
            for l in turns where pick == nil {
                if let i = left[l]!.prefix(8).firstIndex(where: { recent.isDisjoint(with: $0.who) }) { pick = (l, i) }
            }
            let p = pick ?? (turns[0], 0)
            out.append(left[p.lane]!.remove(at: p.at))
            took[p.lane, default: 0] += 1; since += 1
        }
        // ما بقى غيرها
        return out.isEmpty && before.isEmpty ? left[.moment] ?? [] : out
    }
}

/// «من لحظاتك»: عشرين ثانية حول لحظة حفظها.
public enum MomentClips {
    public struct Clip: Sendable, Equatable {
        /// مفتاح الفيديو في [Moments].
        public let item: String, second, start, len: Int, label: String
        public var id: String { MomentClips.id(item, second) }
    }
    public static let seconds = 20, restDays = 5.0
    public static func id(_ item: String, _ second: Int) -> String { "mom:\(item)@\(second)" }

    /// لحظة من كل فيديو، اللي ما طلعت من زمان أول، وترتيب ثابت لليوم. [shown]: متى طلعت آخر مرة (ثواني)؛ خلال خمسة أيام ما ترجع.
    public static func pick(_ m: Moments, shown: [String: Double], now: Double, limit: Int = 12, allowed: (String) -> Bool = { _ in true }) -> [Clip] {
        let day = Int(now / 86_400)
        func seen(_ item: String, _ s: Int) -> Double { shown[id(item, s)] ?? 0 }
        func draw(_ item: String, _ s: Int) -> UInt32 { GlimpseRules.key("\(day)|\(id(item, s))") }
        func before(_ a: (Double, UInt32, Int), _ b: (Double, UInt32, Int)) -> Bool { a.0 != b.0 ? a.0 < b.0 : a.1 != b.1 ? a.1 < b.1 : a.2 < b.2 }
        var l: [(c: Clip, at: Double, n: UInt32)] = []
        for (item, e) in m.shown where allowed(item) {
            // يومها يطلع واحد من الفيديو: لحظة منه طلعت قبل شوي تكفي
            guard e.seconds.allSatisfy({ now - seen(item, $0) >= restDays * 86_400 }),
                  let s = e.seconds.min(by: { a, b in before((seen(item, a), draw(item, a), a), (seen(item, b), draw(item, b), b)) }) else { continue }
            let c = Clip(item: item, second: s, start: max(0, s - 4), len: seconds, label: e.marks[s]?.label ?? "")
            l.append((c, seen(item, s), draw(item, s)))
        }
        l.sort { a, b in a.at != b.at ? a.at < b.at : a.n < b.n }
        return Array(l.prefix(limit).map(\.c))
    }
}

// MARK: ذوق واحد

/// ذوقه في المقاطع وذوقه في المشاهدة يعلّم بعضه بعض، بوزن صغير وبدون ما تنحسب إشارة مرتين:
/// ترتيب المقاطع يقرا ميلها هو (`ReelSignals`) ومعه تقييم الأعمال، والمشاهدة تقرا تقييم الأعمال ومعه ``clips(_:)``. ولا واحد منهم يقرا الناتج المخلوط.
public enum OneTaste {
    /// ميله لكل ممثلة من المقاطع، ‎±0.2‎ بالكثير. «أقل منها» = أقل شي. حساب مو في المكتبة ما ينحسب.
    public static func clips(_ s: ReelSignals) -> [String: Double] {
        var out: [String: Double] = [:]
        for (k, v) in s.aff where k.hasPrefix("pf:") && !k.hasPrefix("pf:soc:") && !k.hasPrefix("pf:cand:") {
            if v <= -1.99 { out[String(k.dropFirst(3))] = -0.2 } else if abs(v) >= 0.3 { out[String(k.dropFirst(3))] = min(0.2, max(-0.2, v * 0.1)) }
        }
        return out
    }
    /// إشارتين عن نفس الممثلة: فتح الكامل من المقطع وشافه = مرة وحدة (الأقوى)؛ وحدة لها ووحدة عليها ينجمعن.
    public static func joined(_ a: Double, _ b: Double) -> Double { a * b > 0 ? (abs(a) >= abs(b) ? a : b) : a + b }
    public static func joined(_ a: [String: Double], _ b: [String: Double]) -> [String: Double] { a.merging(b) { joined($0, $1) } }

    /// ذوقه في الأعمال لكل ممثلة، لترتيب المقاطع: ‎±0.4‎ بالكثير.
    public static func works(_ t: WorkTaste) -> [String: Double] {
        var out: [String: Double] = [:]
        for (k, v) in t.keys where k.hasPrefix("pf:") && abs(v.score) >= 0.05 { out[String(k.dropFirst(3))] = min(0.4, max(-0.4, v.score * 0.4)) }
        return out
    }
}

// MARK: نفس المقطع من أكثر من حساب

public enum ClipDupes {
    public struct Copy: Sendable, Equatable {
        public var facts: ClipFacts, video: String
        public var inLibrary, following: Bool
        public var likes: Int
        public init(_ facts: ClipFacts, video: String = "", inLibrary: Bool = false, following: Bool = false, likes: Int = 0) { self.facts = facts; self.video = video; self.inLibrary = inLibrary; self.following = following; self.likes = likes }
        var stream: Bool { video.lowercased().contains(".m3u8") }
    }
    /// درجات الجودة: فرق بسيط في البكسل مو فرق.
    static func grade(_ h: Int) -> Int { h >= 1000 ? 4 : h >= 700 ? 3 : h >= 460 ? 2 : h > 0 ? 1 : 0 }

    /// نفس الصورة ونفس المدة؛ مدة مجهولة تحتاج صورة أقرب.
    static func same(_ a: (hash: UInt64, dur: Double), _ b: (hash: UInt64, dur: Double)) -> Bool {
        let d = hamming(a.hash, b.hash)
        return a.dur > 0 && b.dur > 0 ? d <= 4 && abs(a.dur - b.dur) <= 1.5 : d <= 2
    }

    /// مجموعات، كل مجموعة نفس الفيديو وأحسن نسخة أولها: اللي لممثلة من المكتبة، ثم الأوضح، ثم اللي يتابعه، ثم ملف على بث، ثم الأكثر إعجابًا.
    public static func groups(_ l: [Copy]) -> [[Copy]] {
        func beats(_ a: Copy, _ b: Copy) -> Bool? {
            if a.inLibrary != b.inLibrary { return a.inLibrary }
            let x = grade(a.facts.height), y = grade(b.facts.height)
            if x != y { return x > y }
            if a.following != b.following { return a.following }
            if a.stream != b.stream { return b.stream }
            return a.likes != b.likes ? a.likes > b.likes : nil
        }
        // ألوف المقاطع: نقارن بصمات أول كل مجموعة بس
        var out: [[Copy]] = [], byVideo: [String: Int] = [:], looks: [(look: (hash: UInt64, dur: Double), group: Int)] = []
        for (_, c) in l.enumerated().sorted(by: { beats($0.element, $1.element) ?? ($0.offset < $1.offset) }) {
            var look: (hash: UInt64, dur: Double)?
            if let h = c.facts.hash, !ClipPicture.flat(h) { look = (h, c.facts.dur) }
            var at = c.video.isEmpty ? nil : byVideo[c.video]
            if at == nil, let look { at = looks.first { same($0.look, look) }?.group }
            if let at { out[at].append(c) } else {
                out.append([c])
                if let look { looks.append((look, out.count - 1)) }
            }
            if !c.video.isEmpty, byVideo[c.video] == nil { byVideo[c.video] = at ?? out.count - 1 }
        }
        return out
    }
}

// MARK: حول صدور عمل

public enum ClipsAround {
    public static let days = 45
    /// مقاطع ممثلات العمل اللي تسمّيه (أول)، أو انتشرت حول صدوره (الأقرب أول).
    public static func shelf(_ work: ClipMatch.Target, _ clips: [ClipFacts], names: [String], limit: Int = 20) -> [String] {
        var l: [(n: Int, key: String, named: Bool, far: Int)] = []
        for (n, c) in clips.enumerated() where !Set(c.who).isDisjoint(with: work.who) {
            let named = ClipMatch.judge(c, [work], names: names) == .sure(work.id), d = ClipMatch.days(c.ts, work.date).map { abs($0) }
            if named || (d ?? .max) <= days { l.append((n, c.key, named, d ?? 9999)) }
        }
        l.sort { a, b in a.named != b.named ? a.named : a.far != b.far ? a.far < b.far : a.n < b.n }
        return Array(l.prefix(limit).map(\.key))
    }
}

// MARK: المحفوظة مجموعات لحالها

public enum ClipGroups {
    public enum By: String, Sendable, CaseIterable { case who, tag, mood }
    public struct Group: Sendable, Equatable { public let id: String, keys: [String] }
    /// المزاج ← وسومه.
    public static let moods: [(id: String, title: String, tags: Set<String>)] = [
        ("calm", "هادي", ["romantic", "massage", "solo", "shower", "lingerie"]),
        ("wild", "حماسي", ["rough", "bdsm", "group", "threesome", "anal", "squirt"]),
        ("story", "قصة وأدوار", ["story", "cosplay", "uniform", "office", "casting"]),
        ("out", "برا البيت", ["outdoor"]),
    ]
    public static func moodTitle(_ id: String) -> String { moods.first { $0.id == id }?.title ?? "" }
    /// أكثر مزاج له وسوم فيه، والتعادل للأول. nil = ما ندري.
    public static func mood(_ tags: [String]) -> String? {
        var best: String?, top = 0
        for m in moods { let n = tags.filter(m.tags.contains).count; if n > top { best = m.id; top = n } }
        return best
    }

    /// الأكثر أول، واللي ما له مجموعة (أو مجموعته أقل من [least]) في «غيرها» آخرها بمعرّف فاضي. كل مجموعة بترتيب [l].
    /// اللي في مجلد سواه بنفسه [filed] ما يدخل: مجلداته قبل هذي وكما هي.
    public static func make(_ l: [ClipFacts], by: By, filed: Set<String> = [], names: [String] = [], least: Int = 2) -> [Group] {
        var ids: [String] = [], keys: [String: [String]] = [:]
        let free = l.filter { !filed.contains($0.key) }
        for c in free {
            let mine: [String]
            switch by {
            case .who: mine = Array(c.who.prefix(1))
            case .tag: mine = ClipText.known(c, names: names)
            case .mood: mine = mood(ClipText.known(c, names: names)).map { [$0] } ?? []
            }
            for id in mine { if keys[id] == nil { ids.append(id) }; keys[id, default: []].append(c.key) }
        }
        let need = by == .tag ? least : 1
        var big: [(n: Int, id: String, count: Int)] = []
        for (n, id) in ids.enumerated() { let k = keys[id]?.count ?? 0; if k >= need { big.append((n, id, k)) } }
        big.sort { a, b in a.count != b.count ? a.count > b.count : a.n < b.n }
        let shown = big.map(\.id)
        let placed = Set(shown.flatMap { keys[$0]! }), rest = free.map(\.key).filter { !placed.contains($0) }
        return shown.map { Group(id: $0, keys: keys[$0]!) } + (rest.isEmpty ? [] : [Group(id: "", keys: rest)])
    }
}

// MARK: «خلاصة الأسبوع»

public enum ClipDigest {
    public static let maxSeconds = 300.0, longest = 120.0, least = 3
    /// اسم خلاصة هالأسبوع (تاريخ جمعته)، يوم الجمعة والسبت بس.
    public static func week(_ now: Date, zone: TimeZone = .current) -> String? {
        var c = Calendar(identifier: .gregorian); c.timeZone = zone
        let day = c.component(.weekday, from: now)   // 6 = الجمعة، 7 = السبت
        guard day >= 6, let friday = c.date(byAdding: .day, value: 6 - day, to: now) else { return nil }
        let x = c.dateComponents([.year, .month, .day], from: friday)
        return String(format: "%04d-%02d-%02d", x.year ?? 0, x.month ?? 0, x.day ?? 0)
    }
    public struct Item: Sendable {
        public let facts: ClipFacts, score: Double
        public init(_ facts: ClipFacts, score: Double) { self.facts = facts; self.score = score }
    }
    /// ثواني مقطع في الخلاصة (المجهول = نص دقيقة).
    public static func length(_ c: ClipFacts) -> Double { c.dur > 0 ? c.dur : 30 }

    /// أحسن مقاطع ممثلاته [hers] من آخر سبع أيام وما شافها، خمس دقايق بالكثير: اثنين لكل وحدة، وثالث لو بقى وقت. أقل من ثلاثة = ما فيه خلاصة.
    public static func pick(_ l: [Item], hers: Set<String>, seen: Set<String>, now: Double) -> [String] {
        let fresh = l.enumerated().filter { _, i in
            let f = i.facts
            return f.ts > now - 7 * 86_400 && f.ts <= now + 3600 && !seen.contains(f.key) && f.who.contains(where: hers.contains) && length(f) <= longest
        }.sorted { a, b in a.element.score != b.element.score ? a.element.score > b.element.score : a.offset < b.offset }.map(\.element.facts)
        var out: [ClipFacts] = [], per: [String: Int] = [:], total = 0.0, used = Set<String>()
        for round in [2, 3] {
            for f in fresh where !used.contains(f.key) && total + length(f) <= maxSeconds && f.who.allSatisfy({ (per[$0] ?? 0) < round }) {
                out.append(f); used.insert(f.key); total += length(f)
                for w in f.who { per[w, default: 0] += 1 }
            }
        }
        if out.count < least { return [] }
        return ClipMix.order([.accounts: out.map { .init($0.key, .accounts, $0.who) }]).map(\.key)
    }
}

// MARK: «جلسة»

public enum ClipSession {
    /// المقطع من الجلسة؟ [kind]: ‎pf‎ ممثلة، ‎tg‎ وسم (معرّف [SiteTags] أو كلمة).
    public static func fits(_ c: ClipFacts, kind: String, value: String, names: [String] = []) -> Bool {
        switch kind {
        case "pf": return c.who.contains(value)
        case "tg":
            let v = norm(value.hasPrefix("#") ? String(value.dropFirst()) : value)
            return (c.tags + ClipText.hashtags(c.text)).contains { norm($0) == v } || ClipText.known(c, names: names).contains(v)
        case "st": return norm(c.studio) == norm(value)
        default: return true
        }
    }
    /// كم يبقى المقطع قبل ما ينتقل لحاله: يخلص مرة، والقصير يعيد لين عشر ثواني، والطويل دقيقة ونص.
    public static func stay(_ dur: Double) -> Double {
        guard dur.isFinite, dur > 0 else { return 90 }
        return dur < 10 ? dur * (10 / dur).rounded(.up) : min(90, dur)
    }
}
