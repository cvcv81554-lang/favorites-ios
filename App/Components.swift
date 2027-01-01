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
            if let value { content(value) } else { LoadingRows(count: 4) }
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

/// عنوان القسم الموحّد (الرفوف والصفحات): العنوان، ملاحظة خفيفة، وشي واحد في الطرف (الكل، غيره…).
struct SectionHeader<Trailing: View>: View {
    let title: String
    let note: String
    let trailing: Trailing
    init(_ title: String, note: String = "", @ViewBuilder trailing: () -> Trailing) { self.title = title; self.note = note; self.trailing = trailing() }
    var body: some View {
        HStack(spacing: Space.s) {
            Text(title).font(Theme.display(TextSize.title)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.s)
            if !note.isEmpty { Text(note).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1) }
            trailing.buttonStyle(.plain)
        }
    }
}
extension SectionHeader where Trailing == EmptyView {
    init(title: String, note: String = "") { self.init(title, note: note) { EmptyView() } }
}

/// «الكل» في طرف عنوان الرف: مساحة لمس 44 بدون ما يكبر السطر.
struct MoreLabel: View {
    var text = "الكل"
    var icon = "chevron.forward"
    var body: some View {
        HStack(spacing: 3) { Text(text); Image(systemName: icon).font(.system(size: 11, weight: .semibold)).accessibilityHidden(true) }
            .font(Theme.font(TextSize.note, .medium)).foregroundStyle(Theme.muted)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
            .padding(.vertical, -10)
    }
}

/// رف أفقي كسول: عنوان وبطاقات. البطاقات ما تُبنى إلا قرب ظهورها.
struct Shelf<Trailing: View, Items: View>: View {
    let title: String
    var note: String = ""
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var items: Items
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionHeader(title, note: note) { trailing }.padding(.horizontal, Space.page)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Space.m) { items }.padding(.horizontal, Space.page)
            }
        }
    }
}

/// زر صغير يفتح شي (قائمة، شاشة، فلتر): كبسولة هادية بلا حد. [on] = فيه اختيار مفعّل.
private struct ChipFace: ViewModifier {
    var on = false
    func body(content: Content) -> some View {
        content
            .foregroundStyle(on ? Theme.text : Theme.muted)
            .padding(.horizontal, 14)
            .background(on ? Theme.wine : Theme.glass, in: Capsule())
    }
}

/// اختيار من عدة (تبويب أو فلتر): كلمة على الصفحة، والمختارة فاتحة وتحتها خط بلون التمييز. مساحة اللمس 44.
struct Chip: View {
    let text: String; var on = false; var icon: String? = nil; let action: () -> Void
    var body: some View {
        Button { Haptic.select(); action() } label: {
            HStack(spacing: 5) { if let icon { Image(systemName: icon).font(.system(size: 12)) }; Text(text).font(Theme.font(TextSize.body, on ? .semibold : .regular)) }
                .foregroundStyle(on ? Theme.text : Theme.muted)
                .frame(minHeight: 36)
                .overlay(alignment: .bottom) { Capsule().fill(Theme.gold).frame(height: 2.5).opacity(on ? 1 : 0) }
                .padding(.trailing, 12)
                .contentShape(Rectangle().inset(by: -4))
                .animation(.snappy(duration: 0.2), value: on)
        }.buttonStyle(PressScale()).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// نفس شكل [Chip] لعنوان قائمة منسدلة أو زر يفتح اختيارًا.
struct MenuChip: View {
    let text: String; var icon: String? = nil; var on = false; var chevron = true
    var body: some View {
        HStack(spacing: Space.xs) {
            if let icon { Image(systemName: icon).font(.system(size: 11)).accessibilityHidden(true) }
            Text(text).font(Theme.font(TextSize.note, on ? .semibold : .regular)).lineLimit(1)
            if chevron { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true) }
        }
        .frame(minHeight: 34).modifier(ChipFace(on: on)).contentShape(Rectangle().inset(by: -5))
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// رقاقة تفتح شاشة (محتوى NavigationLink).
struct LinkChip: View {
    let text: String; let icon: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Theme.text).accessibilityHidden(true)
            Text(text).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
        }
        .frame(minHeight: 44).modifier(ChipFace()).contentShape(Rectangle())
    }
}

/// صف رقائق أفقي.
struct ChipRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content }.padding(.horizontal, Space.page).padding(.vertical, 5) }.noTopEdgeEffect() }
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
        Group { if p.cover.isEmpty { ZStack { Theme.surface; Text(String(p.name.prefix(1))).font(Theme.font(size * 0.4, .bold)) } } else { PhotoView(ref: p.cover, face: true, rotation: rotate ? p.photos : []) } }
            .frame(width: size, height: size).clipShape(Circle())
    }
}

