import Foundation

// متصفّح «المشاهدة»: قائمة وحدة (أعمال المكتبة، نتايج الإضافات، نتايج المواقع) مع شريط فلترة وترتيب.
// منطق صافي ومختبر (WatchBrowseTests). نفس قواعد التلفزيون tv/.../watch/Browse.kt — غيّر الاثنين.

/// التبويبات: «لك · كمّل · ممثلاتي · استديوهات · ثنائيات · من المواقع · للمشاهدة».
public enum BrowseTab: String, CaseIterable, Codable, Sendable, Identifiable {
    case forYou = "foryou", resume = "continue", performers, studios, duos, sites, watchlist
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .forYou: "لك"
        case .resume: "كمّل"
        case .performers: "ممثلاتي"
        case .studios: "استديوهات"
        case .duos: "ثنائيات"
        case .sites: "من المواقع"
        case .watchlist: "للمشاهدة"
        }
    }
    public static func of(_ id: String?) -> BrowseTab { id.flatMap(BrowseTab.init(rawValue:)) ?? .forYou }
}

/// من وين يشتغل العمل.
public enum BrowseSrc: String, Codable, Sendable, Hashable { case library, addon, rd, site }

/// فلتر المصدر: «الكل / ريل ديبريد / الإضافات / المواقع».
public enum BrowseSource: String, CaseIterable, Codable, Sendable {
    case all, rd, addons, sites
    public var title: String { switch self { case .all: "الكل"
        case .rd: "ريل ديبريد"
        case .addons: "الإضافات"
        case .sites: "المواقع" } }
}

/// المدة بالدقايق (الحد الأعلى مو داخل). المدة المجهولة تمر بس مع «أي مدة».
public enum BrowseDur: String, CaseIterable, Codable, Sendable {
    case any, short, mid, long, xl
    public var title: String {
        switch self { case .any: "أي مدة"
        case .short: "أقل من 20 د"
        case .mid: "20–40 د"
        case .long: "40–60 د"
        case .xl: "أكثر من ساعة" }
    }
    var range: (Int, Int) {
        switch self { case .any: (0, .max)
        case .short: (1, 20)
        case .mid: (20, 40)
        case .long: (40, 60)
        case .xl: (60, .max) }
    }
}

/// تاريخ النزول (أيام لورا من اليوم). الأعمال بلا تاريخ تمر بس مع «أي وقت».
public enum BrowseDate: String, CaseIterable, Codable, Sendable {
    case any, week, month, year, older
    public var title: String {
        switch self { case .any: "أي وقت"
        case .week: "آخر أسبوع"
        case .month: "آخر شهر"
        case .year: "آخر سنة"
        case .older: "أقدم من سنة" }
    }
}

public enum BrowseSort: String, CaseIterable, Codable, Sendable {
    case newest, rating, length, match
    public var title: String { switch self { case .newest: "الأحدث"
        case .rating: "التقييم"
        case .length: "المدة"
        case .match: "الأقرب" } }
}

/// كرت واحد. [id]: ‎"w:<مفتاح العمل>"‎ لأعمال المكتبة (وعنصر الإضافة المربوط بنفس المفتاح)، وإلا مفتاح العنصر أو ‎"site:<الصفحة>"‎.
public struct BrowseEntry: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var date = ""
    public var durSec = 0
    /// أفضل دقة معروفة (2160/1080/720)، 0 = مجهولة.
    public var quality = 0
    public var performerIds: [String] = []
    public var studio = ""
    public var tags: [String] = []
    /// 0–5 (تقييمي للعمل).
    public var rating = 0.0
    public var seen = false
    /// جاهز على ريل ديبريد (رابط مكاش معروف).
    public var cached = false
    public var queued = false
    public var sources: Set<BrowseSrc> = []
    /// 0–1: الترتيب داخل التبويب (ترتيب «لك»، تطابق المواقع، حداثة «كمّل»).
    public var match = 0.0
    public var poster = ""
    public var workKey: String?
    public var itemKey: String?
    public var page: String?
    public var progress = 0.0
    /// نتيجة موقع: اسم الموقع، والنتيجة نفسها بنسخها.
    public var siteName = ""
    public var siteHit: SiteHit?
    /// عمل المكتبة اللي هي، هل تأكدنا إنها لها، وهل هي العمل كامل.
    public var link: String?
    public var sure = true
    public var full = true
    /// وش موضوعه (معرّفات [SiteTags])، ووش صار لفيديو محفوظ («انحذف من الموقع»…): يبقى على البطاقة.
    public var siteTags: [String] = []
    public var note = ""
    /// «ليش طلع لك».
    public var why = ""
    public init(id: String, title: String) { self.id = id; self.title = title }
}

