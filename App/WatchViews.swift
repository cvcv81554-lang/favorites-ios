import SwiftUI
import AVKit
import FavCore

// واجهات «المشاهدة» — مرتبة حول ممثلاتك ومكتبتك. كل الرفوف تُحسب في الخلفية، والبطاقات تقرأ قواميس جاهزة.

// MARK: الرفوف (تُحسب في الخلفية)

struct WatchPick: Sendable { let item: WatchItem; let reason: String }
struct CollectionShelf: Sendable, Identifiable { let pid: String; let name: String; let seen: Int; let total: Int; let left: [WatchItem]; var id: String { pid } }
struct StudioShelf: Sendable, Identifiable { let name: String; let items: [WatchItem]; var id: String { name } }

struct WatchShelves: Sendable {
    var tonight: WatchPick?
    var complete: [CollectionShelf] = []
    var firsts: [WatchItem] = []
    var pairs: [WatchItem] = []
    var studios: [StudioShelf] = []
    var notInLib: [WatchItem] = []
    var week: [WatchItem] = []
    var topUnseen: [WatchItem] = []
    var short: [WatchItem] = []
    var fourK: [WatchItem] = []
    var counts: [String: Int] = [:]
}

/// قائمة بلا تكرار: SwiftUI يوقف التطبيق (SIGTRAP) إذا تكرر نفس المعرّف داخل Lazy stack/grid.
extension Array {
    func uniq<K: Hashable>(_ k: (Element) -> K) -> [Element] { var s = Set<K>(); return filter { s.insert(k($0)).inserted } }
}
extension Array where Element: Identifiable { var uniqued: [Element] { uniq { $0.id } } }
extension Array where Element: Hashable { var distinct: [Element] { uniq { $0 } } }

/// أيام منذ تاريخ yyyy-mm-dd (بدون DateFormatter: كان يُنشأ لكل كرت).
func daysAgo(_ d: String) -> Int? {
    let p = d.prefix(10).split(separator: "-")
    guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let dd = Int(p[2]),
          let x = Calendar.current.date(from: DateComponents(year: y, month: m, day: dd)) else { return nil }
    return Calendar.current.dateComponents([.day], from: x, to: Date()).day
}

func makeShelves(_ raw: [WatchItem], snap: WatchSnapshot, done: Set<String>, followed: [String], availQ: [String: Int]) -> WatchShelves {
    var s = WatchShelves()
    var keys = Set<String>()
    let pool = raw.filter { keys.insert($0.key).inserted }
    func isSeen(_ it: WatchItem) -> Bool { done.contains(it.key) || (it.workKey.flatMap { snap.works[$0]?.seen } ?? false) }
    func rating(_ it: WatchItem) -> Double { it.performerIds.compactMap { snap.perf[$0]?.rating }.max() ?? 0 }
    func fav(_ it: WatchItem) -> Bool { it.performerIds.contains { snap.perf[$0]?.fav == true } }
    let unseen = pool.filter { !isSeen($0) }
    for it in pool { for p in it.performerIds { s.counts[p, default: 0] += 1 } }

    // شاشة الليلة: مفضلاتك + الجديد + قائمتك، مع تنويع يومي
    let day = Int(Date().timeIntervalSince1970 / 86400)
    var best: (Double, WatchItem)?
    for it in unseen {
        var sc = rating(it) * 2 + (fav(it) ? 1 : 0)
        if let a = daysAgo(it.date) { sc += a <= 14 ? 1.5 : a <= 60 ? 0.7 : 0 }
        if let wk = it.workKey, snap.works[wk]?.q == true { sc += 1.2 }
        var h = Hasher(); h.combine(day); h.combine(it.key); sc += Double(abs(h.finalize() % 1000)) / 1000 * 0.9
        if best == nil || sc > best!.0 { best = (sc, it) }
    }
    if let b = best?.1 {
        var why: [String] = []
        if let n = b.performerIds.compactMap({ snap.perf[$0] }).max(by: { $0.rating < $1.rating }) { why.append(n.fav ? "\(n.name) من مفضلاتك" : "لـ\(n.name)") }
        if let a = daysAgo(b.date), a >= 0, a <= 30 { why.append(a == 0 ? "نزل اليوم" : "نزل قبل \(a) يوم") }
        if let wk = b.workKey, snap.works[wk]?.q == true { why.append("في قائمتك للمشاهدة") }
        if why.count < 2 { why.append("ما شفته") }
        s.tonight = WatchPick(item: b, reason: why.joined(separator: "، "))
    }

    // تكمّل مجموعتها
    var byP: [String: [WatchItem]] = [:]
    for it in pool { for p in it.performerIds { byP[p, default: []].append(it) } }
    let shelves: [CollectionShelf] = byP.compactMap { pid, l in
        guard let p = snap.perf[pid] else { return nil }
        let left = l.filter { !isSeen($0) }
        let seen = l.count - left.count
        guard seen >= 1, (1...8).contains(left.count) else { return nil }
        return CollectionShelf(pid: pid, name: p.name, seen: seen, total: l.count, left: sortedByDate(left))
    }
    s.complete = Array(shelves.sorted { (snap.perf[$0.pid]?.rating ?? 0) > (snap.perf[$1.pid]?.rating ?? 0) }.prefix(4))

    // بداياتهن: أقدم عمل متاح لكل ممثلة
    let firsts: [WatchItem] = byP.compactMap { _, l in
        let dated = l.filter { !$0.date.isEmpty }
        guard dated.count >= 2, let first = dated.min(by: { $0.date < $1.date }), !isSeen(first) else { return nil }
        return first
    }
    s.firsts = Array(firsts.uniq { $0.key }.sorted { rating($0) > rating($1) }.prefix(15))

    s.pairs = Array(unseen.filter { $0.performerIds.count >= 2 }.prefix(20))
    s.notInLib = Array(pool.filter { $0.workKey == nil && !isSeen($0) }.prefix(60))
    s.week = unseen.filter { (daysAgo($0.date) ?? 999) <= 7 }
    s.topUnseen = Array(unseen.sorted { (rating($0), $0.date) > (rating($1), $1.date) }.prefix(30))
    s.short = unseen.filter { it in
        let du = it.workKey.flatMap { snap.works[$0]?.du } ?? 0
        return du > 0 && du <= 20
    }
    s.fourK = unseen.filter { it in (it.workKey.flatMap { availQ[$0] } ?? 0) >= 2160 }

    var seenStudios = Set<String>()
    for st in followed {
        let n = norm(st).replacingOccurrences(of: " ", with: "")
        guard n.count >= 3, seenStudios.insert(n).inserted else { continue }
        let l = unseen.filter { norm($0.studio).replacingOccurrences(of: " ", with: "") == n || normTitle($0.title).replacingOccurrences(of: " ", with: "").hasPrefix(n) }
        if l.count >= 2 { s.studios.append(StudioShelf(name: st, items: l)) }
        if s.studios.count >= 3 { break }
    }
    return s
}

// MARK: الشاشة الرئيسية

