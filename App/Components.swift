import SwiftUI
import FavCore

/// يحسب قيمة ثقيلة (مرور على المكتبة أو الأعمال كلها) خارج خيط الواجهة ثم يعرضها.
/// يعاد الحساب مع تغيّر [key] فقط، والنتيجة السابقة تبقى ظاهرة لين تجهز الجديدة.
struct Computed<Key: Hashable, Value, Content: View>: View {
    private struct Box: @unchecked Sendable { let v: Value }
    let key: Key
    let compute: @Sendable () -> Value
    let content: (Value) -> Content
    @State private var value: Value?
    @State private var done: Key?

    init(key: Key, compute: @escaping @Sendable () -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.key = key; self.compute = compute; self.content = content
    }

    var body: some View {
        Group {
            if let value { content(value) } else { ProgressView().frame(maxWidth: .infinity).padding(40) }
        }
        .task(id: key) {
            if done == key { return }
            let work = compute
            let box = await Task.detached(priority: .userInitiated) { Box(v: work()) }.value
            if Task.isCancelled { return }
            value = box.v; done = key
        }
    }
}

/// عنوان قسم مع زر «عرض الكل» اختياري.
struct SectionHeader: View {
    let title: String; var trailing: String? = nil; var action: (() -> Void)? = nil
    var body: some View {
        HStack {
            Text(title).font(Theme.font(17, .bold))
            Spacer()
            if let trailing, let action { Button(trailing, action: action).font(Theme.font(13)) }
        }
    }
}

/// رقاقة اختيار.
struct Chip: View {
    let text: String; var on = false; var icon: String? = nil; let action: () -> Void
    var body: some View {
        Button { Haptic.select(); action() } label: {
            HStack(spacing: 4) { if let icon { Image(systemName: icon).font(.system(size: 11)) }; Text(text).font(Theme.font(13, on ? .semibold : .regular)) }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(on ? Theme.gold.opacity(0.22) : Theme.surface, in: Capsule())
                .overlay(Capsule().stroke(on ? Theme.gold : Theme.line))
                .animation(.snappy(duration: 0.2), value: on)
        }.buttonStyle(PressScale())
    }
}

/// صف رقائق أفقي.
struct ChipRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content }.padding(.horizontal, 16).padding(.vertical, 4) } }
}

/// تخطيط ينساب أسطرًا (للوسوم).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 320; var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > w { x = 0; y += row + spacing; row = 0 }; x += z.width + spacing; row = max(row, z.height) }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX
        var y = b.minY
        var row: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > b.maxX { x = b.minX; y += row + spacing; row = 0 }; s.place(at: CGPoint(x: x, y: y), proposal: .unspecified); x += z.width + spacing; row = max(row, z.height) }
    }
}

/// صورة دائرية لممثلة.
struct Avatar: View {
    let p: Performer; var size: CGFloat = 44; var rotate = false
    var body: some View {
        Group { if p.cover.isEmpty { ZStack { Theme.surface; Text(String(p.name.prefix(1))).font(Theme.font(size * 0.4, .bold)) } } else { PhotoView(ref: p.cover, rotation: rotate ? p.photos : []) } }
            .frame(width: size, height: size).clipShape(Circle())
    }
}

/// بطاقة ممثلة صغيرة لرف أفقي.
struct MiniPerformer: View {
    let p: Performer; var caption: String? = nil
    var body: some View {
        PosterCard(p: p, caption: caption)
    }
}

/// صفحة كل عناصر الرف (بدل ما الرف يكتب العدد ويخفي الباقي).
struct PerformerGridPage: View {
    let title: String; let items: [Performer]; var caption: (Performer) -> String? = { _ in nil }
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 14) {
                ForEach(items.uniqued) { p in
                    NavigationLink(value: Route.performer(p.id)) { PosterCard(p: p, width: nil, height: 220, caption: caption(p)) }.buttonStyle(PressScale())
                }
            }.padding(16)
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// رف أفقي من الممثلات.
struct PerformerShelf: View {
    let title: String; let items: [Performer]; var caption: (Performer) -> String? = { _ in nil }
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).font(Theme.font(19, .bold)); Spacer()
                    if items.count > 20 {
                        NavigationLink { PerformerGridPage(title: title, items: items, caption: caption).themedScreen() } label: {
                            HStack(spacing: 3) { Text("الكل (\(items.count))"); Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold)) }
                                .font(Theme.font(13, .medium)).foregroundStyle(Theme.gold)
                        }
                    }
                }.padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) { ForEach(items.prefix(20)) { p in NavigationLink(value: Route.performer(p.id)) { MiniPerformer(p: p, caption: caption(p)) }.buttonStyle(.plain).simultaneousGesture(TapGesture().onEnded { PerfProbe.shared.start("open") }).accessibilityIdentifier("shelf.performer") } }
                        .padding(.horizontal, 16).padding(.vertical, 6)
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

