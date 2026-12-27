import SwiftUI
import FavCore

// القائمة المطوّلة لكل بطاقة عمل أو فيديو، ونفسها «⋯» في صفحته. الترتيب في `CardAction` (FavCore)، ونفسه في التلفزيون (docs/MENUS.md).

/// صفوف القائمة بترتيبها الثابت: كل شاشة تعطي اللي عندها، والترتيب والخطوط من هنا.
struct CardMenu: View {
    /// «ليش طلع لك».
    var why = ""
    let rows: [CardAction: AnyView]
    var body: some View {
        let layout = CardAction.layout(Set(rows.keys))
        ForEach(layout.indices, id: \.self) { i in
            SwiftUI.Section {
                ForEach(layout[i]) { a in rows[a] }
            } header: { if i == 0, !why.isEmpty { Text("ليش طلع لك: " + why) } }
        }
    }
}

/// بناء صفوف القائمة: اللي ما له قيمة ما ينضاف.
@MainActor struct CardRows {
    var all: [CardAction: AnyView] = [:]
    mutating func add<V: View>(_ a: CardAction, @ViewBuilder _ v: () -> V) { all[a] = AnyView(v()) }
    mutating func button(_ a: CardAction, _ title: String, _ icon: String, role: ButtonRole? = nil, _ act: @escaping () -> Void) {
        add(a) { Button(role: role, action: act) { Label(title, systemImage: icon) } }
    }
    mutating func queue(_ on: Bool, _ act: @escaping () -> Void) { button(.queue, on ? "شيله من «للمشاهدة»" : "أضفه للمشاهدة", on ? "bookmark.slash" : "bookmark", act) }
    /// nil = «ما شفته».
    mutating func seen(_ on: Bool, _ act: @escaping (SeenWhen?) -> Void) {
        if on { button(.seen, "ما شفته", "eye.slash") { act(nil) }; return }
        add(.seen) { Menu { WhenChoices { act($0) } } label: { Label("علّمه شفته", systemImage: "checkmark.circle") } }
    }
    /// يفتح شيت التقييم.
    mutating func rate(_ t: RateTarget, _ stars: Double, _ m: AppModel) {
        button(.rate, stars > 0 ? "التقييم (\(stars.formatted()) ★)" : "قيّمه", "star") { WorkRater.open(t, m) }
    }
    /// واحد = زر، وأكثر = قائمة بالأسماء.
    mutating func choices(_ a: CardAction, _ title: String, _ icon: String, _ l: [(id: String, name: String)], _ act: @escaping (String) -> Void) {
        guard let first = l.first else { return }
        if l.count == 1 { button(a, title, icon) { act(first.id) }; return }
        add(a) { Menu { ForEach(l, id: \.id) { x in Button(x.name) { act(x.id) } } } label: { Label(title, systemImage: icon) } }
    }
    /// نفسها بروابط تنقل (للشاشات اللي لها `.routes()`).
    mutating func links(_ a: CardAction, _ title: String, _ icon: String, _ l: [(id: String, name: String)], _ route: @escaping (String) -> Route) {
        guard let first = l.first else { return }
        if l.count == 1 { add(a) { NavigationLink(value: route(first.id)) { Label(title, systemImage: icon) } }; return }
        add(a) { Menu { ForEach(l, id: \.id) { x in NavigationLink(x.name, value: route(x.id)) } } label: { Label(title, systemImage: icon) } }
    }
    /// «صار 1080» قبل أقل من يوم: القديمة ترجع بضغطة.
    mutating func oldCopy(_ page: String?, _ m: AppModel) {
        guard let page, SiteUpgrader.canUndo(page) else { return }
        button(.oldCopy, "رجّع النسخة القديمة", "arrow.uturn.backward") { SiteUpgrader.undo(page, m) }
    }
    /// «شغّله بعده» و«موعد الليلة».
    mutating func next(_ it: WatchItem) {
        add(.next) { PlayNextMenu(item: it) }
        if TonightButton.shown { add(.tonight) { TonightButton(item: it) } }
        add(.captions) { CaptionPrepButton(item: it) }
    }
    mutating func plays(_ h: PlayHistory, _ keys: [String]) { if h.count > 0 { add(.plays) { PlaysMenu(history: h, keys: keys) } } }
}