struct WatchHomeView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    @State private var feed = WatchFeed.shared
    @State private var index = WatchIndex.shared
    @State private var hist = WatchHistory.shared
    @State private var scan = WatchScan.shared
    @State private var recGen = 0
    @State private var queue = WatchQueue.shared
    @State private var dls = WatchDownloads.shared
    @AppStorage("watch_all") private var showAll = false
    @AppStorage("watch_incog") private var incognito = false
    @State private var shelves = WatchShelves()
    @State private var ready = false
    @State private var q = ""
    @State private var searchFor: String?
    @State private var manage = false
    // المتصفح: التبويب، فلاتر كل تبويب، العروض المحفوظة، الكروت (تُبنى في الخلفية)
    @AppStorage("watch_tab") private var tabId = BrowseTab.forYou.rawValue
    @AppStorage("watch_views") private var viewsData = Data()
    @AppStorage("watch_ask_source") private var askSource = false
    @State private var filters: [String: BrowseFilter] = [:]
    @State private var activeView: String?
    @State private var base: [BrowseEntry] = []
    @State private var shown: [BrowseEntry] = []
    @State private var baseGen = 0
    @State private var building = true
    // «من المواقع»: النتايج والعلامات واللي لقاه لحاله، ونوع اللي ينعرض
    @State private var fetch = SiteFetch.shared
    @State private var marks = SiteStore.shared
    @State private var siteNews = SiteNewsStore.shared
    @State private var prefs = SitesPrefs.shared
    @AppStorage("sites_kind") private var kindId = WatchBrowse.SiteKindFilter.full.rawValue
    @AppStorage("sites_hd") private var siteHd = false
    @State private var oneSite = ""
    @State private var sitesManager = false
    @State private var kinds: [WatchBrowse.SiteKindFilter: [BrowseEntry]] = [:]
    @State private var siteCounts: [BrowseFacet] = []
    @State private var savedSites: [BrowseEntry] = []
    /// اللي في الشبكة. نزل بين البطاقات = كل وحدة تبقى مكانها والجديد بعدها، لين يغيّر اختياره أو يضغط «نتايج جديدة».
    @State private var hold = ListHold()
    @State private var settling = 0
    /// التبويب والفلتر اللي انحسبت لهم [base] و[shown] و[kinds]: قائمة تبويب ثاني ما توقف مكان قائمة هذا.
    @State private var baseFor = ""
    @State private var shownFor = ""
    @State private var kindsFor = ""
    @State private var round = 0
    @State private var away = false
    @State private var moved = false
    /// جديد فوق الشبكة (رفوف، ترشيح الليلة) وصل وهو نازل: ينتظر معها.
    @State private var laterShelves: WatchShelves?
    @State private var shelvesWait = false
    @State private var fresh: [WatchItem] = []
    /// مفضلاته اللي فتح عليها «من المواقع»: تقييم أو مزامنة ما تبدّلهن وهو يتصفّح.
    @State private var siteFavs: [String] = []
    @State private var browseShelves: [BrowseShelf] = []
    @State private var filtering = false
    @State private var naming = false
    @State private var newName = ""
    @State private var smart = WatchSmartPlay()
    @State private var moments = MomentStore.shared
    @State private var momentSite: MomentsView.Start?
    @State private var momentItem: MomentsView.Start?
    @State private var session: SessionTime?

    var tab: BrowseTab { BrowseTab.of(tabId) }
    var filter: BrowseFilter { filters[tab.rawValue] ?? WatchBrowse.defaultFilter(tab) }
    var views: [WatchSavedView] { WatchBrowse.decode(viewsData) }
    var filterBinding: Binding<BrowseFilter> { Binding(get: { filter }, set: { setFilter($0) }) }
    func setFilter(_ f: BrowseFilter) { filters[tab.rawValue] = f; activeView = nil }
    var adults: [Performer] {
        model.performers.filter { !$0.isMinor && !$0.name.isEmpty }.sorted { ($0.fav ? 1 : 0, $0.rating) > ($1.fav ? 1 : 0, $1.rating) }
    }
    var favIds: [String] { adults.filter { $0.fav || $0.rating >= 4 }.map(\.id) }
    private var homeFavs: [String] {
        let ok = siteFavs.filter { model.performer($0)?.isMinor == false }
        return ok.isEmpty ? favIds : ok
    }
    var names: [String: String] { Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }) }
    /// الممثلات اللي نجيب نتايجهن من المواقع لهالتبويب.
    var wantedSites: [String] {
        switch tab {
        case .performers: return Array(filter.performers.prefix(4))
        case .sites: return Array((filter.performers.isEmpty ? homeFavs : filter.performers).prefix(6))
        default: return []
        }
    }
    var buildKey: String {
        [tab.rawValue, "\(index.snap?.sig ?? 0)", "\(feed.items.count)", "\(scan.fresh.count)", "\(hist.rev)", "\(queue.updated)",
         "\(model.works.count)", filter.performers.joined(separator: ","), "\(fetch.rev)", "\(marks.rev)",
         shelves.tonight?.item.key ?? "", "\(shelves.topUnseen.count)"].joined(separator: "|")
    }

    var kind: WatchBrowse.SiteKindFilter { .init(rawValue: kindId) ?? .full }
    /// أفضل ترتيب الحين: «من المواقع» حسب نوعه، والباقي كما هو.
    private var best: [BrowseEntry] { tab != .sites ? shown : kind == .saved ? savedSites : kinds[kind] ?? [] }
    private var dataKey: String { "\(tab.rawValue)|\(filter.performers.joined(separator: ","))" }
    private var listKey: String { "\(tab.rawValue)|\(filter.hashValue)|\(tab == .sites ? "\(kindId)|\(siteHd)|\(oneSite)" : "")|\(round)" }
    /// اللي في الشبكة.
    var gridEntries: [BrowseEntry] { hold.key == listKey ? hold.shown : best }
    /// نزل بين البطاقات: ما يتحرك شي من تحته.
    private var holding: Bool { moved && !gridEntries.isEmpty }
    var plain: Bool { filter == WatchBrowse.defaultFilter(tab) }
    var visibleShelves: [BrowseShelf] {
        guard plain else { return [] }
        if tab == .forYou { return browseShelves }
        return tab == .sites && kind == .full ? browseShelves.filter { ["found", "sitenews", "siteold", "sitechannels"].contains($0.id) } : []
    }

    // مقسومة ثلاث طبقات: المحتوى، ثم الشاشات اللي تنفتح، ثم الشغل اللي بالخلفية
    var body: some View {
        steady
        .task {
            prefs.adopt()
            hist.importProgress(model)
            await RealDebrid.shared.discoverKey(store)
            await index.refresh(model)
            if feed.items.isEmpty { await feed.rebuild() }
            await recompute()
            await feed.load(store)
            await recompute()
            ready = true
            UserSites.shared.tick()
        }
        .task(id: buildKey) { await rebuildEntries() }
        .task(id: "\(baseGen)|\(filter.hashValue)|\(tab.rawValue)") { await applyFilter() }
        .onChange(of: siteHd) { regroup() }
        .onChange(of: oneSite) { regroup() }
        .task(id: sitesKey) { fetchSites() }
        .task(id: shelvesKey) { await rebuildShelves() }
        .task(id: tab.rawValue) { await dailyLook() }
        .onDisappear { fetch.stop() }
        .onChange(of: showAll) { Task { await feed.rebuild(); await recompute() } }
        .onChange(of: index.snap?.sig) { Task { await feed.rebuild(); await recompute() } }
    }
    /// متى يوقف ترتيب القائمة ومتى يتجدد.
    private var steady: some View {
        screens
        .onChange(of: away) { _, v in if v { moved = true } }
        .onChange(of: listKey) { release() }
        .onChange(of: scan.fresh.count, initial: true) { _, n in if !holding || n < fresh.count { fresh = scan.fresh } }
        .onChange(of: tab, initial: true) { siteFavs = tab == .sites ? Array(favIds.prefix(6)) : [] }
        .onChange(of: favIds.isEmpty) { if siteFavs.isEmpty, tab == .sites { siteFavs = Array(favIds.prefix(6)) } }
        .onChange(of: sitesManager) { _, open in if !open { prefs.adopt() } }
    }

    private var sitesKey: String { [tab.rawValue, wantedSites.joined(separator: ","), prefs.asked].joined(separator: "|") }
    private var shelvesKey: String {
        let nums: [Int] = [index.snap?.sig ?? 0, hist.rev, marks.rev, siteNews.news.items.count, siteNews.news.found.count]
        return nums.map(String.init).joined(separator: "|") + prefs.asked
    }
    private func applyFilter() async {
        let b = base, f = filter, key = "\(baseFor)|\(filter.hashValue)", cap = tab == .sites ? 3000 : WatchBrowse.cap   // «من المواقع»: كل الأعمال
        let l = await Task.detached(priority: .userInitiated) { WatchBrowse.apply(b, f, cap: cap) }.value
        if !Task.isCancelled { shown = l; shownFor = key; await splitSites(); await settle(); building = false }
    }
    private func regroup() { Task { await splitSites(); await settle() } }
    /// اختيار جديد أو «نتايج جديدة»: كل اللي كان ينتظر يطلع، والقائمة بأفضل ترتيب من أولها.
    private func release() {
        moved = false
        Task { try? await Task.sleep(nanoseconds: 700_000_000); if away { moved = true } }   // بقى نازل: القائمة الجديدة ما تتحرك من تحته
        fresh = scan.fresh
        if let l = laterShelves { shelves = l; laterShelves = nil }
        if shelvesWait { shelvesWait = false; Task { await rebuildShelves(now: true) } }
        Task { await settle() }
    }
    /// [best] بقاعدة [ListHold]، في الخلفية.
    private func settle() async {
        let saved = tab == .sites && kind == .saved, now = "\(dataKey)|\(filter.hashValue)"
        guard saved || (tab == .sites ? kindsFor == "\(now)|\(siteHd)|\(oneSite)" : shownFor == now) else { return }   // قائمتها ما جت للحين
        settling &+= 1
        let gen = settling, key = listKey, moving = moved, l = best, was = hold, off = marks.marks.hidden
        let all: [BrowseEntry] = saved ? [] : base
        let h = await Task.detached(priority: .userInitiated) { () -> ListHold in
            var x = was
            x.take(l, key: key, moving: moving, all: all, hidden: off)
            return x
        }.value
        guard gen == settling, key == listKey else { return }
        if moved != moving { return await settle() }   // بدا ينزل والحساب ماشي
        hold = h
    }
    /// النظرة اليومية على مفضلاته، وهو مو في تبويب يسأل المواقع.
    private func dailyLook() async {
        guard tab != .sites, tab != .performers else { return }
        try? await Task.sleep(nanoseconds: 12_000_000_000)
        if !Task.isCancelled { await SitePrep.shared.daily(model) }
    }

    /// كاملة / مقاطع / الكل / غير مؤكدة / المحفوظة، مع عدد كل نوع.
    private var kindMenu: some View {
        let n = kinds.mapValues(\.count).merging([.saved: savedSites.count]) { _, b in b }
        func label(_ k: WatchBrowse.SiteKindFilter) -> String { (k == .all ? "كل الأنواع" : k.title) + ((n[k] ?? 0) > 0 ? " \(n[k] ?? 0)" : "") }
        return Menu {
            Picker("النوع", selection: Binding(get: { kind }, set: { kindId = $0.rawValue })) {
                ForEach(WatchBrowse.SiteKindFilter.allCases, id: \.self) { Text(label($0)).tag($0) }
            }
        } label: { MenuChip(text: label(kind), on: kind != .full) }.accessibilityIdentifier("sites.kind")
    }

    private var content: some View {
        ScrollViewReader { page in scroller
            .onChange(of: listKey) { if away { page.scrollTo("watch.top", anchor: .top) } }
            .overlay(alignment: .bottom) { if holding && (hold.fresh > 0 || shelvesWait || laterShelves != nil) { FreshPill { round += 1 } } }
        }
        .themedScreen()
    }
    private var scroller: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xl, pinnedViews: [.sectionHeaders]) {
                if incognito { Label("الوضع الخفي شغّال، ما يتسجل شي", systemImage: "eye.slash").font(Theme.font(12, .semibold)).foregroundStyle(Theme.muted).padding(.horizontal, Space.page) }
                SwiftUI.Section {
                    tabPicker
                    if tab == .forYou { forYouExtras }
                    if tab == .resume { TVNowPlayingBanner(); StaleCard(restart: restart); RunRows() }
                    ForEach(visibleShelves) { s in BrowseShelfRow(shelf: s, names: names, smart: smart) }
                    if !visibleShelves.isEmpty && !gridEntries.isEmpty { SectionHeader(title: tab == .forYou ? "كل المقترح لك" : "كل النتايج").padding(.horizontal, Space.page) }
                    statusLine
                    if tab == .sites && gridEntries.isEmpty { sitesEmpty }
                    else { BrowseGrid(entries: gridEntries, names: names, smart: smart) }
                } header: { browseBar }
            }
            .id("watch.top")
            .padding(.top, Space.xs).padding(.bottom, Space.section)
            .background(alignment: .top) { ScrollWatch(away: $away).frame(width: 1, height: 1) }
        }
        .accessibilityIdentifier("watch.scroll")
    }

    private var screens: some View {
        content
        .navigationTitle("المشاهدة")
        .searchable(text: $q, prompt: "ابحث: إضافاتك، مكتبتك، المواقع")
        .onSubmit(of: .search) { let t = q.trimmingCharacters(in: .whitespaces); if !t.isEmpty { searchFor = t } }
        .navigationDestination(item: $searchFor) { t in WatchSearchAllView(query: t).themedScreen() }
        .refreshable { round += 1; if tab == .sites { prefs.adopt(); fetch.again(); fetchSites() } else { await feed.load(store, force: true); await recompute() } }
        .toolbar {
            Menu {
                SwiftUI.Section {
                    Button { Task { await feed.load(store, force: true); await recompute() } } label: { Label("حدّث", systemImage: "arrow.clockwise") }
                    Button { Task { await scan.run(model, notify: false); await recompute() } } label: { Label("دوّر على جديد ممثلاتك", systemImage: "sparkle.magnifyingglass") }
                    Button { LinkInbox.shared.paste() } label: { Label("الصق رابط", systemImage: "doc.on.clipboard") }
                }
                SwiftUI.Section {
                    Toggle(isOn: $askSource) { Label("اسألني من وين أشغّل", systemImage: "questionmark.circle") }
                    Toggle(isOn: $showAll) { Label("اعرض كل الأعمال", systemImage: "person.2.slash") }
                    Toggle(isOn: $incognito) { Label("الوضع الخفي", systemImage: "eye.slash") }
                }
                SwiftUI.Section {
                    NavigationLink(value: Route.section("downloads")) { Label("التحميلات", systemImage: "arrow.down.circle") }
                    Button { manage = true } label: { Label("إدارة الإضافات", systemImage: "puzzlepiece.extension") }
                    Button { sitesManager = true } label: { Label("إدارة المواقع", systemImage: "globe") }
                }
            } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات المشاهدة").accessibilityIdentifier("watch.menu")
        }
        .sheet(isPresented: $manage, onDismiss: { Task { await feed.load(store, force: true); await recompute() } }) { NavigationStack { AddonsManagerView().themedScreen() } }
        .sheet(isPresented: $sitesManager) { NavigationStack { SitesSettingsView() } }
        .sheet(isPresented: $filtering) {
            BrowseFilterSheet(tab: tab, filter: filterBinding, base: base, names: names,
                              site: tab == .sites ? SiteFilterExtras(hd: $siteHd, site: $oneSite, kind: kind, sites: siteCounts) : nil, save: saveSoon)
        }
        .alert("احفظ هالعرض", isPresented: $naming) {
            TextField("الاسم", text: $newName)
            Button("احفظ") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                viewsData = WatchBrowse.encode(WatchBrowse.save(views, WatchSavedView(name: n, tab: tab, filter: filter)))
                activeView = n
            }
            Button("إلغاء", role: .cancel) {}
        } message: { Text("يطلع لك في «عروضي» بنفس التبويب والفلاتر والترتيب.") }
        .watchSheets()
        .watchSmartPlay(smart)
        .fullScreenCover(item: $momentSite) { s in MomentPlayer(item: s.item, at: s.at) }
        .navigationDestination(item: $momentItem) { s in MomentPlayer(item: s.item, at: s.at).themedScreen() }
        .onAppear { StaleCenter.shared.offer(model) }
        .sheet(item: $session) { t in
            NavigationStack { SessionSheet(time: t, inputs: inputs(), names: names) { smart.run($0, title: "جلسة \(t.minutes) دقيقة", model) } }.environment(model)
        }
    }

    // MARK: المتصفح

    /// السطر الأول وين أنا، والثاني وش أشوف (يثبت فوق وأنت تنزل). باقي الفلاتر داخل «فلترة»، والأماكن في رف «لك» وزر «المزيد».
    var browseBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChipRow {
                ForEach(BrowseTab.allCases) { t in
                    Chip(text: t.title, on: t == tab) { tabId = t.rawValue; activeView = nil }
                }
            }
            ChipRow {
                let n = sheetCount
                pill(n > 0 ? "فلترة (\(n))" : "فلترة", on: n > 0, icon: "line.3.horizontal.decrease") { filtering = true }
                Menu {
                    Picker("الترتيب", selection: Binding(get: { filter.sort }, set: { var f = filter; f.sort = $0; setFilter(f) })) {
                        ForEach(BrowseSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: { MenuChip(text: filter.sort.title) }.accessibilityLabel("الترتيب: \(filter.sort.title)")
                if tab == .sites { kindMenu }
                pill("ما شفته", on: filter.unseen) { var f = filter; f.unseen.toggle(); setFilter(f) }
                if tab != .sites { pill("جاهز", on: filter.cached) { var f = filter; f.cached.toggle(); setFilter(f) } }
                if tab != .forYou { WatchPlaces(style: .menu, views: views, active: activeView, open: openView, remove: removeView) }
            }
        }
        .padding(.bottom, Space.xs)
        .background(Theme.bg)
    }

    /// كم اختيار مفعّل داخل «فلترة» (اللي له زر فوق ما ينحسب).
    private var sheetCount: Int {
        var n = filter.activeCount
        if filter.unseen { n -= 1 }
        if tab != .sites { return filter.cached ? n - 1 : n }
        if siteHd { n += 1 }
        return oneSite.isEmpty ? n : n + 1
    }
    private func openView(_ v: WatchSavedView) {
        let t = BrowseTab.of(v.tab)
        tabId = t.rawValue; filters[t.rawValue] = v.filter; activeView = v.name
    }
    private func removeView(_ v: WatchSavedView) {
        viewsData = WatchBrowse.encode(views.filter { $0.name != v.name })
        if activeView == v.name { activeView = nil }
    }
    /// التسمية تنفتح بعد ما يتقفل شيت الفلترة.
    private func saveSoon() {
        newName = WatchBrowse.autoName(tab, filter)
        Task { try? await Task.sleep(nanoseconds: 600_000_000); naming = true }
    }

    func pill(_ t: String, on: Bool, icon: String? = nil, _ act: @escaping () -> Void) -> some View {
        Button { Haptic.select(); act() } label: { MenuChip(text: t, icon: icon, on: on, chevron: false) }.buttonStyle(PressScale())
    }
    func quickToggle(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View { pill(t, on: on, act) }

    /// اختيار داخل التبويب: الممثلات (أكثر من وحدة)، الاستديو، أو الثنائي.
    @ViewBuilder var tabPicker: some View {
        switch tab {
        case .performers, .sites:
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Space.m) {
                    ForEach(Array(adults.prefix(60))) { p in
                        let on = filter.performers.contains(p.id)
                        Button {
                            var f = filter
                            if on { f.performers.removeAll { $0 == p.id } } else { f.performers.append(p.id) }
                            f.allPerformers = false
                            setFilter(f)
                        } label: {
                            VStack(spacing: 6) {
                                Avatar(p: p, size: 64).opacity(filter.performers.isEmpty || on ? 1 : 0.55).overlay { if on { Circle().stroke(Theme.gold, lineWidth: 2.5) } }
                                Text(p.name).font(Theme.font(12, on ? .semibold : .regular)).foregroundStyle(on ? Theme.text : Theme.muted).lineLimit(1).frame(width: 76)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, Space.page)
            }
            if tab == .performers, filter.performers.count == 1, let id = filter.performers.first {
                NavigationLink(value: Route.watchPerformer(id)) {
                    LinkChip(text: "دوّر عنها في كل إضافاتك", icon: "sparkle.magnifyingglass")
                }.buttonStyle(PressScale()).padding(.horizontal, Space.page)
            }
        case .studios:
            let st = WatchBrowse.studios(base, max: 40)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(st, id: \.value) { s in
                        let on = filter.studio.caseInsensitiveCompare(s.value) == .orderedSame
                        quickToggle("\(s.value)، \(s.count)", on: on) { var f = filter; f.studio = on ? "" : s.value; setFilter(f) }
                    }
                }.padding(.horizontal, Space.page)
            }
        case .duos:
            let byId = Dictionary(adults.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let ds = WatchBrowse.duos(base, allowed: Set(byId.keys))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ds, id: \.self) { d in
                        let on = filter.allPerformers && Set(filter.performers) == [d.a, d.b]
                        quickToggle("\(byId[d.a]?.name ?? "") و \(byId[d.b]?.name ?? "")، \(d.count)", on: on) {
                            var f = filter
                            if on { f.performers = []; f.allPerformers = false } else { f.performers = [d.a, d.b]; f.allPerformers = true }
                            setFilter(f)
                        }
                    }
                }.padding(.horizontal, Space.page)
            }
        default: EmptyView()
        }
    }

    /// «لك»: الترشيح الأول، الجديد من الفحص، لحظاتك وملخص الأسبوع (الباقي صار تبويبات وفلاتر).
    @ViewBuilder var forYouExtras: some View {
        StaleCard(restart: restart)
        if let t = shelves.tonight { TonightHero(pick: t).padding(.horizontal, Space.page) }
        else if (!ready || laterShelves != nil) && !store.entries.isEmpty { SkeletonHero().padding(.horizontal, Space.page) }
        WatchPlaces(style: .shelf, views: views, active: activeView, open: openView, remove: removeView)
        SessionStrip { session = $0 }
        RunRows()
        freshBanner
        momentsRow
        statsCard
        if !shelves.notInLib.isEmpty {
            NavigationLink { WatchGridView(title: "مو في مكتبتك", items: shelves.notInLib, note: "أعمال لممثلاتك ما سجلتها — اضغط مطوّل وأضفها لمكتبتك").themedScreen() } label: {
                NavRowFace(icon: "tray.and.arrow.down", title: "\(shelves.notInLib.count) عمل لممثلاتك", note: "مو في مكتبتك، شفها وأضف اللي تبغى")
            }.buttonStyle(PressScale()).padding(.horizontal, Space.page)
        }
        if store.entries.isEmpty {
            Button { manage = true } label: { NavRowFace(icon: "puzzlepiece.extension", title: "أضف إضافاتك", note: "ملف إضافات Nuvio أو رابط Stremio. للحين تشوف مكتبتك والمواقع") }
                .buttonStyle(PressScale()).padding(.horizontal, Space.page)
        }
    }

    @ViewBuilder var statusLine: some View {
        if tab != .sites, shown.isEmpty, !building {
            VStack(spacing: 0) {
                EmptyNote(icon: tab == .watchlist ? "bookmark" : tab == .resume ? "play.circle" : tab == .duos ? "person.2" : "film.stack", title: statusText)
                if filter.activeCount > 0 { clearFilters.buttonStyle(.quiet) }
            }.padding(.horizontal, Space.page)
        } else {
            HStack {
                if (building && shown.isEmpty) || (tab == .sites && kind != .saved && fetch.busy) { ProgressView().controlSize(.small) }
                Text(statusText).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                Spacer()
                if shown.isEmpty && filter.activeCount > 0 && !building { clearFilters.font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 44) }
            }.padding(.horizontal, Space.page)
        }
    }
    private var clearFilters: some View {
        Button("امسح الفلاتر") { var f = WatchBrowse.defaultFilter(tab); f.sort = filter.sort; setFilter(f) }
    }

    var statusText: String {
        if tab == .sites {
            let n = gridEntries.count
            if kind == .saved { return n == 0 ? "" : "\(n) محفوظة" }
            return n == 0 ? (fetch.busy ? "أدوّر في \(prefs.enabled.count) موقع…" : "") : "\(n) عمل" + (fetch.busy ? "، أجيب المزيد…" : "")
        }
        if building && shown.isEmpty { return "أجهّز…" }
        if shown.isEmpty {
            if filter.activeCount > 0 { return "ما فيه شي يطابق الفلاتر" }
            switch tab {
            case .resume: return "ما فيه شي وقفت في نصه"
            case .watchlist: return "«للمشاهدة» فاضية. اضغط مطوّل على أي عمل وأضفه"
            case .sites: return "أدوّر في المواقع… اختر ممثلة من فوق لو طال"
            case .duos: return "ما لقيت ثنائيات"
            default: return "ما فيه شي هنا للحين"
            }
        }
        let n = shown.count >= WatchBrowse.cap ? "\(shown.count)+" : "\(shown.count)"
        return "\(n) عمل، " + (askSource ? "يسألك قبل التشغيل" : "اضغط وأشغّل لك أفضل مصدر، مطوّل للخيارات")
    }

    /// «من المواقع» فاضي: ليش، وزر واحد يحلّه.
    @ViewBuilder var sitesEmpty: some View {
        let others = shown.count
        if prefs.enabled.isEmpty {
            EmptyStateView(icon: "globe", title: "المواقع مقفّلة", message: "اختر المواقع اللي أدوّر فيها.", actionTitle: "اختر مواقعك") { sitesManager = true }
        } else if kind == .saved {
            EmptyStateView(icon: "bookmark", title: "ما حفظت شي للحين", message: "اضغط مطوّل على أي فيديو من المواقع واختر «أضفه للمشاهدة».", actionTitle: "الأعمال الكاملة") { kindId = "full" }
        } else if others > 0 {
            EmptyStateView(icon: "line.3.horizontal.decrease", title: fetch.busy ? "أتأكد من النتايج…" : "ما فيه شي هنا بهذا الاختيار",
                           message: "فيه \(others) نتيجة ثانية: قصيرة أو جودتها أقل أو ما تأكدت إنها لها.", actionTitle: "اعرض الكل") {
                oneSite = ""
                kindId = kinds[.all]?.isEmpty != false && kinds[.maybe]?.isEmpty == false ? "maybe" : "all"
                if kinds[.all]?.isEmpty != false && kinds[.maybe]?.isEmpty != false { siteHd = false }
            }
        } else if filter.activeCount > 0 && !fetch.busy {
            EmptyStateView(icon: "line.3.horizontal.decrease", title: "ما فيه شي يطابق الفلاتر", message: "") {}
        } else if !fetch.busy && !building {
            let blocked = prefs.health.values.filter { $0.state == .blocked || $0.state == .offline }.count
            EmptyStateView(icon: "globe", title: wantedSites.isEmpty ? "اختر ممثلة من فوق" : "ما لقيت شي",
                           message: blocked >= 3 ? "\(blocked) مواقع ما فتحت، غالبًا محجوبة عن شبكتك. شغّل الـVPN وجرّب." : "جرّب ممثلة ثانية أو شغّل مواقع أكثر.",
                           actionTitle: "جرّب مرة ثانية") { fetch.again(); fetchSites() }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: Space.m)], spacing: Space.l) {
                ForEach(0..<6, id: \.self) { _ in RoundedRectangle(cornerRadius: Radius.m).fill(Theme.surface).aspectRatio(16 / 9, contentMode: .fit) }
            }.padding(.horizontal, Space.page).accessibilityHidden(true)
        }
    }

    func fetchSites() {
        if DemoData.enabled, !DemoData.waves { fetch.demo(wantedSites.compactMap { model.performer($0) }); return }
        let ps = wantedSites.compactMap { model.performer($0) }.filter { !$0.isMinor && !$0.name.isEmpty }
        if ps.isEmpty { fetch.stop() } else { fetch.want(ps, wide: tab == .sites, model: model) }
    }

    /// يوزّع «من المواقع» على أنواعها.
    func splitSites() async {
        guard tab == .sites else { return }
        let l = shown, hd = siteHd, one = oneSite, key = "\(shownFor)|\(siteHd)|\(oneSite)"
        let r = await Task.detached(priority: .userInitiated) { () -> ([WatchBrowse.SiteKindFilter: [BrowseEntry]], [BrowseFacet]) in
            (WatchBrowse.siteKinds(l, hd: hd, site: one), WatchBrowse.siteCounts(l))
        }.value
        guard !Task.isCancelled, tab == .sites, hd == siteHd, one == oneSite else { return }
        kinds = r.0; siteCounts = r.1; kindsFor = key
    }

    func rebuildShelves(now: Bool = false) async {
        TouchClock.watch()
        await marks.load(); await siteNews.load(); await SiteRescue.shared.load()
        if !now { try? await Task.sleep(nanoseconds: 300_000_000) }
        guard !Task.isCancelled else { return }
        let i = inputs(), news = siteNews.news, studios = (model.store.kv("my_studios")?.array ?? []).compactMap(\.string)
        let lean = TakeStore.shared.lean, blocked = Set(model.unverified.map(\.id))
        let redo = lean.redo.filter { k in model.work(k).map { !$0.who.contains { blocked.contains($0.id) } } ?? false }
        let past = hist.entries.values.map { e in
            WatchPast(workKey: e.item.workKey, performerIds: e.item.performerIds, studio: e.item.studio, pos: e.pos, len: e.len, done: e.done, updated: e.updated)
        }
        let r = await Task.detached(priority: .userInitiated) { () -> ([BrowseShelf], [BrowseEntry]) in
            let m = BrowseMaker(i)
            return (m.shelves(WatchRows.plan(performers: i.performers, works: i.works, past: past, studios: studios, redo: redo, never: lean.never, lean: lean.extra), news), m.saved())
        }.value
        guard !Task.isCancelled else { return }
        savedSites = r.1
        if tab == .sites, kind == .saved { await settle() }
        guard holding else { browseShelves = r.0; shelvesWait = false; return }
        // الرفوف فوق الشبكة: رف جديد يدفع كل شي تحته، فينتظر
        let off = marks.marks.hidden, ig = model.ignored, new = Dictionary(r.0.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if r.0.contains(where: { s in !browseShelves.contains { $0.id == s.id } }) { shelvesWait = true }
        browseShelves = browseShelves.compactMap { s in
            let l = new[s.id].map { WatchBrowse.keepPlaces(s.entries, $0.entries, hidden: off) } ?? s.entries.filter { !off.contains($0.page ?? "") && !ig.hides($0) }
            return l.isEmpty ? nil : BrowseShelf(id: s.id, title: s.title, sub: s.sub, entries: l)
        }
    }

    /// نسخة من كل اللي يبني الكروت، تنقل للخلفية.
    func inputs() -> BrowseInputs {
        var i = BrowseInputs()
        i.works = model.works
        var keys = Set<String>()
        i.feed = (feed.items + scan.fresh + WatchAvail.shared.map.values.map(\.item)).filter { keys.insert($0.key).inserted }
        i.queue = queue.items
        let inProg = hist.entries.values.filter { !$0.done && $0.pos >= 20 && $0.remaining > 60 }.sorted { $0.updated > $1.updated }
        i.resume = Array(inProg.prefix(40).map(\.item))
        for e in inProg { i.progress[e.item.key] = e.fraction }
        for e in hist.finished { i.doneItems.insert(e.item.key); if let wk = e.item.workKey { i.doneWorks.insert(wk) } }
        for (wk, a) in WatchAvail.shared.map where a.q > 0 { i.quality[wk] = a.q }
        for x in i.feed + i.queue + i.resume {
            guard let s = feed.cachedStreams(x.key) else { continue }
            let ok = s.filter { canPlay($0) }
            if let q = ok.map(\.resolution).max(), q > 0 { i.quality[x.key] = q }
            if ok.contains(where: \.cached) { i.cached.insert(x.key) }
        }
        i.minors = Set(model.unverified.map(\.id))
        i.favs = tab == .sites ? homeFavs : favIds
        var fy: [String] = []
        if let t = shelves.tonight { fy.append(t.item.key) }
        fy += shelves.week.map(\.key) + shelves.complete.flatMap { $0.left.map(\.key) } + shelves.topUnseen.map(\.key)
            + shelves.firsts.map(\.key) + shelves.pairs.map(\.key) + shelves.fourK.map(\.key) + shelves.short.map(\.key)
        i.forYou = fy; i.ignored = model.ignored
        i.sites = fetch.hits
        i.performers = model.performers; i.unverified = model.unverified
        i.marks = marks.marks; i.marksRev = marks.rev; i.clips = OneTaste.clips(model.reelSig)
        i.stats = prefs.stats
        i.sitesOn = Set(prefs.enabled.map(\.id))
        i.notes = SiteRescue.shared.notes.merging(SiteUpgrader.notes) { a, _ in a }
        return i
    }

    func rebuildEntries() async {
        // دفعة تغييرات ورا بعض = حساب واحد
        if !base.isEmpty { try? await Task.sleep(nanoseconds: 150_000_000); if Task.isCancelled { return } }
        let t = tab, picked = filter.performers, input = inputs(), key = dataKey
        let l = await Task.detached(priority: .userInitiated) { BrowseBuild.entries(t, input, picked: picked) }.value
        guard !Task.isCancelled else { return }
        base = l; baseFor = key
        baseGen &+= 1
    }

    func recompute() async {
        guard let snap = index.snap else { return }
        recGen &+= 1; let gen = recGen
        let raw = feed.items + scan.fresh + WatchAvail.shared.map.values.map(\.item)
        let done = Set(hist.finished.map(\.item.key))
        let followed = (model.store.kv("my_studios")?.array ?? []).compactMap(\.string)
        let q = WatchAvail.shared.map.mapValues(\.q)
        let s = await Task.detached(priority: .userInitiated) { makeShelves(raw, snap: snap, done: done, followed: followed, availQ: q) }.value
        guard gen == recGen else { return }     // نتيجة قديمة — فيه حساب أحدث
        if holding, tab == .forYou { laterShelves = s; return }
        laterShelves = nil
        if shelves.counts.isEmpty && shelves.complete.isEmpty { withAnimation(.easeOut(duration: 0.2)) { shelves = s } } else { shelves = s }
    }

    @ViewBuilder var freshBanner: some View {
        if !fresh.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    WatchHeader(title: "نزل جديد لممثلاتك", sub: "\(fresh.count) عمل لقيته في الفحص اليومي")
                    Spacer()
                    Button { withAnimation { scan.dismissFresh() } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }.accessibilityLabel("أخف الجديد").padding(.trailing, Space.page)
                }
                CardsScroller(items: fresh)
            }
        }
    }

    // ممثلاتك: الموجودات أولًا، ثم مفضلاتك
    var performersRow: some View {
        let counts = shelves.counts
        let present = model.performers.filter { counts[$0.id] != nil }.sorted { (counts[$0.id] ?? 0, $0.rating) > (counts[$1.id] ?? 0, $1.rating) }
        let favs = model.performers.filter { counts[$0.id] == nil && ($0.fav || $0.rating >= 4) && !$0.isMinor }.sorted { $0.rating > $1.rating }
        let list = Array((present + favs).prefix(30))
        return Group {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    WatchHeader(title: "ممثلاتك", sub: "اضغط على أي وحدة تشوف كل أعمالها المتاحة")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 14) {
                            ForEach(list.uniqued) { p in
                                NavigationLink(value: Route.watchPerformer(p.id)) {
                                    VStack(spacing: 7) {
                                        Avatar(p: p, size: 66).clipShape(Circle())
                                                                                        .overlay(alignment: .bottomTrailing) {
                                                if let n = counts[p.id] { Text("\(n)").font(Theme.font(10, .bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.primary, in: Capsule()).foregroundStyle(Theme.onPrimary) }
                                            }
                                        Text(p.name).font(Theme.font(11.5, .semibold)).lineLimit(1).frame(width: 78)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, Space.page)
                    }
                }
            }
        }
    }

    var newGrid: some View {
        let items = feed.items
        return Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .bottom) {
                        WatchHeader(title: showAll ? "الجديد في إضافاتك" : "جديد ممثلاتك", sub: "\(items.count) عمل، مدموج من كل الإضافات")
                        Spacer()
                        NavigationLink { WatchGridView(title: "جديد ممثلاتك", items: items).themedScreen() } label: { MoreLabel() }.padding(.trailing, Space.page)
                    }
                    WatchGrid(items: Array(items.prefix(8)))
                }
            } else if ready {
                EmptyStateView(icon: "person.2.wave.2", title: "ما لقيت أعمال لممثلاتك في الجديد", message: "اضغط على ممثلة فوق أو ابحث باسمها — أدوّر لك في كل إضافاتك.", actionTitle: showAll ? nil : "اعرض كل الأعمال الجديدة") { showAll = true }.frame(height: 240)
            }
        }
    }

    @ViewBuilder var queueRow: some View {
        if let first = queue.items.first {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom) {
                    WatchHeader(title: "قائمة الليلة", sub: "\(queue.items.count) عمل — تشتغل ورا بعض")
                    Spacer()
                    NavigationLink { WatchItemView(item: first, autoplay: true).themedScreen() } label: {
                        Label("شغّل القائمة", systemImage: "play.fill").font(Theme.font(12.5, .bold)).padding(.horizontal, 12).padding(.vertical, 6).background(Theme.primary, in: Capsule()).foregroundStyle(Theme.onPrimary)
                    }.padding(.trailing, Space.page)
                }
                CardsScroller(items: queue.items)
            }
        }
    }

    // «للمشاهدة» من مكتبتك
    @ViewBuilder var libraryQueueRow: some View {
        let ws = Array(model.works.filter { $0.q && !$0.seen && !$0.who.isEmpty }.prefix(15))
        if !ws.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                WatchHeader(title: "من قائمتك «للمشاهدة»", sub: "من مكتبتك — اضغط وأدوّره لك في الإضافات")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(ws.uniqued) { g in
                            NavigationLink(value: WatchAvail.shared.map[g.key].map { Route.watchItem($0.item) } ?? Route.watchWork(g.key)) {
                                VStack(alignment: .leading, spacing: 5) {
                                    PhotoView(ref: g.p).frame(width: 200, height: 114).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                                        .overlay(alignment: .topLeading) { if let a = WatchAvail.shared.label(g.key) { AvailChip(text: a).padding(6) } }
                                    Text(g.t).font(Theme.font(12.5, .semibold)).lineLimit(2).frame(width: 200, alignment: .leading)
                                    Text(g.who.prefix(2).map(\.name).joined(separator: "، ")).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, Space.page)
                }
            }
        }
    }

    @ViewBuilder var downloadsRow: some View {
        if !dls.list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom) {
                    WatchHeader(title: "التحميلات", sub: "تشتغل بدون نت، \(ByteCountFormatter.string(fromByteCount: dls.usedBytes, countStyle: .file))")
                    Spacer()
                    NavigationLink { WatchDownloadsView().themedScreen() } label: { Text("إدارة").font(Theme.font(13, .semibold)) }.padding(.trailing, Space.page)
                }
                CardsScroller(items: dls.list.map(\.item))
            }
        }
    }

    /// «من البداية» فعلًا، مو من مكانه المعتاد.
    private func restart(_ it: WatchItem) { if it.sitePage == nil { UsualStarts.skipOnce = true }; openMoment(it, 0) }
    private func openMoment(_ it: WatchItem, _ at: Double) {
        let s = MomentsView.Start(item: it, at: at)
        if it.key.hasPrefix("site:") { momentSite = s } else { momentItem = s }
    }
    @ViewBuilder var momentsRow: some View {
        let ms = Array(moments.rows(model).flatMap { r in r.seconds.map { (r.item, Double($0)) } }.prefix(12))
        if !ms.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom) {
                    WatchHeader(title: "لحظاتك", sub: "اللحظات اللي حفظتها وأنت تتفرج")
                    Spacer()
                    NavigationLink(value: Route.section("moments")) { MoreLabel() }.padding(.trailing, Space.page)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Space.m) {
                        ForEach(Array(ms.enumerated()), id: \.offset) { _, m in
                            Button { openMoment(m.0, m.1) } label: {
                                ZStack(alignment: .bottomLeading) {
                                    PhotoView(ref: m.0.poster, trusted: true).frame(width: 170, height: 96)
                                    LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                                    Label(fmtTime(m.1), systemImage: "mappin").font(Theme.font(12, .bold)).foregroundStyle(.white).padding(8)
                                }.frame(width: 170, height: 96).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, Space.page)
                }
            }
        }
    }

    @ViewBuilder var revisitRow: some View {
        let now = Date().timeIntervalSince1970
        let l = hist.finished.filter { e in now - e.updated > 60 * 86400 && (index.work(e.item.workKey)?.r ?? 0) >= 4 }.prefix(10).map(\.item)
        if !l.isEmpty { WatchRow(title: "ترجع له؟", sub: "أعمال عطيتها 4★ وأكثر وشفتها من زمان", items: Array(l)) }
    }

    @ViewBuilder var statsCard: some View {
        let st = WatchStatsData(model)
        if st.weekSecs > 0 {
            NavigationLink { WatchStatsView().themedScreen() } label: {
                NavRowFace(icon: "chart.bar", title: "هالأسبوع \(st.hours(st.weekSecs))، \(st.weekDone) عمل", note: "ملخصك وأكثر ممثلة شفت لها")
            }.buttonStyle(.plain).padding(.horizontal, Space.page)
        }
    }

    @ViewBuilder var recentRow: some View {
        let l = Array(hist.finished.prefix(12).map(\.item))
        if !l.isEmpty { WatchRow(title: "شفتها مؤخرًا", sub: nil, items: l) }
    }
}

