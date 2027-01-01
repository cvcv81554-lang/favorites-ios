import SwiftUI
import FavCore

// متصفّح «المشاهدة» على الآيفون: تبويبات + شبكة + فلترة/ترتيب + عروض محفوظة + تشغيل بضغطة (أفضل مصدر).
// المنطق الصافي في FavCore/WatchBrowse.swift (ونفسه على التلفزيون tv/.../watch/Browse.kt).

// MARK: بناء الكروت (في الخلفية)

/// كل اللي يحتاجه بناء الكروت — قيم بسيطة تنقل للخلفية.
struct BrowseInputs: Sendable {
    var works: [FavCore.WorkGroup] = []
    var feed: [WatchItem] = []
    var queue: [WatchItem] = []
    var resume: [WatchItem] = []
    var progress: [String: Double] = [:]
    var doneItems: Set<String> = []
    var doneWorks: Set<String> = []
    var quality: [String: Int] = [:]
    var cached: Set<String> = []
    var minors: Set<String> = []
    var favs: [String] = []
    var forYou: [String] = []
    var ignored = Ignored()
    var sites: [String: [SiteHit]] = [:]
    /// للمواقع: المكتبة كلها (العمر والأسماء)، علاماته، إحصائيات المواقع، والمفعّلة منها.
    var performers: [Performer] = []
    /// في المكتبة بدون عمر مؤكد: فيديو يسميهن ما ينعرض.
    var unverified: [Performer] = []
    var marks = SiteMarks()
    var marksRev = 0
    /// ميله من المقاطع (``OneTaste``).
    var clips: [String: Double] = [:]
    var stats: [String: SiteStats] = [:]
    var sitesOn: Set<String> = []
    /// وش صار لصفحات محفوظة ([SiteRescue]).
    var notes: [String: String] = [:]
}

/// اللي ينبني مرة لكل تغيير في المكتبة أو العلامات: مطابقة الأسماء وذوقه.
final class SiteContext: @unchecked Sendable {
    let all: PerformerMatcher
    /// الأسماء الأساسية بس: الاسم الثاني يمكن يكون لغيرها.
    let primary: PerformerMatcher
    let taste: SiteTaste
    private init(_ i: BrowseInputs) {
        all = PerformerMatcher(i.performers, strictAliases: true)
        primary = PerformerMatcher(i.performers.map { Performer(["id": .string($0.id), "name": .string($0.name)]) }, strictAliases: true)
        taste = SiteTaste(performers: i.performers, works: i.works, marks: i.marks, clips: i.clips)
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: (key: Int, ctx: SiteContext)?
    static func of(_ i: BrowseInputs) -> SiteContext {
        var h = Hasher()
        for p in i.performers { h.combine(p.id); h.combine(p.name); h.combine(p.aliases); h.combine(p.rating); h.combine(p.fav) }
        h.combine(i.works.count); h.combine(i.marksRev)
        let k = h.finalize()
        if let l = lock.withLock({ last }), l.key == k { return l.ctx }
        let c = SiteContext(i)
        lock.withLock { last = (k, c) }
        return c
    }
}

/// رف فوق الشبكة.
struct BrowseShelf: Identifiable, Sendable {
    let id: String
    let title: String
    let sub: String
    let entries: [BrowseEntry]
}

enum BrowseBuild {
    static func seconds(_ du: Int) -> Int { workSeconds(du) }

    static func entries(_ tab: BrowseTab, _ i: BrowseInputs, picked: [String]) -> [BrowseEntry] { BrowseMaker(i).entries(tab, picked: picked) }
}

/// يبني الكروت من المكتبة والإضافات والمواقع (في الخلفية).
struct BrowseMaker {
    let i: BrowseInputs
    private let works: [FavCore.WorkGroup]
    private let worksByKey: [String: FavCore.WorkGroup]
    private let linked: [String: WatchItem]
    private let queueKeys: Set<String>
    private let today = todayStr()
    private let ctx: SiteContext?
    private let strangers: SiteStranger?