/// «قيّمه» / «قيّمها»: النجوم في قائمة.
struct StarsMenu: View {
    var title = "قيّمه"
    let value: Double
    var steps: [Double] = [5, 4.5, 4, 3.5, 3, 2.5, 2, 1]
    let set: (Double?) -> Void
    var body: some View {
        Menu {
            ForEach(steps, id: \.self) { v in Button("\(v.formatted()) ★") { set(v) } }
            if value > 0 { Button("بلا تقييم", role: .destructive) { set(nil) } }
        } label: { Label(value > 0 ? "\(title) (\(value.formatted()) ★)" : title, systemImage: "star") }
    }
}

/// عمل من المكتبة.
struct WorkQuickMenu: View {
    @Environment(AppModel.self) private var model
    let g: FavCore.WorkGroup
    var body: some View { CardMenu(rows: rows(model.work(g.key) ?? g)) }

    private func rows(_ cur: FavCore.WorkGroup) -> [CardAction: AnyView] {
        var r = CardRows()
        let sites = SitesQuery.forWork(cur), out = !cur.isUpcoming()
        if let s = cur.site {
            let item = WatchItem(key: "site:" + s.page, title: cur.t, date: cur.d, poster: cur.p, performerIds: cur.who.map(\.id), metas: [], workKey: nil, studio: cur.s)
            r.add(.play) { NavigationLink(value: Route.watchItem(item)) { Label("شغّل", systemImage: "play.fill") } }
            if let sites { r.add(.sources) { NavigationLink(value: Route.sites(sites)) { Label("كل المصادر", systemImage: "list.bullet") } } }
            if TVSync.shared.tvPlaysSites != nil { r.add(.tv) { TVSiteButton(page: s.page, title: cur.t, thumb: cur.p, who: cur.who.map(\.id)) } }
        } else if out {
            let play = WatchAvail.shared.map[cur.key].map { Route.watchItem($0.item) } ?? Route.watchWork(cur.key)
            r.add(.play) { NavigationLink(value: play) { Label("شغّل", systemImage: "play.fill") } }
            r.add(.sources) {
                Menu {
                    NavigationLink(value: Route.watchWork(cur.key)) { Label("الإضافات وريل ديبريد", systemImage: "bolt") }
                    if let sites { NavigationLink(value: Route.sites(sites)) { Label("المواقع", systemImage: "globe") } }
                } label: { Label("كل المصادر", systemImage: "list.bullet") }
            }
            if TVSync.shared.canPlayOnTV {
                r.button(.tv, "شغّله على التلفزيون", "tv") { Task { TVPlay.report(await TVSync.shared.playWorkOnTV(key: cur.key), model) } }
            }
        }
        if cur.site != nil || out { r.next(WatchItem(work: cur)) }
        if !cur.seen || cur.q { r.queue(cur.q) { QuickEdit.toggleQueue(model, cur) } }
        if out || cur.seen { r.seen(cur.seen) { w in if let w { QuickEdit.setSeen(model, cur, w) } else { QuickEdit.toggleSeen(model, cur) } } }
        r.rate(.work(cur.key), cur.stars, model)
        r.plays(PlayStore.shared.history(cur), playKeys(cur))
        if sites != nil { r.add(.similar) { NavigationLink(value: Route.similarWork(cur.key)) { Label("مثل هذا", systemImage: "sparkles") } } }
        r.links(.people, "ممثلاته", "person.2", cur.who.map { ($0.id, $0.name) }) { .performer($0) }
        if !cur.s.isEmpty { r.add(.maker) { NavigationLink(value: Route.studio(cur.s)) { Label("الاستديو", systemImage: "building.2") } } }
        r.add(.remind) { if let s = cur.site { RemindMenu(page: s.page, title: cur.t, thumb: cur.p) } else { RemindMenu(work: cur) } }
        r.oldCopy(cur.site?.page, model)
        r.add(.dontSuggest) { DontSuggestButton(key: Ignored.work(cur.key), title: cur.t) }
        return r.all
    }
}

/// عمل من الإضافات: بطاقته، و«⋯» في صفحته ([onPage])، و«كمّل» ([resume]).
struct WatchItemActions: View {
    @Environment(AppModel.self) private var model
    let item: WatchItem
    var onPage = false
    var resume = false
    var body: some View { CardMenu(rows: item.key.hasPrefix("site:") ? siteRows(String(item.key.dropFirst(5))) : rows) }