// MARK: أماكن المشاهدة

/// أماكن تروح لها من المشاهدة (مو فلاتر): رف هادي في «لك»، وزر «المزيد» في باقي التبويبات. نفسها في التلفزيون ومعها «قناتك».
struct WatchPlaces: View {
    enum Style { case shelf, menu }
    enum Place: String, CaseIterable, Identifiable {
        case next = "التالي", saved = "محفوظاتي", glimpse = "لمحات", moments = "لحظاتي", channels = "القنوات", lists = "قوائمي", rows = "عروضي"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .next: "text.line.first.and.arrowtriangle.forward"
            case .saved: "bookmark.circle"
            case .glimpse: "rectangle.stack"
            case .moments: "mappin.and.ellipse"
            case .channels: "play.rectangle.on.rectangle"
            case .lists: "list.and.film"
            case .rows: "bookmark"
            }
        }
    }
    let style: Style
    let views: [WatchSavedView]
    let active: String?
    let open: (WatchSavedView) -> Void
    let remove: (WatchSavedView) -> Void
    @State private var sheet: Place?
    @State private var glimpse = false
    @State private var queueOpen = false
    @State private var playing: WatchItem?
    @State private var queue = PlayQueue.shared
    private func name(_ p: Place) -> String { let n = p == .next ? queue.rows.count : 0; return n > 0 ? "\(p.rawValue) (\(n))" : p.rawValue }

    var body: some View {
        Group {
            switch style {
            case .shelf:
                ScrollView(.horizontal, showsIndicators: false) {   // خمسة ونص تبان: يعرف إن فيه غيرها
                    HStack(alignment: .top, spacing: 0) { ForEach(Place.allCases) { p in place(p) { face(p).frame(width: 70) }.buttonStyle(PressScale()) } }.padding(.horizontal, Space.m)
                }
            case .menu:
                Menu { ForEach(Place.allCases) { p in place(p) { Label(name(p), systemImage: p.icon) } } } label: { MenuChip(text: active ?? "المزيد", on: active != nil) }
                    .accessibilityIdentifier("watch.places")
            }
        }
        .fullScreenCover(isPresented: $glimpse) { NavigationStack { ReelsView(start: .glimpse).routes() } }
        .sheet(isPresented: $queueOpen) { PlayQueueSheet { playing = $0 } }
        .fullScreenCover(item: $playing) { PlayChain(first: .finding($0)) }
        .sheet(item: $sheet) { p in NavigationStack { if p == .channels { SiteFollowsView() } else { SavedViewsSheet(views: views, open: open, remove: remove) } } }
    }
    @ViewBuilder private func place<F: View>(_ p: Place, @ViewBuilder _ f: () -> F) -> some View {
        switch p {
        case .next: Button { queueOpen = true } label: { f() }.accessibilityIdentifier("watch.queue")
        case .glimpse: Button { glimpse = true } label: { f() }
        case .saved: NavigationLink(value: Route.section("saved")) { f() }
        case .moments: NavigationLink(value: Route.section("moments")) { f() }
        case .lists: NavigationLink(value: Route.section("worklists")) { f() }
        case .channels, .rows: Button { sheet = p } label: { f() }
        }
    }
    private func face(_ p: Place) -> some View {
        VStack(spacing: 5) {
            Image(systemName: p.icon).font(.system(size: 20)).foregroundStyle(Theme.text).frame(height: 26).accessibilityHidden(true)
            Text(name(p)).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
    }
}