    init(_ i: BrowseInputs) {
        self.i = i
        let ok = i.works.filter { g in !g.who.contains { $0.isMinor || i.minors.contains($0.id) } }
        works = ok
        worksByKey = Dictionary(ok.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var l: [String: WatchItem] = [:]
        for x in i.feed + i.queue + i.resume { if let wk = x.workKey, l[wk] == nil { l[wk] = x } }
        linked = l
        queueKeys = Set(i.queue.map(\.key))
        ctx = i.performers.isEmpty ? nil : SiteContext.of(i)
        // ينبني بس لو فيه فيديو محفوظ أو من قناة بدون أحد من المكتبة.
        strangers = i.marks.saved.contains(where: \.who.isEmpty) || !i.marks.follows.isEmpty ? SiteStranger(i.performers + i.unverified) : nil
    }

    private func seconds(_ du: Int) -> Int { workSeconds(du) }
    private func released(_ g: FavCore.WorkGroup) -> Bool { !g.upc && (g.d.isEmpty || g.d <= today) }
    private func okItem(_ x: WatchItem) -> Bool { !x.performerIds.contains(where: i.minors.contains) }

    func item(_ x: WatchItem, _ match: Double = 0) -> BrowseEntry {
        var e = BrowseEntry(id: x.workKey.map { "w:" + $0 } ?? x.key, title: x.title)
        let g = x.workKey.flatMap { worksByKey[$0] }
        e.date = x.date.isEmpty ? (g?.date ?? "") : x.date
        e.durSec = seconds(g?.du ?? 0)
        e.quality = i.quality[x.key] ?? x.workKey.flatMap { i.quality[$0] } ?? 0
        e.performerIds = x.performerIds
        e.studio = x.studio.isEmpty ? (g?.s ?? "") : x.studio
        e.tags = g?.tg ?? []
        e.rating = Double(g?.r ?? 0)
        e.seen = i.doneItems.contains(x.key) || g?.seen == true
        e.cached = i.cached.contains(x.key)
        e.queued = queueKeys.contains(x.key) || g?.q == true
        e.sources = e.cached ? [.addon, .rd] : [.addon]
        e.match = match
        e.poster = x.poster.isEmpty ? (g?.p ?? "") : x.poster
        e.workKey = x.workKey; e.itemKey = x.key
        e.progress = i.progress[x.key] ?? 0
        if x.key.hasPrefix("site:") { e.note = i.notes[String(x.key.dropFirst(5))] ?? "" }
        return e
    }

    func work(_ g: FavCore.WorkGroup, _ match: Double = 0) -> BrowseEntry {
        var e = BrowseEntry(id: "w:" + g.key, title: g.t)
        e.date = g.date; e.durSec = seconds(g.du); e.performerIds = g.who.map(\.id); e.studio = g.s; e.tags = g.tg
        e.rating = g.stars; e.seen = g.seen || i.doneWorks.contains(g.key); e.queued = g.q
        e.sources = [.library]; e.match = match; e.poster = g.p; e.workKey = g.key
        e.quality = i.quality[g.key] ?? 0
        if let x = linked[g.key] { return WatchBrowse.merge([[e, item(x, match)]]).first ?? e }
        return e
    }

    /// نتيجة موقع لقيناها لـ[pid]: تنشال لو فيها ممثلة مو مؤكد عمرها أو أخفاها. عمل كامل من مكتبته ياخذ عنوانه وغلافه وتاريخه وتقييمه.
    func site(_ h: SiteHit, _ pid: String?) -> BrowseEntry? {
        guard let ctx, pid.map(i.minors.contains) != true, !i.marks.hidden.contains(h.page), !i.marks.notHer.contains((pid ?? "") + "|" + h.page),
              !ctx.all.matchSite(h.title, h.names + h.weak).contains(where: i.minors.contains) else { return nil }
        let w = h.work.flatMap { worksByKey[$0] }
        let whole = HitRules.full(h.durSec, seconds(w?.du ?? 0)) && (w != nil || !HitRules.mix(h.title))
        let g = whole ? w : nil
        var who: [String] = pid.map { [$0] } ?? []
        for id in (g?.who.map(\.id) ?? []) + ctx.primary.matchSite(h.title, h.names) where !who.contains(id) { who.append(id) }
        let like = ctx.taste.of(h, who: who, tags: g?.tg ?? [])
        var e = BrowseEntry(id: "site:" + h.page, title: g?.t ?? HitRules.display(h.title))
        e.date = g?.date ?? ""; e.durSec = h.durSec; e.performerIds = who; e.studio = g?.s ?? ""; e.tags = g?.tg ?? []
        e.rating = g?.stars ?? 0
        e.seen = i.marks.seen.contains(h.page) || (g.map { $0.seen || i.doneWorks.contains($0.key) } ?? false)
        e.queued = i.marks.savedPages.contains(h.page)
        e.sources = [.site]; e.quality = SiteChoice.quality(h)
        e.match = (Double(SiteChoice.grade(h, stats: i.stats)) + 12 + like.score * 12) / 200
        e.poster = g.flatMap { $0.p.isEmpty ? nil : $0.p } ?? h.thumb
        e.page = h.page; e.siteName = h.siteName; e.siteHit = h
        e.link = w?.key; e.sure = h.sure; e.full = whole
        e.siteTags = SiteTags.union(SiteTags.of(h), SiteTags.of("", tags: g?.tg ?? [])); e.note = i.notes[h.page] ?? ""
        if !like.why.isEmpty { e.why = "تحب «\(like.why)»" }
        return e
    }

    /// فيديو محفوظ أو لقاه البحث اليومي: تحت أول ممثلاته الباقيات في المكتبة.
    private func kept(_ k: KeptHit) -> BrowseEntry? { kept(k, work: nil) }
    private func kept(_ k: KeptHit, work: String?) -> BrowseEntry? {
        guard i.sitesOn.contains(k.site), var h = k.hit else { return nil }
        if let work, worksByKey[work] != nil { h.work = work }
        if let pid = k.who.first(where: { id in !i.minors.contains(id) && i.performers.contains { $0.id == id } }) { return site(h, pid) }
        // ما فيه أحد من المكتبة (من قناة يتابعها أو بحث حر): بقاعدة العمر حقتهم بس
        return k.who.isEmpty && strangers?.who(h) != nil ? site(h, nil) : nil
    }
    func saved() -> [BrowseEntry] { i.marks.saved.compactMap(kept) }

    /// «سهرة الليلة»، «نسيتها»، «ارجع لها»، «لقيت لك»، «جديد مفضلاتك في المواقع».
    func shelves(_ plan: [WatchShelfPlan], _ news: SiteNews) -> [BrowseShelf] {
        var out = plan.map { p in
            BrowseShelf(id: p.id, title: p.title, sub: p.sub, entries: p.works.compactMap { k in worksByKey[k].map { var e = work($0); e.why = p.why[k] ?? ""; return e } })
        }
        var found: [BrowseEntry] = []
        for (k, v) in news.found.sorted(by: { $0.value.at > $1.value.at }) where found.count < 30 {
            guard let g = worksByKey[k], !g.seen, !i.doneWorks.contains(k), i.sitesOn.contains(v.site), !i.marks.hidden.contains(v.page), let h = v.hit else { continue }
            var e = work(g)
            if e.cached { continue }
            e.page = h.page; e.siteName = h.siteName; e.siteHit = h
            e.sources.insert(.site); e.quality = max(e.quality, SiteChoice.quality(h))
            found.append(e)
        }
        if !found.isEmpty { out.append(BrowseShelf(id: "found", title: "لقيت لك", sub: "أعمال من مكتبتك ما كان لها رابط، لقيتها كاملة في المواقع", entries: found)) }
        let mine = news.items.filter { $0.from == nil }, titles = Dictionary(i.marks.follows.map { ($0.key, $0.title) }, uniquingKeysWith: { a, _ in a })
        // الجديد: عمل أصدره الاستديو من قريب ووصل المواقع. واللي انرفع اليوم وهو قديم له صف لحاله
        let new = mine.filter(\.isNew).compactMap { n -> BrowseEntry? in
            guard var e = kept(n.hit, work: n.work), !e.seen else { return nil }
            e.why = "صدر " + workDateLabel(n.orig ?? "")
            return e
        }
        if !new.isEmpty { out.append(BrowseShelf(id: "sitenews", title: "نزل جديد في المواقع", sub: "أعمال أصدرها الاستديو من قريب ووصلت المواقع", entries: Array(new.prefix(30)))) }
        let old = mine.filter { !$0.isNew }.prefix(40).compactMap { n -> BrowseEntry? in
            guard var e = kept(n.hit, work: n.work), !e.seen else { return nil }
            e.why = n.orig.map { "صدر " + workDateLabel($0) } ?? ""
            return e
        }
        if !old.isEmpty { out.append(BrowseShelf(id: "siteold", title: "لمفضلاتك من المواقع", sub: "انرفعت من قريب، وأغلبها أعمال قديمة", entries: Array(old.prefix(30)))) }
        let chan = news.items.compactMap { n -> BrowseEntry? in
            guard let t = n.from.flatMap({ titles[$0] }), var e = kept(n.hit), !e.seen else { return nil }
            e.why = t
            return e
        }
        if !chan.isEmpty { out.append(BrowseShelf(id: "sitechannels", title: "جديد القنوات اللي تتابعها", sub: "تتابع \(titles.count)، تديرها من «القنوات»", entries: Array(chan.prefix(30)))) }
        return out.compactMap { s in
            let l = s.entries.filter { !i.ignored.hides($0) }
            return l.isEmpty ? nil : BrowseShelf(id: s.id, title: s.title, sub: s.sub, entries: l)
        }
    }

    /// قربه من ذوقه 0…1 (نفس ذوق المواقع: ممثلاته، استديوه، وسومه).
    func like(_ e: BrowseEntry) -> Double {
        guard let ctx else { return 0.5 }
        let h = SiteHit(siteId: e.siteHit?.siteId ?? "", title: e.siteHit?.title ?? e.studio, page: e.page ?? "", durSec: e.durSec)
        return (ctx.taste.of(h, who: e.performerIds, tags: e.tags).score + 1) / 2
    }

    private func ranked(_ l: [BrowseEntry]) -> [BrowseEntry] {
        l.enumerated().map { n, e in var x = e; x.match = max(e.match, 1 - Double(n) / Double(max(1, l.count))); return x }
    }

    func entries(_ tab: BrowseTab, picked: [String]) -> [BrowseEntry] {
        let okItems = i.feed.filter(okItem)
        switch tab {
        case .forYou:
            let byKey = Dictionary(okItems.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            let picks = i.forYou.compactMap { byKey[$0] }.map { item($0) }
            let favSet = Set(i.favs)
            let newForFavs = works.filter { g in !g.seen && released(g) && g.who.contains { favSet.contains($0.id) } && (daysAgo(g.date) ?? 999) <= 60 }
                .sorted { $0.date > $1.date }.prefix(60).map { work($0) }
            let fresh = okItems.filter { !i.doneItems.contains($0.key) }.prefix(80).map { item($0) }
            return WatchBrowse.merge([ranked(picks + newForFavs), fresh.map { var x = $0; x.match *= 0.5; return x }]).filter { !i.ignored.hides($0) }
        case .resume:
            return ranked(i.resume.filter { !$0.performerIds.contains(where: i.minors.contains) }.map { item($0) })
        case .performers:
            let ids = Set(picked.isEmpty ? i.favs : picked)
            return WatchBrowse.merge(WatchBrowse.onto(works: WatchBrowse.merge([
                works.filter { g in released(g) && g.who.contains { ids.contains($0.id) } }.map { work($0) },
                okItems.filter { $0.performerIds.contains(where: ids.contains) }.map { item($0) },
            ]), sites: picked.flatMap { pid in (i.sites[pid] ?? []).compactMap { site($0, pid) } }))
        case .studios:
            return WatchBrowse.merge([works.filter { released($0) && !$0.s.isEmpty }.map { work($0) },
                                      okItems.filter { !$0.studio.isEmpty }.map { item($0) }])
        case .duos:
            return WatchBrowse.merge([works.filter { released($0) && Set($0.who.map(\.id)).count >= 2 }.map { work($0) },
                                      okItems.filter { $0.performerIds.count >= 2 }.map { item($0) }])
        case .sites:
            let ids = Array((picked.isEmpty ? i.favs : picked).prefix(6))
            return WatchBrowse.merge(ids.map { pid in (i.sites[pid] ?? []).compactMap { site($0, pid) } })
        case .watchlist:
            return WatchBrowse.merge([i.queue.filter { !$0.performerIds.contains(where: i.minors.contains) }.map { item($0) },
                                      works.filter { $0.q && !$0.seen }.map { work($0) },
                                      saved().filter { !$0.seen }])
        }
    }
}

// MARK: التشغيل بضغطة

/// أفضل مصدر: رابط شغّال من ريل ديبريد/الإضافات أول، وإلا أقرب نتيجة مواقع لو التطابق قوي، وإلا نتايج المواقع تختار منها.
/// «اسألني كل مرة» (مقفّل افتراضيًا) يرجّع السؤال.
@MainActor @Observable final class WatchSmartPlay {
    var busy: String?
    var ask: BrowseEntry?
    var pushItem: WatchItem?      // صفحة العمل وتشغيل تلقائي
    var pushLinks: WatchItem?     // صفحة العمل مع كل الروابط
    var pushSites: SiteQuery?
    var pushWork: String?
    /// صفحة ممثلة أو استديو من قائمة البطاقة.
    var pushRoute: Route?
    var sitePlay: SitePlayItem?
    /// «كل المصادر»: نسخ الفيديو في المواقع.
    var sources: BrowseEntry?
    /// «مثل هذا».
    var similar: BrowseEntry?
    /// القائمة اللي هو فيها: «التالي» منها.
    @ObservationIgnored var line: [BrowseEntry] = []

    /// يجهّز «التالي» والبدائل ويفتح المشغّل على هالنسخة.
    func open(_ e: BrowseEntry, _ hit: SiteHit? = nil) {
        guard let page = hit?.page ?? e.page else { return }
        PlayStore.shared.link(page, e.full ? e.workKey ?? e.link : nil)
        if let h = e.siteHit {
            SitePlayQueue.note([h])
            SitePlayQueue.setWho(h.page, e.performerIds)
            if let hit, hit.page != h.page { SitePlayQueue.select(h, hit) }
            let pid = e.performerIds.first
            let same = line.filter { $0.siteHit != nil && $0.performerIds.first == pid }
            for x in same { if let y = x.siteHit { SitePlayQueue.note([y]); SitePlayQueue.setWho(y.page, x.performerIds) } }
            SitePlayQueue.setLine(same.contains { $0.id == e.id } ? same.compactMap(\.siteHit) : [])
            if let hit, hit.page != h.page { SitePlayQueue.select(h, hit) }
        }
        sitePlay = SitePlayItem(page: page, title: e.title, thumb: e.poster.isEmpty ? (e.siteHit?.thumb ?? "") : e.poster)
    }

    static var askEveryTime: Bool { UserDefaults.standard.bool(forKey: "watch_ask_source") }

    func play(_ e: BrowseEntry, _ m: AppModel) {
        // عمل شُغّل من موقع (في «كمّل»): يرجع لمشغّل المواقع من نفس الصفحة
        if let k = e.itemKey, k.hasPrefix("site:") {
            sitePlay = SitePlayItem(page: String(k.dropFirst(5)), title: e.title, thumb: e.poster); return
        }
        if e.itemKey == nil && e.workKey == nil && e.page != nil { open(e); return }
        if Self.askEveryTime { ask = e; return }
        Task { await auto(e, m) }
    }

    func hide(_ e: BrowseEntry, _ m: AppModel) { guard let h = e.siteHit else { return }; SiteStore.shared.hide(h); m.flash("أخفيته") { SiteStore.shared.bringBack(h, pid: nil) } }
    func notHer(_ e: BrowseEntry, _ m: AppModel, _ pid: String) {
        guard let h = e.siteHit else { return }
        SiteStore.shared.notHer(h, pid: pid)
        m.flash("شلته من نتايجها، وأنتبه للي مثله") { SiteStore.shared.bringBack(h, pid: pid) }
    }

    func known(_ key: String) -> WatchItem? {
        WatchFeed.shared.items.first { $0.key == key } ?? WatchQueue.shared.items.first { $0.key == key }
            ?? WatchHistory.shared.entry(key)?.item ?? WatchScan.shared.fresh.first { $0.key == key }
            ?? WatchAvail.shared.map.values.first { $0.item.key == key }?.item
    }

    func work(_ key: String?, _ m: AppModel) -> FavCore.WorkGroup? {
        WatchIndex.shared.work(key) ?? key.flatMap { k in m.works.first { $0.key == k } }
    }

    /// عنصر الإضافة: المعروف، أو بحث باسم العمل في كل الإضافات.
    func item(_ e: BrowseEntry, _ m: AppModel) async -> WatchItem? {
        if let k = e.itemKey, let it = known(k) { return it }
        guard let wk = e.workKey else { return nil }
        if let a = WatchAvail.shared.map[wk]?.item { return a }
        let store = AddonStore.shared
        guard !store.enabled.isEmpty, let g = work(wk, m) else { return nil }
        await WatchIndex.shared.refresh(m)
        let qs = watchWorkQueries(title: g.t, studio: g.s, names: g.who.filter { !$0.isMinor }.map(\.name))
        let found = await WatchFeed.shared.searchAll(qs, store)
        let built = await WatchIndex.shared.build(found + WatchFeed.shared.metas, all: false, target: g)
        WatchAvail.shared.note(built)
        return built.first { $0.workKey == wk }
    }

    /// بحث المواقع — nil لو وحدة من الممثلات مو مؤكد إنها فوق 18 (ما ندوّر أبدًا).
    func siteQuery(_ e: BrowseEntry, _ m: AppModel) -> SiteQuery? {
        let ps = e.performerIds.compactMap { m.performer($0) }
        guard !ps.isEmpty, ps.count == e.performerIds.count, ps.allSatisfy({ !$0.isMinor }) else { return nil }
        let g = work(e.workKey, m)
        return SiteQuery(title: e.title.isEmpty ? (g?.t ?? "") : e.title, performers: ps.map(\.name),
                         studio: e.studio.isEmpty ? (g?.s ?? "") : e.studio, durSec: e.durSec > 0 ? e.durSec : SitesQuery.seconds(g?.du ?? 0), source: g?.u ?? "")
    }

    func auto(_ e: BrowseEntry, _ m: AppModel) async {
        guard busy == nil else { return }
        if e.itemKey == nil && e.workKey == nil && e.page != nil { open(e); return }
        busy = e.id
        defer { busy = nil }
        let it = await item(e, m)
        if let it {
            let s = await WatchFeed.shared.streams(it, AddonStore.shared)
            if s.contains(where: { canPlay($0) }) { pushItem = it; return }
        }
        if e.page != nil { open(e); return }
        guard let q = siteQuery(e, m) else { openPage(e, it); return }
        let hits = await SitesQuery.search(q)
        switch WatchBrowse.pick(hasPlayableStream: false, bestSiteScore: hits.first?.score) {
        case .site: if let h = SiteChoice.best(hits, stats: SitesPrefs.shared.stats) { SitePlayQueue.setWho(h.page, e.performerIds); PlayStore.shared.link(h.page, e.workKey); sitePlay = SitePlayItem(page: h.page, title: e.title.isEmpty ? h.title : e.title, thumb: h.thumb) }
        default: m.flash("ما لقيت رابط أكيد — اختر من المواقع"); pushSites = q
        }
    }

    func links(_ e: BrowseEntry, _ m: AppModel) async {
        guard busy == nil else { return }
        busy = e.id
        defer { busy = nil }
        if let it = await item(e, m) { pushLinks = it } else { m.flash("ما لقيته في إضافاتك"); openPage(e, nil) }
    }

    func sites(_ e: BrowseEntry, _ m: AppModel) {
        if e.page != nil { open(e); return }
        if let q = siteQuery(e, m) { pushSites = q } else { m.flash("ما أدوّر في المواقع لعمل ممثلاته مو مؤكد عمرهن") }
    }

    func openPage(_ e: BrowseEntry, _ it: WatchItem?, _ m: AppModel? = nil) {
        if let wk = e.workKey ?? e.link { pushWork = wk }
        else if let g = (e.siteHit.map { SiteWorks.key($0.page) } ?? e.itemKey).flatMap({ m?.work($0) }) { pushWork = g.key }
        else if let it { pushLinks = it }
        else if let k = e.itemKey, let it = known(k) { pushLinks = it }
        else if e.page != nil { open(e) }
    }

    func toggleQueue(_ e: BrowseEntry, _ m: AppModel) {
        if e.workKey == nil, let h = e.siteHit {
            SiteStore.shared.toggleSaved(h, who: e.performerIds)
            m.flash(SiteStore.shared.isSaved(h.page) ? "انحفظ في «المحفوظة» و«للمشاهدة»" : "شلته من المحفوظة")
        } else if let k = e.itemKey, let it = known(k) { WatchQueue.shared.toggle(it) }
        else if let g = work(e.workKey, m) { QuickEdit.toggleQueue(m, g) }
    }

    /// بعد ما تنزل ورقة «كل المصادر»: ورقتين مع بعض ما تنفتح.
    func similarSoon(_ e: BrowseEntry) { Task { try? await Task.sleep(nanoseconds: 600_000_000); similar = e } }
    /// «دوّر له نسخة»: صفحته انحذفت من الموقع.
    func rescue(_ h: SiteHit, _ m: AppModel) {
        m.flash("أدوّر له نسخة ثانية…")
        Task { let b = await SiteRescue.shared.search(h, m); m.flash(b.map { "لقيت له نسخة ثانية في \($0.siteName)" } ?? "ما لقيت نسخة أكيدة له") }
    }

    /// nil = «ما شفته».
    func setSeen(_ e: BrowseEntry, _ m: AppModel, _ when: SeenWhen?) {
        func whole(_ g: FavCore.WorkGroup) { if let when { QuickEdit.setSeen(m, g, when) } else { QuickEdit.toggleSeen(m, g) } }
        if e.workKey == nil, let h = e.siteHit {
            let k = e.full ? e.link : nil
            if let when, when != .today { SiteStore.shared.setOld(h, who: e.performerIds, work: k, when.wo) } else { SiteStore.shared.setSeen(h, when != nil, who: e.performerIds, work: k) }
            // العمل كامل من مكتبته، مو مقطع منه
            if let g = work(k, m), g.seen == (when == nil) { whole(g) }
        } else if let g = work(e.workKey, m) { whole(g) }
        else if let k = e.itemKey, let it = known(k) {
            if let when, when != .today { WatchHistory.shared.notRecent(k); WatchLink.markSeen(it, m, when: when) } else { WatchHistory.shared.markDone(it, when != nil) }
        }
    }
}

/// الوجهات والسؤال والقائمة لأي شاشة فيها كروت المتصفح.
struct WatchSmartPlayHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @Bindable var smart: WatchSmartPlay
    func body(content: Content) -> some View {
        content
            .navigationDestination(item: $smart.pushItem) { it in WatchItemView(item: it, autoplay: true).themedScreen() }
            .navigationDestination(item: $smart.pushLinks) { it in WatchItemView(item: it).themedScreen() }
            .navigationDestination(item: $smart.pushSites) { q in SitesResultsView(query: q).themedScreen() }
            .navigationDestination(item: $smart.pushRoute) { r in RouteView(r: r).themedScreen() }
            .navigationDestination(item: $smart.pushWork) { k in RouteView(r: .work(k)).themedScreen() }
            .fullScreenCover(item: $smart.sitePlay) { p in SitePlayerView(item: p) }
            .sheet(item: $smart.sources) { e in SiteSourcesSheet(entry: e, play: { h in smart.sources = nil; smart.open(e, h) }, similar: { smart.sources = nil; smart.similarSoon(e) }) }
            .sheet(item: $smart.similar) { e in NavigationStack { SiteSimilarView(entry: e) } }
            .confirmationDialog("من وين تبغى تشغّل؟", isPresented: Binding(get: { smart.ask != nil }, set: { if !$0 { smart.ask = nil } }), titleVisibility: .visible, presenting: smart.ask) { e in
                Button("أفضل مصدر تلقائي") { Task { await smart.auto(e, model) } }
                Button("ريل ديبريد والإضافات") { Task { await smart.links(e, model) } }
                Button("من المواقع") { smart.sites(e, model) }
                Button("إلغاء", role: .cancel) {}
            }
    }
}

extension View {
    func watchSmartPlay(_ s: WatchSmartPlay) -> some View { modifier(WatchSmartPlayHost(smart: s)) }
}

// MARK: الكرت

struct BrowseCard: View {
    let e: BrowseEntry
    let names: String
    var busy = false
    var width: CGFloat? = nil
    /// البطاقة اللي وقف عندها: مقطع صامت أو لقطات من الفيديو.
    var peeking = false
    /// «ليش طلع لك» تحت العنوان (الرفوف).
    var showWhy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CardImage(ratio: 16 / 9, width: width) {
                ZStack {
                    PhotoView(ref: e.poster, trusted: e.workKey == nil || e.itemKey != nil || e.siteHit != nil)
                    if peeking, let h = e.siteHit { PeekLayer(h: h).allowsHitTesting(false) }
                    if e.seen && !busy { Color.black.opacity(0.35) }
                }
            }
            .overlay(alignment: .topTrailing) { status }
            .overlay(alignment: .bottomLeading) { if e.durSec > 0 { ImageBadge(text: fmtTime(Double(e.durSec))).environment(\.layoutDirection, .leftToRight) } }
            .overlay(alignment: .bottom) {
                if e.progress > 0 { ProgressView(value: e.progress).tint(Theme.gold).environment(\.layoutDirection, .leftToRight).padding(.horizontal, Space.xs) }
            }
            .overlay { if busy { ZStack { Color.black.opacity(0.55); ProgressView().tint(.white) }.clipShape(RoundedRectangle(cornerRadius: Radius.m)) } }
            Text(e.title.isEmpty ? "بدون عنوان" : e.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text)
                .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            Text(line.isEmpty ? " " : line).font(Theme.font(TextSize.small)).foregroundStyle(e.note.isEmpty ? Theme.muted : Theme.text).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([e.title, line, e.durSec > 0 ? "\(e.durSec / 60) دقيقة" : "", e.quality > 0 ? WatchBrowse.qualityLabel(e.quality) : "", e.seen ? "شفته" : ""].facts())
        .accessibilityAddTraits(.isButton)
    }