    private func setSeen(_ when: SeenWhen?) {
        let hist = WatchHistory.shared
        guard let when else { hist.markDone(item, false); WatchLink.unmark(item, model); return }
        if when == .today { hist.markDone(item) } else { hist.notRecent(item.key) }
        WatchLink.markSeen(item, model, when: when)
    }
    private var who: [(id: String, name: String)] { item.performerIds.distinct.map { (id: $0, name: WatchIndex.shared.perf($0)?.name ?? "هي") } }

    /// فيديو من المواقع وقف في نصه: ما له إضافات ولا ربط.
    private func siteRows(_ page: String) -> [CardAction: AnyView] {
        var r = CardRows()
        let g = WatchLink.work(item) ?? model.work(item.key), hist = WatchHistory.shared
        let done = hist.entry(item.key)?.done == true || (!resume && g?.isOldWatch == true)
        let h = SitePlayQueue.hit(page) ?? SiteHit(siteId: SiteCatalog.byHost(URL(string: page)?.host ?? "")?.id ?? "", title: item.title, page: page, thumb: item.poster)
        r.add(.play) { NavigationLink(value: Route.watchItem(item)) { Label("شغّل", systemImage: "play.fill") } }
        r.next(item)
        if TVSync.shared.tvPlaysSites != nil { r.add(.tv) { TVSiteButton(page: page, title: item.title, thumb: item.poster, who: item.performerIds) } }
        r.seen(done) { w in   // علامة فيديو الموقع، مو عمل جديد في سجلها الرسمي
            let wk = PlayStore.shared.linked(page)
            if let w, w != .today { hist.notRecent(item.key) } else { hist.markDone(item, w != nil) }
            guard !WatchPrefs.incognito else { return }
            if let w, w != .today { SiteStore.shared.setOld(h, who: item.performerIds, work: wk, w.wo) } else { SiteStore.shared.setSeen(h, w != nil, who: item.performerIds, work: wk) }
        }
        r.rate(.site(h, who: item.performerIds, work: g?.site == nil ? g?.key : nil), g?.stars ?? 0, model)
        r.plays(PlayStore.shared.history(page: page, work: g), ["site:" + page] + (g.map(playKeys) ?? []))
        r.links(.people, "ممثلاته", "person.2", who) { .performer($0) }
        r.add(.remind) { RemindMenu(page: page, title: item.title, thumb: item.poster) }
        r.oldCopy(page, model)
        if resume { r.button(.hide, "شيله من «كمّل»", "xmark", role: .destructive) { WatchHistory.shared.remove(item.key) } }
        return r.all
    }

    private var rows: [CardAction: AnyView] {
        var r = CardRows()
        let g = WatchLink.work(item), queue = WatchQueue.shared, hist = WatchHistory.shared
        // في «كمّل»: عمل شافه قبل ويعيده يبقى له «علّمه شفته»، وما تنشال علامته القديمة
        let done = (!resume && g?.seen == true) || hist.entry(item.key)?.done == true
        if !onPage {
            r.add(.play) { NavigationLink(value: Route.watchItem(item)) { Label("شغّل", systemImage: "play.fill") } }
            if let q = SitesQuery.forWatch(item, model: model) { r.add(.sources) { NavigationLink(value: Route.sites(q)) { Label("كل المصادر", systemImage: "list.bullet") } } }
            if TVSync.shared.canPlayOnTV {
                r.button(.tv, "شغّله على التلفزيون", "tv") { Task { TVPlay.report(await TVSync.shared.playItemOnTV(item, at: TVPlay.resumePos(item)), model) } }
            }
        }
        r.next(item)
        r.queue(queue.contains(item)) { queue.toggle(item) }
        r.seen(done) { setSeen($0) }
        r.rate(.item(item), g?.stars ?? 0, model)
        if let g {
            r.plays(PlayStore.shared.history(g), playKeys(g))
            if SitesQuery.forWork(g) != nil { r.add(.similar) { NavigationLink(value: Route.similarWork(g.key)) { Label("مثل هذا", systemImage: "sparkles") } } }
            r.add(.remind) { RemindMenu(work: g) }
            r.add(.dontSuggest) { DontSuggestButton(key: Ignored.work(g.key), title: g.t) }
        }
        r.links(.people, "ممثلاته", "person.2", who) { .performer($0) }
        if !item.studio.isEmpty { r.add(.maker) { NavigationLink(value: Route.studio(item.studio)) { Label("الاستديو", systemImage: "building.2") } } }
        r.add(.fix) {
            Menu {
                if item.workKey == nil { Button { Task { await WatchLink.addNew(item, model, queue: true) } } label: { Label("أضفه لمكتبتي", systemImage: "tray.and.arrow.down") } }
                Button { WatchUI.shared.linking = item } label: { Label("اربطه بعمل عندي…", systemImage: "link") }
            } label: { Label("ربطه بمكتبتك", systemImage: "wrench.adjustable") }
        }
        r.choices(.notHer, "مو هي", "person.slash", who) { pid in Task { for m in item.metas { await WatchIndex.shared.setFix(m.id, model) { $0.exclude.append(pid) } } } }
        if resume { r.button(.hide, "شيله من «كمّل»", "xmark", role: .destructive) { hist.remove(item.key) } }
        else { r.button(.hide, "أخفه", "eye.slash", role: .destructive) { Task { for m in item.metas { await WatchIndex.shared.setFix(m.id, model) { $0.hidden = true } } } } }
        return r.all
    }
}