/// «عروضي»: التبويبات اللي حفظها بفلاترها.
struct SavedViewsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let views: [WatchSavedView]
    let open: (WatchSavedView) -> Void
    let remove: (WatchSavedView) -> Void
    var body: some View {
        ThemedList {
            if views.isEmpty { EmptyNote(icon: "bookmark", title: "ما حفظت صفوف للحين", message: "افتح «فلترة» في أي تبويب، واختر اللي تبغى، وبعدها «احفظ هالعرض».") }
            ForEach(views) { v in
                Button { dismiss(); open(v) } label: { SectionRowFace(title: v.name, icon: "bookmark", note: BrowseTab.of(v.tab).title) }
                    .swipeActions { Button("احذف", role: .destructive) { remove(v) } }
                    .contextMenu { Button(role: .destructive) { remove(v) } label: { Label("احذف العرض", systemImage: "trash") } }
            }
        }
        .themedScreen()
        .navigationTitle("عروضي").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        .presentationDetents([.medium, .large])
    }
}

// MARK: عناصر مشتركة

struct WatchHeader: View {
    let title: String; let sub: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.display(TextSize.title)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            if let sub { Text(sub).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
        }.padding(.horizontal, Space.page)
    }
}

struct WatchRow: View {
    let title: String; let sub: String?; let items: [WatchItem]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                WatchHeader(title: title, sub: sub)
                Spacer()
                if items.count > 6 { NavigationLink { WatchGridView(title: title, items: items).themedScreen() } label: { MoreLabel() }.padding(.trailing, Space.page) }
            }
            CardsScroller(items: items)
        }
    }
}

struct CardsScroller: View {
    let items: [WatchItem]
    var width: CGFloat = 200
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(items.uniqued.prefix(20))) { it in WatchCardLink(item: it, width: width) }
            }.padding(.horizontal, Space.page)
        }
    }
}

struct AvailChip: View {
    let text: String
    var body: some View {
        ImageBadge(text: text, icon: "play.fill")
    }
}

/// شاشة الليلة: اقتراح واحد كبير مع السبب.
struct TonightHero: View {
    @State private var queue = WatchQueue.shared
    let pick: WatchPick
    var body: some View {
        NavigationLink(value: Route.watchItem(pick.item)) {
            CardImage(ratio: 16 / 11) { PhotoView(ref: pick.item.poster, trusted: true) }
                .overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.6), location: 0.7), .init(color: .black.opacity(0.86), location: 1)], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("الليلة جرّب").font(Theme.font(TextSize.note, .semibold)).foregroundStyle(.white.opacity(0.8))
                        Text(pick.item.title).font(Theme.display(22)).lineLimit(2).foregroundStyle(.white).multilineTextAlignment(.leading)
                        Text(pick.reason).font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                        HStack(spacing: Space.s) {
                            PrimaryLabel(text: "شغّل", icon: "play.fill")
                            GlassButton(icon: queue.contains(pick.item) ? "checkmark" : "plus", label: queue.contains(pick.item) ? "شيله من «للمشاهدة»" : "أضفه للمشاهدة") { queue.toggle(pick.item) }
                        }.padding(.top, Space.s)
                    }.padding(Space.l)
                }
        }.buttonStyle(.plain)
    }
}