    /// شارة وحدة: شفته، ثم جاهز، ثم الجودة.
    @ViewBuilder private var status: some View {
        if e.seen { ImageBadge(icon: "checkmark", tint: Theme.ok) }
        else if e.cached { ImageBadge(text: e.quality > 0 ? "جاهز \(WatchBrowse.qualityLabel(e.quality))" : "جاهز", icon: "bolt.fill", tint: Theme.ok) }
        else if e.quality > 0 { ImageBadge(text: WatchBrowse.qualityLabel(e.quality)) }
    }
    /// «الموقع +٢ · الأسماء» لنتايج المواقع، و«الأسماء · التاريخ» لغيرها.
    private var line: String {
        if !e.note.isEmpty { return e.note }
        if showWhy && !e.why.isEmpty { return e.why }
        if !e.siteName.isEmpty {
            let more = e.siteHit?.others.count ?? 0
            return [e.siteName + (more > 0 ? " +\(more)" : ""), names].facts()
        }
        return [names, String(e.date.prefix(10))].facts()
    }
}

/// بطاقة بالضغط والقائمة المطوّلة (ومعاينتها) — في الشبكة والرفوف والبحث.
struct BrowseCell: View {
    @Environment(AppModel.self) private var model
    let e: BrowseEntry
    let names: [String: String]
    let smart: WatchSmartPlay
    let line: [BrowseEntry]
    var width: CGFloat? = nil
    var peeking = false
    var showWhy = false