/// بطاقة المتصفح: فيديو من المواقع، أو عمل من المكتبة والإضافات.
struct BrowseCardMenu: View {
    @Environment(AppModel.self) private var model
    let e: BrowseEntry
    let names: [String: String]
    let smart: WatchSmartPlay
    let line: [BrowseEntry]
    var body: some View { CardMenu(why: e.why, rows: rows) }

    private var page: String? { e.siteHit?.page ?? e.page ?? e.itemKey.flatMap { $0.hasPrefix("site:") ? String($0.dropFirst(5)) : nil } }

    private var rows: [CardAction: AnyView] {
        var r = CardRows()
        let work = e.workKey.flatMap { model.work($0) } ?? (e.full ? e.link.flatMap { model.work($0) } : nil)
        let thumb = e.poster.isEmpty ? e.siteHit?.thumb ?? "" : e.poster
        r.button(.play, "شغّل", "play.fill") { smart.line = line; Task { await smart.auto(e, model) } }
        r.add(.sources) { sources }
        if let it = nextItem(work, thumb) { r.next(it) }
        r.queue(e.queued) { smart.toggleQueue(e, model) }
        r.seen(e.seen) { smart.setSeen(e, model, $0) }
        if work != nil || e.siteHit != nil || e.itemKey.map({ model.work($0) != nil }) == true { r.rate(target(work), stars(work), model) }
        if e.workKey != nil || e.link != nil || e.itemKey != nil || e.siteHit.map({ model.work(SiteWorks.key($0.page)) != nil }) == true {
            r.button(.page, "صفحة العمل", "info.circle") { smart.openPage(e, nil, model) }
        }
        if e.siteHit != nil || (e.workKey != nil && !e.performerIds.isEmpty) || e.itemKey?.hasPrefix("site:") == true { r.button(.similar, "مثل هذا", "sparkles") { smart.similar = e } }
        let who = e.performerIds.distinct.compactMap { id in names[id].map { (id: id, name: $0) } }
        r.choices(.people, "ممثلاته", "person.2", who) { smart.pushRoute = .performer($0) }
        if let page {
            if TVSync.shared.tvPlaysSites != nil { r.add(.tv) { TVSiteButton(page: page, title: e.title, thumb: thumb, who: e.performerIds) } }
            r.add(.remind) { RemindMenu(page: page, title: e.title, thumb: thumb) }
            r.plays(PlayStore.shared.history(page: page, work: work), ["site:" + page] + (work.map(playKeys) ?? []))
        } else if let work {
            if TVSync.shared.canPlayOnTV { r.button(.tv, "شغّله على التلفزيون", "tv") { Task { TVPlay.report(await TVSync.shared.playWorkOnTV(key: work.key), model) } } }
            r.add(.remind) { RemindMenu(work: work) }
            r.plays(PlayStore.shared.history(work), playKeys(work))
        }
        if let h = e.siteHit {
            r.button(.maker, "تابع القناة", "play.rectangle.on.rectangle") { Task { await SiteFollows.shared.fromVideo(h, model) } }
            r.choices(.notHer, "مو هي", "person.slash", who) { smart.notHer(e, model, $0) }
            r.button(.hide, "أخفه", "eye.slash", role: .destructive) { smart.hide(e, model) }
        } else if !e.studio.isEmpty { r.button(.maker, "الاستديو", "building.2") { smart.pushRoute = .studio(e.studio) } }
        r.oldCopy(page, model)
        r.add(.dontSuggest) { DontSuggestButton(key: Ignored.card(e), title: e.title) }
        return r.all
    }