struct SkeletonHero: View {
    @State private var on = false
    var body: some View {
        RoundedRectangle(cornerRadius: Radius.m).fill(Theme.surface).aspectRatio(16 / 11, contentMode: .fit)
            .opacity(on ? 0.55 : 1).animation(.easeInOut(duration: 0.9).repeatForever(), value: on).onAppear { on = true }
    }
}
struct SkeletonRow: View {
    @State private var on = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 6).fill(Theme.surface).frame(width: 140, height: 18).padding(.horizontal, Space.page)
            HStack(spacing: 12) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 12).fill(Theme.surface).frame(width: 200, height: 125) } }.padding(.horizontal, Space.page)
        }.opacity(on ? 0.55 : 1).animation(.easeInOut(duration: 0.9).repeatForever(), value: on).onAppear { on = true }
    }
}

/// أزرار المزاج: فلاتر سريعة.
struct MoodChips: View {
    let shelves: WatchShelves
    struct Mood: Identifiable { let id: String; let icon: String; let items: [WatchItem] }
    var body: some View {
        let moods = [
            Mood(id: "جديد هالأسبوع", icon: "calendar.badge.plus", items: shelves.week),
            Mood(id: "الأعلى عندي وما شفته", icon: "star.fill", items: shelves.topUnseen),
            Mood(id: "قصير (أقل من 20 د)", icon: "timer", items: shelves.short),
            Mood(id: "4K", icon: "4k.tv", items: shelves.fourK),
            Mood(id: "ثنائيات", icon: "person.2.fill", items: shelves.pairs),
        ].filter { !$0.items.isEmpty }
        if !moods.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(moods) { m in
                        NavigationLink { WatchGridView(title: m.id, items: m.items).themedScreen() } label: {
                            LinkChip(text: "\(m.id) (\(m.items.count))", icon: m.icon)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, Space.page)
            }
        }
    }
}

/// «أكمل المشاهدة» — يُستخدم في المشاهدة وفي الرئيسية.
struct ContinueWatchingRow: View {
    @Environment(AppModel.self) private var model
    @State private var hist = WatchHistory.shared
    var title = "كمّل"
    var body: some View {
        let l = hist.inProgress
        TVNowPlayingBanner()   // «كمّل على الجوال» — يظهر بس لمن فيه شي شغّال على التلفزيون
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                WatchHeader(title: title, sub: nil)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Space.m) {
                        ForEach(l.uniq { $0.item.key }, id: \.item.key) { e in
                            NavigationLink { WatchItemView(item: e.item, autoplay: true).themedScreen() } label: {
                                ContinueCard(e: e)
                            }
                            .buttonStyle(PressScale())
                            .contextMenu { WatchItemActions(item: e.item, resume: true) }
                        }
                    }.padding(.horizontal, Space.page)
                }
            }
        }
    }
}

/// عمل موقّف في النص: الصورة، خط التقدّم على حافتها، وكم باقي.
struct ContinueCard: View {
    let e: WatchProgress
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardImage(ratio: 16 / 9, width: 252) {
                PhotoView(ref: e.item.poster, trusted: true)
                    .overlay(alignment: .bottomLeading) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(.white.opacity(0.25))
                                Rectangle().fill(Theme.gold).frame(width: geo.size.width * min(1, max(0, e.fraction)))
                            }
                        }.frame(height: 4).environment(\.layoutDirection, .leftToRight)
                    }
            }
            Text(e.item.title.isEmpty ? "بدون عنوان" : e.item.title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text(fmtLeft(e.remaining)).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
        }
        .frame(width: 252, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: البطاقة

struct WatchCard: View {
    @State private var index = WatchIndex.shared
    @State private var hist = WatchHistory.shared
    let item: WatchItem
    var width: CGFloat? = nil
    var body: some View {
        let g = index.work(item.workKey)
        let pr = hist.entry(item.key)
        let names = item.performerIds.prefix(2).compactMap { index.perf($0)?.name }
        let seen = g?.seen == true || pr?.done == true
        VStack(alignment: .leading, spacing: 5) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(width: width)
                .overlay { PhotoView(ref: item.poster, trusted: true) }
                .overlay(alignment: .topLeading) {
                    if seen { ImageBadge(icon: "checkmark", tint: Theme.ok) }
                    else if isNew { ImageBadge(text: "جديد") }
                    else if item.metas.count > 1 { ImageBadge(text: "\(item.metas.count) مصادر") }
                }
                .overlay(alignment: .bottom) {
                    if let pr, !pr.done, pr.fraction > 0.02 {
                        ProgressView(value: pr.fraction).tint(Theme.gold).environment(\.layoutDirection, .leftToRight).padding(.horizontal, 6).padding(.bottom, 5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .opacity(seen ? 0.7 : 1)
            Text(item.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(2).frame(width: width, alignment: .leading)
            Text([names.joined(separator: "، "), item.date].facts())
                .font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1).frame(width: width, alignment: .leading)
            if let r = g?.r, r > 0 { Stars(value: Double(r), size: 8) }
        }
    }
    var isNew: Bool { guard let d = daysAgo(item.date) else { return false }; return d >= 0 && d <= 7 }
}

/// بطاقة قابلة للضغط مع قائمة الإجراءات والمعاينة.
struct WatchCardLink: View {
    @Environment(AppModel.self) private var model
    let item: WatchItem
    var width: CGFloat? = nil
    var body: some View {
        NavigationLink(value: Route.watchItem(item)) { WatchCard(item: item, width: width) }
            .buttonStyle(.plain)
            .contextMenu { WatchItemActions(item: item) } preview: { WatchPreview(item: item).environment(model) }
    }
}

/// معاينة الضغط المطوّل: الصورة كبيرة + الإعلان (إن وُجد في مكتبتك) يشتغل صامت.
struct WatchPreview: View {
    let item: WatchItem
    var body: some View {
        let g = WatchIndex.shared.work(item.workKey)
        let names = item.performerIds.compactMap { WatchIndex.shared.perf($0)?.name }.joined(separator: "، ")
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                PhotoView(ref: item.poster, trusted: true)
                if let tr = g?.tr, !tr.isEmpty, let u = URL(string: tr) { LoopVideo(url: u) }
            }.frame(width: 340, height: 200).clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(Theme.font(15, .bold)).lineLimit(2)
                Text([names, item.studio, item.date].facts())
                    .font(Theme.font(11.5)).foregroundStyle(.secondary).lineLimit(2)
            }.padding(.horizontal, 12).padding(.bottom, 12)
        }.frame(width: 340).background(Theme.bg)
    }
}

struct LoopVideo: UIViewRepresentable {
    let url: URL
    final class V: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var looper: AVPlayerLooper?
    }
    func makeUIView(context: Context) -> V {
        let v = V()
        let q = AVQueuePlayer(); q.isMuted = true
        v.looper = AVPlayerLooper(player: q, templateItem: AVPlayerItem(url: url))
        (v.layer as? AVPlayerLayer)?.player = q
        (v.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        q.play()
        return v
    }
    func updateUIView(_ v: V, context: Context) {}
}

struct WatchGrid: View {
    let items: [WatchItem]
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(items.uniqued) { it in WatchCardLink(item: it) }
        }.padding(.horizontal, Space.page)
    }
}

// MARK: ورقة الربط

@MainActor @Observable final class WatchUI {
    static let shared = WatchUI()
    var linking: WatchItem?
}

extension View {
    func watchSheets() -> some View { modifier(WatchSheets()) }
}
struct WatchSheets: ViewModifier {
    @State private var ui = WatchUI.shared
    func body(content: Content) -> some View {
        content.sheet(item: $ui.linking) { it in NavigationStack { LinkWorkSheet(item: it).themedScreen() } }
    }
}

struct LinkWorkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: WatchItem
    @State private var q = ""
    var body: some View {
        let ws = item.performerIds.flatMap { WatchIndex.shared.snap?.worksBy[$0] ?? [] }
        let shown = q.isEmpty ? ws : ws.filter { normTitle($0.t).contains(normTitle(q)) }
        ThemedList {
            Section { Text(item.title).font(Theme.font(13, .semibold)) } header: { ListHeader("هذا العمل من الإضافات") }
            PageSection("اختر نفس العمل من مكتبتك") {
                ForEach(Array(shown.uniqued.prefix(200))) { g in
                    Button {
                        Task { for m in item.metas { await WatchIndex.shared.setFix(m.id, model) { $0.work = g.key } }; dismiss() }
                    } label: { WorkRow(g: g) }.buttonStyle(.plain)
                }
            }
        }
        .searchable(text: $q, prompt: "ابحث بالعنوان")
        .navigationTitle("اربط بعمل").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } } }
    }
}

// MARK: الشبكة مع الفلاتر والترتيب

struct WatchGridView: View {
    let title: String
    let items: [WatchItem]
    var note: String? = nil
    @State private var index = WatchIndex.shared
    @State private var filter = 0
    @State private var sort = 0
    @State private var studio = ""
    static let states = ["الكل", "ما شفته", "شفته", "مو في مكتبتي"]
    static let sorts = ["الأحدث", "الأقدم", "تقييم الممثلة", "الاسم"]
    var body: some View {
        let studios = Array(Set(items.map(\.studio).filter { !$0.isEmpty })).sorted()
        let shown = apply(items)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let note { Text(note).font(Theme.font(12)).foregroundStyle(Theme.muted).padding(.horizontal, Space.page) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Menu {
                            Picker("وش أشوف", selection: $filter) { ForEach(Self.states.indices, id: \.self) { i in Text(Self.states[i]).tag(i) } }
                        } label: { chipLabel(Self.states[filter], icon: "eye", on: filter != 0) }
                        Menu {
                            Picker("الترتيب", selection: $sort) { ForEach(0..<Self.sorts.count, id: \.self) { i in Text(Self.sorts[i]).tag(i) } }
                        } label: { chipLabel(Self.sorts[sort], icon: "arrow.up.arrow.down", on: false) }
                        if !studios.isEmpty {
                            Menu {
                                Button("كل الاستديوهات") { studio = "" }
                                ForEach(studios, id: \.self) { s in Button(s) { studio = s } }
                            } label: { chipLabel(studio.isEmpty ? "الاستديو" : studio, icon: "building.2", on: !studio.isEmpty) }
                        }
                    }.padding(.horizontal, Space.page)
                }
                Text("\(shown.count) عمل").font(Theme.font(11.5)).foregroundStyle(Theme.muted).padding(.horizontal, Space.page)
                WatchGrid(items: shown)
            }.padding(.vertical, 12)
        }
        .background(Theme.bg).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .watchSheets()
    }
    func seen(_ it: WatchItem) -> Bool { WatchHistory.shared.entry(it.key)?.done == true || index.work(it.workKey)?.seen == true }
    func apply(_ l: [WatchItem]) -> [WatchItem] {
        var r = l
        switch filter {
        case 1: r = r.filter { !seen($0) }
        case 2: r = r.filter { seen($0) }
        case 3: r = r.filter { $0.workKey == nil }
        default: break
        }
        if !studio.isEmpty { r = r.filter { $0.studio == studio } }
        switch sort {
        case 1: r = r.sorted { ($0.date.isEmpty ? "9" : $0.date) < ($1.date.isEmpty ? "9" : $1.date) }
        case 2: r = r.sorted { rating($0) > rating($1) }
        case 3: r = r.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        default: break
        }
        return r
    }
    func rating(_ it: WatchItem) -> Double { it.performerIds.compactMap { index.perf($0)?.rating }.max() ?? 0 }
    func chipLabel(_ t: String, icon: String?, on: Bool) -> some View {
        MenuChip(text: t, icon: icon, on: on, chevron: icon != nil)
    }
}

// MARK: نتائج (ممثلة / عمل من المكتبة / بحث)