    var body: some View {
        Button { smart.line = line; smart.play(e, model) } label: {
            BrowseCard(e: e, names: people(2), busy: smart.busy == e.id, width: width, peeking: peeking, showWhy: showWhy)
        }
        .buttonStyle(PressScale())
        .contextMenu { BrowseCardMenu(e: e, names: names, smart: smart, line: line) } preview: { BrowsePreview(e: e, names: people(4)).environment(model) }   // المعاينة برا شجرة الشاشة: بدون النموذج يطيح التطبيق
    }

    private func people(_ n: Int) -> String {
        let l = e.performerIds.compactMap { names[$0] }
        return l.prefix(n).joined(separator: "، ") + (l.count > n ? " +\(l.count - n)" : "")
    }
}

/// معاينة الضغط المطوّل: الصورة كبيرة والمقطع الصامت.
struct BrowsePreview: View {
    let e: BrowseEntry
    let names: String
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ZStack {
                PhotoView(ref: e.poster, trusted: true)
                if let h = e.siteHit, SitesPrefs.shared.peek { PeekLayer(h: h, wait: 0.2) }
            }.frame(width: 340, height: 191).clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(e.title).font(Theme.font(TextSize.body, .bold)).lineLimit(3)
                Text([e.siteName, names, e.durSec > 0 ? "\(e.durSec / 60) د" : "", e.quality > 0 ? WatchBrowse.qualityLabel(e.quality) : ""].facts())
                    .font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(2)
            }.padding(.horizontal, Space.m).padding(.bottom, Space.m)
        }.frame(width: 340).background(Theme.surface)
    }
}

