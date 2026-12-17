import SwiftUI
import FavCore

/// التنقل الرئيسي: تبويباتك (حتى 4 تختارها من «المزيد» ← «الشريط السفلي») + المزيد.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TabsConfig.key) private var tabsRaw = ""
    @State private var tab = "home"
    @State private var paths: [String: NavigationPath] = [:]
    @State private var quick = QuickLaunch.shared

    var body: some View {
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
    }

    func path(_ id: String) -> Binding<NavigationPath> {
        Binding(get: { paths[id] ?? NavigationPath() }, set: { paths[id] = $0 })
    }

    /// اختصار من أيقونة التطبيق: يفتح التبويب أو الشاشة مباشرة.
    func handleQuick() {
        guard let t = quick.pending else { return }
        quick.pending = nil
        if t.hasPrefix("tab.") {
            let id = String(t.dropFirst(4))
            tab = TabsConfig.ids(tabsRaw).contains(id) ? id : (TabsConfig.ids(tabsRaw).first ?? "home")
            return
        }
        guard let r = QuickLaunch.route(t) else { return }
        let target = TabsConfig.ids(tabsRaw).first ?? "home"
        tab = target
        var p = NavigationPath(); p.append(r)
        paths[target] = p
    }
}

/// الرئيسية: نجمة اليوم، الأرقام، اختصارات، رفوف، وملاحظات الذكاء.
struct HomeView: View {
    @Environment(AppModel.self) private var model

    /// اختيار يومي ثابت من المفضلات (التقييم 4+) ذوات الصور، وإلا من كل من لها صورة. (نفسه في الويدجت)
    static func starOfDay(_ ps: [Performer], skip: Int = 0) -> Performer? {
        let pool = ps.filter { ($0.fav || $0.rating >= 4) && !$0.cover.isEmpty }
        let all = (pool.count >= 3 ? pool : ps.filter { !$0.cover.isEmpty }).sorted { $0.id < $1.id }
        guard !all.isEmpty else { return nil }
        return all[(Int(Date().timeIntervalSince1970 / 86400) + skip) % all.count]
    }
    @State private var skip = 0

    @State private var editing = false
    @State private var importing = false
    @AppStorage("home_order") private var orderRaw = ""
    @AppStorage(SectionMemory.pinsKey) private var pinsRaw = ""
    @AppStorage("home_hidden") private var hiddenRaw = ""

