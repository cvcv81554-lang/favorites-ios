import Foundation

// فيديوهات المواقع اللي حفظها / شافها / أخفاها، وش انشغل فعلًا — مخزن واحد يتزامن مع التلفزيون (`siteData` في tv/SYNC.md).
// ما ينحذف شي: ينقلب ‎on: false‎ بوقت أحدث.

/// فيديو محفوظ أو لقاه البحث اليومي: يكفي عشان ينعرض وينشغل بعدين.
public struct KeptHit: Codable, Hashable, Sendable {
    public var site: String
    public var title: String
    public var page: String
    public var thumb: String
    public var dur: Int
    public var q: Int
    public var who: [String]
    public var at: Int64
    /// الصفحة المحذوفة اللي حل محلها، والمقطع القصير والوسوم لو نعرفها (اختيارية: ملفات قديمة بدونها).
    public var was: String?
    public var clip: String?
    public var tags: [String]?
    public init(site: String, title: String, page: String, thumb: String = "", dur: Int = 0, q: Int = 0, who: [String] = [], at: Int64 = 0) {
        self.site = site; self.title = title; self.page = page; self.thumb = thumb; self.dur = dur; self.q = q; self.who = who; self.at = at
    }
    public init(_ h: SiteHit, who: [String], at: Int64) {
        self.init(site: h.siteId, title: h.title, page: h.page, thumb: h.thumb, dur: h.durSec, q: h.q, who: who, at: at)
        clip = h.clip.isEmpty ? nil : h.clip; tags = h.tags.isEmpty ? nil : h.tags
    }
    public var hit: SiteHit? { SiteCatalog.def(site) == nil ? nil : SiteHit(siteId: site, title: title, page: page, thumb: thumb, durSec: dur, q: q, clip: clip ?? "", tags: tags ?? []) }
}

/// قناة أو استديو في موقع يتابعها. [key] = ‎`<site id>|<channel page>`‎.
public struct Follow: Hashable, Sendable, Identifiable {
    public let key: String, site: String, page: String, title: String, thumb: String
    public let at: Int64
    public var id: String { key }
}

/// اللي تحتاجه القوائم من المخزن، محسوب مرة لكل تغيير.
public struct SiteMarks: Sendable {
    public var saved: [KeptHit] = []
    public var savedPages: Set<String> = []
    public var seen: Set<String> = []
    public var hidden: Set<String> = []
    /// ‎"معرّف الممثلة|الصفحة"‎
    public var notHer: Set<String> = []
    /// الممثلة ← عناوين قال إنها مو لها.
    public var wrong: [String: [String]] = [:]
    public var hiddenTitles: [String] = []
    public var ignored: Set<String> = []
    public var played: [SiteData.Played] = []
    public var follows: [Follow] = []
    /// اللي قيّمه من فيديوهات المواقع (الذوق يتعلم منه).
    public var rated: [(title: String, who: [String], stars: Double)] = []
    /// الصفحات اللي صارت بجودة أحسن (WatchPlus.swift).
    public var upgraded: [String: SiteUpgrade] = [:]
    /// عناوين قال «لا تقترح» أو «مو ذوقي».
    public var refused: [String] = []
    public init() {}
}

public struct SiteData: Codable, Equatable, Sendable {
    public struct Mark: Codable, Equatable, Sendable {
        public var on: Bool
        public var ts: Int64
        public var title: String?
        public var site: String?
        public var thumb: String?
        public var dur: Int?
        public var q: Int?
        public var who: [String]?
        /// الصفحة المحذوفة اللي حل محلها.
        public var was: String?
        // works: متى شافه، صفحاته الثانية، عمل المكتبة اللي هو ومتى انربط، واللي يكتبه عليه (على الجوال). rated: النجوم.
        public var at: Int64?
        public var also: [String]?
        public var wk: String?
        public var wkAt: Int64?
        public var mine: SiteMine?
        public var r: Double?
        /// saved / works: الجودة اللي صار عليها لمن بدّلناه بنسخة أحسن؛ ‎-1‎ = رجّع القديمة، فما نبدّله (WatchPlus.swift).
        public var up: Int?
        /// works: قال «شفته من زمان» ("old" أو السنة)، ومتى قالها: مشاهدة بعدها لها يومها، واللي قبلها ما تنحسب بيوم.
        public var wo: String?
        public var woAt: Int64?
        public init(on: Bool, ts: Int64, title: String? = nil) { self.on = on; self.ts = ts; self.title = title }