struct WatchResultsView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    @State private var feed = WatchFeed.shared
    @State private var index = WatchIndex.shared
    var query: String? = nil
    var performerId: String? = nil
    var workKey: String? = nil
    @State private var items: [WatchItem]?
    @State private var all = false

    var performer: Performer? {
        guard let id = performerId ?? work?.who.first?.id else { return nil }
        return index.perf(id) ?? model.performers.first { $0.id == id }
    }
    var work: FavCore.WorkGroup? { index.work(workKey) ?? workKey.flatMap { k in model.works.first { $0.key == k } } }

    var body: some View {
        Group {
            if store.entries.isEmpty { EmptyStateView(icon: "puzzlepiece.extension", title: "لا إضافات", message: "أضف إضافاتك من «المشاهدة» أولًا.") }
            else if let items {
                let focus = work.flatMap { w in items.first { $0.workKey == w.key } }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header(items)
                        if let w = work {
                            if let focus {
                                VStack(alignment: .leading, spacing: 8) {
                                    WatchHeader(title: "لقيته", sub: nil)
                                    WatchCardLink(item: focus).padding(.horizontal, Space.page)
                                }
                            } else {
                                Text("ما لقيت «\(w.t)» بالاسم في إضافاتك — هذي أعمالها المتاحة، يمكن يكون بينها باسم ثاني (اضغط مطوّل ← «ربطه بمكتبتك» ← اربطه بعمل).").font(Theme.font(12.5)).foregroundStyle(Theme.muted).padding(.horizontal, Space.page)
                            }
                        }
                        if items.isEmpty { Text("ما فيه نتائج").foregroundStyle(Theme.muted).padding(Space.page) }
                    }.padding(.top, 12)
                    WatchGridInline(items: items.filter { $0.key != focus?.key })
                }
            } else {
                ScrollView { VStack(spacing: 16) { HStack { ProgressView(); Text("أدوّر في كل إضافاتك…").font(Theme.font(13)).foregroundStyle(Theme.muted) }.padding(.top, 30); SkeletonRow(); SkeletonRow() } }
            }
        }
        .background(Theme.bg)
        .navigationTitle(performer?.name ?? query ?? "المشاهدة").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if performerId == nil && workKey == nil {
                Toggle(isOn: $all) { Image(systemName: all ? "person.2.slash" : "person.2") }
            }
        }
        .watchSheets()
        .task { if items == nil { await load() } }
        .onChange(of: all) { items = nil; Task { await load() } }
        .onChange(of: index.snap?.sig) { Task { await load() } }
    }

    @ViewBuilder func header(_ items: [WatchItem]) -> some View {
        if let p = performer, workKey == nil {
            let seenN = items.filter { WatchHistory.shared.entry($0.key)?.done == true || index.work($0.workKey)?.seen == true }.count
            HStack(spacing: 12) {
                Avatar(p: p, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(Theme.display(22))
                    Text("\(items.count) عمل متاح، شفت \(seenN)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    if !items.isEmpty { ProgressView(value: Double(seenN), total: Double(max(1, items.count))).tint(Theme.gold).environment(\.layoutDirection, .leftToRight).frame(width: 160) }
                }
                Spacer()
                NavigationLink(value: Route.performer(p.id)) { Image(systemName: "person.crop.circle").font(.system(size: 22)) }
            }.padding(.horizontal, Space.page)
        }
    }

    func load() async {
        await index.refresh(model)
        let q = query ?? performer?.name ?? ""
        guard !q.isEmpty else { items = []; return }
        // العبارات: النص المكتوب، أو اسم الممثلة واسمها الثاني، أو (لعمل من مكتبتك) العنوان + الاستديو + الاسم
        var qs: [String] = []
        if let query { qs = [query] }
        else if let w = work { qs = watchWorkQueries(title: w.t, studio: w.s, names: w.who.filter { !$0.isMinor }.map(\.name)) + [q] }
        else if let p = performer { qs = watchPerformerQueries(name: p.name, aliases: p.aliases) }
        let target = query == nil ? work : nil
        let everything = all && performerId == nil && workKey == nil
        let shown = PartialClock()
        let idx = index, base = feed.metas
        // النتائج أول بأول (كل ~0.7 ث)، ما ننتظر أبطأ إضافة
        var found = await feed.searchAll(qs, store) { part in
            guard Date().timeIntervalSince(shown.at) > 0.7 else { return }
            shown.at = Date()
            Task { @MainActor in
                let built = await idx.build(part + base, all: everything, target: target)
                let l = self.shape(built, q: q, everything: everything)
                if self.items == nil || (self.items?.count ?? 0) < l.count { self.items = l }
            }
        }
        // صفحة ممثلة: النتائج اللي ما بان فيها اسم أحد — نسأل الإضافة عن قائمة ممثليها (أدق من العنوان)
        if performer != nil, query == nil {
            let snapM = index.snap?.matcher
            let unknown = found.filter { $0.cast.isEmpty && (snapM?.match(title: $0.name, cast: []).isEmpty ?? true) }
            if !unknown.isEmpty {
                let filled = await feed.withCast(unknown, store)
                let byKey = Dictionary(filled.map { ($0.type + "|" + $0.id, $0) }, uniquingKeysWith: { a, _ in a })
                found = found.map { byKey[$0.type + "|" + $0.id] ?? $0 }
            }
        }
        let l = shape(await index.build(found + feed.metas, all: everything, target: target), q: q, everything: everything)
        WatchAvail.shared.note(l)
        items = l
    }

    /// يرشّح القائمة حسب نوع الصفحة (ممثلة / عمل / بحث نصي).
    func shape(_ built: [WatchItem], q: String, everything: Bool) -> [WatchItem] {
        var l = built
        if let id = performer?.id, query == nil { l = l.filter { $0.performerIds.contains(id) } }
        else if query != nil && !everything {
            let nq = normTitle(watchFold(q))
            l = l.filter { it in
                normTitle(watchFold(it.title + " " + it.metas.map(\.name).joined(separator: " "))).contains(nq) ||
                it.performerIds.contains { id in index.perf(id).map { normTitle($0.name).contains(nq) || nq.contains(normTitle($0.name)) } ?? false }
            }
        }
        return l
    }
}

/// وقت آخر عرض للنتائج الجزئية.
@MainActor final class PartialClock { var at = Date.distantPast }

/// الشبكة مع الفلاتر داخل صفحة أخرى.
struct WatchGridInline: View {
    let items: [WatchItem]
    @State private var index = WatchIndex.shared
    @State private var filter = 0
    var body: some View {
        let shown = filter == 1 ? items.filter { !seen($0) } : filter == 2 ? items.filter { seen($0) } : items
        VStack(alignment: .leading, spacing: 12) {
            if !items.isEmpty {
                WordTabs(selection: $filter, items: [(0, "الكل (\(items.count))"), (1, "ما شفته"), (2, "شفته")]).padding(.horizontal, Space.page)
            }
            WatchGrid(items: shown)
        }.padding(.vertical, 12)
    }
    func seen(_ it: WatchItem) -> Bool { WatchHistory.shared.entry(it.key)?.done == true || index.work(it.workKey)?.seen == true }
}

// MARK: صفحة العمل