    var body: some View {
        let ps = model.performers
        let t = model.derived.today
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let star = Self.starOfDay(ps, skip: skip) { hero(star) }
                else { EmptyStateView(icon: "star.circle", title: "مكتبتك فارغة", message: "استورد نسختك الاحتياطية، أو أضف ممثلة من «المكتبة».", actionTitle: "استورد نسخة احتياطية") { importing = true }.frame(height: 320) }
                todayHeader(t)
                HomeShortlist()
                shortcuts
                ForEach(HomeBlock.ordered(orderRaw).filter { !hidden.contains($0) }) { blk in block(blk, t, ps) }
                Button { editing = true } label: { Label("رتّب الرئيسية", systemImage: "slider.horizontal.3").font(Theme.font(13, .semibold)) }
                    .buttonStyle(.bordered).frame(maxWidth: .infinity).padding(.top, 4)
            }
            .padding(.bottom, 24)
        }
        .accessibilityIdentifier("home.scroll")
        .sheet(isPresented: $importing) { NavigationStack { ImportView().themedScreen() } }
        .noTopEdgeEffect()
        .ignoresSafeArea(edges: .top)
        .background(Theme.bg)
        .navigationTitle("الرئيسية")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }   // العنوان ما ينرسم فوق صورة نجمة اليوم
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: Route.find) { Image(systemName: "magnifyingglass") }.accessibilityIdentifier("home.search")
                NavigationLink(value: Route.reels) { Image(systemName: "play.rectangle.on.rectangle") }.accessibilityIdentifier("home.reels")
            }
        }
        .sheet(isPresented: $editing) { HomeLayoutEditor(orderRaw: $orderRaw, hiddenRaw: $hiddenRaw).presentationDetents([.large]) }
    }

    var hidden: Set<HomeBlock> { Set(hiddenRaw.split(separator: ",").compactMap { HomeBlock(rawValue: String($0)) }) }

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
                Text("يومك").font(Theme.font(24, .bold))
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(Theme.font(13)).foregroundStyle(Theme.muted)
            }.padding(.horizontal, 16)
            if chips.isEmpty { Text("لا جديد اليوم — تصفّح خلطة الأسبوع تحت.").font(Theme.font(13)).foregroundStyle(Theme.muted).padding(.horizontal, 16) }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chips, id: \.0) { c in
                            NavigationLink(value: c.2) {
                                Label(c.0, systemImage: c.1).font(Theme.font(13, .semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(Theme.gold.opacity(0.16), in: Capsule()).foregroundStyle(Theme.gold)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder func block(_ b: HomeBlock, _ t: TodayData, _ ps: [Performer]) -> some View {
        switch b {
        case .continueWatch: ContinueWatchingRow()
        case .memories: memoriesCard(t)
        case .challenge: ChallengeCard()
        case .studioMonth:
            if let top = t.studioMonth.first {
                workShelf("استوديو الشهر: \(top.name)", top.works.prefix(10).map { ($0, $0.who.prefix(2).map(\.name).joined(separator: "، ")) }, more: .studioMonth)
            }
        case .news: newsCard
        case .fresh: workShelf("الجديد لمفضلاتك", t.fresh.map { ($0.g, $0.why) }, more: .fresh)
        case .returned:
            PerformerShelf(title: "رجعوا بعد غياب", items: t.returned.map(\.0)) { p in t.returned.first { $0.0.id == p.id }.map { "رجعت \(dayString($0.1).prefix(7))" } }
        case .upcoming: upcoming()
        case .missed: workShelf("أعمال فاتتك", t.missed.map { ($0.g, $0.why.first ?? "") }, more: .missed)
        case .mixes: mixesShelf(t)
        case .dreams: dreamsCard(t)
        case .suggestions: suggestions
        case .because: BecauseYouLikeShelf()
        case .myTop: PerformerShelf(title: "ترتيبي", items: myTop) { p in model.myRank(p.id).map { "#\($0)" } }
        case .insight: insightCard
        case .recent: PerformerShelf(title: "تابعت مؤخرًا", items: recent(ps))
        case .topRated: PerformerShelf(title: "الأعلى تقييمًا", items: ps.filter { $0.rating > 0 }.sorted { $0.rating > $1.rating })
        case .birthdays:
            let bd = model.derived.birthdays
            let bdById = Dictionary(bd.map { ($0.0.id, ($0.1, $0.2)) }, uniquingKeysWith: { a, _ in a })
            PerformerShelf(title: "أعياد ميلاد قريبة", items: bd.map(\.0)) { p in bdById[p.id].map { $0.0 == 0 ? "اليوم، تكمل \($0.1)" : "بعد \($0.0) يوم · \($0.1)" } }
        case .toRate: PerformerShelf(title: "بانتظار تقييمك", items: ps.filter { $0.rating == 0 })
        case .added: PerformerShelf(title: "أُضيفت حديثًا", items: ps.sorted { $0.added > $1.added })
        }
    }

    /// رف أعمال أفقي ببطاقات عريضة وسبب ظهورها.
    @ViewBuilder func workShelf(_ title: String, _ items: [(FavCore.WorkGroup, String)], more: Route) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(title).font(Theme.font(19, .bold)); Spacer(); NavigationLink(value: more) { Text("الكل").font(Theme.font(13)) } }.padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) { ForEach(items, id: \.0.key) { it in NavigationLink(value: Route.work(it.0.key)) { WorkCard(g: it.0, caption: it.1) }.buttonStyle(.plain) } }
                        .padding(.horizontal, 16)
                }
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
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("خلطات الأسبوع").font(Theme.font(19, .bold)); Spacer(); Text("تتجدد كل أسبوع").font(Theme.font(12)).foregroundStyle(Theme.muted) }.padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(t.mixes) { m in NavigationLink { MixView(mix: m).themedScreen() } label: { MixCard(mix: m) }.buttonStyle(.plain) } }.padding(.horizontal, 16)
                }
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
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("مقترحات لك").font(Theme.font(19, .bold)); Spacer(); Text("تطابق 70٪+").font(Theme.font(12)).foregroundStyle(Theme.muted) }.padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) { ForEach(scored.prefix(12)) { s in NavigationLink(value: Route.candidate(s.c)) { CandCard(s: s) }.buttonStyle(.plain) } }.padding(.horizontal, 16)
                }
            }
        }
    }

    func recent(_ ps: [Performer]) -> [Performer] { ps.filter { ($0.raw["lastView"]?.number ?? 0) > 0 }.sorted { ($0.raw["lastView"]?.number ?? 0) > ($1.raw["lastView"]?.number ?? 0) } }

    /// غلاف بعرض الشاشة يمتد تحت شريط الحالة، يتمدد عند السحب للأسفل.
    /// الصورة تُقص حول الوجه (لا من المنتصف)، والصغيرة لا تُكبَّر حتى تتشوش، والتمدد بتأثير مرئي بلا إعادة تحميل.
    func hero(_ star: Performer) -> some View {
        ZStack(alignment: .bottomLeading) {
            NavigationLink(value: Route.performer(star.id)) {
                PhotoView(ref: star.cover, smart: true)
                    .visualEffect { content, proxy in
                        let y = proxy.frame(in: .global).minY
                        return content.scaleEffect(y > 0 ? 1 + y / 560 : 1, anchor: .bottom)
                    }
            }.buttonStyle(.plain)
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.5),
                                   .init(color: Theme.bg.opacity(0.85), location: 0.85), .init(color: Theme.bg, location: 1)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                Text("نجمة اليوم").font(Theme.font(13, .bold)).foregroundStyle(Theme.gold)
                Text(star.name).font(Theme.font(34, .bold)).foregroundStyle(.white).shadow(radius: 6)
                HStack(spacing: 8) {
                    if star.rating > 0 { Stars(value: star.rating, size: 14) }
                    Text([star.age.map { "\($0) سنة" } ?? "", star.country].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(13)).foregroundStyle(.white.opacity(0.8))
                }
                HStack(spacing: 10) {
                    NavigationLink(value: Route.performer(star.id)) {
                        Label("افتح ملفها", systemImage: "person.crop.rectangle").font(Theme.font(14, .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 16).padding(.vertical, 10).background(Theme.gold, in: Capsule())
                    }.buttonStyle(.plain)
                    GlassButton(icon: star.fav ? "heart.fill" : "heart", tint: star.fav ? Theme.rose : .white) { model.save(star.with(["fav": .bool(!star.fav)])) }
                    GlassButton(icon: "shuffle") { withAnimation(.snappy) { skip += 1 } }
                }.padding(.top, 6)
            }.padding(.horizontal, 20).padding(.bottom, 18)
        }
        .containerRelativeFrame(.vertical) { h, _ in min(560, max(380, h * 0.58)) }
        .frame(maxWidth: .infinity)
        .zoomSource(star.id)
    }

    /// اختصارات: الأقسام اللي ثبّتها في «المزيد»، وإلا أهم 5.
    var shortcuts: some View {
        let pins = pinsRaw.split(separator: "|").map(String.init)
        let cat = Dictionary(AppSection.catalog(model).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let pinned = pins.compactMap { cat[$0] }.prefix(6)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if pinned.isEmpty {
                    link("المشاهدة", "play.tv.fill", .watch)
                    link("الأخبار", "newspaper.fill", .news)
                    link("التقويم", "calendar", .calendar)
                    link("ملخص الشهر", "calendar.badge.clock", .recap)
                    link("رحلة اكتشاف", "point.topleft.down.to.point.bottomright.curvepath", .journey)
                } else {
                    ForEach(Array(pinned)) { sec in
                        if let r = sec.route { link(TabsConfig.short(sec.title), sec.icon, r) }
                        else if let v = sec.view {
                            NavigationLink { v().themedScreen() } label: { chip(TabsConfig.short(sec.title), sec.icon) }.buttonStyle(PressScale())
                        }
                    }
                }
            }.padding(.horizontal, 16)
        }
    }
    func chip(_ t: String, _ i: String) -> some View {
        Label(t, systemImage: i).font(Theme.font(13, .semibold)).padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
    }
    func link(_ t: String, _ i: String, _ r: Route) -> some View {
        NavigationLink(value: r) { chip(t, i) }.buttonStyle(PressScale())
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

    @ViewBuilder func upcoming() -> some View {
        let l = model.derived.upcomingFav
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("إصدارات قادمة لمفضلاتك").font(Theme.font(17, .bold))
                ForEach(l) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.buttonStyle(.plain) }
            }.padding(.horizontal, 16)
        }
    }
}

