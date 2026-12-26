import Foundation

// فيديوهات المواقع اللي شافها = أعمال (docs/SITE-WORKS.md). المخزن: siteData (works / rated / seen) والمرات (plays).
// نفس قواعد التلفزيون tv/.../sites/SiteWorks.kt (ونفس اختباراته): غيّر الاثنين.

/// من وين جا العمل. موجود = فيديو موقع، مو من سجلات الممثلات.
public final class SiteOrigin: Sendable {
    /// الصفحة اللي تنشغل، وكل صفحاته (المفتاح منها).
    public let page: String
    public let pages: [String]
    public let siteId: String
    public let siteName: String
    public let seconds: Int
    public init(page: String, pages: [String], siteId: String, siteName: String, seconds: Int) {
        self.page = page; self.pages = pages; self.siteId = siteId; self.siteName = siteName; self.seconds = seconds
    }
}

/// اللي يكتبه على العمل نفسه (على الجوال بس).
public struct SiteMine: Codable, Equatable, Sendable {
    public var fav: Bool?
    public var rec: Bool?
    public var note: String?
    public var lists: [String]?
    public var rc: [String: Int]?
    public init() {}
    var isEmpty: Bool { self == SiteMine() }
}

public enum SiteWorks {
    public static let prefix = "site:"
    public static let cap = 5000
    /// قبلها = وقت مو حقيقي (علامات قديمة تنرقم ١، ٢، ٣…).
    static let real: Int64 = 1_577_836_800_000
    public static func key(_ page: String) -> String { prefix + page }
    public static func page(_ key: String) -> String? { key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : nil }

    /// متى شافه: nil = ما شافه، 0 = شافه وما ندري متى. آخر علامة تحكم، والمشاهدة بعدها أقوى منها.
    /// [old]: متى قال «شفته من زمان» (0 = ما قالها): ما قبلها ما له يوم.
    static func watched(_ pages: [String], at: Int64, old: Int64 = 0, _ d: SiteData, _ plays: Plays) -> Int64? {
        var last = at
        for p in pages { last = max(last, plays.times[key(p)]?.last ?? 0) }
        let mark = newest(pages.compactMap { d.seen[$0] })
        if old > 0, last <= old { return mark.map { !$0.on && $0.ts > old } == true ? nil : 0 }
        if mark?.on != true { return last > (mark?.ts ?? 0) ? last : nil }
        if last > 0 { return last }
        return pages.compactMap { d.seen[$0] }.filter { $0.on && $0.ts >= real }.map(\.ts).min() ?? 0
    }
    static func newest(_ l: [SiteData.Mark]) -> SiteData.Mark? {
        var out: SiteData.Mark?
        for m in l { if let o = out, !m.beats(o) { continue }; out = m }
        return out
    }
    static func rating(_ pages: [String], _ d: SiteData) -> SiteData.Mark? { newest(pages.compactMap { d.rated[$0] }) }

    /// نفس الفيديو في موقعين: نفس المدة تقريبًا، وممثلة مشتركة (المنادي يضمنها)، وأغلب الكلمات. [names] ما تقول أي فيديو هو.
    static func same(_ a: SiteHit, _ b: SiteHit, names: Set<String>) -> Bool {
        let long = max(a.durSec, b.durSec)
        if min(a.durSec, b.durSec) < 120 || abs(a.durSec - b.durSec) > max(2, long / 100) { return false }
        let x = HitRules.facts(a.title), y = HitRules.facts(b.title)
        if x.numbers != y.numbers { return false }
        let p = x.bare.subtracting(names), q = y.bare.subtracting(names), least = min(p.count, q.count)
        return least >= 1 && (p == q || (least >= 2 && p.intersection(q).count * 10 >= least * 7))
    }
}

// MARK: الكتابة

extension SiteData {
    /// كل صفحات الفيديو اللي نعرفها.
    public func family(_ pages: [String]) -> Set<String> {
        var out = Set(pages), size = -1
        while size != out.count {
            size = out.count
            // أغلب السجلات صفحة وحدة: ما تضيف شي
            for (p, m) in works { if let also = m.also, out.contains(p) || also.contains(where: out.contains) { out.insert(p); out.formUnion(also) } }
        }
        return out
    }
    /// الصفحة اللي عليها سجله (أو الصفحة نفسها لو ما له سجل).
    public func home(_ page: String, _ family: Set<String>) -> String {
        if works[page]?.on == true { return page }
        return family.filter { works[$0]?.on == true }.min() ?? page
    }