struct WatchItemView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    @State private var hist = WatchHistory.shared
    @State private var index = WatchIndex.shared
    @State private var queue = WatchQueue.shared
    @State private var dls = WatchDownloads.shared
    let item: WatchItem
    var autoplay = false
    var startAt: Double? = nil
    @State private var streams: [AddonStream]?
    @State private var addonNames: [String: String] = [:]
    @State private var playing: PlayItem?
    @State private var showStreams = false
    @State private var desc = ""
    /// ترجمته العربية كاملة عندنا.
    @State private var captioned = false
    @State private var cast: [String] = []
    @State private var didAuto = false
    @State private var sitesChoice = false   // «من المواقع»: سؤال التشغيل (بس مع «اسألني كل مرة»)
    @AppStorage("watch_ask_source") private var askSource = false
    @State private var siteBusy = false
    @State private var sitePlay: SitePlayItem?
    @State private var sitesQ: SiteQuery?

    var body: some View {
        let g = WatchLink.work(item)
        let pr = hist.entry(item.key)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                hero(g)
                actions(g, pr).padding(.horizontal, Space.page)
                libraryCard(g, pr).padding(.horizontal, Space.page)
                moments
                missingCast
                if captioned {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("مترجم", systemImage: "captions.bubble").font(Theme.font(TextSize.note, .medium)).foregroundStyle(Theme.muted)
                        let a = CaptionAbout.text(item.key)
                        if !a.isEmpty { Text(a).font(Theme.font(TextSize.body)).foregroundStyle(Theme.text.opacity(0.88)).lineSpacing(5) }
                    }.padding(.horizontal, Space.page)
                    .accessibilityElement(children: .combine)
                }
                if !desc.isEmpty { Text(desc).font(Theme.font(TextSize.body)).foregroundStyle(Theme.text.opacity(0.88)).lineSpacing(5).lineLimit(8).padding(.horizontal, Space.page) }
                sourceOptions.padding(.horizontal, Space.page)
                streamsSection.padding(.horizontal, Space.page)
            }.padding(.bottom, 30)
        }
        .noTopEdgeEffect()
        .ignoresSafeArea(edges: .top)
        .pageTint(item.poster)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu { WatchItemActions(item: item, onPage: true) } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات")
        }
        .watchSheets()
        .fullScreenCover(item: $playing) { p in
            if p.native { FullVideoView(url: p.url, title: p.title) } else { PlayerView(play: p) }
        }
        // «من المواقع» (App/SitesViews.swift): سؤال التشغيل عند زر التشغيل
        .sitesPlayChoice($sitesChoice, query: SitesQuery.forWatch(item, model: model)) { start(from: 0) }
        .fullScreenCover(item: $sitePlay) { p in SitePlayerView(item: p) }
        .onDisappear { UsualStarts.skipOnce = false }   // «من البداية» وما اشتغل شي: ما تبقى لفيديو ثاني
        .navigationDestination(item: $sitesQ) { q in SitesResultsView(query: q).themedScreen() }
        .task { await load() }
    }

    @ViewBuilder private var sourceOptions: some View {
        HStack {
            Button {
                streams = nil
                Task { streams = await WatchFeed.shared.streams(item, store, force: true) }
            } label: {
                Text("جدّد الروابط")
            }.buttonStyle(.quiet).disabled(streams == nil)
            // «من المواقع» (App/SitesViews.swift) — يختفي لو البوابة ما سمحت
            SitesLinkButton(query: SitesQuery.forWatch(item, model: model), title: "من المواقع")
            Spacer(minLength: 0)
        }
    }

    private func siteSearch(_ name: String) -> URL? {
        let base = name == "Pornhub" ? "https://www.pornhub.com/video/search" :
            (name == "RedTube" ? "https://www.redtube.com/" : "https://www.youporn.com/search/")
        var u = URLComponents(string: base)
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.contains("://") else { return nil }
        u?.queryItems = [URLQueryItem(name: name == "YouPorn" ? "query" : "search", value: String(title.prefix(120)))]
        return u?.url
    }

    func hero(_ g: FavCore.WorkGroup?) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            ZStack(alignment: .bottomLeading) {
                PhotoView(ref: item.poster, smart: true, trusted: true)
                HeroFade(from: 0.45)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(item.title).font(Theme.display(28)).foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.7).shadow(color: .black.opacity(0.35), radius: 8).accessibilityAddTraits(.isHeader)
                    Text([item.studio, item.date, (g?.du ?? 0) > 0 ? "\(g?.du ?? 0) دقيقة" : ""].facts())
                        .font(Theme.font(TextSize.body)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                    let extra = [item.workKey.flatMap { WatchAvail.shared.label($0) } ?? "", item.metas.count > 1 ? "\(item.metas.count) مصادر" : ""].filter { !$0.isEmpty && $0 != "متاح" }
                    if !extra.isEmpty { Text(extra.joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.7)) }
                }.padding(.horizontal, Space.page).padding(.bottom, Space.s)
            }
            .containerRelativeFrame(.vertical) { h, _ in min(480, max(320, h * 0.46)) }
            .frame(maxWidth: .infinity)
            performers.padding(.horizontal, Space.page)
        }
    }

    var performers: some View {
        let ps = item.performerIds.compactMap { index.perf($0) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(ps.uniqued) { p in
                    NavigationLink(value: Route.watchPerformer(p.id)) {
                        HStack(spacing: 10) { Avatar(p: p, size: 44); Text(p.name).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text) }
                            .padding(.trailing, Space.l).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder func actions(_ g: FavCore.WorkGroup?, _ pr: WatchProgress?) -> some View {
        let best = streams?.first(where: canPlay)
        let resumable = pr.map { !$0.done && $0.pos >= 20 } ?? false
        let local = dls.entry(item.key).flatMap { $0.state == 1 ? $0 : nil }
        VStack(spacing: 10) {
            if let local {
                bigButton("شغّل من جوالك (بدون نت)", "arrow.down.circle.fill") { playing = PlayItem(url: local.url.absoluteString, title: item.title, start: resumable ? (pr?.pos ?? 0) : 0, watch: item) }
            }
            if resumable, let pr {
                Button { resume(pr) } label: {
                    VStack(spacing: 6) {
                        Label("كمّل من \(fmtTime(pr.pos))", systemImage: "play.fill")
                        ProgressView(value: pr.fraction).tint(Theme.wine).environment(\.layoutDirection, .leftToRight)
                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.primary)
                .disabled(pr.streamURL.isEmpty && best == nil)
            } else if local == nil {
                // ضغطة وحدة: أفضل رابط؛ ما فيه رابط → أقرب نتيجة من المواقع (لو البوابة تسمح). «اسألني كل مرة» يرجّع السؤال.
                let sq = SitesQuery.forWatch(item, model: model)
                let viaSites = best == nil && streams != nil && sq != nil
                Button {
                    if askSource, sq != nil { sitesChoice = true }
                    else if best != nil { start(from: 0) }
                    else if let sq { Task { await playFromSites(sq) } }
                } label: {
                    HStack {
                        if streams == nil || siteBusy { ProgressView().tint(Theme.onPrimary) } else { Image(systemName: viaSites ? "globe" : "play.fill") }
                        Text(viaSites ? (siteBusy ? "أدوّر في المواقع…" : "شغّل من المواقع") : playLabel(best))
                    }.lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                }
                .buttonStyle(.primary).disabled((best == nil && !viaSites) || siteBusy)
            }
            HStack(spacing: 10) {
                if resumable { smallButton("من البداية", "backward.end.fill") { UsualStarts.skipOnce = true; start(from: 0) }.disabled(best == nil) }
                smallButton(queue.contains(item) ? "بالقائمة" : "للمشاهدة", queue.contains(item) ? "checkmark" : "plus") { Haptic.tap(); queue.toggle(item) }
                downloadButton(best)
            }
            // يظهر بس لمن فيه تلفزيون مربوط وموصول؛ يكمل من نفس المكان لو فيه تقدّم محفوظ
            TVPlayButton(send: { await TVSync.shared.playItemOnTV(item, at: resumable ? (pr?.pos ?? -1) : -1) })
        }
    }
    /// ما فيه رابط من الإضافات: أقرب نتيجة من المواقع لو التطابق قوي، وإلا النتايج تختار منها.
    func playFromSites(_ q: SiteQuery) async {
        guard !siteBusy else { return }
        siteBusy = true
        defer { siteBusy = false }
        let hits = await SitesQuery.search(q)
        if WatchBrowse.pick(hasPlayableStream: false, bestSiteScore: hits.first?.score) == .site, let h = SiteChoice.best(hits, stats: SitesPrefs.shared.stats) {
            SitePlayQueue.setWho(h.page, item.performerIds)
            PlayStore.shared.link(h.page, item.workKey ?? WatchLink.work(item)?.key)
            sitePlay = SitePlayItem(page: h.page, title: item.title.isEmpty ? h.title : item.title, thumb: h.thumb)
        } else { sitesQ = q }
    }

    func playLabel(_ best: AddonStream?) -> String {
        guard let streams else { return "أجهّز الروابط…" }
        guard let best else { return streams.isEmpty ? "ما فيه روابط" : "ما فيه رابط يشتغل" }
        return "شغّل  " + quality(best)
    }
    func bigButton(_ t: String, _ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Label(t, systemImage: icon).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }
            .buttonStyle(.primary)
    }
    func smallButton(_ t: String, _ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Label(t, systemImage: icon).labelStyle(.titleOnly).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }.buttonStyle(.quiet)
    }
    @ViewBuilder func downloadButton(_ best: AddonStream?) -> some View {
        if let d = dls.entry(item.key) {
            if d.state == 0 { smallButton("\(safeInt(d.progress * 100))%", "arrow.down.circle") {}.disabled(true) }
            else if d.state == 1 { smallButton("محمّل", "checkmark.circle") {}.disabled(true) }
            else { smallButton("أعد التحميل", "arrow.clockwise") { download(best) }.disabled(best == nil) }
        } else {
            smallButton("تحميل", "arrow.down.to.line") { download(best) }.disabled(best == nil)
        }
    }
    func download(_ s: AddonStream?) {
        guard let s, s.playable else { return }
        let fe = (s.filename as NSString).pathExtension
        let ext = fe.isEmpty ? (URL(string: s.url)?.pathExtension ?? "") : fe
        dls.start(item, url: s.url, headers: s.headers, ext: (1...4).contains(ext.count) ? ext.lowercased() : "mp4")
        Haptic.success()
    }

    @ViewBuilder func libraryCard(_ g: FavCore.WorkGroup?, _ pr: WatchProgress?) -> some View {
        let seen = g?.seen == true || pr?.done == true
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(g == nil ? "مو في مكتبتك" : "في مكتبتك") {
                if let g { NavigationLink(value: Route.work(g.key)) { MoreLabel(text: "صفحة العمل") } }
                else { Button { Task { await WatchLink.addNew(item, model, queue: true) } } label: { MoreLabel(text: "أضفه للمشاهدة", icon: "plus") } }
            }
            HStack {
                if seen {
                    Button { Haptic.tap(); hist.markDone(item, false); WatchLink.unmark(item, model) } label: { Label("شفته", systemImage: "checkmark.circle.fill") }.buttonStyle(.quiet)
                } else {
                    Menu { WhenChoices { WorkRating(t: .item(item), m: model).see($0) } } label: { MenuChip(text: "علّمه شفته", icon: "circle") }
                }
                Spacer()
                // التقييم لحاله ما يعلّمه «شفته»: يفتح الشيت وفيه الباقي
                Button { WorkRater.open(.item(item), model) } label: { Label(g.map { $0.stars > 0 ? "\($0.stars.formatted()) ★" : "قيّمه" } ?? "قيّمه", systemImage: "star") }.buttonStyle(.quiet)
            }
            if let g {
                let tags = workTags(g)
                if !tags.isEmpty { Text(tags.map { "#\($0)" }.joined(separator: "  ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                if g.stars > 0, let avg = herAverage(g) { Text(String(format: "تقييمك %@★، متوسط تقييماتك لأعمالها %.1f★", g.stars.formatted(), avg)).font(Theme.font(11)).foregroundStyle(Theme.muted) }
            } else {
                Text("لمن تخلصه ينضاف لأعمالها لحاله، وأجيب بياناته الرسمية.").font(Theme.font(11)).foregroundStyle(Theme.muted)
            }
        }
    }
    func workTags(_ g: FavCore.WorkGroup) -> [String] {
        guard let r = g.refs.first, let p = model.performers.first(where: { $0.id == r.performerId }) else { return [] }
        let ws = p.works
        guard r.index < ws.count else { return [] }
        return (ws[r.index]["wt"]?.array ?? []).compactMap(\.string)
    }
    func herAverage(_ g: FavCore.WorkGroup) -> Double? {
        guard let pid = g.who.first?.id, let l = index.snap?.worksBy[pid] else { return nil }
        let rs = l.filter { $0.stars > 0 }.map(\.stars)
        return rs.count >= 3 ? rs.reduce(0, +) / Double(rs.count) : nil
    }

    @ViewBuilder var moments: some View {
        let ms = MomentStore.shared.data.seconds(item.key).map(Double.init)
        if !ms.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "لحظاتك")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ms.distinct, id: \.self) { t in
                            Button { start(from: t) } label: { LinkChip(text: [fmtTime(t), MomentStore.shared.data.label(item.key, safeInt(t))].facts("  "), icon: "mappin") }
                                .buttonStyle(.plain)
                                .contextMenu { Button(role: .destructive) { MomentStore.shared.remove(item.key, t) } label: { Label("احذف اللحظة", systemImage: "trash") } }
                        }
                    }
                }
            }.padding(.horizontal, Space.page)
        }
    }

    // ممثلات في العمل مو في مكتبتك
    @ViewBuilder var missingCast: some View {
        let lib = WatchIndex.shared.snap?.nameSet ?? []
        let miss = lib.isEmpty ? [] : Array(cast.filter { !lib.contains(normTitle($0)) && normTitle($0).split(separator: " ").count >= 2 }.prefix(6))
        if !miss.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "معها في العمل", note: "مو في مكتبتك")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(miss.distinct, id: \.self) { n in
                            NavigationLink(value: Route.sources(n)) {
                                LinkChip(text: n, icon: "person.badge.plus")
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(.horizontal, Space.page)
        }
    }

    var streamsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation { showStreams.toggle() } } label: {
                HStack {
                    Text("اختر رابط" + (streams.map { " (\($0.count))" } ?? "")).font(Theme.display(TextSize.title))
                    Spacer()
                    Image(systemName: showStreams ? "chevron.up" : "chevron.down").foregroundStyle(Theme.muted)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if showStreams, let streams {
                if streams.isEmpty { Text("لا روابط من إضافاتك لهذا العمل").foregroundStyle(Theme.muted) }
                ForEach(streams.uniqued) { s in
                    StreamRow(s: s, addon: addonNames[s.addon] ?? "", why: s.id == streams.first?.id ? streamWhy(s) : nil) { play(s, from: 0) } native: { play(s, from: 0, native: true) }
                }

            }
        }
    }

    func quality(_ s: AddonStream) -> String {
        [s.resolution >= 2160 ? "4K" : s.resolution > 0 ? "\(s.resolution)p" : "", s.bytes > 0 ? ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file) : "", s.cached ? "⚡" : ""].facts()
    }

    func resume(_ pr: WatchProgress) {
        let alts = (streams ?? []).filter(canPlay)
        if !pr.streamURL.isEmpty { playing = PlayItem(url: pr.streamURL, title: item.title, headers: pr.headers, start: pr.pos, watch: item, alts: alts) }
        else { start(from: pr.pos) }
    }
    func start(from: Double) {
        guard let s = streams, let p = playItem(item, s, from: from) else { return }
        playing = p
    }
    func play(_ s: AddonStream, from: Double, native: Bool = false) {
        if !canPlay(s), let u = URL(string: s.externalUrl) { UIApplication.shared.open(u); return }
        let rest = (streams ?? []).filter { canPlay($0) && $0.id != s.id }
        var p = PlayItem(s, title: item.title, start: from, watch: item, alts: Array(rest.prefix(10)))
        p.native = native && s.playable
        playing = p
    }

    func load() async {
        let tvStart = TVBannerMemory.shared.takeResume(item.key)   // من «كمّل على الجوال»
        if index.snap == nil { await index.refresh(model) }
        for e in store.enabled { addonNames[e.id] = store.name(e) }
        desc = item.metas.first { !$0.description.isEmpty }?.description ?? ""
        captioned = CaptionFiles.read(item.key).map { $0.gap(from: 0) == nil && !$0.cues.isEmpty } ?? false
        cast = Array(Set(item.metas.flatMap(\.cast)))
        // استكمال فوري بالرابط المحفوظ (بدون انتظار)
        if autoplay, !didAuto, let pr = hist.entry(item.key), !pr.done, pr.pos >= 20, !pr.streamURL.isEmpty {
            didAuto = true
            playing = PlayItem(url: pr.streamURL, title: item.title, headers: pr.headers, start: pr.pos, watch: item)
        }
        let s = await WatchFeed.shared.streams(item, store) { partial in if !partial.isEmpty { streams = partial } }
        streams = s
        if !didAuto, autoplay || startAt != nil || tvStart != nil {
            didAuto = true
            let from = startAt ?? tvStart ?? hist.entry(item.key).map { $0.done ? 0 : $0.pos } ?? 0
            if let p = playItem(item, s, from: from) { playing = p }
        }
        if desc.isEmpty || cast.isEmpty, let m = item.metas.first,
           let e = store.enabled.first(where: { store.manifests[$0.id]?.supports("meta", type: m.type, id: m.id) == true }),
           let d = try? await AddonClient.json(addonMetaURL(e.base, type: m.type, id: m.id)), let mm = d["meta"].flatMap(AddonMeta.init) {
            if desc.isEmpty { desc = mm.description }
            if cast.isEmpty { cast = mm.cast }
        }
    }
}

struct StreamRow: View {
    let s: AddonStream
    let addon: String
    var why: String? = nil
    let play: () -> Void
    let native: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
        if let why { Label(why, systemImage: "checkmark.seal").font(Theme.font(11, .semibold)).foregroundStyle(Theme.gold) }
        Button(action: play) {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 4) {
                    Text(s.resolution >= 2160 ? "4K" : s.resolution > 0 ? "\(s.resolution)p" : "—").font(Theme.font(12, .bold))
                        .padding(.horizontal, 7).padding(.vertical, 3).background((s.resolution >= 1080 ? Theme.gold : Theme.muted).opacity(0.2), in: Capsule())
                    if s.cached { Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundStyle(Theme.ok) }
                    else if s.notCached { Image(systemName: "hourglass").font(.system(size: 11)).foregroundStyle(Theme.copper) }
                }.frame(width: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name.replacingOccurrences(of: "\n", with: " ")).font(Theme.font(13, .semibold)).lineLimit(2)
                    if !s.title.isEmpty { Text(s.title).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(3) }
                    Text([addon, s.bytes > 0 ? ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file) : "", s.notCached ? "يحتاج تنزيل على الديبريد" : ""].facts())
                        .font(Theme.font(10.5)).foregroundStyle(Theme.muted.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: canPlay(s) ? "play.circle.fill" : "arrow.up.forward.app").font(.system(size: 24)).foregroundStyle(Theme.gold)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if s.playable && s.nativePlayable && s.headers.isEmpty { Button { native() } label: { Label("شغّل بمشغّل الآيفون", systemImage: "play.rectangle") } }
            if s.playable { Button { UIPasteboard.general.string = s.url } label: { Label("انسخ الرابط", systemImage: "doc.on.doc") } }
        }
        }
    }
}

/// ليش هذا الرابط أول؟ (شرح الترتيب)
@MainActor func streamWhy(_ s: AddonStream) -> String {
    var r: [String] = []
    if s.cached { r.append("جاهز على الديبريد") }
    else if RealDebrid.shared.enabled && torrentHash(infoHash: s.infoHash, url: s.url) != nil { r.append("يشتغل مباشرة من حسابك بالريل ديبريد") }
    if s.resolution > 0 { r.append(s.resolution >= 2160 ? "4K" : "\(s.resolution)p") }
    if WatchPrefs.maxGB > 0, s.bytes > 0 { r.append("حجم ضمن حدّك") }
    if let sc = AddonHealth.shared.playScores[s.addon], sc >= 0.7 { r.append("إضافة روابطها تشتغل") }
    return "ليش أول: " + (r.isEmpty ? "أعلى ترتيب" : r.joined(separator: "، "))
}

// MARK: التلفزيون (كل شي هنا يظهر بس لمن فيه تلفزيون مربوط وموصول)

@MainActor enum TVPlay {
    /// موضع الاستكمال المحفوظ، أو -1 (يبدأ من البداية / التلفزيون يقرر).
    static func resumePos(_ item: WatchItem) -> Double {
        guard let pr = WatchHistory.shared.entry(item.key), !pr.done, pr.pos >= 20 else { return -1 }
        return pr.pos
    }
    /// نتيجة الإرسال: اهتزاز خفيف + «اشتغل على التلفزيون»، أو سبب الفشل.
    static func report(_ ok: Bool, _ model: AppModel, onFail: ((String) -> Void)? = nil) {
        if ok { Haptic.tap(); model.flash("اشتغل على التلفزيون"); return }
        let why = TVSync.shared.lastPlayError
        let msg = why.isEmpty ? "ما قدرت أشغّله على التلفزيون" : why
        if let onFail { onFail(msg) } else { model.flash(msg) }
    }
}

/// زر «شغّل على التلفزيون»: مؤشر تحميل وقت الإرسال، ويتعطل لين يرد التلفزيون.
struct TVPlayButton: View {
    enum Style { case wide, row, side, glass }
    @Environment(AppModel.self) private var model
    @State private var tv = TVSync.shared
    @State private var sending = false
    var title = "شغّل على التلفزيون"
    /// النص القصير تحت الأيقونة (أزرار المقاطع الجانبية).
    var caption = "التلفزيون"
    var style: Style = .wide
    let send: () async -> Bool
    var onSent: () -> Void = {}
    /// مكان بديل لرسالة الفشل (مثل المشغّل اللي يغطي الشاشة كلها).
    var onFail: ((String) -> Void)? = nil