/// صفحة كل عناصر الرف (بدل ما الرف يكتب العدد ويخفي الباقي).
struct PerformerGridPage: View {
    let title: String; let items: [Performer]; var caption: (Performer) -> String? = { _ in nil }
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Space.m)], spacing: Space.l) {
                ForEach(items.uniqued) { p in
                    NavigationLink(value: Route.performer(p.id)) { PerformerTile(p: p, caption: caption(p)) }.buttonStyle(PressScale())
                }
            }.padding(Space.page)
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// رف أفقي من الممثلات.
struct PerformerShelf: View {
    let title: String; let items: [Performer]; var width: CGFloat = 138; var caption: (Performer) -> String? = { _ in nil }
    init(title: String, items: [Performer], width: CGFloat = 138, caption: @escaping (Performer) -> String? = { _ in nil }) { self.title = title; self.items = items; self.width = width; self.caption = caption }
    var body: some View {
        if !items.isEmpty {
            Shelf(title: title) {
                if items.count > 20 {
                    NavigationLink { PerformerGridPage(title: title, items: items, caption: caption).themedScreen() } label: { MoreLabel(text: "الكل (\(items.count))") }
                }
            } items: {
                ForEach(items.prefix(20)) { p in
                    NavigationLink(value: Route.performer(p.id)) { PerformerTile(p: p, width: width, caption: caption(p), compact: width < 120) }
                        .buttonStyle(PressScale())
                        .simultaneousGesture(TapGesture().onEnded { PerfProbe.shared.start("open") })
                        .accessibilityIdentifier("shelf.performer")
                }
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
    private var names: String { g.who.prefix(2).map { p in ageAtWork(birth: p.birth, workDate: g.d).map { "\(p.name) (\($0))" } ?? p.name }.joined(separator: "، ") }
    /// [short]: بدون الاستوديو، لو ما كفّى السطر (التاريخ ما ينقص منه شي).
    private func meta(short: Bool) -> String {
        let from = g.site.map { "من \($0.siteName)" } ?? (short ? "" : g.s)
        return [g.date.isEmpty ? "" : fullDate ? workDateLabel(g) : String(g.date.prefix(4)), g.du > 0 ? "\(g.du) د" : "", from].facts("  ")
    }
    var body: some View {
        HStack(spacing: 14) {
            PhotoView(ref: g.p, whole: true, trusted: g.fromSite).frame(width: 132, height: 74).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(g.t.isEmpty ? "بدون عنوان" : g.t).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                if !names.isEmpty { Text(names).font(Theme.font(TextSize.note)).foregroundStyle(Theme.text.opacity(0.8)).lineLimit(1) }
                ViewThatFits(in: .horizontal) { Text(meta(short: false)); Text(meta(short: true)) }.font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
                if let a = WatchAvail.shared.label(g.key) {
                    TagBadge(text: a == "متاح" ? a : "متاح \(a)", icon: "play.fill", tint: Theme.ok)
                }
                if let ft = model.derived.today.firstTime[g.key]?.first {
                    TagBadge(text: "جديد عليها، #\(ft.tag)")
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                if g.stars > 0 { HStack(spacing: 3) { Image(systemName: "star.fill").font(.system(size: 10)); Text(g.stars.formatted()).font(Theme.font(12, .semibold)) }.foregroundStyle(Theme.gold).accessibilityElement(children: .ignore).accessibilityLabel("التقييم \(g.stars.formatted()) من 5") }
                if g.seen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok).accessibilityLabel("شفته") } else if g.q { Image(systemName: "bookmark.fill").foregroundStyle(Theme.muted).accessibilityLabel("للمشاهدة") }
                if g.isUpcoming(), let d = daysUntil(g.d), d >= 0 { Text(countdownLabel(d)).font(Theme.font(12, .semibold)).foregroundStyle(Theme.muted).lineLimit(1) }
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
        let part = Swift.min(Swift.max(value / (max == 0 ? 1 : max), 0), 1)
        HStack(spacing: Space.m) {
            Text(label).font(Theme.font(14)).frame(width: 118, alignment: .leading).lineLimit(1)
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Theme.wine).frame(width: Swift.max(3, g.size.width * part))
                    .frame(maxHeight: .infinity)
            }.frame(height: 14)
            Text(text ?? String(format: "%.1f", value)).font(Theme.font(TextSize.note, .semibold)).monospacedDigit().foregroundStyle(Theme.text).frame(minWidth: 34, alignment: .trailing)
        }
        .frame(minHeight: 28).accessibilityElement(children: .ignore).accessibilityLabel("\(label): \(text ?? String(format: "%.1f", value))")
    }
}

/// شارة ثقة.
struct ConfidenceBadge: View {
    let value: Double
    var body: some View {
        let l = value >= 0.7 ? "ثقة عالية" : value >= 0.4 ? "ثقة متوسطة" : "ثقة منخفضة"
        TagBadge(text: l, tint: value >= 0.7 ? Theme.ok : value >= 0.4 ? Theme.gold : Theme.rose)
    }
}

/// رقم كبير وتحته وصفه، على الصفحة مباشرة.
struct StatTile: View {
    let value: String; let label: String; var sub: String? = nil; var subColor: Color = Theme.muted
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // رقم كبير (مثل 10071) يصغر قليلًا بدل أن ينكسر على سطرين
            Text(value).font(Theme.display(24)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            if let sub { Text(sub).font(Theme.font(11)).foregroundStyle(subColor) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
    }
}

/// مسارات التنقل داخل التطبيق.
enum Route: Hashable {
    case performer(String), work(String), candidate(RecCand), studio(String), tag(String)
    case journal, stats, tools, find, reels, network, stash, missing(String?), faces, facesAlbum(String), intelligence, sources(String?), link(String)
    case news, young, topList, similar(String), compare([String]), bracket, tags, myStudios, appearance, calendar, pairings, countries, cohorts, journey, recap, social, diagnostics, gallery
    case careerStatus, missed, movies, directors, director(String), fresh, taste, race, series, watch, watchSearch(String), watchPerformer(String), watchWork(String), watchItem(WatchItem), records, studioMonth, debuts, worldMap, tvSync
    case sites(SiteQuery)   // «من المواقع» (App/SitesViews.swift)
    case herLine(String)      // «أعمالها بالترتيب» (App/HerLine.swift)
    case similarWork(String)   // «مثل هذا» لعمل من المكتبة
    case hub(SectionHub), shelves(SectionHome)   // صفحة من «المزيد»، وأقسام تبويب (بقيمة، فتبقى مفتوحة لو تغيّر «آخر ما فتحت» تحتها)
    case section(String)    // قسم من الفهرس ما له مسار خاص (App/AppSections.swift)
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
                if let id = SectionMemory.sectionId(r) { SectionMemory.noteOpened(id) }
            }
        }
    }
}
extension View { func routes() -> some View { modifier(RouteDestinations()) } }