    /// يكتب سجل الفيديو أو يكمّله. [at] = متى شافه (0 = ما تغيّر).
    public mutating func setWork(_ h: SiteHit, who: [String], at: Int64 = 0, work: String? = nil, now: Int64) -> Set<String> {
        let fam = family(h.copies.map(\.page)), p = home(h.page, fam), old = works[p]
        guard !h.title.isEmpty || !(old?.title ?? "").isEmpty else { return [] }
        var m = old ?? Mark(on: true, ts: 0)
        m.on = true
        // نسخة من موقع ثاني تعبّي الناقص بس
        let own = p == h.page
        if !h.title.isEmpty, own || (m.title ?? "").isEmpty { m.title = h.title }
        if !h.siteId.isEmpty, own || m.site == nil { m.site = h.siteId }
        if !h.thumb.isEmpty, own || (m.thumb ?? "").isEmpty { m.thumb = h.thumb }
        if h.durSec > 0, own || (m.dur ?? 0) == 0 { m.dur = h.durSec }
        if !who.isEmpty { m.who = who }
        let also = fam.subtracting([p])
        if !also.isEmpty { m.also = also.sorted() }
        if at > (m.at ?? 0) { m.at = at }
        if let work, work != m.wk { m.wk = work; m.wkAt = nil }
        if m == old { return [] }
        m.ts = max(now, m.ts + 1)
        works[p] = m
        cap()
        return ["w:" + p]
    }
    /// صار نفس عمل المكتبة، وأخذ العمل اللي عنده. [pages] كل صفحاته (Join). [at]: آخر شي وصل للعمل، يمكن من ساعة تلفزيون سابقة.
    public mutating func linkWork(_ pages: [String], _ key: String, at: Int64 = 0, now: Int64) -> Set<String> {
        guard let p = pages.first(where: { works[$0]?.on == true }), var m = works[p] else { return [] }
        m.wk = key; m.wkAt = max(now, at); m.ts = max(now, m.ts + 1)
        works[p] = m
        return ["w:" + p]
    }
    /// رجعت المكتبة من نسخة احتياطية: يمكن قبل ما تاخذ أيامها وتقييمها من الفيديوهات، فتنعطى من جديد (واللي عندها يبقى).
    public mutating func relink() -> Set<String> {
        let l = works.filter { $0.value.wkAt != nil }.keys
        for p in l { works[p]!.wkAt = nil }
        return Set(l.map { "w:" + $0 })
    }
    /// سجلات ممثلة وحدة اندمجت في [id]: فيديوهاتها معها.
    public mutating func moveWho(_ old: Set<String>, to id: String, now: Int64) -> Set<String> {
        var out = Set<String>()
        for (p, m) in works {
            guard let who = m.who, who.contains(where: old.contains) else { continue }
            var x = m, l: [String] = []
            for w in who.map({ old.contains($0) ? id : $0 }) where !l.contains(w) { l.append(w) }
            x.who = l; x.ts = max(now, m.ts + 1)
            works[p] = x
            out.insert("w:" + p)
        }
        return out
    }
    /// 0 = يشيل التقييم.
    public mutating func rate(_ page: String, _ stars: Double, now: Int64) -> Set<String> {
        let fam = family([page]), p = home(page, fam)
        let last = fam.compactMap { rated[$0]?.ts }.max() ?? 0
        if stars <= 0, SiteWorks.rating(Array(fam), self)?.on != true { return [] }
        var m = Mark(on: stars > 0, ts: max(now, last + 1))
        m.r = stars > 0 ? halfStar(stars) : nil
        rated[p] = m
        cap()
        return ["r:" + p]
    }
    public func stars(_ page: String) -> Double {
        if works.isEmpty && rated.isEmpty { return 0 }
        return SiteWorks.rating(Array(family([page])), self).flatMap { $0.on ? $0.r : nil } ?? 0
    }