/// شبكة كروت مع القائمة (ضغطة مطوّلة) — تُستخدم في المتصفح والبحث. البطاقة اللي يوقف عندها تعرض لمحة من الفيديو.
struct BrowseGrid: View {
    let entries: [BrowseEntry]
    let names: [String: String]
    let smart: WatchSmartPlay
    var showWhy = false
    @State private var resting: String?
    @State private var spot = PeekSpot()

    var body: some View {
        let peek = SitesPrefs.shared.peek && !UIAccessibility.isReduceMotionEnabled
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: Space.m, alignment: .top)], spacing: Space.l) {
            ForEach(entries.uniqued) { e in
                BrowseCell(e: e, names: names, smart: smart, line: entries, peeking: resting == e.id, showWhy: showWhy)
                    .background { if peek, let h = e.siteHit, SitePeek.has(h) { PeekProbe(id: e.id) } }
            }
        }
        .padding(.horizontal, Space.page)
        .onPreferenceChange(PeekKey.self) { m in MainActor.assumeIsolated { spot.moved(m) { resting = $0 } } }
        .onDisappear { spot.stop(); resting = nil }
    }
}

// MARK: قائمة ما تتحرك

/// هل نزل في الصفحة؟ يقرا من ScrollView النظام نفسه: صف من LazyVStack يختفي ويرجع لحاله، وما ينوثق فيه لهذا.
struct ScrollWatch: UIViewRepresentable {
    @Binding var away: Bool
    /// خلف List: قائمة النظام جنبه مو فوقه.
    var list = false
    @MainActor final class Spot: UIView {
        var said = false
        var say: (Bool) -> Void = { _ in }
        var list = false
        private var token: NSKeyValueObservation?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            token = nil
            attach(5)
        }
        private func attach(_ tries: Int) {
            guard window != nil, token == nil else { return }
            guard let v = list ? beside() : above() else {
                if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.attach(tries - 1) } }
                return
            }
            token = v.observe(\.contentOffset, options: [.initial, .new]) { [weak self] s, _ in MainActor.assumeIsolated { self?.look(s) } }
        }
        private func above() -> UIScrollView? {
            var v = superview
            while let x = v { if let s = x as? UIScrollView { return s }; v = x.superview }
            return nil
        }
        private func beside() -> UIScrollView? {
            func find(_ v: UIView, _ depth: Int) -> UIScrollView? {
                if let c = v as? UICollectionView { return c }
                if depth > 0 { for x in v.subviews { if let c = find(x, depth - 1) { return c } } }
                return nil
            }
            var v = superview
            for _ in 0..<5 { guard let x = v else { return nil }; if let c = find(x, 5) { return c }; v = x.superview }
            return nil
        }
        private func look(_ s: UIScrollView) {
            let now = s.contentOffset.y + s.adjustedContentInset.top > 24
            guard now != said else { return }
            said = now
            DispatchQueue.main.async { [weak self] in if let self { self.say(self.said) } }   // مو وسط رسم الشاشة
        }
    }
    func makeUIView(context: Context) -> Spot { let v = Spot(); v.isUserInteractionEnabled = false; v.list = list; v.said = away; v.say = { away = $0 }; return v }
    func updateUIView(_ v: Spot, context: Context) { v.say = { away = $0 } }
}

