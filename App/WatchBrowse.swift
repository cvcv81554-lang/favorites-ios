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
    var sites: [String: [SiteHit]] = [:]
}

enum BrowseBuild {
    static func seconds(_ du: Int) -> Int { du > 0 && du <= 400 ? du * 60 : du }

    static func entries(_ tab: BrowseTab, _ i: BrowseInputs, picked: [String]) -> [BrowseEntry] {
        let works = i.works.filter { g in !g.who.contains { $0.isMinor || i.minors.contains($0.id) } }
        let today = todayStr()
        var linked: [String: WatchItem] = [:]
        for x in i.feed + i.queue + i.resume { if let wk = x.workKey, linked[wk] == nil { linked[wk] = x } }
        let queueKeys = Set(i.queue.map(\.key))
        let worksByKey = Dictionary(works.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })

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
            return e
        }
        func work(_ g: FavCore.WorkGroup, _ match: Double = 0) -> BrowseEntry {
            var e = BrowseEntry(id: "w:" + g.key, title: g.t)
            e.date = g.date; e.durSec = seconds(g.du); e.performerIds = g.who.map(\.id); e.studio = g.s; e.tags = g.tg
            e.rating = Double(g.r); e.seen = g.seen || i.doneWorks.contains(g.key); e.queued = g.q
            e.sources = [.library]; e.match = match; e.poster = g.p; e.workKey = g.key
            e.quality = i.quality[g.key] ?? 0
            if let x = linked[g.key] { return WatchBrowse.merge([[e, item(x, match)]]).first ?? e }
            return e
        }
        func site(_ h: SiteHit, _ pid: String) -> BrowseEntry {
            var e = BrowseEntry(id: "site:" + h.page, title: h.title)
            e.durSec = h.durSec; e.performerIds = [pid]; e.sources = [.site]; e.match = min(1, max(0, h.score))
            e.poster = h.thumb; e.page = h.page
            return e
        }
        func ranked(_ l: [BrowseEntry]) -> [BrowseEntry] {
            l.enumerated().map { n, e in var x = e; x.match = max(e.match, 1 - Double(n) / Double(max(1, l.count))); return x }
        }
        let okItems = i.feed.filter { !$0.performerIds.contains(where: i.minors.contains) }
        func released(_ g: FavCore.WorkGroup) -> Bool { !g.upc && (g.d.isEmpty || g.d <= today) }

        switch tab {
        case .forYou:
            let byKey = Dictionary(okItems.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            let picks = i.forYou.compactMap { byKey[$0] }.map { item($0) }
            let favSet = Set(i.favs)
            let newForFavs = works.filter { g in !g.seen && released(g) && g.who.contains { favSet.contains($0.id) } && (daysAgo(g.date) ?? 999) <= 60 }
                .sorted { $0.date > $1.date }.prefix(60).map { work($0) }
            let fresh = okItems.filter { !i.doneItems.contains($0.key) }.prefix(80).map { item($0) }
            return WatchBrowse.merge([ranked(picks + newForFavs), fresh.map { var x = $0; x.match *= 0.5; return x }])
        case .resume:
            return ranked(i.resume.filter { !$0.performerIds.contains(where: i.minors.contains) }.map { item($0) })
        case .performers:
            let ids = Set(picked.isEmpty ? i.favs : picked)
            return WatchBrowse.merge([
                works.filter { g in released(g) && g.who.contains { ids.contains($0.id) } }.map { work($0) },
                okItems.filter { $0.performerIds.contains(where: ids.contains) }.map { item($0) },
                picked.flatMap { pid in (i.sites[pid] ?? []).map { site($0, pid) } },
            ])
        case .studios:
            return WatchBrowse.merge([works.filter { released($0) && !$0.s.isEmpty }.map { work($0) },
                                      okItems.filter { !$0.studio.isEmpty }.map { item($0) }])
        case .duos:
            return WatchBrowse.merge([works.filter { released($0) && Set($0.who.map(\.id)).count >= 2 }.map { work($0) },
                                      okItems.filter { $0.performerIds.count >= 2 }.map { item($0) }])
        case .sites:
            let ids = Array((picked.isEmpty ? i.favs : picked).prefix(6))
            return WatchBrowse.merge(ids.map { pid in (i.sites[pid] ?? []).map { site($0, pid) } })
        case .watchlist:
            return WatchBrowse.merge([i.queue.filter { !$0.performerIds.contains(where: i.minors.contains) }.map { item($0) },
                                      works.filter { $0.q && !$0.seen }.map { work($0) }])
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
    var sitePlay: SitePlayItem?

    static var askEveryTime: Bool { UserDefaults.standard.bool(forKey: "watch_ask_source") }

    func play(_ e: BrowseEntry, _ m: AppModel) {
        // عمل شُغّل من موقع (في «كمّل»): يرجع لمشغّل المواقع من نفس الصفحة
        if let k = e.itemKey, k.hasPrefix("site:") {
            sitePlay = SitePlayItem(page: String(k.dropFirst(5)), title: e.title, thumb: e.poster); return
        }
        if Self.askEveryTime { ask = e; return }
        Task { await auto(e, m) }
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
                         studio: e.studio.isEmpty ? (g?.s ?? "") : e.studio, durSec: e.durSec > 0 ? e.durSec : SitesQuery.seconds(g?.du ?? 0))
    }

    func auto(_ e: BrowseEntry, _ m: AppModel) async {
        guard busy == nil else { return }
        if e.itemKey == nil && e.workKey == nil, let p = e.page { sitePlay = SitePlayItem(page: p, title: e.title, thumb: e.poster); return }
        busy = e.id
        defer { busy = nil }
        let it = await item(e, m)
        if let it {
            let s = await WatchFeed.shared.streams(it, AddonStore.shared)
            if s.contains(where: { canPlay($0) }) { pushItem = it; return }
        }
        if let p = e.page { sitePlay = SitePlayItem(page: p, title: e.title, thumb: e.poster); return }
        guard let q = siteQuery(e, m) else { openPage(e, it); return }
        let hits = await SitesNet.searchAll(q, sites: SitesPrefs.shared.enabled)
        switch WatchBrowse.pick(hasPlayableStream: false, bestSiteScore: hits.first?.score) {
        case .site: if let h = hits.first { sitePlay = SitePlayItem(page: h.page, title: h.title, thumb: h.thumb) }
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
        if let p = e.page { sitePlay = SitePlayItem(page: p, title: e.title, thumb: e.poster); return }
        if let q = siteQuery(e, m) { pushSites = q } else { m.flash("ما أدوّر في المواقع لعمل ممثلاته مو مؤكد عمرهن") }
    }

    func openPage(_ e: BrowseEntry, _ it: WatchItem?) {
        if let wk = e.workKey { pushWork = wk }
        else if let it { pushLinks = it }
        else if let k = e.itemKey, let it = known(k) { pushLinks = it }
        else if let p = e.page { sitePlay = SitePlayItem(page: p, title: e.title) }
    }

    func toggleQueue(_ e: BrowseEntry, _ m: AppModel) {
        if let k = e.itemKey, let it = known(k) { WatchQueue.shared.toggle(it) }
        else if let g = work(e.workKey, m) { QuickEdit.toggleQueue(m, g) }
    }

    func toggleSeen(_ e: BrowseEntry, _ m: AppModel) {
        if let g = work(e.workKey, m) { QuickEdit.toggleSeen(m, g) }
        else if let k = e.itemKey, let it = known(k) { WatchHistory.shared.markDone(it, !e.seen) }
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
            .navigationDestination(item: $smart.pushWork) { k in RouteView(r: .work(k)).themedScreen() }
            .fullScreenCover(item: $smart.sitePlay) { p in SitePlayerView(item: p) }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
                .overlay { PhotoView(ref: e.poster, trusted: e.workKey == nil || e.itemKey != nil) }
                .overlay { if e.seen && !busy { Color.black.opacity(0.35) } }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        if e.cached { badge("جاهز", bg: Theme.gold, fg: .black) }
                        if e.quality > 0 { badge(WatchBrowse.qualityLabel(e.quality)) }
                        if e.sources.contains(.site), let p = e.page, let sid = SiteCatalog.byHost(URL(string: p)?.host ?? "")?.name ?? Optional("موقع") { badge(sid) }
                    }.padding(6)
                }
                .overlay(alignment: .topTrailing) {
                    if e.seen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.gold).padding(6) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if e.durSec > 0 { badge(fmtTime(Double(e.durSec))).environment(\.layoutDirection, .leftToRight).padding(6) }
                }
                .overlay(alignment: .bottom) {
                    if e.progress > 0 { ProgressView(value: e.progress).tint(Theme.gold).environment(\.layoutDirection, .leftToRight) }
                }
                .overlay { if busy { ZStack { Color.black.opacity(0.55); ProgressView().tint(.white) } } }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(e.title.isEmpty ? "بدون عنوان" : e.title).font(Theme.font(12.5, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
            let sub = [names, String(e.date.prefix(10))].filter { !$0.isEmpty }.joined(separator: " · ")
            if !sub.isEmpty { Text(sub).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(1) }
        }
        .contentShape(Rectangle())
    }
    func badge(_ t: String, bg: Color = .black.opacity(0.65), fg: Color = .white) -> some View {
        Text(t).font(Theme.font(10.5, .bold)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(bg, in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(fg)
    }
}

/// شبكة كروت مع القائمة (ضغطة مطوّلة) — تُستخدم في المتصفح والبحث.
struct BrowseGrid: View {
    @Environment(AppModel.self) private var model
    let entries: [BrowseEntry]
    let names: [String: String]
    let smart: WatchSmartPlay
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12)], spacing: 16) {
            ForEach(entries.uniqued) { e in
                Button { smart.play(e, model) } label: {
                    BrowseCard(e: e, names: e.performerIds.prefix(2).compactMap { names[$0] }.joined(separator: " · "), busy: smart.busy == e.id)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { Task { await smart.auto(e, model) } } label: { Label("شغّل أفضل مصدر", systemImage: "play.fill") }
                    Menu {
                        if e.workKey != nil || e.itemKey != nil {
                            Button { Task { await smart.links(e, model) } } label: { Label("ريل ديبريد والإضافات", systemImage: "bolt") }
                        }
                        Button { smart.sites(e, model) } label: { Label("من المواقع", systemImage: "globe") }
                    } label: { Label("اختر المصدر", systemImage: "list.bullet") }
                    if e.page == nil || e.workKey != nil {
                        Button { smart.toggleQueue(e, model) } label: { Label(e.queued ? "شيله من «للمشاهدة»" : "أضفه لـ«للمشاهدة»", systemImage: e.queued ? "bookmark.slash" : "bookmark") }
                        Button { smart.toggleSeen(e, model) } label: { Label(e.seen ? "ما شفته" : "علّمه شفته", systemImage: e.seen ? "eye.slash" : "checkmark.circle") }
                    }
                    Button { smart.openPage(e, nil) } label: { Label("صفحة العمل", systemImage: "info.circle") }
                }
            }
        }.padding(.horizontal, 16)
    }
}