/// صف عمل في القوائم.
struct WorkRow: View {
    @Environment(AppModel.self) private var model
    let g: FavCore.WorkGroup
    /// التاريخ كامل («26 نوفمبر 2026») بدل السنة (قائمة الأعمال).
    var fullDate = false
    var meta: String {
        var parts: [String] = [g.who.prefix(2).map { p in ageAtWork(birth: p.birth, workDate: g.d).map { "\(p.name) (\($0))" } ?? p.name }.joined(separator: "، "), g.s]
        if !g.date.isEmpty { parts.append(fullDate ? workDateLabel(g) : String(g.date.prefix(4))) }
        if g.du > 0 { parts.append("\(g.du) د") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 12) {
            PhotoView(ref: g.p, whole: true).frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(g.t).font(Theme.font(14.5, .semibold)).lineLimit(2)
                Text(meta).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(1)
                if let a = WatchAvail.shared.label(g.key) {
                    Label("متاح \(a == "متاح" ? "" : a)", systemImage: "play.fill").font(Theme.font(10, .bold)).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Theme.ok.opacity(0.18), in: Capsule()).foregroundStyle(Theme.ok).lineLimit(1)
                }
                if let ft = model.derived.today.firstTime[g.key]?.first {
                    Text("جديد عليها · #\(ft.tag)").font(Theme.font(10.5, .semibold)).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Theme.gold.opacity(0.18), in: Capsule()).foregroundStyle(Theme.gold).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                if g.stars > 0 { Stars(value: g.stars, size: 9) }
                if g.seen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok) } else if g.q { Image(systemName: "bookmark.fill").foregroundStyle(Theme.gold) }
                if g.isUpcoming(), let d = daysUntil(g.d), d >= 0 { Text(countdownLabel(d)).font(Theme.font(11, .semibold)).foregroundStyle(Theme.copper).lineLimit(1) }
            }
        }
        .padding(.vertical, 3)
        .contextMenu { WorkQuickMenu(g: g) }
    }
}

/// منسّق واحد (إنشاؤه مكلف، ويُستدعى لكل صف في القوائم).
private let isoDay: DateFormatter = {
    let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
    return f
}()

func daysUntil(_ d: String) -> Int? {
    guard d.count == 10, let x = isoDay.date(from: d) else { return nil }
    return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: x).day
}

/// شريط قيمة (0..max) مع عنوان.
struct BarRow: View {
    let label: String; let value: Double; var max: Double = 1; var text: String? = nil
    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(Theme.font(13)).frame(width: 130, alignment: .leading).lineLimit(1)
            ProgressView(value: Swift.min(Swift.max(value / (max == 0 ? 1 : max), 0), 1)).tint(Theme.gold)
            Text(text ?? String(format: "%.1f", value)).font(Theme.font(12)).foregroundStyle(Theme.muted).frame(minWidth: 34, alignment: .trailing)
        }
    }
}

/// شارة ثقة.
struct ConfidenceBadge: View {
    let value: Double
    var body: some View {
        let l = value >= 0.7 ? "ثقة عالية" : value >= 0.4 ? "ثقة متوسطة" : "ثقة منخفضة"
        Text(l).font(Theme.font(11, .semibold)).padding(.horizontal, 8).padding(.vertical, 2)
            .background((value >= 0.7 ? Theme.ok : value >= 0.4 ? Theme.gold : Theme.rose).opacity(0.2), in: Capsule())
    }
}