/// «نتايج جديدة»: وصلت وهو يتصفّح ومكانها فوق. ما يتحرك شي لين يضغطها.
struct FreshPill: View {
    let action: () -> Void
    var body: some View {
        Button { Haptic.select(); action() } label: {
            Label("نتايج جديدة", systemImage: "arrow.up").font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text)
                .padding(.horizontal, Space.l).frame(minHeight: 44).background(Theme.surface2, in: Capsule())
        }.buttonStyle(PressScale()).padding(.bottom, Space.m).accessibilityIdentifier("list.fresh")
    }
}

/// شبكة نتايج توصل على دفعات، لصفحات البحث و«مثل هذا»: من نزل فيها ما يتحرك اللي شافه، والجديد بعده ([ListHold]).
struct SteadyGrid: View {
    let entries: [BrowseEntry]
    let key: String
    let hidden: Set<String>
    let names: [String: String]
    let smart: WatchSmartPlay
    var showWhy = false
    @State private var hold = ListHold()
    @State private var away = false
    @State private var moved = false

    var body: some View {
        BrowseGrid(entries: hold.key == key ? hold.shown : entries, names: names, smart: smart, showWhy: showWhy)
            .background(alignment: .top) { ScrollWatch(away: $away).frame(width: 1, height: 1) }
            .onChange(of: entries, initial: true) { take() }
            .onChange(of: key) { moved = away; take() }
            .onChange(of: away) { _, v in if v { moved = true } }
    }
    private func take() { hold.take(entries, key: key, moving: moved, hidden: hidden) }
}