        private enum K: String, CodingKey { case on, ts, title, site, thumb, dur, q, who, was, at, also, wk, wkAt, mine, r, up, wo, woAt }
        /// متسامحة: حقل غريب أو ناقص من نسخة ثانية ما يضيّع الباقي.
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            func n(_ k: K) -> Double? { try? c.decodeIfPresent(Double.self, forKey: k) }
            on = (try? c.decodeIfPresent(Bool.self, forKey: .on)) ?? true
            ts = Int64(exactly: (n(.ts) ?? 0).rounded()) ?? 0
            title = try? c.decodeIfPresent(String.self, forKey: .title)
            site = try? c.decodeIfPresent(String.self, forKey: .site)
            thumb = try? c.decodeIfPresent(String.self, forKey: .thumb)
            dur = n(.dur).flatMap { Int(exactly: $0.rounded()) }
            q = n(.q).flatMap { Int(exactly: $0.rounded()) }
            who = try? c.decodeIfPresent([String].self, forKey: .who)
            was = (try? c.decodeIfPresent(String.self, forKey: .was)).flatMap { $0.isEmpty ? nil : $0 }
            at = n(.at).flatMap { Int64(exactly: $0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
            also = (try? c.decodeIfPresent([String].self, forKey: .also)).flatMap { $0.isEmpty ? nil : $0 }
            wk = (try? c.decodeIfPresent(String.self, forKey: .wk)).flatMap { $0.isEmpty ? nil : $0 }
            wkAt = n(.wkAt).flatMap { Int64(exactly: $0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
            mine = try? c.decodeIfPresent(SiteMine.self, forKey: .mine)
            r = n(.r).map(halfStar).flatMap { $0 > 0 ? $0 : nil }
            up = n(.up).flatMap { Int(exactly: $0.rounded()) }.flatMap { $0 != 0 ? $0 : nil }
            wo = (try? c.decodeIfPresent(String.self, forKey: .wo)).map(OldWatch.clean).flatMap { $0.isEmpty ? nil : $0 }
            woAt = n(.woAt).flatMap { Int64(exactly: $0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
        }
        /// الأحدث يفوز، والتعادل يبقى مفتوح.
        func beats(_ o: Mark) -> Bool { ts != o.ts ? ts > o.ts : on && !o.on }
    }

    public struct Played: Codable, Equatable, Sendable {
        public var page: String
        public var title: String
        public var site: String
        public var watched: Int
        public var dur: Int
        public var who: [String]
        public var at: Int64
        public init(page: String, title: String, site: String, watched: Int, dur: Int, who: [String] = [], at: Int64) {
            self.page = page; self.title = title; self.site = site; self.watched = watched; self.dur = dur; self.who = who; self.at = at
        }
        private enum K: String, CodingKey { case page, title, site, watched, dur, who, at }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            func n(_ k: K) -> Int64 { ((try? c.decodeIfPresent(Double.self, forKey: k)) ?? nil).flatMap { Int64(exactly: $0.rounded()) } ?? 0 }
            page = try c.decode(String.self, forKey: .page)
            title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
            site = (try? c.decodeIfPresent(String.self, forKey: .site)) ?? ""
            watched = Int(n(.watched)); dur = Int(n(.dur)); at = n(.at)
            who = (try? c.decodeIfPresent([String].self, forKey: .who)) ?? []
        }
        /// نفس الفيديو في نفس اليوم (UTC عشان الجهازين يتفقون) = سطر واحد.
        public var key: String { "\(page)|\(at / 86_400_000)" }
    }

    public var saved: [String: Mark] = [:]
    public var seen: [String: Mark] = [:]
    public var hidden: [String: Mark] = [:]
    public var notHer: [String: Mark] = [:]
    public var ignored: [String: Mark] = [:]
    public var played: [Played] = []
    /// ‎`<site id>|<channel page>`‎
    public var follows: [String: Mark] = [:]
    /// الفيديوهات اللي شافها كأعمال، وتقييمها (SiteWorks.swift).
    public var works: [String: Mark] = [:]
    public var rated: [String: Mark] = [:]
    public init() {}

    private enum K: String, CodingKey { case saved, seen, hidden, notHer, ignored, played, follows, works, rated }
    private struct Lossy<T: Decodable>: Decodable {
        let v: T?
        init(from d: Decoder) throws { v = try? d.singleValueContainer().decode(T.self) }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        func m(_ k: K) -> [String: Mark] { ((try? c.decodeIfPresent([String: Lossy<Mark>].self, forKey: k)) ?? nil)?.compactMapValues(\.v) ?? [:] }
        saved = m(.saved); seen = m(.seen); hidden = m(.hidden); notHer = m(.notHer); ignored = m(.ignored); follows = m(.follows); works = m(.works); rated = m(.rated)
        played = ((try? c.decodeIfPresent([Lossy<Played>].self, forKey: .played)) ?? nil)?.compactMap(\.v) ?? []
    }

    public var isEmpty: Bool { Self.maps.allSatisfy { self[keyPath: $0.path].isEmpty } && played.isEmpty }

    /// الخرائط وحد كل وحدة، ورمزها في قائمة اللي ينتظر المزامنة.
    static let maps: [(id: String, path: WritableKeyPath<SiteData, [String: Mark]>, cap: Int)] = [
        ("v", \.saved, 500), ("s", \.seen, 6000), ("h", \.hidden, 2000), ("n", \.notHer, 2000), ("i", \.ignored, 2000), ("f", \.follows, 200),
        ("w", \.works, SiteWorks.cap), ("r", \.rated, SiteWorks.cap)]
    public static let playedCap = 1000

    // MARK: التعديل (يرجّع مفاتيح اللي تغيّر)

    private mutating func put(_ id: String, _ key: String, _ on: Bool, _ now: Int64, _ fill: (inout Mark) -> Void = { _ in }) -> String {
        let path = Self.maps.first { $0.id == id }!.path
        var m = self[keyPath: path][key] ?? Mark(on: on, ts: 0)
        m.on = on; m.ts = max(now, m.ts + 1)
        fill(&m)
        self[keyPath: path][key] = m
        return id + ":" + key
    }

    public mutating func setSaved(_ h: SiteHit, _ on: Bool, who: [String], now: Int64) -> Set<String> {
        [put("v", h.page, on, now) { $0.title = h.title; $0.site = h.siteId; $0.thumb = h.thumb; $0.dur = h.durSec; $0.q = h.q; $0.who = who }]
    }
    /// نسخه في المواقع الثانية نفس الفيديو.
    public mutating func setSeen(_ pages: [String], _ on: Bool, now: Int64) -> Set<String> {
        var out = Set<String>()
        for p in pages where (seen[p]?.on ?? false) != on { out.insert(put("s", p, on, now)) }
        return out
    }
    public mutating func hide(_ h: SiteHit, now: Int64) -> Set<String> {
        var out = Set(h.copies.map { c in put("h", c.page, true, now) { $0.title = h.title } })
        for c in h.copies where saved[c.page]?.on == true { out.insert(put("v", c.page, false, now)) }
        return out
    }
    public mutating func notHer(_ h: SiteHit, pid: String, now: Int64) -> Set<String> {
        Set(h.copies.map { c in put("n", pid + "|" + c.page, true, now) { $0.title = h.title } })
    }
    /// تراجع عن «أخفه» أو «مو فلانة» لهالفيديو.
    public mutating func bringBack(_ h: SiteHit, pid: String?, now: Int64) -> Set<String> {
        var out = Set<String>()
        for c in h.copies {
            if hidden[c.page]?.on == true { out.insert(put("h", c.page, false, now)) }
            if let pid, notHer[pid + "|" + c.page]?.on == true { out.insert(put("n", pid + "|" + c.page, false, now)) }
        }
        return out
    }
    public mutating func setIgnored(_ key: String, _ on: Bool, now: Int64) -> Set<String> { [put("i", key, on, now)] }
    /// «تابع» و«وقّف المتابعة».
    public mutating func setFollow(_ site: SiteDef, _ c: SiteChannel, thumb: String = "", _ on: Bool, now: Int64) -> Set<String> {
        setFollow(key: site.id + "|" + c.url, on, now: now) {
            if !c.title.isEmpty { $0.title = c.title }
            $0.site = site.name
            if !thumb.isEmpty || $0.thumb == nil { $0.thumb = thumb }
        }
    }
    public mutating func setFollow(key: String, _ on: Bool, now: Int64, _ fill: (inout Mark) -> Void = { _ in }) -> Set<String> { let k = put("f", key, on, now, fill); cap(); return [k] }

    /// صفحة [old] انحذفت و[h] نفس الفيديو: القديم ينطفي، والجديد ياخذ مكانه في القائمة (وقته) ومعه «شفته».
    public mutating func replace(_ old: String, with h: SiteHit, now: Int64) -> Set<String> {
        var out = Set<String>()
        if let o = saved[old], o.on {
            let already = saved.values.contains { $0.on && $0.was == old }
            out.insert(put("v", old, false, now))
            if !already {
                var m = Mark(on: true, ts: o.ts, title: h.title)
                if let had = saved[h.page], had.ts >= o.ts { m.ts = had.ts + 1 }
                m.site = h.siteId; m.thumb = h.thumb; m.dur = h.durSec; m.q = SiteChoice.quality(h); m.who = o.who; m.was = old
                saved[h.page] = m
                out.insert("v:" + h.page)
            }
        }
        if seen[old]?.on == true { out.insert(put("s", h.page, true, now)) }
        // سجله كعمل: الصفحة الجديدة تاخذ مكان القديمة، والقديمة تبقى من صفحاته (تقييمه ومراته عليها)
        let fam = family([old]), was = home(old, fam)
        if var m = works[was], m.on, was != h.page {
            var n = m
            n.title = h.title; n.site = h.siteId; n.also = fam.subtracting([h.page]).sorted()
            if !h.thumb.isEmpty { n.thumb = h.thumb }
            if h.durSec > 0 { n.dur = h.durSec }
            m.on = false; m.ts = max(now, m.ts + 1)
            n.ts = max(now, m.ts, (works[h.page]?.ts ?? 0) + 1)
            works[was] = m; works[h.page] = n
            out.formUnion(["w:" + was, "w:" + h.page])
        }
        cap()
        return out
    }
    /// المحفوظة كما تنعرض: لو الجهازين بدّلوا نفس الصفحة المحذوفة بنسختين، تبقى وحدة (الرابط الأصغر، فيتفق الجهازين).
    var kept: [(page: String, mark: Mark)] {
        let on = saved.filter { $0.value.on }
        var one: [String: String] = [:]
        for (p, m) in on { if let w = m.was { one[w] = min(one[w] ?? p, p) } }
        return on.filter { p, m in m.was.map { one[$0] == p } ?? true }.sorted { ($0.value.ts, $1.key) > ($1.value.ts, $0.key) }.map { ($0.key, $0.value) }
    }

    /// «رجّع المخفي».
    public mutating func showHidden(now: Int64) -> Set<String> {
        var out = Set<String>()
        for (k, m) in hidden where m.on { out.insert(put("h", k, false, now)) }
        for (k, m) in notHer where m.on { out.insert(put("n", k, false, now)) }
        return out
    }
    /// زيارات نفس اليوم لنفس الفيديو تنجمع.
    public mutating func addPlayed(_ p: Played) -> Set<String> {
        if p.watched < 5 { return [] }
        if let i = played.firstIndex(where: { $0.key == p.key }) {
            played[i].watched += p.watched
            played[i].dur = max(played[i].dur, p.dur)
            played[i].at = max(played[i].at, p.at)
            if !p.who.isEmpty { played[i].who = p.who }
        } else { played.append(p) }
        cap()
        return ["p:" + p.key]
    }

    // MARK: المزامنة

    /// يدمج نسخة الجهاز الثاني ويرجّع مفاتيح اللي تغيّر عندنا.
    public mutating func merge(_ o: SiteData) -> Set<String> {
        var out = Set<String>()
        for (id, path, _) in Self.maps {
            for (k, theirs) in o[keyPath: path] {
                guard let mine = self[keyPath: path][k] else { self[keyPath: path][k] = theirs; out.insert(id + ":" + k); continue }
                guard theirs.beats(mine) else {
                    // «من زمان» لها وقتها هي: توصل حتى لو باقي السجل عندنا أحدث
                    if id == "w", (theirs.woAt ?? 0) > (mine.woAt ?? 0) {
                        var kept = mine
                        kept.wo = theirs.wo; kept.woAt = theirs.woAt
                        self[keyPath: path][k] = kept
                        out.insert(id + ":" + k)
                    }
                    continue
                }
                var m = theirs
                // «رجّعه» توصل بدون العنوان: نبقي اللي نعرفه
                if (m.title ?? "").isEmpty { m.title = mine.title }
                if (m.site ?? "").isEmpty { m.site = mine.site; m.thumb = m.thumb ?? mine.thumb; m.dur = m.dur ?? mine.dur; m.q = m.q ?? mine.q; m.who = m.who ?? mine.who }
                if id == "w" {   // اللي يعرفه جهاز وما يعرفه الثاني ما يضيع
                    m.at = [m.at, mine.at].compactMap { $0 }.max()
                    let also = Set((m.also ?? []) + (mine.also ?? [])).subtracting([k])
                    m.also = also.isEmpty ? nil : also.sorted()
                    if m.wk == nil || m.wk == mine.wk { m.wk = mine.wk; m.wkAt = [m.wkAt, mine.wkAt].compactMap { $0 }.max() }
                    if (mine.woAt ?? 0) > (m.woAt ?? 0) { m.wo = mine.wo; m.woAt = mine.woAt }   // نسخة قديمة من التطبيق ما تعرفها وترجّع السجل بدونها
                    m.mine = m.mine ?? mine.mine; m.dur = m.dur ?? mine.dur; m.thumb = m.thumb ?? mine.thumb; m.who = m.who ?? mine.who
                }
                self[keyPath: path][k] = m
                out.insert(id + ":" + k)
            }
        }
        var at = Dictionary(played.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
        for p in o.played {
            if let i = at[p.key] { if p.watched > played[i].watched { played[i] = p; out.insert("p:" + p.key) } }
            else { at[p.key] = played.count; played.append(p); out.insert("p:" + p.key) }
        }
        cap()
        return out
    }

    /// نفس الحد على الجهازين: الأحدث يبقى.
    public mutating func cap() {
        for (_, path, n) in Self.maps where self[keyPath: path].count > n {
            let keep = self[keyPath: path].sorted { ($0.value.ts, $1.key) > ($1.value.ts, $0.key) }.prefix(n)
            self[keyPath: path] = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if played.count > Self.playedCap { played = Array(played.sorted { ($0.at, $1.page) > ($1.at, $0.page) }.prefix(Self.playedCap)) }
    }

    /// اللي ينتظر بس (الطلب يبقى صغير).
    public func only(_ keys: Set<String>) -> SiteData {
        var out = SiteData()
        for (id, path, _) in Self.maps {
            for k in keys where k.hasPrefix(id + ":") { let key = String(k.dropFirst(2)); if var m = self[keyPath: path][key] { m.mine = nil; out[keyPath: path][key] = m } }
        }
        out.played = played.filter { keys.contains("p:" + $0.key) }
        return out
    }

    public var marks: SiteMarks {
        var m = SiteMarks()
        m.saved = kept.map { p, v in
            var k = KeptHit(site: v.site ?? "", title: v.title ?? "", page: p, thumb: v.thumb ?? "", dur: v.dur ?? 0, q: v.q ?? 0, who: v.who ?? [], at: v.ts)
            k.was = v.was
            return k
        }
        m.follows = follows.filter { $0.value.on }.sorted { ($0.value.ts, $1.key) > ($1.value.ts, $0.key) }.map { k, v in
            let bar = k.firstIndex(of: "|") ?? k.endIndex
            return Follow(key: k, site: String(k[..<bar]), page: bar == k.endIndex ? "" : String(k[k.index(after: bar)...]), title: v.title ?? "", thumb: v.thumb ?? "", at: v.ts)
        }
        m.rated = rated.filter { $0.value.on }.sorted { $0.key < $1.key }.compactMap { p, v in works[p].flatMap { w in v.r.map { (title: w.title ?? "", who: w.who ?? [], stars: $0) } } }
        m.savedPages = Set(m.saved.map(\.page))
        m.seen = Set(seen.filter { $0.value.on }.keys)
        let hid = hidden.filter { $0.value.on }
        m.hidden = Set(hid.keys)
        m.hiddenTitles = Array(Set(hid.sorted { $0.value.ts > $1.value.ts }.prefix(300).compactMap(\.value.title).filter { !$0.isEmpty }))
        for (k, v) in notHer.sorted(by: { $0.value.ts > $1.value.ts }) where v.on {
            m.notHer.insert(k)
            let pid = k.components(separatedBy: "|")[0]
            if let t = v.title, !t.isEmpty, m.wrong[pid]?.contains(t) != true, (m.wrong[pid]?.count ?? 0) < 80 { m.wrong[pid, default: []].append(t) }
        }
        m.ignored = Set(ignored.filter { $0.value.on }.keys)
        m.refused = ignored.filter { $0.value.on && $0.key.hasPrefix("w:") }.sorted { ($0.value.ts, $1.key) > ($1.value.ts, $0.key) }.prefix(300).compactMap(\.value.title).filter { !$0.isEmpty }
        m.upgraded = upgrades
        m.played = played.sorted { $0.at < $1.at }
        return m
    }
}