private struct HomeShortlist: View {
    @Environment(AppModel.self) private var model
    @State private var picks: [FavCore.WorkGroup] = []
    @State private var offset = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !picks.isEmpty {
                let work = picks[offset % picks.count]
                HStack {
                    Text(work.q ? "من قائمتك" : "من مفضلاتك · ما شفته").font(Theme.font(16, .bold))
                    Spacer()
                    if picks.count > 1 {
                        Button { offset = (offset + 1) % picks.count } label: {
                            Label("اختيار ثاني", systemImage: "shuffle").font(Theme.font(13, .semibold))
                        }.foregroundStyle(Theme.gold)
                    }
                }
                NavigationLink(value: Route.work(work.key)) { WorkRow(g: work) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .task(id: model.revision) {
            let all = model.works
            let result = await Task.detached(priority: .utility) {
                let ready = all.filter { !$0.seen && !$0.isUpcoming() && ($0.q || $0.fav || $0.who.contains(where: \.fav)) }
                return Array(ready.sorted { $0.q == $1.q ? $0.date > $1.date : $0.q }.prefix(20))
            }.value
            if !Task.isCancelled {
                let previous = picks.isEmpty ? nil : picks[offset % picks.count].key
                picks = result
                offset = result.firstIndex { $0.key == previous } ?? 0
            }
        }
    }
}
