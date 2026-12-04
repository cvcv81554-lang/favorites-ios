import SwiftUI
import FavCore

/// التنقل الرئيسي: الرئيسية | المكتبة | الأعمال | اكتشف | الاستديو | المزيد.
struct RootView: View {
    var body: some View {
        TabView {
            ZoomRoot { NavigationStack { HomeView().routes() } }.tabItem { Label("الرئيسية", systemImage: "house.fill") }
            ZoomRoot { NavigationStack { LibraryView().routes() } }.tabItem { Label("المكتبة", systemImage: "person.2.fill") }
            ZoomRoot { NavigationStack { WorksView().routes() } }.tabItem { Label("الأعمال", systemImage: "film.stack") }
            ZoomRoot { NavigationStack { DiscoverView().routes() } }.tabItem { Label("اكتشف", systemImage: "sparkles") }
            ZoomRoot { NavigationStack { StudioView().routes() } }.tabItem { Label("الاستديو", systemImage: "photo.on.rectangle.angled") }
            ZoomRoot { NavigationStack { MoreView().routes() } }.tabItem { Label("المزيد", systemImage: "ellipsis.circle") }
        }
        .overlay(alignment: .bottom) { if DemoData.enabled { PerfOverlay().padding(.bottom, 92).padding(.horizontal, 60) } }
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

    var body: some View {
        let ps = model.performers, ws = model.works
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let star = Self.starOfDay(ps, skip: skip) { hero(star) }
                else { EmptyStateView(icon: "star.circle", title: "مكتبتك فارغة", message: "استورد نسختك الاحتياطية من «المزيد» ← «استيراد نسخة احتياطية»، أو أضف ممثلة من «المكتبة».").frame(height: 300) }
                HStack(spacing: 8) {
                    StatTile(value: "\(ps.count)", label: "ممثلة"); StatTile(value: "\(ps.filter(\.fav).count)", label: "مفضلة")
                    StatTile(value: "\(ws.count)", label: "عمل"); StatTile(value: "\(ws.filter { $0.isUpcoming() }.count)", label: "قادم")
                }.padding(.horizontal, 16)
                shortcuts
                newsCard
                suggestions
                BecauseYouLikeShelf()
                PerformerShelf(title: "ترتيبي", items: myTop) { p in model.myRank(p.id).map { "#\($0)" } }
                insightCard
                PerformerShelf(title: "تابعت مؤخرًا", items: recent(ps))
                PerformerShelf(title: "الأعلى تقييمًا", items: ps.filter { $0.rating > 0 }.sorted { $0.rating > $1.rating })
                upcoming(ws)
                PerformerShelf(title: "أعياد ميلاد قريبة", items: upcomingBirthdays(ps).map(\.0)) { p in
                    upcomingBirthdays([p]).first.map { $0.1 == 0 ? "اليوم، تكمل \($0.2)" : "بعد \($0.1) يوم · \($0.2)" }
                }
                PerformerShelf(title: "بانتظار تقييمك", items: ps.filter { $0.rating == 0 })
                PerformerShelf(title: "أُضيفت حديثًا", items: ps.sorted { $0.added > $1.added })
            }
            .padding(.bottom, 24)
        }
        .accessibilityIdentifier("home.scroll")
        .ignoresSafeArea(edges: .top)
        .background(Theme.bg)
        .navigationTitle("الرئيسية")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            NavigationLink(value: Route.find) { Image(systemName: "magnifyingglass") }
            NavigationLink(value: Route.reels) { Image(systemName: "play.rectangle.on.rectangle") }.accessibilityIdentifier("home.reels")
        }
    }

    var myTop: [Performer] { (model.store.kv("my_rank")?.array ?? []).compactMap { $0.string.flatMap { model.performer($0) } }.prefix(15).map { $0 } }

    /// آخر 3 أخبار عن ممثلاتك.
    @ViewBuilder var newsCard: some View {
        let log = (model.store.kv("news_log")?.array ?? []).compactMap { $0.object }
        let items = Array(newsFeed(lib: model.performers, log: log).filter { $0.date <= todayStr() }.prefix(3))
        if !items.isEmpty {
            NavigationLink(value: Route.news) {
                Card {
                    HStack { Label("آخر الأخبار", systemImage: "newspaper.fill").font(Theme.font(16, .bold)); Spacer(); Image(systemName: "chevron.left").font(.system(size: 12)).foregroundStyle(Theme.muted) }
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
        let st = model.discover
        let scored = scoreCandidates(rankRecs(st.pool, model.performers, hidden: st.hidden), feats: st.candFeats, profile: model.tasteProfile(), feedback: st.feedback)
            .filter { $0.match >= minTasteMatch }.sorted { $0.match > $1.match }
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
    func hero(_ star: Performer) -> some View {
        GeometryReader { geo in
            let pull = max(0, geo.frame(in: .global).minY)
            ZStack(alignment: .bottomLeading) {
                    NavigationLink(value: Route.performer(star.id)) { PhotoView(ref: star.cover).frame(width: geo.size.width, height: 560 + pull) }.buttonStyle(.plain)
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
                .frame(width: geo.size.width, height: 560 + pull)
                .clipped()
                .offset(y: -pull)
                .zoomSource(star.id)
        }
        .frame(height: 560)
    }

    var shortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                link("آخر الأخبار", "newspaper.fill", .news)
                link("ترتيبي", "list.number", .topList)
                link("مقارنة", "rectangle.split.3x1", .compare([]))
                link("التقويم", "calendar", .calendar)
                link("الثنائيات", "person.2", .pairings)
                link("البلدان", "globe", .countries)
                link("الدفعات", "clock.arrow.circlepath", .cohorts)
                link("البطولة", "trophy", .bracket)
                link("الوسوم", "tag", .tags)
                link("استوديوهاتي", "building.2", .myStudios)
                link("18–21", "sparkles", .young)
                link("مقاطع", "play.rectangle.fill", .reels)
                link("يومياتي", "calendar", .journal)
                link("الذكاء", "brain.head.profile", .intelligence)
                link("الإحصائيات", "chart.bar.fill", .stats)
                link("الأدوات", "wrench.and.screwdriver.fill", .tools)
                link("مكتبة Stash", "server.rack", .stash)
            }.padding(.horizontal, 16)
        }
    }
    func link(_ t: String, _ i: String, _ r: Route) -> some View {
        NavigationLink(value: r) {
            Label(t, systemImage: i).font(Theme.font(13, .semibold)).padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }.buttonStyle(.plain)
    }

    @ViewBuilder var insightCard: some View {
        let s = samples(model.performers, model.feats)
        if s.count >= 6, let top = tasteDNA(s).strong.first {
            NavigationLink(value: Route.intelligence) {
                Card {
                    Label("من ذكاء المفضلة", systemImage: "brain.head.profile").font(Theme.font(13, .semibold)).foregroundStyle(Theme.gold)
                    Text("أقوى ما يرفع تقييمك: \(top.label)").font(Theme.font(15, .semibold))
                    Text("\(top.n) ممثلة · متوسطك لها \(String(format: "%.1f", top.mean))").font(Theme.font(12)).foregroundStyle(Theme.muted)
                }
            }.buttonStyle(.plain).padding(.horizontal, 16)
        }
    }

    @ViewBuilder func upcoming(_ ws: [FavCore.WorkGroup]) -> some View {
        let l = ws.filter { $0.isUpcoming() && $0.who.contains(where: \.fav) }.sorted { $0.date < $1.date }.prefix(8)
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("إصدارات قادمة لمفضلاتك").font(Theme.font(17, .bold))
                ForEach(Array(l)) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.buttonStyle(.plain) }
            }.padding(.horizontal, 16)
        }
    }
}