// MARK: الفلترة

struct BrowseFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    let tab: BrowseTab
    @Binding var filter: BrowseFilter
    let base: [BrowseEntry]
    let names: [String: String]
    @AppStorage("watch_ask_source") private var askSource = false

    var body: some View {
        let studios = WatchBrowse.studios(base, max: 30)
        let tags = WatchBrowse.tags(base, max: 30)
        let counts: [String: Int] = {
            var c: [String: Int] = [:]
            for e in base { for p in e.performerIds where names[p] != nil { c[p, default: 0] += 1 } }
            return c
        }()
        let perf: [String] = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(30).map(\.key)
        NavigationStack {
            Form {
                SwiftUI.Section("المصدر") {
                    Picker("المصدر", selection: $filter.source) { ForEach(BrowseSource.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                }
                SwiftUI.Section("الجودة") {
                    Picker("الجودة", selection: $filter.quality) { ForEach([0, 720, 1080, 2160], id: \.self) { Text(WatchBrowse.qualityLabel($0)).tag($0) } }.pickerStyle(.segmented)
                }
                SwiftUI.Section {
                    Picker("المدة", selection: $filter.dur) { ForEach(BrowseDur.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("التاريخ", selection: $filter.date) { ForEach(BrowseDate.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("الترتيب", selection: $filter.sort) { ForEach(BrowseSort.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Toggle("ما شفته بس", isOn: $filter.unseen)
                    Toggle("جاهز في ريل ديبريد", isOn: $filter.cached)
                }
                if !perf.isEmpty {
                    SwiftUI.Section("الممثلات") {
                        if filter.performers.count >= 2 { Toggle("كلهن مع بعض في نفس العمل", isOn: $filter.allPerformers) }
                        ForEach(perf, id: \.self) { id in
                            let on = filter.performers.contains(id)
                            let n = counts[id] ?? 0
                            Button {
                                if on { filter.performers.removeAll { $0 == id } } else { filter.performers.append(id) }
                            } label: {
                                HStack { Text(names[id] ?? id); Spacer(); Text("\(n)").foregroundStyle(Theme.muted); if on { Image(systemName: "checkmark").foregroundStyle(Theme.gold) } }
                            }.foregroundStyle(.primary)
                        }
                    }
                }
                if !studios.isEmpty {
                    SwiftUI.Section("الاستديو") {
                        Picker("الاستديو", selection: $filter.studio) {
                            Text("الكل").tag("")
                            ForEach(studios, id: \.value) { Text("\($0.value) (\($0.count))").tag($0.value) }
                        }
                    }
                }
                if !tags.isEmpty {
                    SwiftUI.Section("الوسوم") {
                        ForEach(tags, id: \.value) { t in
                            let on = filter.tags.contains { $0.caseInsensitiveCompare(t.value) == .orderedSame }
                            Button {
                                if on { filter.tags.removeAll { $0.caseInsensitiveCompare(t.value) == .orderedSame } } else { filter.tags.append(t.value) }
                            } label: { HStack { Text("#" + t.value); Spacer(); if on { Image(systemName: "checkmark").foregroundStyle(Theme.gold) } } }
                                .foregroundStyle(.primary)
                        }
                    }
                }
                SwiftUI.Section {
                    Toggle("اسألني كل مرة", isOn: $askSource)
                } header: { Text("التشغيل") } footer: { Text("مقفّل: ضغطة وحدة تشغّل أفضل مصدر (رابط جاهز من ريل ديبريد/الإضافات، وإلا أقرب نتيجة من المواقع).") }
            }
            .navigationTitle("فلترة «\(tab.title)»").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) { Button("امسح") { let s = filter.sort; filter = WatchBrowse.defaultFilter(tab); filter.sort = s } }
            }
        }
        .presentationDetents([.medium, .large])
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
            Picker("المصدر", selection: $src) {
                Text("الإضافات").tag(0); Text("المكتبة").tag(1); Text("المواقع").tag(2)
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
            switch src {
            case 0: WatchResultsView(query: query)
            case 1: library
            default: sites
            }
        }
        .background(Theme.bg)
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
        let entries: [BrowseEntry] = ws.map { g in
            var e = BrowseEntry(id: "w:" + g.key, title: g.t)
            e.date = g.date; e.durSec = BrowseBuild.seconds(g.du); e.performerIds = g.who.map(\.id); e.studio = g.s; e.tags = g.tg
            e.rating = Double(g.r); e.seen = g.seen; e.queued = g.q; e.sources = [.library]; e.poster = g.p; e.workKey = g.key
            e.quality = WatchAvail.shared.map[g.key]?.q ?? 0
            return e
        }
        let names = Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return ScrollView {
            if entries.isEmpty { Text("ما لقيت شي في مكتبتك").foregroundStyle(Theme.muted).padding(30) }
            BrowseGrid(entries: entries, names: names, smart: smart).padding(.vertical, 8)
        }
    }

    /// المواقع: لازم النص فيه اسم ممثلة من مكتبتك وكلهن فوق 18 مؤكد، وإلا ما ندوّر (نفس بوابة المواقع).
    @ViewBuilder var sites: some View {
        let nq = normTitle(query)
        let named = model.performers.filter { p in let n = normTitle(p.name); return !n.isEmpty && nq.contains(n) }
        if named.isEmpty || named.contains(where: \.isMinor) {
            Text(named.isEmpty ? "اكتب اسم ممثلة من مكتبتك (فوق 18 مؤكد) عشان أدوّر لك في المواقع." : "ما أدوّر في المواقع لهالاسم.")
                .font(Theme.font(13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(30).frame(maxHeight: .infinity, alignment: .top)
        } else {
            let exact = named.first.map { normTitle($0.name) == nq } ?? false
            SitesResultsView(query: SiteQuery(title: exact ? "" : query, performers: named.map(\.name)))
        }
    }
}