/// شريط الفلترة — ينحفظ في العروض المحفوظة: أضف حقول بقيم افتراضية ولا تغيّر الأسماء.
public struct BrowseFilter: Codable, Hashable, Sendable {
    public var source: BrowseSource = .all
    /// أقل دقة: 0 = أي، 720، 1080، 2160.
    public var quality = 0
    public var dur: BrowseDur = .any
    public var date: BrowseDate = .any
    public var performers: [String] = []
    /// true: لازم كل الممثلات المختارات في العمل (الثنائيات)، false: أي وحدة.
    public var allPerformers = false
    public var studio = ""
    public var tags: [String] = []
    public var unseen = false
    public var cached = false
    public var sort: BrowseSort = .newest
    /// «من المواقع»: وسوم لازم تكون كلها فيه، ووسوم ما تكون فيه.
    public var siteTags: [String] = []
    public var noTags: [String] = []
    public init() {}
    public init(sort: BrowseSort) { self.sort = sort }

    /// كم فلتر مفعّل (يطلع على زر «فلترة»). الترتيب ما ينحسب.
    public var activeCount: Int {
        [source != .all, quality > 0, dur != .any, date != .any, !performers.isEmpty, !studio.trimmingCharacters(in: .whitespaces).isEmpty,
         !tags.isEmpty, unseen, cached, !siteTags.isEmpty || !noTags.isEmpty].filter { $0 }.count
    }

    private enum K: String, CodingKey { case source, quality, dur, date, performers, allPerformers, studio, tags, unseen, cached, sort, siteTags, noTags }
    /// قراءة متسامحة: الحقل الناقص أو القيمة الغريبة تاخذ الافتراضي (عروض قديمة تبقى تفتح).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        source = (try? c.decodeIfPresent(BrowseSource.self, forKey: .source)) ?? .all
        quality = (try? c.decodeIfPresent(Int.self, forKey: .quality)) ?? 0
        dur = (try? c.decodeIfPresent(BrowseDur.self, forKey: .dur)) ?? .any
        date = (try? c.decodeIfPresent(BrowseDate.self, forKey: .date)) ?? .any
        performers = (try? c.decodeIfPresent([String].self, forKey: .performers)) ?? []
        allPerformers = (try? c.decodeIfPresent(Bool.self, forKey: .allPerformers)) ?? false
        studio = (try? c.decodeIfPresent(String.self, forKey: .studio)) ?? ""
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        unseen = (try? c.decodeIfPresent(Bool.self, forKey: .unseen)) ?? false
        cached = (try? c.decodeIfPresent(Bool.self, forKey: .cached)) ?? false
        sort = (try? c.decodeIfPresent(BrowseSort.self, forKey: .sort)) ?? .newest
        siteTags = (try? c.decodeIfPresent([String].self, forKey: .siteTags)) ?? []
        noTags = (try? c.decodeIfPresent([String].self, forKey: .noTags)) ?? []
    }
}

/// عرض محفوظ: تبويب + فلاتر باسم (أزرار فوق المتصفح).
public struct WatchSavedView: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var tab: String
    public var filter: BrowseFilter
    public var id: String { name }
    public init(name: String, tab: BrowseTab, filter: BrowseFilter) { self.name = name; self.tab = tab.rawValue; self.filter = filter }
}