/// شاشة وجهة واحدة (تُستخدم في التنقل وفي التبويبات المخصّصة). قسم من الفهرس ياخذ اسمه منه، والمتقاربة تنفتح في صفحة وحدة بتبويبات.
struct RouteView: View {
    let r: Route
    var body: some View {
        if let id = SectionMemory.sectionId(r) {
            if let f = SectionMap.family(id) { if f.id == "saved" { SavedHubPage(start: id) } else { SectionFamilyPage(family: f, start: id) } }
            else { RoutePage(r: r).environment(\.sectionTitle, AppSection.byId[id]?.title) }
        } else { RoutePage(r: r) }
    }
}

struct RoutePage: View {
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
            case .herLine(let id): HerLineView(pid: id)
            case .similarWork(let k): SimilarWorkScreen(key: k)
            case .hub(let h): SectionHubPage(hub: h)
            case .shelves(let h): SectionShelves(home: h)
            case .section(let id): SectionScreen(id: id)
            case .rate(let id): RatingStudioView(pid: id)
            case .ratingHub: RatingHubView()
            case .ratingHistory(let id): RatingHistoryView(pid: id)
            case .ratingEras(let id): RatingErasView(pid: id)
        }
    }
}

/// للصفحات اللي غلافها تحت شريط الحالة: لما يعدي الغلاف ([on]) ينحط خلف العنوان والساعة لون الخلفية، فالنص المتحرك ما يتداخل معهم.
private struct SolidTopBar: ViewModifier {
    @Environment(\.pageTint) private var tint
    let on: Bool
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            Color.clear.frame(maxWidth: .infinity).frame(height: 0)
                .background(tint?.bg ?? Theme.bg, ignoresSafeAreaEdges: .top)
                .opacity(on ? 1 : 0).animation(.easeOut(duration: 0.15), value: on)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
extension View {
    func solidTopBar(_ on: Bool) -> some View { modifier(SolidTopBar(on: on)) }
}

extension View {
    /// iOS 26: إخفاء طبقة التمويه أعلى الشاشة (كانت تغطي صورة الغلاف كشريط).
    @ViewBuilder func noTopEdgeEffect() -> some View {
        if #available(iOS 26.0, *) { self.scrollEdgeEffectHidden(true, for: .top) } else { self }
    }
}
