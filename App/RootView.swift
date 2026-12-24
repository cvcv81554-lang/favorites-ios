import SwiftUI
import FavCore

/// التنقل الرئيسي: تبويباتك (حتى 4 تختارها من «المزيد» ← «الشريط السفلي») + المزيد.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TabsConfig.key) private var tabsRaw = ""
    @State private var tab = "home"
    @State private var paths: [String: NavigationPath] = [:]
    @State private var quick = QuickLaunch.shared
    @State private var links = LinkInbox.shared
    @State private var reminders = ReminderCenter.shared

    var body: some View { if SectionWalker.enabled { SectionWalker() } else { tabs } }

    @ViewBuilder private var tabs: some View {
        let ids = TabsConfig.ids(tabsRaw)
        let byId = Dictionary(TabsConfig.choices(model).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        TabView(selection: $tab) {
            ForEach(ids, id: \.self) { id in
                let c = byId[id] ?? TabsConfig.builtIns[0]
                TabContent(id: id, path: path(id)).tabItem { Label(c.title, systemImage: c.icon) }.tag(id)
            }
            ZoomRoot { NavigationStack(path: path("more")) { MoreView().routes() } }
                .tabItem { Label("المزيد", systemImage: "ellipsis.circle") }.tag("more")
        }
        .sensoryFeedback(.selection, trigger: tab)
        .overlay(alignment: .bottom) { if DemoData.enabled { PerfOverlay().padding(.bottom, 92).padding(.horizontal, 60) } }
        .background(DerivedDriver())
        .onAppear { if !ids.contains(tab) && tab != "more" { tab = ids.first ?? "home" }; QuickLaunch.install(); handleQuick() }
        .onChange(of: tabsRaw) { _, _ in if !TabsConfig.ids(tabsRaw).contains(tab) && tab != "more" { tab = TabsConfig.ids(tabsRaw).first ?? "home" } }
        .onChange(of: quick.pending) { _, _ in handleQuick() }
        .onChange(of: model.privacy.locked) { _, _ in handleQuick() }
        .onOpenURL { LinkInbox.shared.take($0) }
        // ورا القفل ما يطلع شي: الرابط ينتظر
        .sheet(item: Binding(get: { model.privacy.locked ? nil : links.pending }, set: { if !model.privacy.locked { links.pending = $0 } })) { AddLinkView(item: $0) }
        .sheet(item: Binding(get: { reminders.picking }, set: { reminders.picking = $0 })) { ReminderPicker(draft: $0) }
    }

    func path(_ id: String) -> Binding<NavigationPath> {
        Binding(get: { paths[id] ?? NavigationPath() }, set: { paths[id] = $0 })
    }

    /// اختصار من أيقونة التطبيق: يفتح التبويب أو الشاشة مباشرة.
    func handleQuick() {
        guard let t = quick.pending, !model.privacy.locked else { return }   // ورا القفل ما ينفتح شي (الفيديو يبدأ لحاله)
        quick.pending = nil
        if t.hasPrefix("tab.") {
            let id = String(t.dropFirst(4))
            tab = TabsConfig.ids(tabsRaw).contains(id) ? id : (TabsConfig.ids(tabsRaw).first ?? "home")
            return
        }
        guard let r = t.hasPrefix("to:") ? AlertCenter.shared.route(String(t.dropFirst(3)), model) : QuickLaunch.route(t) else { return }
        let target = TabsConfig.ids(tabsRaw).first ?? "home"
        tab = target
        var p = NavigationPath(); p.append(r)
        paths[target] = p
    }
}

/// رفوف الرئيسية من المكتبة — بوابة +18 مرة هنا على كل الرفوف.
struct HomeData: Sendable {
    let stars, topRated, toRate, added, recent: [Performer]
    init(_ all: [Performer], ignored: Ignored = Ignored()) {
        let ps = all.filter { !$0.isMinor }
        stars = Self.starPool(ps.filter { !ignored.hides($0) })
        topRated = ps.filter { $0.rating > 0 }.sorted { $0.rating > $1.rating }
        toRate = ps.filter { $0.rating == 0 && !ignored.hides($0) }
        added = ps.sorted { $0.added > $1.added }
        recent = ps.map { ($0, $0.raw["lastView"]?.number ?? 0) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
    }
    static func starPool(_ ps: [Performer]) -> [Performer] {
        let pool = ps.filter { ($0.fav || $0.rating >= 4) && !$0.cover.isEmpty }
        return (pool.count >= 3 ? pool : ps.filter { !$0.cover.isEmpty }).sorted { $0.id < $1.id }
    }
}

/// الرئيسية: نجمة اليوم، الأرقام، اختصارات، رفوف، وملاحظات الذكاء.
struct HomeView: View {
    @Environment(AppModel.self) private var model