    /// «شفته» / «ما شفته» لسجل كامل: علامة على كل صفحاته، حتى اللي عرفنا مشاهدته من المرات بس.
    public mutating func setWatched(_ page: String, _ on: Bool, at: Int64, now: Int64) -> Set<String> {
        let fam = family([page]), p = home(page, fam)
        let stamp = max(now, (fam.compactMap { seen[$0]?.ts }.max() ?? 0) + 1, (works[p]?.at ?? 0) + 1, (works[p]?.woAt ?? 0) + 1)
        var out = Set<String>()
        // وقته كان في العلامة بس: ينتقل للسجل قبل ما تتغيّر
        if var m = works[p] {
            let was = SiteWorks.watched(Array(fam), at: m.at ?? 0, old: m.wo == nil ? 0 : m.woAt ?? 0, self, Plays()) ?? 0
            let new = on ? max(at, was, at > 0 && m.wo != nil ? (m.woAt ?? 0) + 1 : 0) : was
            if new > (m.at ?? 0) { m.at = new; m.ts = max(now, m.ts + 1); works[p] = m; out.insert("w:" + p) }
        }
        for x in fam where seen[x]?.on != on { seen[x] = Mark(on: on, ts: stamp); out.insert("s:" + x) }
        cap()
        return out
    }
    /// «شفته من زمان» أو بسنة: شفته بدون يوم. السجل لازم يكون موجود ([setWork]).
    public mutating func setOld(_ page: String, _ wo: String, now: Int64) -> Set<String> {
        let fam = family([page]), p = home(page, fam), c = OldWatch.clean(wo), marks = fam.compactMap { seen[$0]?.ts }
        guard var m = works[p], !c.isEmpty else { return [] }
        m.wo = c; m.woAt = max(now, (marks.max() ?? 0) + 1, (m.at ?? 0) + 1, (m.woAt ?? 0) + 1); m.ts = max(now, m.ts + 1)
        works[p] = m
        var out: Set<String> = ["w:" + p]
        // جهاز بنسخة أقدم يقرا العلامة بس: وقت مو حقيقي = «شافه وما ندري متى»، وما نقدر عليه لو فيه علامة قبلها
        let stamp = marks.isEmpty ? 1 : m.woAt!
        for x in fam where seen[x]?.on != true { seen[x] = Mark(on: true, ts: stamp); out.insert("s:" + x) }
        cap()
        return out
    }
    public mutating func setMine(_ page: String, _ v: SiteMine, now: Int64) -> Set<String> {
        let p = home(page, family([page]))
        guard var m = works[p], (m.mine ?? SiteMine()) != v else { return [] }
        m.mine = v.isEmpty ? nil : v; m.ts = max(now, m.ts + 1)
        works[p] = m
        return ["w:" + p]
    }

    /// علامات الفيديو كما هي الحين، لـ«تراجع».
    public struct Before: Sendable { let works, rated, seen, saved: [String: Mark?] }
    public func before(_ page: String) -> Before {
        let f = family([page])
        func of(_ m: [String: Mark]) -> [String: Mark?] { Dictionary(uniqueKeysWithValues: f.map { ($0, m[$0]) }) }
        return Before(works: of(works), rated: of(rated), seen: of(seen), saved: of(saved))
    }
    public mutating func putBack(_ b: Before, now: Int64) -> Set<String> {
        var out = Set<String>()
        func back(_ id: String, _ path: WritableKeyPath<SiteData, [String: Mark]>, _ m: [String: Mark?]) {
            for (k, was) in m where self[keyPath: path][k] != was {
                guard let cur = self[keyPath: path][k] else { continue }
                var x = was ?? cur
                if was == nil { x.on = false }
                // «من زمان» تندمج بوقتها هي: الرجوع عنها لازم يكون أحدث منها
                if let t = cur.woAt, t > (was?.woAt ?? 0) {
                    if (x.woAt ?? 0) < (x.at ?? 0) || x.woAt == t { x.wo = nil }
                    x.woAt = t + 1
                }
                x.ts = max(now, cur.ts + 1)
                self[keyPath: path][k] = x
                out.insert(id + ":" + k)
            }
        }
        back("w", \.works, b.works); back("r", \.rated, b.rated); back("s", \.seen, b.seen); back("v", \.saved, b.saved)
        return out
    }

    // MARK: اللي شافه قبل

    /// فيديو موقع من سجل المشاهدة.
    public struct Past: Sendable {
        let page, title, thumb: String, dur: Int, at: Int64, whole: Bool, who: [String]
        /// [done] أو وصل 60٪ = شافه.
        public init(page: String, title: String, thumb: String, dur: Int, pos: Double, done: Bool, at: Int64, who: [String]) {
            self.page = page; self.title = title; self.thumb = thumb; self.dur = dur; self.at = at; self.who = who
            whole = done || (dur > 60 && pos >= Double(dur) * 0.6)
        }
    }