/// مربع رقم.
struct StatTile: View {
    let value: String; let label: String; var sub: String? = nil; var subColor: Color = Theme.muted
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // رقم كبير (مثل 10071) يصغر قليلًا بدل أن ينكسر على سطرين
            Text(value).font(Theme.font(24, .bold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            if let sub { Text(sub).font(Theme.font(11)).foregroundStyle(subColor) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// مسارات التنقل داخل التطبيق.
enum Route: Hashable {
    case performer(String), work(String), candidate(RecCand), studio(String), tag(String)
    case journal, stats, tools, find, reels, network, stash, missing(String?), faces, facesAlbum(String), intelligence, sources(String?), link(String)
    case news, young, topList, similar(String), compare([String]), bracket, tags, myStudios, appearance, calendar, pairings, countries, cohorts, journey, recap, social, diagnostics, gallery
    case careerStatus, missed, movies, directors, director(String), fresh, taste, race, series, watch, watchSearch(String), watchPerformer(String), watchWork(String), watchItem(WatchItem), records, studioMonth, debuts, worldMap, tvSync
    case sites(SiteQuery)   // «من المواقع» (App/SitesViews.swift)
    case rate(String), ratingHub, ratingHistory(String), ratingEras(String)   // نظام التقييم 2.0 (App/RatingStudio.swift، App/RatingHub.swift)
}

/// وجهات التنقل الموحدة.
struct RouteDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: Route.self) { r in
            RouteView(r: r)
            .themedScreen()
            .onAppear {
                DiagLog.screen(String(describing: r).components(separatedBy: "(").first ?? "")
                if let id = SectionMemory.routeIndex[r] { SectionMemory.noteOpened(id) }
            }
        }
    }
}
extension View { func routes() -> some View { modifier(RouteDestinations()) } }

/// شاشة وجهة واحدة (تُستخدم في التنقل وفي التبويبات المخصّصة).
struct RouteView: View {
    let r: Route
    var body: some View {
        switch r {
            case .performer(let id): PerformerScreen(id: id)
            case .work(let k): WorkSheetView(key: k)
            case .candidate(let c): CandidateScreen(c: c)
            case .studio(let s): StudioPageView(name: s)
            case .tag(let t): FilteredWorksView(title: "#\(t)", filter: { $0.tg.contains { norm($0) == norm(t) } })
            case .journal: JournalView()
            case .news: NewsView()
            case .topList: TopListView()
            case .bracket: BracketView()
            case .calendar: CalendarView()
            case .pairings: PairingsView()
            case .countries: CountriesView()
            case .cohorts: CohortsView()
            case .journey: JourneyView()
            case .recap: MonthRecapView()
            case .social: SocialAccountsView()
            case .tags: TagsBrowseView()
            case .myStudios: MyStudiosView()
            case .appearance: AppearanceView()
            case .similar(let id): SimilarView(id: id)
            case .compare(let ids): CompareView(ids: ids)
            case .young: YoungView()
            case .stats: StatsView()
            case .tools: ToolsView()
            case .find: FindView()
            case .reels: ReelsView()
            case .network: NetworkView()
            case .stash: StashLibraryView()
            case .missing(let pid): MissingView(performerId: pid)
            case .faces: FaceSearchView()
            case .facesAlbum(let pid): FaceAlbumView(performerId: pid)
            case .intelligence: IntelligenceView()
            case .sources(let q): SourceSearchView(initial: q ?? "", linkTo: nil)
            case .link(let pid): SourceSearchView(initial: "", linkTo: pid)
            case .diagnostics: DiagnosticsView()
            case .gallery: StudioView()
            case .careerStatus: CareerStatusView()
            case .missed: MissedWorksView()
            case .movies: MoviesView()
            case .directors: DirectorsView()
            case .director(let n): DirectorView(name: n)
            case .fresh: FreshView()
            case .taste: TasteView()
            case .race: RaceView()
            case .series: SeriesListView()
            case .watch: WatchHomeView()
            case .records: RecordsView()
            case .studioMonth: StudioMonthView()
            case .debuts: DebutsView()
            case .worldMap: WorldMapView()
            case .tvSync: TVPairView()
            case .watchSearch(let q): WatchResultsView(query: q)
            case .watchPerformer(let id): WatchResultsView(performerId: id)
            case .watchWork(let k): WatchResultsView(workKey: k)
            case .watchItem(let it):
                if it.key.hasPrefix("site:") { SitePlayerView(item: SitePlayItem(page: String(it.key.dropFirst(5)), title: it.title, thumb: it.poster)) }   // من «كمّل المشاهدة»
                else { WatchItemView(item: it) }
            case .sites(let q): SitesResultsView(query: q)   // «من المواقع»
            case .rate(let id): RatingStudioView(pid: id)
            case .ratingHub: RatingHubView()
            case .ratingHistory(let id): RatingHistoryView(pid: id)
            case .ratingEras(let id): RatingErasView(pid: id)
        }
    }
}

extension View {
    /// خلفية موحّدة لكل الشاشات: القوائم بلا خلفية النظام الرمادية، ولون التطبيق خلفها — فلا تختلف شاشة عن أخرى.
    func themedScreen() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
    }
}

extension View {
    /// iOS 26: إخفاء طبقة التمويه أعلى الشاشة (كانت تغطي صورة الغلاف كشريط).
    @ViewBuilder func noTopEdgeEffect() -> some View {
        if #available(iOS 26.0, *) { self.scrollEdgeEffectHidden(true, for: .top) } else { self }
    }
}