    /// اختيار يومي ثابت من المفضلات (التقييم 4+) ذوات الصور، وإلا من كل من لها صورة. (نفسه في الويدجت)
    nonisolated static func starOfDay(_ ps: [Performer], skip: Int = 0) -> Performer? { star(HomeData.starPool(ps), skip: skip) }
    nonisolated static func star(_ all: [Performer], skip: Int) -> Performer? {
        guard !all.isEmpty else { return nil }
        return all[(Int(Date().timeIntervalSince1970 / 86400) + skip) % all.count]
    }
    /// رفوف الممثلات محسوبة في الخلفية مرة لكل تعديل (كانت تصفية وترتيب للمكتبة كلها في كل رسم).
    @State private var data: HomeData?
    @State private var dataRev = -1
    @State private var skip = 0
    /// «اختيار اليوم» الظاهر — ما يتكرر في الرفوف تحته.
    @State private var spotKey: String?

    @State private var editing = false
    @State private var importing = false
    @AppStorage("home_order") private var orderRaw = ""
    @AppStorage(SectionMemory.pinsKey) private var pinsRaw = ""
    @AppStorage("home_hidden") private var hiddenRaw = ""
    @State private var pastCover = false

    var body: some View {
        let t = model.derived.today
        let ready = model.derived.ready
        let blocks = HomeBlock.ordered(orderRaw).filter { !hidden.contains($0) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xl) {
                if let ps = data {
                    let shelves = workShelves(blocks, t)
                    let filled = blocks.filter { hasContent($0, t, ps, shelves) }
                    // الغلاف، ثم «يومك»، ثم أول رف فيه شي: ظاهرة من البداية فتُبنى مباشرة. الباقي بترتيبك وكسول.
                    VStack(alignment: .leading, spacing: Space.xl) {
                        if let star = Self.star(ps.stars, skip: skip) { hero(model.performer(star.id) ?? star).onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 110 } action: { pastCover = $0 } }
                        else { EmptyStateView(icon: "star.circle", title: "مكتبتك فارغة", message: "استورد نسختك الاحتياطية، أو أضف ممثلة من «المكتبة».", actionTitle: "استورد نسخة احتياطية") { importing = true }.frame(height: 320).padding(.top, 60) }
                        todayHeader(t)
                        AlertsPrompt()
                        YearStoryEntry()
                        if blocks.contains(.continueWatch) && !filled.contains(.continueWatch) { TVNowPlayingBanner() }   // «كمّل على الجوال» حتى بدون عمل ناقص
                        // لين تجهز الحسابات مكان الرف محجوز، فما يتبدّل أول رف قدّامك
                        if ready { if let first = filled.first { block(first, t, ps, shelves) } } else { shelfSkeleton.shimmer() }
                        HomeSpotlight(shown: $spotKey)
                        shortcuts
                    }
                    ForEach(ready ? filled.dropFirst() : filled[...]) { blk in block(blk, t, ps, shelves) }
                    Button { editing = true } label: { Label("رتّب الرئيسية", systemImage: "slider.horizontal.3").font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 32) }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                } else { homeSkeleton }
            }
            .padding(.bottom, Space.xl)
        }
        .pausesLivePhotosWhileScrolling()
        .accessibilityIdentifier("home.scroll")
        .task(id: model.revision) {
            let rev = model.revision
            guard dataRev != rev else { return }
            if data != nil { do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return } }   // دمج التعديلات المتتالية
            let lib = model.performers, ig = model.ignored
            let d = await Task.detached(priority: .userInitiated) { HomeData(lib, ignored: ig) }.value
            if Task.isCancelled { return }
            data = d; dataRev = rev
        }
        .sheet(isPresented: $importing) { NavigationStack { ImportView().themedScreen() } }
        .noTopEdgeEffect()
        .ignoresSafeArea(edges: .top)
        .background(Theme.bg)
        .solidTopBar(pastCover)
        .navigationTitle("الرئيسية")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }   // العنوان ما ينرسم فوق صورة نجمة اليوم
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: Route.find) { Image(systemName: "magnifyingglass") }.accessibilityLabel("بحث").accessibilityIdentifier("home.search")
                NavigationLink(value: Route.reels) { Image(systemName: "play.rectangle.on.rectangle") }.accessibilityLabel("مقاطع").accessibilityIdentifier("home.reels")
            }
        }
        .sheet(isPresented: $editing) { HomeLayoutEditor(orderRaw: $orderRaw, hiddenRaw: $hiddenRaw).presentationDetents([.large]) }
    }

    var hidden: Set<HomeBlock> { HomeBlock.hidden(hiddenRaw) }

    /// أول لحظات الفتح: شكل الغلاف والرف لين تجهز الرفوف في الخلفية.
    var homeSkeleton: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Theme.surface.containerRelativeFrame(.vertical) { h, _ in Self.heroHeight(h) }
            shelfSkeleton
        }.shimmer()
    }

    var shelfSkeleton: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            RoundedRectangle(cornerRadius: Radius.s).fill(Theme.surface).frame(width: 160, height: 24)
            HStack(spacing: Space.m) { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: Radius.m).fill(Theme.surface).frame(width: 232, height: 130) } }
        }
        .padding(.horizontal, Space.l).frame(maxWidth: .infinity, alignment: .leading).clipped()
        .accessibilityElement(children: .ignore).accessibilityLabel("جاري التحميل")
    }

    /// حوالي 42٪ من الشاشة: يبان تحته «يومك» وأول رف.
    nonisolated static func heroHeight(_ h: CGFloat) -> CGFloat { min(460, max(300, h * 0.42)) }

    /// هل للكتلة شي تعرضه الآن (الفارغة ما تاخذ مسافة في القائمة الكسولة).
    func hasContent(_ b: HomeBlock, _ t: TodayData, _ ps: HomeData, _ shelves: [HomeBlock: [(FavCore.WorkGroup, String)]]) -> Bool {
        switch b {
        case .continueWatch: return !WatchHistory.shared.inProgress.isEmpty
        case .fresh, .upcoming, .missed, .studioMonth: return !(shelves[b] ?? []).isEmpty
        case .memories: return !t.memories.isEmpty || !t.dreamHits.isEmpty
        case .challenge: return !t.challenges.isEmpty || t.streak.current > 0
        case .returned: return !t.returned.isEmpty
        case .mixes: return !t.mixes.isEmpty
        case .dreams: return !t.dreams.isEmpty
        case .news: return !model.derived.topNews.isEmpty
        case .suggestions: return model.derived.scored.contains { $0.match >= minTasteMatch }
        case .because: return !(model.derived.because?.items.isEmpty ?? true)
        case .myTop: return !myTop.isEmpty
        case .insight: return model.derived.insight != nil
        case .recent: return !ps.recent.isEmpty
        case .topRated: return !ps.topRated.isEmpty
        case .birthdays: return !model.derived.birthdays.isEmpty
        case .toRate: return !ps.toRate.isEmpty
        case .added: return !ps.added.isEmpty
        }
    }

    /// أعمال رفوف الرئيسية بالترتيب الظاهر: كل عمل يطلع في رف واحد بس (ولا يكرر «اختيار اليوم»)،
    /// وأي عمل مرتبط بقاصر ما يطلع أبدًا.
    func workShelves(_ blocks: [HomeBlock], _ t: TodayData) -> [HomeBlock: [(FavCore.WorkGroup, String)]] {
        var used = Set<String>()
        if let spotKey { used.insert(spotKey) }
        var out: [HomeBlock: [(FavCore.WorkGroup, String)]] = [:]
        for b in blocks {
            let raw: [(FavCore.WorkGroup, String)]
            switch b {
            case .fresh: raw = t.fresh.map { ($0.g, $0.why) }
            case .missed: raw = t.missed.map { ($0.g, $0.why.first ?? "") }
            case .studioMonth: raw = (t.studioMonth.first?.works.prefix(10) ?? []).map { ($0, $0.who.prefix(2).map(\.name).joined(separator: "، ")) }
            case .upcoming: raw = model.derived.upcomingFav.map { ($0, Self.whenCaption($0)) }
            default: continue
            }
            let kept = raw.filter { !used.contains($0.0.key) && !$0.0.who.contains(where: \.isMinor) }
            for k in kept { used.insert(k.0.key) }
            out[b] = kept
        }
        return out
    }

    /// «بعد ٣ أيام» / «بكرة» / التاريخ — للقادمة.
    static func whenCaption(_ g: FavCore.WorkGroup) -> String {
        guard g.d.count >= 10 else { return g.y.isEmpty ? "قريبًا" : g.y }
        guard let n = daysUntil(String(g.d.prefix(10))) else { return String(g.d.prefix(10)) }
        switch n {
        case ..<1: return "اليوم"
        case 1: return "بكرة"
        case 2...10: return "بعد \(n) أيام"
        default: return String(g.d.prefix(10))
        }
    }

    /// سطر «يومك»: ملخص ما تغيّر اليوم بأرقام تفتح أقسامها.
    @ViewBuilder func todayHeader(_ t: TodayData) -> some View {
        let chips: [(String, String, Route)] = [
            t.fresh.isEmpty ? nil : ("\(t.fresh.count) جديد", "calendar.badge.plus", Route.fresh),
            t.returned.isEmpty ? nil : ("\(t.returned.count) رجعوا", "arrow.uturn.backward", Route.careerStatus),
            t.upcomingWeek.isEmpty ? nil : ("\(t.upcomingWeek.count) هالأسبوع", "calendar", Route.calendar),
            t.missedCount == 0 ? nil : ("\(t.missedCount) فاتتك", "exclamationmark.circle", Route.missed),
        ].compactMap { $0 }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("يومك").font(Theme.font(TextSize.title, .bold)).accessibilityAddTraits(.isHeader)
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }.padding(.horizontal, 16)
            if chips.isEmpty { Text("لا جديد اليوم — تصفّح خلطة الأسبوع تحت.").font(Theme.font(13)).foregroundStyle(Theme.muted).padding(.horizontal, 16) }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chips, id: \.0) { c in
                            NavigationLink(value: c.2) {
                                LinkChip(text: c.0, icon: c.1)
                            }.buttonStyle(PressScale())
                        }
                    }.padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder func block(_ b: HomeBlock, _ t: TodayData, _ ps: HomeData, _ shelves: [HomeBlock: [(FavCore.WorkGroup, String)]]) -> some View {
        switch b {
        case .continueWatch: ContinueWatchingRow()
        case .memories: memoriesCard(t)
        case .challenge: ChallengeCard()
        case .studioMonth:
            if let top = t.studioMonth.first {
                workShelf("استوديو الشهر: \(top.name)", shelves[.studioMonth] ?? [], more: .studioMonth)
            }
        case .news: newsCard
        case .fresh: workShelf("الجديد لمفضلاتك", shelves[.fresh] ?? [], more: .fresh)
        case .returned:
            PerformerShelf(title: "رجعوا بعد غياب", items: t.returned.map(\.0)) { p in t.returned.first { $0.0.id == p.id }.map { "رجعت \(dayString($0.1).prefix(7))" } }
        case .upcoming: workShelf("إصدارات قادمة لمفضلاتك", shelves[.upcoming] ?? [], more: .calendar)
        case .missed: workShelf("أعمال فاتتك", shelves[.missed] ?? [], more: .missed)
        case .mixes: mixesShelf(t)
        case .dreams: dreamsCard(t)
        case .suggestions: suggestions
        case .because: BecauseYouLikeShelf()
        case .myTop: PerformerShelf(title: "ترتيبي", items: myTop) { p in model.myRank(p.id).map { "#\($0)" } }
        case .insight: insightCard
        case .recent: PerformerShelf(title: "تابعت مؤخرًا", items: ps.recent)
        case .topRated: PerformerShelf(title: "الأعلى تقييمًا", items: ps.topRated)
        case .birthdays:
            let bd = model.derived.birthdays
            let bdById = Dictionary(bd.map { ($0.0.id, ($0.1, $0.2)) }, uniquingKeysWith: { a, _ in a })
            PerformerShelf(title: "أعياد ميلاد قريبة", items: bd.map(\.0)) { p in bdById[p.id].map { $0.0 == 0 ? "اليوم، تكمل \($0.1)" : "بعد \($0.0) يوم · \($0.1)" } }
        case .toRate: PerformerShelf(title: "بانتظار تقييمك", items: ps.toRate)
        case .added: PerformerShelf(title: "أُضيفت حديثًا", items: ps.added)
        }
    }

    /// رف أعمال أفقي ببطاقات عريضة وسبب ظهورها.
    @ViewBuilder func workShelf(_ title: String, _ items: [(FavCore.WorkGroup, String)], more: Route) -> some View {
        if !items.isEmpty {
            Shelf(title: title) { NavigationLink(value: more) { MoreLabel() } } items: {
                ForEach(items, id: \.0.key) { it in NavigationLink(value: Route.work(it.0.key)) { WorkCard(g: it.0, caption: it.1) }.buttonStyle(PressScale()) }
            }
        }
    }

    @ViewBuilder func memoriesCard(_ t: TodayData) -> some View {
        let hits = t.dreamHits
        if !t.memories.isEmpty || !hits.isEmpty {
            Card {
                Label("ذكريات وأحداث", systemImage: "clock.arrow.circlepath").font(Theme.font(15, .bold))
                ForEach(hits.prefix(3), id: \.1.key) { h in
                    NavigationLink(value: Route.work(h.1.key)) {
                        HStack(spacing: 10) {
                            ZStack { Avatar(p: h.0.a, size: 34).offset(x: -10); Avatar(p: h.0.b, size: 34).offset(x: 10) }.frame(width: 56)
                            VStack(alignment: .leading, spacing: 1) { Text("تحقّقت: \(h.0.a.name) و\(h.0.b.name) معًا").font(Theme.font(13, .bold)); Text(h.1.t).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(1) }
                        }
                    }.buttonStyle(.plain)
                }
                ForEach(t.memories.prefix(4)) { m in
                    NavigationLink(value: Route.performer(m.p.id)) {
                        HStack(spacing: 10) {
                            Avatar(p: m.p, size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.p.name).font(Theme.font(13, .bold))
                                Text((m.inDays == 0 ? "اليوم: " : m.inDays == 1 ? "بكرة: " : "بعد \(m.inDays) أيام: ") + m.text).font(Theme.font(12)).foregroundStyle(Theme.muted)
                            }
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
        }
    }

    @ViewBuilder func mixesShelf(_ t: TodayData) -> some View {
        if !t.mixes.isEmpty {
            Shelf(title: "خلطات الأسبوع", note: "تتجدد كل أسبوع") { EmptyView() } items: {
                ForEach(t.mixes) { m in NavigationLink { MixView(mix: m).themedScreen() } label: { MixCard(mix: m) }.buttonStyle(PressScale()) }
            }
        }
    }

    @ViewBuilder func dreamsCard(_ t: TodayData) -> some View {
        if let d = t.dreams.first {
            NavigationLink { DreamPairsView().themedScreen() } label: {
                Card {
                    HStack { Label("ثنائي تتمناه", systemImage: "person.2.wave.2").font(Theme.font(15, .bold)); Spacer(); Image(systemName: "chevron.forward").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                    HStack(spacing: 12) {
                        Avatar(p: d.a, size: 52); Image(systemName: "plus").foregroundStyle(Theme.muted); Avatar(p: d.b, size: 52)
                        VStack(alignment: .leading, spacing: 2) { Text("\(d.a.name) و\(d.b.name)").font(Theme.font(14, .bold)).lineLimit(2); Text(d.why.first ?? "").font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(2) }
                    }
                }
            }.buttonStyle(.plain).padding(.horizontal, 16)
        }
    }

    var myTop: [Performer] { (model.store.kv("my_rank")?.array ?? []).compactMap { $0.string.flatMap { model.performer($0) } }.prefix(15).map { $0 } }

    /// آخر 3 أخبار عن ممثلاتك.
    @ViewBuilder var newsCard: some View {
        let items = model.derived.topNews
        if !items.isEmpty {
            NavigationLink(value: Route.news) {
                Card {
                    HStack { Label("آخر الأخبار", systemImage: "newspaper.fill").font(Theme.font(16, .bold)); Spacer(); Image(systemName: "chevron.forward").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                    ForEach(items) { n in
                        HStack(spacing: 10) {
                            PhotoView(ref: n.image).frame(width: 34, height: 34).clipShape(Circle())
                            VStack(alignment: .leading, spacing: 1) { Text(n.name).font(Theme.font(13, .bold)); Text(n.text).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(1) }
                        }
                    }
                }
            }.buttonStyle(.plain).padding(.horizontal, 16)
        }
    }

    /// مقترحات اليوم (تطابق 70٪+) من الاكتشاف.
    @ViewBuilder var suggestions: some View {
        let scored = model.derived.scored.filter { $0.match >= minTasteMatch }.sorted { $0.match > $1.match }
        if !scored.isEmpty {
            Shelf(title: "مقترحات لك", note: "تطابق 70٪+") { EmptyView() } items: {
                ForEach(scored.prefix(12)) { s in NavigationLink(value: Route.candidate(s.c)) { CandCard(s: s) }.buttonStyle(PressScale()) }
            }
        }
    }

    /// غلاف بعرض الشاشة يمتد تحت شريط الحالة، يتمدد عند السحب للأسفل.
    /// الصورة تُقص حول الوجه (لا من المنتصف)، والصغيرة لا تُكبَّر حتى تتشوش، والتمدد بتأثير مرئي بلا إعادة تحميل.
    func hero(_ star: Performer) -> some View {
        ZStack(alignment: .bottomLeading) {
            NavigationLink(value: Route.performer(star.id)) {
                // صورها تتبدّل بهدوء (كل ٤ ثواني) — وتثبت مع «تقليل الحركة»
                LivePortrait(p: star, interval: 4, smart: true)
                    .visualEffect { content, proxy in
                        let y = proxy.frame(in: .global).minY
                        return content.scaleEffect(y > 0 ? 1 + y / 560 : 1, anchor: .bottom)
                    }
            }.buttonStyle(.plain).accessibilityHidden(true)   // «افتح ملفها» تحته يؤدي الغرض
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.4),
                                   .init(color: Theme.bg.opacity(0.8), location: 0.75), .init(color: Theme.bg, location: 1)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                Text("نجمة اليوم").font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.gold)
                Text(star.name).font(Theme.font(TextSize.display, .bold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    if star.rating > 0 { Stars(value: star.rating, size: 14) }
                    Text([star.age.map { "\($0) سنة" } ?? "", star.country].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(13)).foregroundStyle(.white.opacity(0.8))
                }
                HStack(spacing: 10) {
                    NavigationLink(value: Route.performer(star.id)) {
                        PrimaryLabel(text: "افتح ملفها", icon: "person.crop.rectangle")
                    }.buttonStyle(PressScale())
                    GlassButton(icon: star.fav ? "heart.fill" : "heart", tint: star.fav ? Theme.rose : .white, label: star.fav ? "إزالة من المفضلة" : "أضف للمفضلة") { model.save(star.with(["fav": .bool(!star.fav)])) }
                    GlassButton(icon: "shuffle", label: "نجمة ثانية") { withAnimation(.snappy) { skip += 1 } }
                }.padding(.top, 6)
            }.padding(.horizontal, Space.l).padding(.bottom, Space.s)
        }
        .containerRelativeFrame(.vertical) { h, _ in Self.heroHeight(h) }
        .frame(maxWidth: .infinity)
        .zoomSource(star.id)
    }

    /// اختصارات: الأقسام اللي ثبّتها في «المزيد»، وإلا أهم 5.
    var shortcuts: some View {
        let pins = pinsRaw.split(separator: "|").map(String.init)
        let cat = Dictionary(AppSection.catalog(model).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let pinned = pins.compactMap { cat[$0] }.prefix(6)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                if TVSync.shared.tvNowPlaying != nil, TVSync.shared.remotePair != nil { link("الريموت", "appletvremote.gen4", .section("tvremote")) }
                if pinned.isEmpty {
                    link("المشاهدة", "play.tv.fill", .watch)
                    link("الأخبار", "newspaper.fill", .news)
                    link("التقويم", "calendar", .calendar)
                    link("ملخص الشهر", "calendar.badge.clock", .recap)
                    link("رحلة اكتشاف", "point.topleft.down.to.point.bottomright.curvepath", .journey)
                } else {
                    ForEach(Array(pinned)) { sec in link(sec.shortTitle, sec.icon, sec.route) }
                }
            }.padding(.horizontal, Space.l)
        }
    }
    func link(_ t: String, _ i: String, _ r: Route) -> some View {
        NavigationLink(value: r) { LinkChip(text: t, icon: i) }.buttonStyle(PressScale())
    }

    @ViewBuilder var insightCard: some View {
        if let top = model.derived.insight {
            NavigationLink(value: Route.intelligence) {
                Card {
                    Label("من ذكاء المفضلة", systemImage: "brain.head.profile").font(Theme.font(13, .semibold)).foregroundStyle(.secondary)
                    Text("أقوى ما يرفع تقييمك: \(top.label)").font(Theme.font(15, .semibold))
                    Text("\(top.n) ممثلة · متوسطك لها \(String(format: "%.1f", top.mean))").font(Theme.font(12)).foregroundStyle(Theme.muted)
                }
            }.buttonStyle(.plain).padding(.horizontal, 16)
        }
    }

}