    private func nextItem(_ work: FavCore.WorkGroup?, _ thumb: String) -> WatchItem? {
        if e.workKey == nil, let page {
            let site = e.siteHit?.siteName ?? SiteCatalog.byHost(SiteCapture.host(page))?.name ?? ""
            return WatchItem(key: "site:" + page, title: HitRules.display(e.title), date: e.date, poster: thumb, performerIds: e.performerIds, metas: [], workKey: nil, studio: site)
        }
        if let k = e.itemKey, let it = smart.known(k) { return it }
        return work.map { WatchItem(work: $0) }
    }

    private func target(_ work: FavCore.WorkGroup?) -> RateTarget {
        if let work { return .work(work.key) }
        if let h = e.siteHit { return .site(h, who: e.performerIds, work: nil) }
        return .work(e.itemKey ?? "")
    }
    private func stars(_ work: FavCore.WorkGroup?) -> Double { WorkRating(t: target(work), m: model).stars }

    /// نسخ الفيديو في المواقع زر واحد؛ وعمل له أكثر من مكان: قائمة.
    @ViewBuilder private var sources: some View {
        let copies = e.siteHit?.others.count ?? 0, lost = e.siteHit.map { SiteRescue.shared.lost($0.page) } ?? false
        let addons = e.workKey != nil || e.itemKey != nil
        if addons || lost {
            Menu {
                if addons { Button { Task { await smart.links(e, model) } } label: { Label("الإضافات وريل ديبريد", systemImage: "bolt") } }
                sitesButton(copies > 0 ? "نسخه في المواقع (\(copies + 1))" : "المواقع", copies, "globe")
                if lost, let h = e.siteHit { Button { smart.rescue(h, model) } label: { Label("دوّر له نسخة", systemImage: "arrow.triangle.2.circlepath") } }
            } label: { Label("كل المصادر", systemImage: "list.bullet") }
        } else { sitesButton(copies > 0 ? "كل المصادر (\(copies + 1))" : "كل المصادر", copies, "list.bullet") }
    }
    private func sitesButton(_ title: String, _ copies: Int, _ icon: String) -> some View {
        Button { smart.line = line; if copies > 0 { smart.sources = e } else { smart.sites(e, model) } } label: { Label(title, systemImage: icon) }
    }
}

/// ممثلة: شغّل، احفظ، قيّم، ثم عنها.
struct PerformerQuickMenu: View {
    @Environment(AppModel.self) private var model
    let p: Performer
    var body: some View {
        let cur = model.performer(p.id) ?? p
        SwiftUI.Section { NavigationLink(value: Route.watchPerformer(cur.id)) { Label("شغّل أعمالها", systemImage: "play.fill") } }
        SwiftUI.Section {
            Button { QuickEdit.toggleFav(model, cur) } label: { Label(cur.fav ? "شيلها من المفضلة" : "أضفها للمفضلة", systemImage: cur.fav ? "heart.slash" : "heart") }
            StarsMenu(title: "قيّمها", value: cur.rating, steps: [5, 4.5, 4, 3.5, 3, 2]) { QuickEdit.rate(model, cur, $0 ?? 0) }
        }
        SwiftUI.Section {
            NavigationLink(value: Route.similar(cur.id)) { Label("أشبهها", systemImage: "sparkles") }
            RemindMenu(performer: cur)
        }
        SwiftUI.Section { DontSuggestButton(key: Ignored.performer(cur.id), title: cur.name) }
    }
}

extension BrowseEntry {
    /// بطاقة عمل من المكتبة.
    @MainActor static func library(_ g: FavCore.WorkGroup) -> BrowseEntry {
        var e = BrowseEntry(id: "w:" + g.key, title: g.t)
        e.date = g.date; e.durSec = BrowseBuild.seconds(g.du); e.performerIds = g.who.map(\.id); e.studio = g.s; e.tags = g.tg
        e.rating = g.stars; e.seen = g.seen; e.queued = g.q; e.sources = [.library]; e.poster = g.p; e.workKey = g.key
        e.quality = WatchAvail.shared.map[g.key]?.q ?? 0
        return e
    }
}

/// «مثل هذا» لعمل من المكتبة.
struct SimilarWorkScreen: View {
    @Environment(AppModel.self) private var model
    let key: String
    var body: some View {
        if let g = model.work(key), !g.who.contains(where: \.isMinor) { SiteSimilarView(entry: .library(g)) }
        else { EmptyStateView(icon: "film", title: "العمل غير موجود", message: "") }
    }
}