// MARK: الفلترة

struct BrowseFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    let tab: BrowseTab
    @Binding var filter: BrowseFilter
    let base: [BrowseEntry]
    let names: [String: String]
    /// «من المواقع»: الموقع والجودة العالية والوسوم.
    var site: SiteFilterExtras? = nil
    /// يحفظ هالتبويب بفلاتره في «عروضي».
    let save: () -> Void

    var body: some View {
        let studios = WatchBrowse.studios(base, max: 30)
        let tags = WatchBrowse.tags(base, max: 30)
        let counts = performerCounts
        let perf: [String] = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(30).map(\.key)
        NavigationStack {
            FormList {
                quality
                SwiftUI.Section {
                    Picker("المدة", selection: $filter.dur) { ForEach(BrowseDur.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("التاريخ", selection: $filter.date) { ForEach(BrowseDate.allCases, id: \.self) { Text($0.title).tag($0) } }
                    if !studios.isEmpty {
                        Picker("الاستديو", selection: $filter.studio) {
                            Text("الكل").tag("")
                            ForEach(studios, id: \.value) { Text("\($0.value) (\($0.count))").tag($0.value) }
                        }
                    }
                }
                if let site { SiteFilterRows(filter: $filter, base: base, extras: site) }
                if !perf.isEmpty { performers(perf, counts) }
                if !tags.isEmpty { tagRows(tags.map(\.value)) }
                SwiftUI.Section {
                    Button { dismiss(); save() } label: { Label("احفظ هالعرض", systemImage: "bookmark") }
                } footer: { Text("يطلع لك في «عروضي» بنفس التبويب والفلاتر والترتيب.") }
            }
            .themedScreen()
            .navigationTitle("فلترة «\(tab.title)»").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) { Button("امسح") { clear() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func clear() {
        let s = filter.sort
        filter = WatchBrowse.defaultFilter(tab); filter.sort = s
        if let site { site.hd.wrappedValue = false; site.site.wrappedValue = "" }
    }
    private var performerCounts: [String: Int] {
        var c: [String: Int] = [:]
        for e in base { for p in e.performerIds where names[p] != nil { c[p, default: 0] += 1 } }
        return c
    }
    /// «ما شفته» و«جاهز» والترتيب أزرار فوق الشبكة، فما تتكرر هنا.
    private var quality: some View {
        SwiftUI.Section {
            Picker("المصدر", selection: $filter.source) { ForEach(BrowseSource.allCases, id: \.self) { Text($0.title).tag($0) } }
            Picker("الجودة", selection: $filter.quality) { ForEach([0, 720, 1080, 2160], id: \.self) { Text(WatchBrowse.qualityLabel($0)).tag($0) } }
            if let site { Toggle("جودة عالية بس", isOn: site.hd) }
            if tab == .sites { Toggle("جاهز في ريل ديبريد", isOn: $filter.cached) }
        }
    }
    private func performers(_ perf: [String], _ counts: [String: Int]) -> some View {
        SwiftUI.Section("الممثلات") {
            if filter.performers.count >= 2 { Toggle("كلهن مع بعض في نفس العمل", isOn: $filter.allPerformers) }
            ForEach(perf, id: \.self) { id in
                let on = filter.performers.contains(id)
                Button {
                    if on { filter.performers.removeAll { $0 == id } } else { filter.performers.append(id) }
                } label: {
                    HStack { Text(names[id] ?? id); Spacer(); Text("\(counts[id] ?? 0)").foregroundStyle(Theme.muted); if on { Image(systemName: "checkmark").foregroundStyle(Theme.gold) } }
                }.foregroundStyle(.primary)
            }
        }
    }
    private func tagRows(_ tags: [String]) -> some View {
        SwiftUI.Section("الوسوم") {
            ForEach(tags, id: \.self) { t in
                let on = filter.tags.contains { $0.caseInsensitiveCompare(t) == .orderedSame }
                Button {
                    if on { filter.tags.removeAll { $0.caseInsensitiveCompare(t) == .orderedSame } } else { filter.tags.append(t) }
                } label: { HStack { Text("#" + t); Spacer(); if on { Image(systemName: "checkmark").foregroundStyle(Theme.gold) } } }
                    .foregroundStyle(.primary)
            }
        }
    }
}

/// اللي يخص «من المواقع» في شيت الفلترة.
struct SiteFilterExtras {
    let hd: Binding<Bool>, site: Binding<String>
    let kind: WatchBrowse.SiteKindFilter
    let sites: [BrowseFacet]
}

/// الموقع ووسوم المواقع.
struct SiteFilterRows: View {
    @Binding var filter: BrowseFilter
    let base: [BrowseEntry]
    let extras: SiteFilterExtras
    @State private var tagging = false

    /// وسوم اللي ينعرض بهالاختيار، قبل ما تفلتره الوسوم.
    private var tagCounts: [(id: String, n: Int)] {
        var f = filter
        f.siteTags = []; f.noTags = []
        let l = WatchBrowse.siteKinds(WatchBrowse.apply(base, f, cap: 3000), hd: extras.hd.wrappedValue, site: extras.site.wrappedValue)[extras.kind] ?? []
        return SiteTags.counts(l.map(\.siteTags), chosen: filter.siteTags + filter.noTags)
    }
    var body: some View {
        let tagged = !filter.siteTags.isEmpty || !filter.noTags.isEmpty
        SwiftUI.Section {
            Picker("الموقع", selection: extras.site) {
                Text("كل المواقع").tag("")
                ForEach(extras.sites, id: \.value) { Text("\($0.value) (\($0.count))").tag($0.value) }
            }
            Button { tagging = true } label: {
                HStack { Text("وسوم المواقع").foregroundStyle(Theme.text); Spacer(); Text(tagged ? WatchBrowse.tagLine(filter) : "الكل").foregroundStyle(Theme.muted).lineLimit(1) }.contentShape(Rectangle())
            }.accessibilityIdentifier("filter.siteTags")
            .sheet(isPresented: $tagging) { SiteTagSheet(filter: $filter, counts: tagCounts) }
        }
    }
}

// MARK: البحث في كل شي

/// بحث «المشاهدة»: الإضافات، المكتبة، والمواقع.
struct WatchSearchAllView: View {
    @Environment(AppModel.self) private var model
    let query: String
    @State private var src = 0
    @State private var smart = WatchSmartPlay()

    var body: some View {
        VStack(spacing: 0) {
            WordTabs(selection: $src, items: [(1, "المكتبة"), (2, "المواقع"), (0, "الإضافات")]).padding(.horizontal, Space.page).padding(.vertical, 8)
            switch src {
            case 0: WatchResultsView(query: query)
            case 1: library
            default: sites
            }
        }
        .themedScreen()
        .navigationTitle(query).navigationBarTitleDisplayMode(.inline)
        .watchSmartPlay(smart)
    }

    var library: some View {
        let words = normTitle(query).split(separator: " ").map(String.init)
        let ws = model.works.filter { g in
            !g.who.contains(where: \.isMinor) && {
                let hay = normTitle(g.t + " " + g.s + " " + g.who.map(\.name).joined(separator: " "))
                return !words.isEmpty && words.allSatisfy { hay.contains($0) }
            }()
        }.sorted { $0.date > $1.date }.prefix(WatchBrowse.cap)
        let entries: [BrowseEntry] = ws.map { .library($0) }
        let names = Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return ScrollView {
            if entries.isEmpty { Text("ما لقيت شي في مكتبتك").foregroundStyle(Theme.muted).padding(30) }
            BrowseGrid(entries: entries, names: names, smart: smart).padding(.vertical, 8)
        }
    }

    var sites: some View { SiteSearchView(query: query, smart: smart) }
}