    var body: some View {
        if tv.canPlayOnTV {
            button
                .disabled(sending)
                .accessibilityLabel(title)
                .accessibilityValue(sending ? "يرسل للتلفزيون" : "")
                .accessibilityHint("يشغّله على التلفزيون المربوط")
        }
    }

    @ViewBuilder var button: some View {
        switch style {
        case .wide:
            Button(action: fire) {
                HStack(spacing: 6) { icon(13); Text(title).lineLimit(1) }
                    .font(Theme.font(12.5, .semibold)).frame(maxWidth: .infinity).padding(.vertical, 6)
            }.buttonStyle(.quiet)
        case .row:
            Button(action: fire) {
                HStack(spacing: 8) { icon(15); Text(title).lineLimit(1) }.font(Theme.font(16, .semibold)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 20).frame(minHeight: 48).background(Theme.glass, in: Capsule())
            }.buttonStyle(PressScale())
        case .side:
            Button(action: fire) {
                VStack(spacing: 3) {
                    icon(21).foregroundStyle(.white)
                        .frame(width: 46, height: 46).background(.ultraThinMaterial, in: Circle()).environment(\.colorScheme, .dark)
                    Text(caption).font(Theme.font(10.5, .medium)).foregroundStyle(.white).lineLimit(1)
                }.frame(minWidth: 56).contentShape(Rectangle()).shadow(color: .black.opacity(0.35), radius: 4)
            }.buttonStyle(PressScale())
        case .glass:
            Button(action: fire) {
                icon(15).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
            }
        }
    }

    /// الأيقونة، أو مؤشر التحميل وقت الإرسال.
    @ViewBuilder func icon(_ size: CGFloat) -> some View {
        if sending { ProgressView().controlSize(.small).tint(.white) }
        else { Image(systemName: "tv").font(.system(size: size, weight: .semibold)) }
    }

    func fire() {
        guard !sending else { return }
        sending = true
        Task {
            let ok = await send()
            sending = false
            if ok { onSent() }
            TVPlay.report(ok, model, onFail: onFail)
        }
    }
}

/// اللي أخفيته من «كمّل على الجوال» — لهذي الجلسة بس.
@MainActor @Observable final class TVBannerMemory {
    static let shared = TVBannerMemory()
    var dismissed: Set<String> = []
    /// موضع «كمّل هنا» — تاخذه صفحة العمل مرة وحدة وتشغّل منه.
    @ObservationIgnored var resume: [String: Double] = [:]
    func takeResume(_ key: String) -> Double? { resume.removeValue(forKey: key) }
}

/// «كمّل على الجوال»: اللي شغّال على التلفزيون الحين، وتكمله هنا من نفس المكان.
struct TVNowPlayingBanner: View {
    @State private var tv = TVSync.shared
    @State private var memo = TVBannerMemory.shared
    var body: some View {
        if let np = tv.tvNowPlaying, !memo.dismissed.contains(np.item.key) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("كمّل على الجوال").font(Theme.display(17))
                    Spacer()
                    if tv.remotePair != nil {
                        NavigationLink(value: Route.section("tvremote")) { Image(systemName: "appletvremote.gen4").font(.system(size: 18)).foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                            .buttonStyle(.plain).accessibilityLabel("الريموت")
                    }
                    Button { withAnimation { _ = memo.dismissed.insert(np.item.key) } } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("إخفاء")
                }
                HStack(spacing: 12) {
                    PhotoView(ref: np.item.poster, trusted: true).frame(width: 104, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(np.item.title).font(Theme.font(13.5, .semibold)).lineLimit(2)
                        Text(status(np)).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                        if np.len > 0 {
                            ProgressView(value: min(1, max(0, np.pos / np.len))).tint(Theme.gold).environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    Spacer(minLength: 0)
                }
                // رابط بقيمة (مو بوجهة): لو اختفى الشريط بعدين ما ترجع الصفحة المفتوحة
                NavigationLink(value: Route.watchItem(np.item)) {
                    Text("كمّل هنا").font(Theme.font(16, .semibold)).foregroundStyle(Theme.onPrimary)
                        .frame(maxWidth: .infinity, minHeight: 48).background(Theme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded {
                    if np.item.key.hasPrefix("site:") { SitesPrefs.shared.savePosition(String(np.item.key.dropFirst(5)), np.pos, dur: np.len) }
                    memo.resume[np.item.key] = max(0, np.pos); _ = memo.dismissed.insert(np.item.key) })
                .accessibilityHint("يفتحه في الجوال من \(fmtTime(np.pos))")
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, Space.page)
            .accessibilityElement(children: .contain)
        }
    }
    func status(_ np: TVNowPlaying) -> String {
        let at = np.len > 0 ? "\(fmtTime(np.pos)) من \(fmtTime(np.len))" : fmtTime(np.pos)
        return (np.playing ? "على التلفزيون" : "موقّف على التلفزيون") + "، " + at
    }
}

// MARK: التحميلات

struct WatchDownloadsView: View {
    @State private var dls = WatchDownloads.shared
    var body: some View {
        ThemedList {
            if dls.list.isEmpty { EmptyNote(icon: "arrow.down.circle", title: "ما حمّلت شي للحين", message: "افتح أي عمل من إضافاتك واضغط «تحميل»، ويشتغل بدون نت.") }
            else { Section { Text("المحمّل: \(ByteCountFormatter.string(fromByteCount: dls.usedBytes, countStyle: .file))").font(Theme.font(12.5)).foregroundStyle(Theme.muted) } }
            ForEach(dls.list.uniqued) { d in
                NavigationLink { WatchItemView(item: d.item).themedScreen() } label: {
                    HStack(spacing: 12) {
                        PhotoView(ref: d.item.poster, trusted: true).frame(width: 96, height: 56).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(d.item.title).font(Theme.font(TextSize.body, .semibold)).lineLimit(2)
                            if d.state == 0 { ProgressView(value: d.progress).tint(Theme.gold).environment(\.layoutDirection, .leftToRight) }
                            else { Text(d.state == 1 ? ByteCountFormatter.string(fromByteCount: d.bytes, countStyle: .file) : "فشل التحميل").font(Theme.font(11)).foregroundStyle(d.state == 1 ? Theme.muted : Theme.rose) }
                        }
                    }
                }
                .swipeActions { Button("حذف", role: .destructive) { dls.delete(d.item.key) } }
            }
        }
        .pageTitle("التحميلات")
    }
}

// MARK: الإحصائيات

@MainActor struct WatchStatsData {
    var days: [String: Double] = [:]
    var perf: [String: Double] = [:]
    var done: [String: Double] = [:]
    init(_ m: AppModel) {
        let o = m.store.kv("watch_stats")?.object ?? [:]
        days = (o["d"]?.object ?? [:]).compactMapValues(\.number)
        perf = (o["p"]?.object ?? [:]).compactMapValues(\.number)
        done = (o["n"]?.object ?? [:]).compactMapValues(\.number)
    }
    func since(_ n: Int) -> String { Self.dayFmt.string(from: Date().addingTimeInterval(-Double(n) * 86400)) }
    static let dayFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    var weekSecs: Double { let s = since(6); return days.filter { $0.key >= s }.values.reduce(0, +) }
    var weekDone: Int { let s = since(6); return safeInt(Double(done.filter { $0.key >= s }.values.reduce(0, +))) }
    func month(_ prefix: String) -> (secs: Double, done: Int) { (days.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +), safeInt(Double(done.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)))) }
    func hours(_ s: Double) -> String { s >= 3600 ? String(format: "%.1f س", s / 3600) : "\(safeInt(s / 60)) د" }
}

struct WatchStatsView: View {
    @Environment(AppModel.self) private var model
    @State private var hist = WatchHistory.shared
    var body: some View {
        let st = WatchStatsData(model)
        let thisMonth = String(todayStr().prefix(7))
        let m = st.month(thisMonth)
        let top: [(Performer, Double)] = st.perf.sorted { $0.value > $1.value }.prefix(8).compactMap { kv in model.performers.first { $0.id == kv.key }.map { ($0, kv.value) } }
        let last14 = (0..<14).reversed().map { st.since($0) }
        let maxDay = max(1, last14.map { st.days[$0] ?? 0 }.max() ?? 1)
        let monthStart = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))?.timeIntervalSince1970 ?? 0
        let rated: [(WatchItem, Int)] = hist.finished.filter { $0.updated >= monthStart }.compactMap { e in WatchIndex.shared.work(e.item.workKey).map { (e.item, $0.r) } }.filter { $0.1 > 0 }
        let bestThisMonth = rated.max { $0.1 < $1.1 }
        ThemedList {
            PageSection("ملخص هالشهر") {
                StatStrip([(st.hours(m.secs), "وقت المشاهدة"), ("\(m.done)", "عمل خلصته"), (st.hours(st.weekSecs), "هالأسبوع")])
                if let p = top.first { FactRow(label: "أكثر ممثلة شفت لها", value: p.0.name) }
                if let b = bestThisMonth { FactRow(label: "أعلى تقييم", value: b.0.title) }
            }
            PageSection("آخر 14 يوم") {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(last14.distinct, id: \.self) { d in
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 3).fill((st.days[d] ?? 0) >= maxDay ? Theme.gold : (st.days[d] ?? 0) > 0 ? Theme.wine : Theme.line)
                                .frame(height: max(4, 90 * (st.days[d] ?? 0) / maxDay))
                            Text(String(d.suffix(2))).font(Theme.font(9)).foregroundStyle(Theme.muted)
                        }.frame(maxWidth: .infinity)
                    }
                }.frame(height: 110).environment(\.layoutDirection, .leftToRight)
            }
            if !top.isEmpty {
                PageSection("أكثر ممثلات شفت لهن") {
                    ForEach(top.uniq { $0.0.id }, id: \.0.id) { row in
                        NavigationLink(value: Route.watchPerformer(row.0.id)) {
                            HStack(spacing: 14) { Avatar(p: row.0, size: 52); Text(row.0.name).font(Theme.font(16, .semibold)); Spacer(); Text(st.hours(row.1)).foregroundStyle(Theme.muted) }
                        }
                    }
                }
            }
        }
        .pageTitle("إحصائيات المشاهدة")
    }
}

private struct SiteLookup: View {
    let title: String
    let people: [String]
    @State private var attempt = 0
    @State private var busy = false
    @State private var results: [Answer] = []
    @State private var invalidTitle = false
    struct Answer: Sendable {
        let site: String
        let urls: [URL]?
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { attempt += 1 } label: {
                Label(busy ? "أدوّر لك…" : "دوّر بالعنوان في ٣ مواقع", systemImage: "magnifyingglass")
            }.disabled(busy)
            if invalidTitle { Text("العنوان ما يصلح للبحث، جرّب روابط الإضافات").foregroundStyle(Theme.muted) }
            ForEach(results, id: \.site) { answer in
                if let urls = answer.urls {
                    if urls.isEmpty { Text("\(answer.site): ما لقيت تطابق كافي").foregroundStyle(Theme.muted) }
                    ForEach(Array(urls.enumerated()), id: \.offset) { i, url in
                        Link("افتح \(answer.site)، خيار \(i + 1)", destination: url)
                    }
                } else { Text("\(answer.site): ما ردّ، جرّب البحث اليدوي").foregroundStyle(Theme.muted) }
            }
        }.font(Theme.font(13, .semibold))
        .task(id: attempt) {
            guard attempt > 0 else { return }
            busy = true
            defer { busy = false }
            let query = title.trimmingCharacters(in: .whitespacesAndNewlines)
            invalidTitle = query.isEmpty || query.contains("://") || query.contains("@") || query.count > 160
            guard !invalidTitle else { return }
            let names = people
            results = []
            let answers = await boundedMap(["Pornhub", "RedTube", "Eporner"], limit: 3) { site in
                await Self.find(site, query, names)
            }
            if !Task.isCancelled { results = answers.sorted { ($0.urls?.count ?? -1) > ($1.urls?.count ?? -1) } }
        }
    }
    nonisolated static func find(_ site: String, _ query: String, _ names: [String]) async -> Answer {
        let base: String
        switch site {
        case "Pornhub": base = "https://www.pornhub.com/webmasters/search"
        case "RedTube": base = "https://api.redtube.com/?data=redtube.Videos.searchVideos&output=json"
        default: base = "https://www.eporner.com/api/v2/video/search/?per_page=30&format=json"
        }
        let failed = Answer(site: site, urls: nil)
        guard var parts = URLComponents(string: base) else { return failed }
        parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: site == "Eporner" ? "query" : "search", value: query)]
        guard let url = parts.url else { return failed }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpShouldHandleCookies = false
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 4_194_304,
              let root = try? JSONValue.parse(data), let videos = root["videos"]?.array else { return failed }
        var urls: [URL] = []
        for row in videos.prefix(40) {
            let v = row["video"]?.object ?? row.object ?? [:]
            let cast = v["pornstars"]?.array?.compactMap { $0["pornstar_name"]?.text } ?? []
            guard let t = v["title"]?.text, siteTitleMatches(query, result: t, people: names, cast: cast),
                  let id = (v["video_id"] ?? v["id"])?.text, id.range(of: #"^[A-Za-z0-9_-]{1,80}$"#, options: .regularExpression) != nil else { continue }
            let path = site == "Pornhub" ? "https://www.pornhub.com/view_video.php?viewkey=\(id)" :
                (site == "RedTube" ? "https://www.redtube.com/\(id)" : "https://www.eporner.com/embed/\(id)/")
            if let u = URL(string: path), !urls.contains(u) { urls.append(u) }
            if urls.count == 3 { break }
        }
        return Answer(site: site, urls: urls)
    }
}