    /// سجلات اللي شافه وما له سجل للحين (وعنوانه معروف من مكان)، بأوقاتها. ما ترجع شي لو انعادت.
    public func harvest(_ history: [Past], _ plays: Plays) -> SiteData {
        // المخزن مليان: القديم ينشال أول ما يندمج، وما نبي نلقاه مرة ثانية وثالثة
        let room = SiteWorks.cap - works.count
        if room <= 0 { return SiteData() }
        var known = Set<String>()
        for (p, m) in works { known.insert(p); known.formUnion(m.also ?? []) }
        var at: [String: Int64] = [:]
        func add(_ p: String, _ t: Int64) { if !known.contains(p) { at[p] = max(at[p] ?? 0, t) } }
        for (p, m) in seen where m.on { add(p, 0) }
        for (k, l) in plays.times { if let p = SiteWorks.page(k) { add(p, l.last ?? 0) } }
        let past = Dictionary(history.map { ($0.page, $0) }, uniquingKeysWith: { a, b in a.at >= b.at ? a : b })
        for h in past.values where h.whole { add(h.page, h.at) }
        var last: [String: Played] = [:]
        for p in played where !known.contains(p.page) {
            if p.dur > 60, Double(p.watched) >= Double(p.dur) * 0.6 { add(p.page, p.at) }
            if (last[p.page]?.at ?? -1) < p.at { last[p.page] = p }
        }
        var out = SiteData()
        for (p, t) in at {
            // «ما شفته» بعد آخر مشاهدة: قراره هو
            if let m = seen[p], !m.on, m.ts >= t { continue }
            let v = saved[p], l = last[p], h = past[p]
            guard let title = [v?.title, l?.title, h?.title].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { continue }
            // وقت العلامة نفسها، ولو قديمة بدون وقت: من «انشغل فعلًا» أو السجل
            var day = t
            if day == 0 { let ts = seen[p]?.ts ?? 0; day = ts >= SiteWorks.real ? ts : l?.at ?? h?.at ?? 0 }
            var m = Mark(on: true, ts: 1, title: title)
            m.site = [v?.site, l?.site].compactMap { $0 }.first { !$0.isEmpty } ?? SiteCatalog.byHost(SiteCapture.host(p))?.id
            m.thumb = [v?.thumb, h?.thumb].compactMap { $0 }.first { !$0.isEmpty }
            m.dur = [v?.dur, l?.dur, h?.dur].compactMap { $0 }.first { $0 > 0 }
            m.who = [v?.who, l?.who, h?.who].compactMap { $0 }.first { !$0.isEmpty }
            if day > 0 { m.at = day }
            out.works[p] = m
        }
        if out.works.count > room {
            let keep = out.works.sorted { ($0.value.at ?? 0, $1.key) > ($1.value.at ?? 0, $0.key) }.prefix(room)
            out.works = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        return out
    }
}

// MARK: من المخزن للأعمال

public struct SiteWorkInput: Sendable {
    public var data: SiteData
    public var plays: Plays
    public var performers: [Performer]
    /// محفوظات عمرهن مو مؤكد: فيديو فيه وحدة منهن ما يصير عمل.
    public var unverified: [Performer]
    public var works: [WorkGroup]
    public var calendar: Calendar
    public var now: Int64
    public init(data: SiteData, plays: Plays, performers: [Performer], unverified: [Performer], works: [WorkGroup], calendar: Calendar = .current, now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.data = data; self.plays = plays; self.performers = performers; self.unverified = unverified; self.works = works; self.calendar = calendar; self.now = now
    }
}

public struct SiteWorkOutput: Sendable {
    /// آخر ما شاف أول.
    public var groups: [WorkGroup] = []
    /// فيديو هو عمل في المكتبة: يعطيه يوم المشاهدة والتقييم لو ما عنده. الاثنين فاضيين = بس اربطه.
    /// [at]: وقت آخر مشاهدة أو تقييم للفيديو، اللي قبله ما يوصل للعمل مرة ثانية.
    public struct Join: Sendable { public let pages: [String]; public let key: String; public var day: String?; public var stars: Double; public let at: Int64; /** «من زمان»: [day] فاضي. */ public var old = "" }
    public var joins: [Join] = []
    /// عمل المكتبة ← صفحات الفيديو اللي هي هو (مراته تنحسب له).
    public var linked: [String: [String]] = [:]
}

/// يحفظ اللي يتكرر بين بناء وبناء (مطابقة الأسماء والعناوين)، ويبني واحد ورا الثاني.
public actor SiteWorkBuilder {
    private var libSig = 0
    private var gate = SiteStranger([])
    private var people: [String: [String]?] = [:]
    private var tags: [String: [String]] = [:]
    private struct Hers { let sig: Int; let index: HitRules.Works; var found: [String: String?] = [:] }
    private var hers: [String: Hers] = [:]
    public init() {}

    private struct Video { var pages: [String]; var head: SiteData.Mark; var page: String; var who: [String]; var at: Int64; var hit: SiteHit; var mine: SiteMine?; var wk: String?; var wkAt: Int64
        var wo = "", woAt: Int64 = 0
    }

    public func build(_ i: SiteWorkInput) -> SiteWorkOutput {
        guard !i.data.works.isEmpty else { return SiteWorkOutput() }
        prepare(i)
        let lib = Dictionary(i.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let blocked = Set(i.unverified.map(\.id)), minors = Set(i.performers.filter(\.isMinor).map(\.id)).union(blocked)
        let notHer = Set(i.data.notHer.filter { $0.value.on }.keys)
        var videos = joined(i.data).compactMap { v -> Video? in
            if v.pages.contains(where: { i.data.hidden[$0]?.on == true }) { return nil }
            var x = v
            guard let who = who(v, lib, minors, notHer) else { return nil }
            x.who = who
            return x
        }
        videos = unite(videos, lib)
        let wanted = Set(videos.flatMap(\.who)), linked = Set(videos.compactMap(\.wk))
        var byKey: [String: WorkGroup] = [:], hersNow: [String: [WorkGroup]] = [:]
        for g in i.works {
            if linked.contains(g.key) { byKey[g.key] = g }
            for p in g.who where wanted.contains(p.id) { hersNow[p.id, default: []].append(g) }
        }
        var out = SiteWorkOutput()
        for v in videos {
            let seen = SiteWorks.watched(v.pages, at: v.at, old: v.wo.isEmpty ? 0 : v.woAt, i.data, i.plays), rate = SiteWorks.rating(v.pages, i.data)
            let stars = rate.flatMap { $0.on ? $0.r : nil } ?? 0
            if let k = v.wk, let g = byKey[k] {
                out.linked[k, default: []] += v.pages
                if let j = join(v, g, seen, rate, stars, i.calendar, now: i.now) { out.joins.append(j) }
                continue
            }
            if let g = find(v, hersNow, lib) {
                // مفتاح العمل تغيّر (انربط بمصدر ثاني): اللي أخذه من قبل ما يرجع ينكتب فوق قراره
                out.joins.append(join(v, g, seen, rate, stars, i.calendar, now: i.now) ?? .init(pages: v.pages, key: g.key, day: nil, stars: 0, at: 0))
                continue
            }
            let off = SiteWorks.newest(v.pages.compactMap { i.data.seen[$0] })?.on == false
            guard seen != nil || (stars > 0 && !off) else { continue }
            out.groups.append(group(v, seen, stars, i, lib))
        }
        // فيديوهين لنفس العمل: الأحدث يعطيه، والثاني ينربط بس
        out.joins.sort { $0.at != $1.at ? $0.at > $1.at : $0.pages[0] < $1.pages[0] }
        var dated = Set<String>(), starred = Set<String>()
        for n in out.joins.indices {
            let k = out.joins[n].key
            if out.joins[n].day != nil, !dated.insert(k).inserted { out.joins[n].day = nil }
            if out.joins[n].stars > 0, !starred.insert(k).inserted { out.joins[n].stars = 0 }
        }
        out.groups.sort { $0.a != $1.a ? $0.a > $1.a : $0.key < $1.key }
        return out
    }

    private func prepare(_ i: SiteWorkInput) {
        var h = Hasher()
        for p in i.performers + i.unverified { h.combine(p.id); h.combine(p.name); h.combine(p.aliases); h.combine(p.birth) }
        let sig = h.finalize()
        if sig != libSig { libSig = sig; gate = SiteStranger(i.performers + i.unverified); people = [:]; hers = [:] }
        if people.count > 20_000 { people = [:]; tags = [:] }
    }

    /// السجلات اللي يأشر بعضها على بعض = فيديو واحد. المفتاح أصغر صفحة، والباقي من أحدث سجل.
    private func joined(_ d: SiteData) -> [Video] {
        var parent: [String: String] = [:]
        func root(_ x: String) -> String {
            var r = x
            while let p = parent[r], p != r { r = p }
            parent[x] = r
            return r
        }
        for (p, m) in d.works { for a in m.also ?? [] { let x = root(p), y = root(a); if x != y { parent[max(x, y)] = min(x, y) } } }
        var sets: [String: Set<String>] = [:]
        for (p, m) in d.works { sets[root(p), default: []].formUnion([p] + (m.also ?? [])) }
        return sets.values.compactMap { s in
            let on = s.filter { d.works[$0]?.on == true && !(d.works[$0]?.title ?? "").isEmpty }.map { ($0, d.works[$0]!) }.sorted { $0.1.ts != $1.1.ts ? $0.1.ts > $1.1.ts : $0.0 < $1.0 }
            guard let first = on.first else { return nil }
            var head = first.1
            for (_, m) in on.dropFirst() {
                if (head.thumb ?? "").isEmpty { head.thumb = m.thumb }
                if (head.dur ?? 0) == 0 { head.dur = m.dur }
                if (head.who ?? []).isEmpty { head.who = m.who }
            }
            let key = on.map(\.0).min()!
            let link = on.filter { $0.1.wk != nil }.max { ($0.1.wkAt ?? 0) < ($1.1.wkAt ?? 0) }
            let hit = SiteHit(siteId: head.site ?? "", title: head.title ?? "", page: first.0, thumb: head.thumb ?? "", durSec: head.dur ?? 0)
            let old = on.map(\.1).max { ($0.woAt ?? 0) < ($1.woAt ?? 0) }
            return Video(pages: [key] + s.subtracting([key]).sorted(), head: head, page: first.0, who: head.who ?? [], at: on.compactMap(\.1.at).max() ?? 0, hit: hit,
                         mine: on.compactMap(\.1.mine).first, wk: link?.1.wk, wkAt: link?.1.wkAt ?? 0, wo: old?.wo ?? "", woAt: old?.woAt ?? 0)
        }.sorted { $0.pages[0] < $1.pages[0] }
    }

    /// ممثلاته من المكتبة، أو nil = ما ينعرض. وحدة ما عادت في المكتبة ما نعرف عمرها: مثل التلفزيون، ما ينعرض.
    private func who(_ v: Video, _ lib: [String: Performer], _ minors: Set<String>, _ notHer: Set<String>) -> [String]? {
        if v.who.contains(where: { minors.contains($0) || lib[$0] == nil }) { return nil }
        func isHers(_ id: String) -> Bool { !v.pages.contains { notHer.contains(id + "|" + $0) } }
        let mine = v.who.filter(isHers)
        let memo = v.hit.title + "|" + mine.joined(separator: ",")
        let named: [String]?
        if let hit = people[memo] { named = hit } else {
            var h = v.hit
            h.names = mine.compactMap { lib[$0]?.name }
            named = gate.who(h)
            people[memo] = .some(named)
        }
        guard let named, !named.contains(where: minors.contains) else { return nil }
        return mine + named.filter { !mine.contains($0) && lib[$0] != nil && isHers($0) }
    }

    /// نفس الفيديو شافه في موقعين وما نعرف إنه نفسه: لنفس الممثلة، المدة والعنوان.
    private func unite(_ l: [Video], _ lib: [String: Performer]) -> [Video] {
        var out = l, gone = Set<Int>(), by: [String: [Int]] = [:]
        for (n, v) in l.enumerated() where v.hit.durSec >= 120 { for id in v.who { by[id, default: []].append(n) } }
        for (id, ns) in by.sorted(by: { $0.key < $1.key }) where ns.count > 1 {
            let names = Set(([lib[id]?.name ?? ""] + (lib[id]?.aliases.components(separatedBy: ",") ?? [])).flatMap { SiteMatch.words($0) })
            let s = ns.sorted { l[$0].hit.durSec != l[$1].hit.durSec ? l[$0].hit.durSec < l[$1].hit.durSec : $0 < $1 }
            for (k, a) in s.enumerated() where !gone.contains(a) {
                for b in s[(k + 1)...] {
                    if l[b].hit.durSec - l[a].hit.durSec > max(2, l[b].hit.durSec / 100) { break }
                    if gone.contains(b) || !SiteWorks.same(l[a].hit, l[b].hit, names: names) { continue }
                    let keep = min(a, b), drop = max(a, b)
                    out[keep].pages += out[drop].pages
                    out[keep].at = max(out[keep].at, out[drop].at)
                    if out[drop].woAt > out[keep].woAt { out[keep].wo = out[drop].wo; out[keep].woAt = out[drop].woAt }
                    let more = out[drop].who.filter { !out[keep].who.contains($0) }
                    out[keep].who += more
                    if out[keep].hit.thumb.isEmpty { out[keep].hit.thumb = out[drop].hit.thumb }
                    if out[keep].mine == nil { out[keep].mine = out[drop].mine }
                    if out[keep].wk == nil || out[drop].wkAt > out[keep].wkAt, out[drop].wk != nil { out[keep].wk = out[drop].wk; out[keep].wkAt = out[drop].wkAt }
                    gone.insert(drop)
                    if drop == a { break }
                }
            }
        }
        return out.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
    }

    /// مربوط من قبل: اللي صار على الفيديو بعد الربط يوصل للعمل.
    private func join(_ v: Video, _ g: WorkGroup, _ seen: Int64?, _ rate: SiteData.Mark?, _ stars: Double, _ c: Calendar, now: Int64) -> SiteWorkOutput.Join? {
        let new = v.wkAt == 0
        let old = seen == 0 && !v.wo.isEmpty, when: Int64? = old ? v.woAt : seen
        // عمل «من زمان» وشاف الفيديو فعلًا بعدها: له يوم الحين
        let again = g.isOldWatch && !old && (seen ?? 0) > (new ? now - Plays.gap : v.wkAt)
        let see = again || (when.map { (new || $0 > v.wkAt) && !g.seen } ?? false)
        let give = stars > 0 && (new ? g.stars == 0 : (rate?.ts ?? 0) > v.wkAt && stars != g.stars)
        // شي أحدث والعمل عنده مثله: ينحسب واصل، عشان لو غيّر العمل بعدها ما يرجع الفيديو يكتب فوقه
        let at = max(when ?? 0, stars > 0 ? rate?.ts ?? 0 : 0)
        guard new || see || give || at > v.wkAt else { return nil }
        return .init(pages: v.pages, key: g.key, day: see ? (old ? "" : day(seen!, c)) : nil, stars: give ? stars : 0, at: at, old: see && old ? v.wo : "")
    }

    private func find(_ v: Video, _ works: [String: [WorkGroup]], _ lib: [String: Performer]) -> WorkGroup? {
        for id in v.who {
            guard let l = works[id], let p = lib[id] else { continue }
            var h = Hasher(); h.combine(l.count); for g in l { h.combine(g.key); h.combine(g.t); h.combine(g.du) }
            let sig = h.finalize()
            if hers[id]?.sig != sig { hers[id] = Hers(sig: sig, index: HitRules.Works(l, names: siteSearchNames(name: p.name, aliases: p.aliases, max: 20))) }
            let memo = v.page + "|\(v.hit.durSec)|" + v.hit.title
            let key: String?
            if let k = hers[id]!.found[memo] { key = k } else { key = hers[id]!.index.find(v.hit); hers[id]!.found[memo] = .some(key) }
            if let key, let g = l.first(where: { $0.key == key }), HitRules.certain(v.hit, g) { return g }
        }
        return nil
    }

    /// "" = شافه وما ندري متى.
    private func day(_ ms: Int64, _ c: Calendar) -> String { ms > 0 ? PlayHistory.day(ms, c) : "" }

    private func group(_ v: Video, _ seen: Int64?, _ stars: Double, _ i: SiteWorkInput, _ lib: [String: Performer]) -> WorkGroup {
        var g = WorkGroup(key: SiteWorks.key(v.pages[0]))
        g.t = HitRules.display(v.hit.title); g.p = v.hit.thumb
        g.du = v.hit.durSec > 0 ? max(1, (v.hit.durSec + 30) / 60) : 0
        g.who = v.who.compactMap { lib[$0] }
        if let seen { g.seen = true; g.wd = day(seen, i.calendar); g.wo = v.wo }
        g.rx = stars; g.r = Int(stars.rounded())
        g.a = seen.flatMap { $0 > 0 ? $0 : nil } ?? v.head.ts
        g.q = v.pages.contains { i.data.saved[$0]?.on == true }
        let id = v.head.site ?? ""
        g.site = SiteOrigin(page: v.page, pages: v.pages, siteId: id, siteName: SiteCatalog.def(id)?.name ?? SiteCapture.host(v.page).replacingOccurrences(of: "www.", with: ""), seconds: v.hit.durSec)
        if let t = tags[v.hit.title] { g.tg = t } else { g.tg = SiteTags.of(v.hit.title, names: g.who.map(\.name)).map(SiteTags.query); tags[v.hit.title] = g.tg }
        if let m = v.mine { g.fav = m.fav == true; g.rec = m.rec == true; g.n = m.note ?? ""; g.ls = m.lists ?? []; g.rc = m.rc ?? [:] }
        return g
    }
}

// MARK: التعديل من صفحة العمل

extension WorkGroup {
    /// العمل كسجل، عشان تعديلات الأعمال كلها (`{ $0["w"] = 1 }`…) تمشي عليه مثل غيره.
    public var siteRecord: JSONObject {
        var o: JSONObject = ["t": .string(t)]
        if seen { o["w"] = 1; if !wd.isEmpty { o["wd"] = .string(wd) }; if !wo.isEmpty { o["wo"] = .string(wo) } }
        if rx > 0 { o["r"] = .double(rx) }
        if q { o["q"] = 1 }
        if fav { o["fav"] = 1 }
        if rec { o["rec"] = 1 }
        if !n.isEmpty { o["n"] = .string(n) }
        if !ls.isEmpty { o["ls"] = .array(ls.map { .string($0) }) }
        if !rc.isEmpty { o["rc"] = .object(rc.mapValues { .int(Int64($0)) }) }
        return o
    }
    /// نفسه بعد تعديل على [siteRecord].
    public func siteEdited(_ o: JSONObject) -> WorkGroup {
        var g = self
        g.seen = o["w"]?.isOn == true; g.wd = g.seen ? o["wd"]?.text ?? "" : ""; g.wo = g.seen ? OldWatch.clean(o["wo"]?.text ?? "") : ""
        g.rx = workRating(o); g.r = Int(g.rx.rounded())
        g.q = o["q"]?.isOn == true; g.fav = o["fav"]?.isOn == true; g.rec = o["rec"]?.isOn == true
        g.n = o["n"]?.text ?? ""; g.ls = (o["ls"]?.array ?? []).compactMap(\.string)
        g.rc = (o["rc"]?.object ?? [:]).compactMapValues(\.int).filter { $0.value > 0 }
        return g
    }
}

extension SiteData {
    /// اللي تغيّر بين [a] و[b] (نفس العمل قبل وبعد) ينكتب في مكانه.
    public mutating func apply(_ a: WorkGroup, _ b: WorkGroup, now: Int64) -> Set<String> {
        guard let s = a.site else { return [] }
        var out = Set<String>()
        if b.isOldWatch { if !a.isOldWatch || a.wo != b.wo { out.formUnion(setOld(s.page, b.wo, now: now)) } }
        else if a.seen != b.seen || (b.seen && a.wd != b.wd) { out.formUnion(setWatched(s.page, b.seen, at: b.seen ? now : 0, now: now)) }
        if a.rx != b.rx { out.formUnion(rate(s.page, b.rx, now: now)) }
        if a.q != b.q {
            let h = SiteHit(siteId: s.siteId, title: a.t, page: s.page, thumb: a.p, durSec: s.seconds)
            for p in s.pages where !b.q && saved[p]?.on == true && p != s.page { out.formUnion(setSaved(SiteHit(siteId: s.siteId, title: a.t, page: p, thumb: a.p, durSec: s.seconds), false, who: a.who.map(\.id), now: now)) }
            if b.q || saved[s.page]?.on == true { out.formUnion(setSaved(h, b.q, who: a.who.map(\.id), now: now)) }
        }
        var m = SiteMine()
        if b.fav { m.fav = true }
        if b.rec { m.rec = true }
        if !b.n.isEmpty { m.note = b.n }
        if !b.ls.isEmpty { m.lists = b.ls }
        if !b.rc.isEmpty { m.rc = b.rc }
        out.formUnion(setMine(s.page, m, now: now))
        return out
    }
}