public struct BrowseFacet: Hashable, Sendable { public let value: String; public let count: Int }

public enum WatchBrowse {
    /// أكثر عدد كروت في التبويب.
    public static let cap = 400
    public static let maxViews = 12

    public static func defaultFilter(_ tab: BrowseTab) -> BrowseFilter {
        switch tab {
        case .forYou, .resume, .sites: return BrowseFilter(sort: .match)
        default: return BrowseFilter()
        }
    }

    public static func qualityLabel(_ q: Int) -> String { q >= 2160 ? "4K" : q > 0 ? "\(q)p" : "أي جودة" }

    /// اسم مقترح للعرض: التبويب وش مفعّل، مثل «ممثلاتي · 4K · ما شفته».
    /// زر الوسوم: «شقراء · تدليك · بدون جماعي»، ثلاثة وبعدها العدد.
    public static func tagLine(_ f: BrowseFilter) -> String {
        let l = f.siteTags.map { SiteTags.title($0) } + f.noTags.map { "بدون " + SiteTags.title($0) }
        return l.prefix(3).joined(separator: " · ") + (l.count > 3 ? " +\(l.count - 3)" : "")
    }

    public static func autoName(_ tab: BrowseTab, _ f: BrowseFilter) -> String {
        var p = [tab.title]
        if f.source != .all { p.append(f.source.title) }
        if f.quality > 0 { p.append(qualityLabel(f.quality)) }
        if f.dur != .any { p.append(f.dur.title) }
        if f.date != .any { p.append(f.date.title) }
        if !f.performers.isEmpty { p.append("\(f.performers.count) ممثلات") }
        let st = f.studio.trimmingCharacters(in: .whitespaces)
        if !st.isEmpty { p.append(st) }
        if !f.tags.isEmpty { p.append(f.tags.prefix(2).joined(separator: "، ")) }
        if !f.siteTags.isEmpty { p.append(f.siteTags.prefix(2).map { SiteTags.title($0) }.joined(separator: "، ")) }
        if !f.noTags.isEmpty { p.append("بدون " + f.noTags.prefix(2).map { SiteTags.title($0) }.joined(separator: "، ")) }
        if f.unseen { p.append("ما شفته") }
        if f.cached { p.append("جاهز") }
        return String(p.joined(separator: " · ").prefix(60))
    }

    /// يضيف أو يستبدل (نفس الاسم بدون حساسية للحروف)؛ الأحدث أول، 12 بالكثير.
    public static func save(_ list: [WatchSavedView], _ v: WatchSavedView) -> [WatchSavedView] {
        let name = v.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return list }
        var nv = v; nv.name = name
        return Array(([nv] + list.filter { $0.name.trimmingCharacters(in: .whitespaces).lowercased() != name.lowercased() }).prefix(maxViews))
    }

    public static func encode(_ v: [WatchSavedView]) -> Data { (try? JSONEncoder().encode(v)) ?? Data() }
    public static func decode(_ d: Data?) -> [WatchSavedView] { d.flatMap { try? JSONDecoder().decode([WatchSavedView].self, from: $0) } ?? [] }

    /// يدمج الكروت اللي لها نفس المعرّف (عمل المكتبة وعنصر الإضافة حقه). بترتيب أول ظهور.
    public static func merge(_ lists: [[BrowseEntry]]) -> [BrowseEntry] {
        var order: [String] = []
        var by: [String: BrowseEntry] = [:]
        for l in lists { for e in l {
            if let a = by[e.id] { by[e.id] = combine(a, e) } else { by[e.id] = e; order.append(e.id) }
        } }
        return order.compactMap { by[$0] }
    }

    static func combine(_ a: BrowseEntry, _ b: BrowseEntry) -> BrowseEntry {
        var x = a
        if x.title.isEmpty { x.title = b.title }
        if x.date.isEmpty { x.date = b.date }
        x.durSec = max(a.durSec, b.durSec)
        x.quality = max(a.quality, b.quality)
        for p in b.performerIds where !x.performerIds.contains(p) { x.performerIds.append(p) }
        if x.studio.isEmpty { x.studio = b.studio }
        for t in b.tags where !x.tags.contains(t) { x.tags.append(t) }
        x.rating = max(a.rating, b.rating)
        x.seen = a.seen || b.seen
        x.cached = a.cached || b.cached
        x.queued = a.queued || b.queued
        x.sources = a.sources.union(b.sources)
        x.match = max(a.match, b.match)
        if x.poster.isEmpty { x.poster = b.poster }
        x.workKey = a.workKey ?? b.workKey
        x.itemKey = a.itemKey ?? b.itemKey
        x.page = a.page ?? b.page
        x.progress = max(a.progress, b.progress)
        if x.siteName.isEmpty { x.siteName = b.siteName }
        x.siteHit = a.siteHit ?? b.siteHit
        x.link = a.link ?? b.link
        x.siteTags = SiteTags.union(a.siteTags, b.siteTags)
        if x.note.isEmpty { x.note = b.note }
        if x.why.isEmpty { x.why = b.why }
        return x
    }

    /// بطاقة وحدة للعمل: نسخة الموقع الكاملة تنضاف على بطاقة عمل المكتبة (تشتغل منها لو ما فيه رابط)، والباقي بعدها.
    public static func onto(works: [BrowseEntry], sites: [BrowseEntry]) -> [[BrowseEntry]] {
        let have = Set(works.compactMap(\.workKey))
        var best: [String: BrowseEntry] = [:]
        for s in sites where s.full && s.sure { if let k = s.link, have.contains(k), s.match > (best[k]?.match ?? -1) { best[k] = s } }
        return [works.map { w in
            guard let k = w.workKey, let c = best[k] else { return w }
            var x = w
            x.page = c.page; x.siteName = c.siteName; x.siteHit = c.siteHit
            x.quality = max(w.quality, c.quality)
            x.sources.insert(.site)
            if x.durSec <= 0 { x.durSec = c.durSec }
            return x
        }, sites.filter { s in s.sure && !(s.full && s.link.map(have.contains) == true) }]
    }

    /// [new] وبطاقات [old] في أماكنها، والجديد بعدها: وهو يتصفّح ما يتحرك شي من تحت يده.
    /// فيديو صار تحت نسخة موقع ثاني يبقى بمعرّف بطاقته. [all]: كل اللي ينعرض قبل النوع والفلاتر: بطاقة ما عادت تطابقها تبقى مكانها
    /// ببياناتها الجديدة. اللي راح من كل مكان (أخفاه، أو طلع مو لها) ياخذ مكانه أول واحد جديد؛ ما فيه جديد = تتقارب.
    public static func keepPlaces(_ old: [BrowseEntry], _ new: [BrowseEntry], all: [BrowseEntry] = [], hidden: Set<String> = []) -> [BrowseEntry] {
        let at = places(new)
        lazy var rest = places(all)
        var used = Set<Int>(), ids = Set<String>(), slots: [BrowseEntry?] = []
        slots.reserveCapacity(new.count)
        for o in old where ids.insert(o.id).inserted {
            if let i = at[o.id] {
                if used.insert(i).inserted { var e = new[i]; e.id = o.id; slots.append(e); continue }
                // بطاقتين شافهم صاروا نفس الفيديو: كل وحدة مكانها لين يرتّب من جديد
                if !hidden.contains(o.page ?? "") { slots.append(o); continue }
            } else if !all.isEmpty, let i = rest[o.id] { var e = all[i]; e.id = o.id; slots.append(e); continue }
            ids.remove(o.id); slots.append(nil)
        }
        var late = new.indices.filter { !used.contains($0) && !ids.contains(new[$0].id) }.map { new[$0] }.makeIterator()
        var out: [BrowseEntry] = []
        out.reserveCapacity(new.count)
        for s in slots { if let e = s ?? late.next() { out.append(e) } }
        while let e = late.next() { out.append(e) }
        return out.uniq(\.id)
    }
    /// معرّف كل بطاقة ونسخها في المواقع الثانية ← مكانها في القائمة.
    private static func places(_ l: [BrowseEntry]) -> [String: Int] {
        var at: [String: Int] = [:]
        for (i, e) in l.enumerated() { for o in e.siteHit?.others ?? [] where at["site:" + o.page] == nil { at["site:" + o.page] = i } }
        for (i, e) in l.enumerated() { at[e.id] = i }
        return at
    }

    /// أنواع نتايج «من المواقع».
    public enum SiteKindFilter: String, CaseIterable, Sendable {
        case full, clips, all, maybe, saved
        public var title: String {
            switch self { case .full: "كاملة"
            case .clips: "مقاطع"
            case .all: "الكل"
            case .maybe: "غير مؤكدة"
            case .saved: "المحفوظة" }
        }
    }
    /// كل نوع وش يعرض ([.saved] من المخزن). [site]: موقع واحد باسمه، [hd]: 720 وفوق أو مجهولة.
    public static func siteKinds(_ l: [BrowseEntry], hd: Bool, site: String) -> [SiteKindFilter: [BrowseEntry]] {
        let good = l.filter { e in
            (site.isEmpty || e.siteName == site || e.siteHit?.others.contains { $0.siteName == site } == true) && (!hd || e.quality == 0 || e.quality >= 720)
        }
        return [.full: good.filter { $0.sure && $0.full }, .clips: good.filter { $0.sure && !$0.full && $0.durSec > 0 },
                .all: good.filter(\.sure), .maybe: good.filter { !$0.sure }]
    }
    /// المواقع اللي في القائمة وكم نتيجة لكل واحد (نسخها محسوبة).
    public static func siteCounts(_ l: [BrowseEntry]) -> [BrowseFacet] {
        var n: [String: Int] = [:]
        for e in l { for s in Set([e.siteName] + (e.siteHit?.others.map(\.siteName) ?? [])) where !s.isEmpty { n[s, default: 0] += 1 } }
        return n.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { BrowseFacet(value: $0.key, count: $0.value) }
    }

    static func day(_ d: Date, minus: Int) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let x = c.date(byAdding: .day, value: -minus, to: d) ?? d
        let k = c.dateComponents([.year, .month, .day], from: x)
        return String(format: "%04d-%02d-%02d", k.year ?? 0, k.month ?? 0, k.day ?? 0)
    }

    /// يفلتر ويرتب ويقص. [today] يحدد نطاقات التاريخ. ثابت: المتساوي يبقى بترتيبه.
    public static func apply(_ entries: [BrowseEntry], _ f: BrowseFilter, today: Date = Date(), cap: Int = cap) -> [BrowseEntry] {
        let t = day(today, minus: 0), week = day(today, minus: 7), month = day(today, minus: 30), year = day(today, minus: 365)
        let perf = Set(f.performers)
        let studio = normTitle(f.studio)
        let tags = Set(f.tags.map(normTitle))
        let (dmin, dmax) = f.dur.range
        let kept = entries.filter { e in
            let srcOK: Bool
            switch f.source {
            case .all: srcOK = true
            case .rd: srcOK = e.cached || e.sources.contains(.rd)
            case .addons: srcOK = e.sources.contains(.addon) || e.sources.contains(.rd)
            case .sites: srcOK = e.sources.contains(.site)
            }
            guard srcOK, f.quality <= 0 || e.quality >= f.quality else { return false }
            if f.dur != .any { let m = e.durSec / 60; guard e.durSec > 0, m >= dmin, m < dmax else { return false } }
            let d = String(e.date.prefix(10))
            switch f.date {
            case .any: break
            case .week: guard d.count == 10, d >= week, d <= t else { return false }
            case .month: guard d.count == 10, d >= month, d <= t else { return false }
            case .year: guard d.count == 10, d >= year, d <= t else { return false }
            case .older: guard d.count == 10, d < year else { return false }
            }
            if !perf.isEmpty {
                let ok = f.allPerformers ? perf.isSubset(of: Set(e.performerIds)) : e.performerIds.contains { perf.contains($0) }
                guard ok else { return false }
            }
            if !studio.isEmpty, normTitle(e.studio) != studio { return false }
            if !tags.isEmpty, !e.tags.contains(where: { tags.contains(normTitle($0)) }) { return false }
            if !SiteTags.fits(e.siteTags, want: f.siteTags, without: f.noTags) { return false }
            if f.unseen, e.seen { return false }
            if f.cached, !e.cached { return false }
            return true
        }
        return Array(sort(kept, f.sort).prefix(cap))
    }

    /// ترتيب ثابت (المتساوي يبقى بمكانه).
    public static func sort(_ l: [BrowseEntry], _ s: BrowseSort) -> [BrowseEntry] {
        func less(_ a: BrowseEntry, _ b: BrowseEntry) -> Bool? {
            switch s {
            case .newest: return nil
            case .rating: return a.rating == b.rating ? nil : a.rating > b.rating
            case .length: return a.durSec == b.durSec ? nil : a.durSec > b.durSec
            case .match: return a.match == b.match ? nil : a.match > b.match
            }
        }
        return l.enumerated().sorted { x, y in
            if let r = less(x.element, y.element) { return r }
            if x.element.date != y.element.date { return x.element.date > y.element.date }
            return x.offset < y.offset
        }.map(\.element)
    }

    public static func studios(_ entries: [BrowseEntry], max: Int = 40) -> [BrowseFacet] { facet(entries.map(\.studio), max) }
    public static func tags(_ entries: [BrowseEntry], max: Int = 40) -> [BrowseFacet] { facet(entries.flatMap(\.tags), max) }

    static func facet(_ values: [String], _ max: Int) -> [BrowseFacet] {
        var order: [String] = [], count: [String: Int] = [:], label: [String: String] = [:]
        for v in values {
            let k = normTitle(v)
            guard !k.isEmpty else { continue }
            if count[k] == nil { order.append(k); label[k] = v.trimmingCharacters(in: .whitespaces) }
            count[k, default: 0] += 1
        }
        let idx = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return order.sorted { (count[$0]!, -idx[$0]!) > (count[$1]!, -idx[$1]!) }.prefix(max).map { BrowseFacet(value: label[$0]!, count: count[$0]!) }
    }

    public struct Duo: Hashable, Sendable { public let a: String; public let b: String; public let count: Int }

    /// ثنائيات تتشارك ≥ [min] كروت، الأكثر أول (a < b).
    public static func duos(_ entries: [BrowseEntry], allowed: Set<String>, min: Int = 2, max: Int = 30) -> [Duo] {
        var n: [String: Int] = [:]
        for e in entries {
            var seen = Set<String>()
            let ids = Array(e.performerIds.filter { allowed.contains($0) && seen.insert($0).inserted }.sorted().prefix(6))
            guard ids.count >= 2 else { continue }
            for i in 0..<ids.count { for j in (i + 1)..<ids.count { n[ids[i] + "|" + ids[j], default: 0] += 1 } }
        }
        return n.filter { $0.value >= min }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(max).map { kv in
            let p = kv.key.split(separator: "|", maxSplits: 1).map(String.init)
            return Duo(a: p[0], b: p.count > 1 ? p[1] : "", count: kv.value)
        }
    }

    public enum Pick: Equatable { case addon, site, choose }

    /// التشغيل بضغطة: رابط شغّال (ريل ديبريد / إضافة) أول، وإلا أفضل نتيجة مواقع لو التطابق قوي، وإلا نعرض الخيارات.
    public static func pick(hasPlayableStream: Bool, bestSiteScore: Double?, strong: Double = 0.6) -> Pick {
        if hasPlayableStream { return .addon }
        if let s = bestSiteScore, s >= strong { return .site }
        return .choose
    }
}
