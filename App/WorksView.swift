import SwiftUI
import FavCore

/// الأعمال: أقسام (الأحدث، ما شفتها، جديد مفضلاتي، القادمة، للمشاهدة…) + فلاتر (استوديو، ممثلة، وسم، مدة) + ترتيب وتجميع بالأسبوع/الشهر.
/// الفهرس يُبنى في الخلفية مرة لكل نسخة من المكتبة (FavCore.WorkBrowser)، فالبحث والتصفية سريعة حتى مع مكتبة كبيرة.
struct WorksView: View {
    @Environment(AppModel.self) private var model
    /// القسم الحالي: قيمة WorkShelf أو «x:» + Extra.
    @AppStorage("works_tab") private var tabRaw = WorkShelf.latest.rawValue
    @AppStorage("works_order") private var sortRaw = 0
    @AppStorage("works_group") private var groupRaw = 0
    @State private var query = ""
    @State private var studio = ""
    @State private var performerId = ""
    @State private var tag = ""
    @State private var length = WorkLength.any
    @State private var ageThen = AgeThen.any
    @State private var source = WorkSource.all
    @State private var browser: WorkBrowser?
    @State private var built = 0
    @State private var builtKey = ""
    @State private var result = WorkBrowseResult.empty
    @State private var resultFor: WorkFilter?
    @State private var away = false
    /// أرقام القائمة الظاهرة (تنفتح من سطر العدد).
    @State private var stats = ListStats()
    @State private var statsOpen = false
    @State private var limit = Self.page
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var importingWorks = false
    @State private var facetSheet: FacetKind?
    /// «خلّصت عليها» بس (App/FxPrivate.swift): ينفتح بالقفل، وينطفي لمن يطلع من التطبيق.
    @State private var fxOnly: Set<String>?
    @State private var mineKind = MineKind.all
    @State private var filtering = false

    static let page = 300
    static let primary: [WorkShelf] = [.latest, .unseen, .seen, .queue, .fromFavs, .upcoming]
    static let secondary: [WorkShelf] = [.top, .favorites, .toRate]
    /// «الجديد، فاتتك، السلاسل، الأفلام» صارت في «أقسام» بس؛ تبويب محفوظ منها يبقى ينفتح.
    static let views: [Extra] = [.forYou, .byPerformer, .studios]

    /// صفحات خاصة (مو قائمة مصفّاة) — باقية من قبل في «المزيد».
    enum Extra: String, CaseIterable, Identifiable {
        case forYou, fresh, missed, series, movies, byPerformer, studios
        var id: String { rawValue }
        var title: String {
            switch self {
            case .forYou: return "لك"
            case .fresh: return "الجديد"
            case .missed: return "فاتتك"
            case .series: return "السلاسل"
            case .movies: return "الأفلام"
            case .byPerformer: return "حسب الممثلة"
            case .studios: return "الاستديوهات"
            }
        }
    }
    enum FacetKind: String, Identifiable { case studio, performer, tag; var id: String { rawValue } }
    struct ListStats: Sendable {
        var seen = 0, rated = 0, queued = 0
        init() {}
        init(_ l: [FavCore.WorkGroup]) { for g in l { if g.seen { seen += 1 }; if g.r > 0 { rated += 1 }; if g.q { queued += 1 } } }
    }
    struct RunKey: Hashable { let n: Int; let f: WorkFilter }

    var extra: Extra? { tabRaw.hasPrefix("x:") ? Extra(rawValue: String(tabRaw.dropFirst(2))) : nil }
    var shelf: WorkShelf { WorkShelf(rawValue: tabRaw) ?? .latest }
    /// البحث يشتغل دايم على القائمة (حتى من صفحة خاصة ⇒ «الأحدث»).
    var showsList: Bool { extra == nil || !query.isEmpty }

    var filter: WorkFilter {
        var f = WorkFilter()
        f.shelf = extra == nil ? shelf : .latest
        f.query = query; f.studio = studio; f.performerId = performerId; f.tag = tag; f.length = length; f.ageThen = ageThen; f.source = source; f.only = fxOnly
        f.sort = WorkSort(rawValue: sortRaw) ?? .smart
        f.grouping = WorkGrouping(rawValue: groupRaw) ?? .none
        return f
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 1)   // iOS 26: أول صف أفقي ملاصق لشريط البحث كان ينرسم فاضي
            shelvesRow
            if showsList {
                facetsRow
                if !model.allWorks.isEmpty && hasSummary { summary(result) }
            }
            if showsList, query.isEmpty, !selecting { DoubtCard() }
            content
        }
        .themedScreen()
        .navigationTitle("الأعمال")
        .sectionsEntry(.works)
        .searchable(text: $query, prompt: "عنوان، استديو، ممثلة، وسم، تاريخ…")
        .refreshable { await Task { model.toast = await model.refreshAllWorks(link: true) }.value }   // مهمة مستقلة: ما تنقطع إذا تركت الشاشة
        .toolbar {
            if selecting { Button("تم") { selecting = false; selected = [] } }
            else {
                Menu {
                    if showsList { Button { selecting = true; selected = [] } label: { Label("تحديد", systemImage: "checkmark.circle") } }
                    Button { Task { model.toast = await model.refreshAllWorks(link: true) } } label: { Label("حدّث الأعمال", systemImage: "arrow.triangle.2.circlepath") }.disabled(model.worksUpdating)
                } label: { model.worksUpdating ? AnyView(ProgressView()) : AnyView(Image(systemName: "ellipsis.circle")) }.accessibilityLabel("خيارات الأعمال").accessibilityIdentifier("works.menu")
            }
        }
        .sheet(isPresented: $filtering) { filterSheet }
        .sheet(item: $facetSheet) { k in NavigationStack { facetPicker(k) }.presentationDetents([.medium, .large]) }
        .safeAreaInset(edge: .bottom) { if selecting && !selected.isEmpty { bulkBar } }
        .sheet(isPresented: $importingWorks) { NavigationStack { ImportView().themedScreen() } }
        .overlay { if model.works.isEmpty && model.siteWorks.isEmpty { EmptyStateView(icon: "film", title: "لا أعمال بعد", message: "تظهر هنا أعمال ممثلاتك بعد الاستيراد أو التحديث من المصدرين.", actionTitle: model.performers.isEmpty ? "استورد نسخة احتياطية" : nil) { importingWorks = true } } }
        // الفهرس: مرة لكل تعديل في المكتبة (وكل يوم جديد عشان «القادمة»)، في الخلفية
        .task(id: "\(model.revision)|\(model.works.count)|\(todayStr())") {
            let key = "\(model.revision)|\(model.works.count)|\(todayStr())"
            guard builtKey != key else { return }   // رجعت من صفحة عمل بلا تعديل: الفهرس نفسه
            let ws = model.allWorks
            let b = await Task.detached(priority: .userInitiated) { WorkBrowser(ws) }.value
            if Task.isCancelled { return }
            browser = b; built += 1; builtKey = key
        }
        .task(id: RunKey(n: built, f: filter)) {
            guard let b = browser else { return }
            let f = filter
            if !f.query.isEmpty { try? await Task.sleep(nanoseconds: 120_000_000); if Task.isCancelled { return } }   // كتابة سريعة ⇒ حساب واحد
            let r = await Task.detached(priority: .userInitiated) { () -> (WorkBrowseResult, ListStats) in let x = b.run(f); return (x, ListStats(x.items)) }.value
            if Task.isCancelled { return }
            result = away && resultFor == f ? r.0.steady(result) : r.0   // تحديث وهو نازل ما يحرّك اللي شافه
            stats = r.1; resultFor = f
        }
        .onChange(of: filter) { _, _ in limit = Self.page }
        .onChange(of: tabRaw) { _, _ in selected = [] }
        .onChange(of: mineKind.locked) { _, on in model.privacy.held += on ? 1 : -1 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in if model.privacy.hasPin, mineKind.locked { setMine(.all) } }
    }

    // MARK: الأقسام والفلاتر

    func shelfLabel(_ s: WorkShelf) -> String {
        let n = browser?.counts[s] ?? 0
        return n > 0 ? "\(s.title) (\(n))" : s.title
    }
    @ViewBuilder func checked(_ t: String, _ on: Bool) -> some View {
        if on { Label(t, systemImage: "checkmark") } else { Text(t) }
    }

    var shelvesRow: some View {
        ChipRow {
            ForEach(Self.primary, id: \.self) { s in Chip(text: s.title, on: extra == nil && shelf == s) { tabRaw = s.rawValue }.accessibilityValue("\(browser?.counts[s] ?? 0) عمل") }
            Menu {
                Section { ForEach(Self.secondary, id: \.self) { s in Button { Haptic.select(); tabRaw = s.rawValue } label: { checked(shelfLabel(s), extra == nil && shelf == s) } } }
                Section("بشكل ثاني") { ForEach(Self.views) { x in Button { Haptic.select(); tabRaw = "x:" + x.rawValue } label: { checked(x.title, extra == x) } } }
            } label: {
                let inMore = extra != nil || Self.secondary.contains(shelf)
                MenuChip(text: extra?.title ?? (inMore ? shelf.title : "المزيد"), on: inMore)
            }
        }
    }

    var performerName: String? { performerId.isEmpty ? nil : (model.performer(performerId)?.name ?? browser?.performers.first { $0.id == performerId }?.label) }

    /// العدد، ثم أربعة: فلترة، الترتيب، التجميع، الممثلة. الباقي داخل «فلترة».
    var facetsRow: some View {
        let f = filter
        let inside = [!studio.isEmpty, !tag.isEmpty, length != .any, ageThen != .any, source != .all, fxOnly != nil].filter { $0 }.count
        return ChipRow {
            if !model.allWorks.isEmpty { countButton }
            Button { Haptic.select(); filtering = true } label: { MenuChip(text: inside > 0 ? "فلترة (\(inside))" : "فلترة", icon: "line.3.horizontal.decrease", on: inside > 0, chevron: false) }
                .buttonStyle(PressScale()).accessibilityIdentifier("works.filter")
            Menu {
                Picker("الترتيب", selection: $sortRaw) { ForEach(WorkSort.allCases, id: \.self) { Text($0.title).tag($0.rawValue) } }
            } label: { MenuChip(text: f.sort == .smart ? "الترتيب" : f.sort.title, on: f.sort != .smart) }
            if f.canGroup {
                Menu {
                    Picker("التجميع", selection: $groupRaw) { ForEach(WorkGrouping.allCases, id: \.self) { Text($0.title).tag($0.rawValue) } }
                } label: { MenuChip(text: f.grouping == .none ? "تجميع" : f.grouping.title, on: f.grouping != .none) }
            }
            Button { facetSheet = .performer } label: { MenuChip(text: performerName ?? "الممثلة", on: !performerId.isEmpty) }.buttonStyle(PressScale())
        }
    }

    /// باقي الفلاتر في شيت واحد.
    private var filterSheet: some View {
        NavigationStack {
            FormList {
                Section {
                    NavigationLink { facetPicker(.studio, pushed: true) } label: { FilterValueRow(title: "الاستديو", value: studio) }
                    NavigationLink { facetPicker(.tag, pushed: true) } label: { FilterValueRow(title: "الوسم", value: tag.isEmpty ? "" : "#\(tag)") }
                    Picker("المدة", selection: $length) { ForEach(WorkLength.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("عمرها وقتها", selection: $ageThen) { ForEach(AgeThen.allCases, id: \.self) { Text($0.title).tag($0) } }
                    if !model.siteWorks.isEmpty { Picker("المصدر", selection: $source) { ForEach(WorkSource.allCases, id: \.self) { Text($0.title).tag($0) } } }
                    if FxStore.shared.shown || !TakeStore.shared.data.all.isEmpty {
                        Picker("رأيك", selection: Binding(get: { mineKind }, set: { setMine($0) })) { ForEach(MineKind.allCases.filter { !$0.locked || FxStore.shared.shown }, id: \.self) { Text($0.title).tag($0) } }
                    }
                }
            }
            .themedScreen()
            .navigationTitle("فلترة الأعمال").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { filtering = false } }
                ToolbarItem(placement: .cancellationAction) { Button("امسح") { clearFacets() }.disabled(!filter.hasFacets) }
            }
        }.presentationDetents([.medium, .large])
    }

    @ViewBuilder func facetPicker(_ k: FacetKind, pushed: Bool = false) -> some View {
        switch k {
        case .studio:
            WorkFacetPicker(title: "الاستديو", facets: browser?.studios ?? [], isOn: { $0.id == studio.lowercased().trimmingCharacters(in: .whitespaces) }, pushed: pushed) { studio = $0?.label ?? "" }
        case .performer:
            WorkFacetPicker(title: "الممثلة", facets: browser?.performers ?? [], isOn: { $0.id == performerId }, avatars: true) { performerId = $0?.id ?? "" }
        case .tag:
            WorkFacetPicker(title: "الوسم", facets: browser?.tags ?? [], isOn: { $0.id == tag.lowercased().trimmingCharacters(in: .whitespaces) }, pushed: pushed) { tag = $0?.label ?? "" }
        }
    }

    // MARK: المحتوى

    @ViewBuilder var content: some View {
        if let x = extra, query.isEmpty {
            switch x {
            case .forYou: ForYouList()
            case .fresh: FreshView(embedded: true)
            case .missed: MissedWorksView(embedded: true)
            case .series: SeriesListView(embedded: true)
            case .movies: MoviesView(embedded: true)
            case .byPerformer: ByPerformerList()
            case .studios: StudiosList()
            }
        } else if browser == nil && !model.allWorks.isEmpty {
            ScrollView { LoadingRows(count: 7) }.scrollDisabled(true)
        } else {
            worksList
        }
    }

    var emptyText: String {
        if !query.isEmpty { return "ما لقينا شي، جرّب كلمة ثانية أو «ابحث في الكل»" }
        if filter.hasFacets { return "ما فيه أعمال بهالفلاتر — جرّب تمسح وحدة منها" }
        switch shelf {
        case .upcoming: return "ما فيه إصدارات قادمة الحين"
        case .queue: return "قائمة المشاهدة فاضية — اسحب أي عمل لليسار وأضفه"
        case .fromFavs: return "شفت كل أعمال مفضلاتك — كفو"
        case .toRate: return "قيّمت كل اللي شفته"
        default: return "ما فيه أعمال بهالقسم الحين"
        }
    }

    /// أحدث عمل لمفضلة وله صورة: يطلع كبير أول «الأحدث» بدون فلاتر.
    var lead: FavCore.WorkGroup? {
        guard extra == nil, shelf == .latest, query.isEmpty, !filter.hasFacets, !selecting, filter.sort == .smart, filter.grouping == .none else { return nil }
        return result.items.prefix(30).first { g in !g.p.isEmpty && !g.isUpcoming() && g.who.contains(where: isMyPerformer) }
    }

    var worksList: some View {
        let r = result, big = lead
        let secs = clipSections(r.sections, to: limit)
        return ThemedList {
            if r.items.isEmpty && built > 0 && !model.allWorks.isEmpty {
                EmptyStateView(icon: "film", title: emptyText, message: "", actionTitle: filter.hasFacets || !query.isEmpty ? "امسح البحث والفلاتر" : nil) { query = ""; clearFacets() }
            }
            if let big {
                NavigationLink(value: Route.work(big.key)) { FeatureWork(g: big, note: Self.leadNote(big)) }
                    .workSwipes(big, model)
            }
            ForEach(secs) { s in
                if s.title.isEmpty {
                    ForEach(s.items) { g in if g.key != big?.key { row(g) } }
                } else {
                    Section {
                        ForEach(s.items) { g in row(g) }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            ListHeader(s.title)
                            Text("\(s.total)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                        }.textCase(nil)
                    }
                }
            }
            if r.items.count > limit {
                Button { limit += Self.page } label: {
                    Text("اعرض أكثر (باقي \(r.items.count - limit))").font(Theme.font(TextSize.body)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, minHeight: 44)
                }
                .onAppear { limit += Self.page }   // تحميل تلقائي عند آخر القائمة
            }
        }
        .contentMargins(.top, 0, for: .scrollContent)   // القائمة تبدأ بعد الفلاتر مباشرة
        .background { ScrollWatch(away: $away, list: true) }
    }
    static func leadNote(_ g: FavCore.WorkGroup) -> String {
        guard let d = daysUntilDate(g.d) else { return "" }
        switch -d {
        case 0: return "نزل اليوم"
        case 1: return "نزل أمس"
        case 2...10: return "نزل قبل \(-d) أيام"
        default: return workDateLabel(g)
        }
    }

    /// العدد أول الفلاتر، وضغطته تفتح باقي الأرقام.
    var countButton: some View {
        Button { Haptic.select(); withAnimation(.snappy) { statsOpen.toggle() } } label: {
            HStack(spacing: Space.xs) {
                Text("\(result.items.count) عمل").font(Theme.font(TextSize.note, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(statsOpen ? 180 : 0)).accessibilityHidden(true)
            }.foregroundStyle(Theme.text).padding(.trailing, Space.s).frame(minHeight: 36).contentShape(Rectangle().inset(by: -4))
        }.buttonStyle(.plain).accessibilityHint(statsOpen ? "يخفي الأرقام" : "يعرض الساعات والمشاهدة والتقييم").accessibilityIdentifier("works.stats")
    }
    var hasSummary: Bool { statsOpen || selecting || (!query.isEmpty && (extra != nil || shelf != .latest || filter.hasFacets)) }

    /// تحت الفلاتر وقت الحاجة بس: الأرقام، والبحث في الكل، وتحديد الكل.
    func summary(_ r: WorkBrowseResult) -> some View {
        VStack(spacing: Space.s) {
            HStack(spacing: Space.m) {
                if !query.isEmpty && (extra != nil || shelf != .latest || filter.hasFacets) {
                    Button("ابحث في الكل") { tabRaw = WorkShelf.latest.rawValue; clearFacets() }.frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                if selecting && !r.items.isEmpty {
                    let all = r.items.allSatisfy { selected.contains($0.key) }
                    Button(all ? "إلغاء التحديد" : "تحديد الكل (\(r.items.count))") {
                        if all { selected = [] } else { selected = Set(r.items.map(\.key)) }
                    }.frame(minHeight: 44)
                }
            }.font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text)
            if statsOpen {
                StatStrip([("\(r.minutes / 60)", "ساعة"), ("\(stats.seen)", "شفتها"), ("\(stats.rated)", "قيّمتها"), ("\(stats.queued)", "للمشاهدة")]).padding(.bottom, Space.s)
            }
        }.padding(.horizontal, Space.page)
    }
    /// اللي عن رأيه هو. الخاصة منها ورا القفل.
    enum MineKind: CaseIterable {
        case all, done, heat, redo
        var title: String { switch self { case .all: "الكل"; case .done: "خلّصت عليها"; case .heat: "يثيرني 4 وفوق"; case .redo: "يستاهل أعيدها" } }
        var locked: Bool { self == .done || self == .heat }
    }
    func setMine(_ k: MineKind) {
        guard k != .all else { fxOnly = nil; mineKind = .all; return }
        func load() {
            Task {
                let t = TakeStore.shared.data
                var l: Set<String> = []
                if k == .done { l = Set(await FxStore.shared.rows(model).map(\.id)) }
                else { for r in await TakeStore.shared.rows(model) where k == .heat ? t.heat(r.keys) >= 4 : t.redo(r.keys) == true { l.insert(r.g.key) } }
                fxOnly = l; mineKind = k
            }
        }
        if k.locked { FxSheet.unlock(model) { load() } } else { load() }
    }
    func clearFacets() { fxOnly = nil; mineKind = .all; studio = ""; performerId = ""; tag = ""; length = .any; ageThen = .any; source = .all }

    @ViewBuilder func row(_ g: FavCore.WorkGroup) -> some View {
        if selecting {
            Button { if selected.contains(g.key) { selected.remove(g.key) } else { selected.insert(g.key) } } label: {
                HStack { Image(systemName: selected.contains(g.key) ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.gold); WorkRow(g: g, fullDate: true) }
            }.buttonStyle(.plain).accessibilityAddTraits(selected.contains(g.key) ? .isSelected : [])
        } else {
            NavigationLink(value: Route.work(g.key)) { WorkRow(g: g, fullDate: true) }.workSwipes(g, model)
        }
    }

    var bulkBar: some View {
        HStack(spacing: 14) {
            Text("\(selected.count)").font(Theme.font(15, .bold)).foregroundStyle(Theme.gold)
            Menu("شفتها") { WhenChoices { w in bulk(w == .today ? "علّمت \(selected.count) شفتها" : "\(selected.count): \(OldWatch.label(w.wo))", old: w != .today) { OldWatch.write(&$0, w, today: todayStr()) } } }
            Button("للمشاهدة") { bulk("أضفت \(selected.count) للمشاهدة") { $0["q"] = 1 } }
            Menu("تقييم") { ForEach(1...5, id: \.self) { r in Button("\(r) ★") { bulk("قيّمت \(selected.count)", stars: Double(r)) { $0["r"] = .int(Int64(r)) } } } }
            Spacer()
            Menu {
                Button("مفضّلة") { bulk("أضفت \(selected.count) للمفضّلة") { $0["fav"] = 1 } }
                Button("شيلها من للمشاهدة") { bulk("شلت \(selected.count) من للمشاهدة") { $0["q"] = nil } }
                Button("ما شفتها", role: .destructive) { bulk("ألغيت مشاهدة \(selected.count)") { OldWatch.clear(&$0) } }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("المزيد")
        }.font(Theme.font(14)).padding(.horizontal, Space.page).padding(.vertical, Space.xs).background(.ultraThinMaterial)
    }

    /// تعديل جماعي: كل نسخ العمل عند كل ممثلاته، بحفظ واحد.
    /// [stars]: تقييم، ينكتب بوقته مثل شيت التقييم. [old]: «من زمان».
    func bulk(_ msg: String, stars: Double? = nil, old: Bool = false, _ fn: @escaping (inout JSONObject) -> Void) {
        let picked = stars != nil || old ? model.allWorks.filter { selected.contains($0.key) } : []
        if let stars {
            let now = nowMs(), l = picked.filter { $0.stars != stars }.map { (keys: FxStore.keys($0, model), was: $0.stars) }
            TakeStore.shared.edit { d in for x in l { d.rated(x.keys, stars, was: x.was, now: now) } }
        }
        if old { SeriesRunStore.shared.passed(selected, model); for g in picked { WatchHistory.shared.close(g, model) } }
        var lib = Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = Set<String>(), seen: [String] = []
        for g in model.siteWorks where selected.contains(g.key) { model.editSite(g, fn) }
        for g in model.works where selected.contains(g.key) {
            if g.seen { seen.append(g.key) }
            for p in applyToGroup(g, in: lib, fn) { lib[p.id] = p; changed.insert(p.id) }
        }
        if !changed.isEmpty { model.save(changed.compactMap { lib[$0] }) }
        model.unseenVideos(seen)
        selected = []; selecting = false
        Haptic.tap(); model.toast = msg
    }
}

/// اختيار استوديو / ممثلة / وسم، مع بحث وعدد الأعمال.
struct WorkFacetPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    let facets: [WorkFacet]
    let isOn: (WorkFacet) -> Bool
    var avatars = false
    /// داخل شيت الفلترة: الرجوع يكفي عن «إغلاق».
    var pushed = false
    let pick: (WorkFacet?) -> Void
    @State private var q = ""
    var body: some View {
        let n = norm(q)
        let l = n.isEmpty ? facets : facets.filter { norm($0.label).contains(n) }
        ThemedList {
            Button { pick(nil); dismiss() } label: {
                HStack { Text("الكل"); Spacer(); if !facets.contains(where: isOn) { Image(systemName: "checkmark").foregroundStyle(Theme.gold) } }
            }
            ForEach(l.prefix(500)) { f in
                Button { Haptic.select(); pick(f); dismiss() } label: {
                    HStack(spacing: 10) {
                        if avatars, let p = model.performer(f.id) { Avatar(p: p, size: 32) }
                        Text(f.label).lineLimit(1)
                        Spacer()
                        Text("\(f.count)").font(Theme.font(12)).foregroundStyle(Theme.muted)
                        if isOn(f) { Image(systemName: "checkmark").foregroundStyle(Theme.gold) }
                    }
                }.foregroundStyle(.primary)
            }
        }
        .themedScreen()
        .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "دوّر")
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar { if !pushed { Button("إغلاق") { dismiss() } } }
    }
}

/// اسم الفلتر وقيمته في شيت الفلترة.
struct FilterValueRow: View {
    let title: String, value: String
    var body: some View { HStack { Text(title); Spacer(); Text(value.isEmpty ? "الكل" : value).foregroundStyle(Theme.muted).lineLimit(1) } }
}

/// «لك»: أعمال لم تشاهدها مرتبة بذوقك مع أسبابها، وتقييمك المتوقع.
struct ForYouList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ws = model.works, all = model.allWorks, played = model.sitePlayed(), ig = model.ignored, lean = TakeStore.shared.lean, clips = OneTaste.clips(model.reelSig)
        Computed(key: "\(model.tasteRevision)|\(lean.n)") { () -> (WorkTaste, [WorkPick]) in
            let t = buildWorkTaste(all, played: OneTaste.joined(playedBonus(played), clips), extra: lean.extra)
            return (t, recommendWorks(ws.filter { !ig.hides($0) }, t, limit: 80))
        } content: { r in list(r.0, r.1) }
    }
    func list(_ t: WorkTaste, _ picks: [WorkPick]) -> some View {
        ThemedList {
            if !t.sufficient { Text("قيّم أو شاهد 5 أعمال على الأقل ليبدأ «لك» بالتعلم.").foregroundStyle(Theme.muted) }
            if !t.top("st:").isEmpty {
                PageSection("ذوقك في الأعمال") {
                    Text("استديوهات: " + t.top("st:").map(\.label).joined(separator: "، ")).font(Theme.font(13))
                    if !t.top("tg:").isEmpty { Text("وسوم: " + t.top("tg:").map(\.label).joined(separator: "، ")).font(Theme.font(13)) }
                }
            }
            ForEach(picks, id: \.g.key) { x in pickRow(x, t) }
        }.scrollContentBackground(.hidden)
    }
    func pickRow(_ x: WorkPick, _ t: WorkTaste) -> some View {
        NavigationLink(value: Route.work(x.g.key)) {
            VStack(alignment: .leading, spacing: 4) {
                WorkRow(g: x.g)
                Text(x.why.joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                if let pr = predictWork(x.g, t) { Text("تقييمك المتوقع \(String(format: "%.1f", pr.rating)) ★").font(Theme.font(11)).foregroundStyle(Theme.muted) }
            }
        }
    }
}

struct ByPerformerList: View {
    @Environment(AppModel.self) private var model
    struct RowData: Identifiable { let p: Performer; let seen: Int; let total: Int; var id: String { p.id } }
    /// مرور واحد على الأعمال (كان مرورًا كاملًا لكل ممثلة).
    nonisolated static func rows(_ ps: [Performer], _ works: [FavCore.WorkGroup]) -> [RowData] {
        var c: [String: (seen: Int, total: Int)] = [:]
        for g in works where !g.isUpcoming() { for p in g.who { c[p.id, default: (0, 0)].total += 1; if g.seen { c[p.id]!.seen += 1 } } }
        return ps.compactMap { p in c[p.id].map { RowData(p: p, seen: $0.seen, total: $0.total) } }.sorted { $0.total > $1.total }
    }
    var body: some View {
        let ps = model.performers, ws = model.works
        Computed(key: model.tasteRevision) { Self.rows(ps, ws) } content: { list($0) }
    }
    func list(_ rows: [RowData]) -> some View {
        ThemedList {
            ForEach(rows) { r in
                NavigationLink(value: Route.performer(r.p.id)) {
                    HStack {
                        Avatar(p: r.p, size: 52)
                        VStack(alignment: .leading, spacing: 6) { Text(r.p.name).font(Theme.font(TextSize.body, .semibold)); ProgressView(value: Double(r.seen) / Double(r.total)).tint(Theme.gold) }
                        Text("\(r.seen) من \(r.total)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }
}

struct StudiosList: View {
    @Environment(AppModel.self) private var model
    struct RowData: Identifiable { let name: String; let n: Int; let seen: Int; let avg: Double; var id: String { name } }
    nonisolated static func rows(_ works: [FavCore.WorkGroup]) -> [RowData] {
        var by: [String: [FavCore.WorkGroup]] = [:]
        for g in works where !g.s.isEmpty { by[g.s, default: []].append(g) }
        return by.map { k, l in
            let r = l.filter { $0.r > 0 }
            return RowData(name: k, n: l.count, seen: l.filter(\.seen).count, avg: r.isEmpty ? 0 : Double(r.reduce(0) { $0 + $1.r }) / Double(r.count))
        }.sorted { $0.n > $1.n }
    }
    var body: some View {
        let ws = model.works
        Computed(key: model.tasteRevision) { Self.rows(ws) } content: { list($0) }
    }
    func list(_ rows: [RowData]) -> some View {
        ThemedList {
            ForEach(rows) { r in
                NavigationLink(value: Route.studio(r.name)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text(r.name).font(Theme.font(16, .semibold)); Text("\(r.n) عمل، شاهدت \(r.seen)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                        Spacer()
                        if r.avg > 0 { Text(String(format: "%.1f ★", r.avg)).font(Theme.font(12)) }
                    }
                }
            }
        }
    }
}

struct DiaryList: View {
    let works: [FavCore.WorkGroup]
    var body: some View {
        let months = Dictionary(grouping: works.filter { $0.wd.count >= 7 }) { String($0.wd.prefix(7)) }
        ThemedList {
            ForEach(months.keys.sorted(by: >), id: \.self) { m in
                PageSection("\(m)، \(months[m]!.count)") { ForEach(months[m]!) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } } }
            }
        }.scrollContentBackground(.hidden)
    }
}

/// أعمال مصفّاة (استوديو / وسم).
struct FilteredWorksView: View {
    @Environment(AppModel.self) private var model
    let title: String; let filter: @Sendable (FavCore.WorkGroup) -> Bool
    var body: some View {
        let ws = model.allWorks, keep = filter
        Computed(key: model.tasteRevision) { ws.filter(keep).sorted { $0.date > $1.date } } content: { list($0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).themedScreen().navigationTitle(title)
            .statsButton(title) { .works(model.allWorks.filter(filter)) }
    }
    func list(_ l: [FavCore.WorkGroup]) -> some View {
        ThemedList { PageSection("\(l.count) عمل، شاهدت \(l.filter(\.seen).count)") { ForEach(l) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.workSwipes(g, model) } } }
            .scrollContentBackground(.hidden)
    }
}

/// ما تحتاجه صفحة العمل من المكتبة كاملة (يُحسب في الخلفية مرة لكل تعديل).
struct WorkPageData: Sendable {
    var similar: [FavCore.WorkGroup] = []
    var studio: [FavCore.WorkGroup] = []
    var counts: [String: PerformerWorkCount] = [:]
    /// تقييمك المتوقع (لما ما قيّمته بعد).
    var prediction: (rating: Double, confidence: Double, reasons: [String])?
}

/// صفحة العمل: الإعلان، التشغيل، أزرار سريعة (شاهدته، للمشاهدة، مفضّل)، الممثلات بصورهن، التقييم ومعاييره، ملاحظة، قوائم،
/// السلسلة، أعمال قريبة، المزيد من الاستوديو، والوسوم.
struct WorkSheetView: View {
    @Environment(AppModel.self) private var model
    let key: String
    @State private var note = ""
    @State private var playing = false
    @State private var page = WorkPageData()
    @State private var pageRev = -1
    @State private var noteLoaded = false
    @State private var pastCover = false

    var g: FavCore.WorkGroup? { model.work(key) }

    var body: some View {
        if let g {
            ScrollView {
                hero(g).onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 220 } action: { pastCover = $0 }
                VStack(alignment: .leading, spacing: Space.section) {
                    VStack(alignment: .leading, spacing: Space.l) {
                        playSection(g)
                        quickSection(g)
                        infoSection(g)
                    }
                    if !g.who.isEmpty { VStack(alignment: .leading, spacing: 0) { performersSection(g); ClipsAroundShelf(g: g) } }
                    PlaysSection(g: g)
                    ratingSection(g)
                    if let ft = model.derived.today.firstTime[g.key], !ft.isEmpty { firstTimeSection(ft) }
                    seriesSection(g)
                    if !page.similar.isEmpty { worksShelf("أعمال قريبة منه", page.similar) }
                    if !page.studio.isEmpty { worksShelf("المزيد من \(g.s)", page.studio) }
                    if !g.s.isEmpty || !g.tg.isEmpty { exploreSection(g) }
                    mineSection(g)
                }.padding(.horizontal, Space.page).padding(.bottom, Space.section)
            }
            .noTopEdgeEffect()
            .ignoresSafeArea(edges: .top)
            .solidTopBar(pastCover)
            .pageTint(g.p)
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle(g.fromSite ? "من المواقع" : "العمل").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(g.t).font(Theme.font(16, .semibold)).foregroundStyle(Theme.text).lineLimit(1).opacity(pastCover ? 1 : 0).accessibilityHidden(!pastCover) }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section {
                            if let s = g.site { RemindMenu(page: s.page, title: g.t, thumb: g.p) } else { RemindMenu(work: g) }
                            Button { UIPasteboard.general.string = g.t; model.flash("نُسخ العنوان") } label: { Label("انسخ العنوان", systemImage: "doc.on.doc") }
                            if g.site == nil { NavigationLink { HistoryView(workKey: g.key).themedScreen() } label: { Label("وش تغيّر", systemImage: "clock.badge.checkmark") } }
                        }
                        Section { DontSuggestButton(key: Ignored.work(g.key), title: g.t) }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات")
                }
            }
            .onAppear { if !noteLoaded { note = g.n; noteLoaded = true } }   // الرجوع من صفحة ثانية ما يمسح ملاحظة ما انحفظت
            .task(id: "\(key)|\(model.revision)") {
                let all = model.works, his = model.allWorks, cur = g, rev = model.revision
                guard pageRev != rev else { return }
                let d = await Task.detached(priority: .userInitiated) { () -> WorkPageData in
                    let sim = similarWorks(cur, in: all)
                    let st = studioWorks(cur, in: all, excluding: Set(sim.map(\.key)), limit: 10)
                    let ids = Set(cur.who.map(\.id))
                    var c: [String: PerformerWorkCount] = [:]
                    for x in worksPerPerformer(all) where ids.contains(x.id) { c[x.id] = x }
                    return WorkPageData(similar: sim, studio: st, counts: c, prediction: cur.r == 0 ? predictWork(cur, buildWorkTaste(his)) : nil)
                }.value
                if !Task.isCancelled { page = d; pageRev = rev }
            }
            .fullScreenCover(isPresented: $playing) { FullVideoView(url: g.tr, title: g.t) }
        } else { EmptyStateView(icon: "film", title: "العمل غير موجود", message: "") }
    }

    /// صورته (أو إعلانه) تحت شريط الحالة، والعنوان على ذوبانها.
    func hero(_ g: FavCore.WorkGroup) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if !g.tr.isEmpty { InlineTrailer(url: g.tr, poster: g.p) { playing = true } }
                else { PhotoView(ref: g.p, smart: true, trusted: g.fromSite) }
            }
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .global).minY
                return content.scaleEffect(y > 0 ? 1 + y / 500 : 1, anchor: .bottom)
            }
            HeroFade(from: 0.45)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(g.t.isEmpty ? "بدون عنوان" : g.t).font(Theme.display(28)).foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.7)
                    .shadow(color: .black.opacity(0.35), radius: 8).accessibilityAddTraits(.isHeader)
                Text([g.site?.siteName ?? g.s, workDateLabel(g), g.du > 0 ? "\(g.du) دقيقة" : ""].facts())
                    .font(Theme.font(TextSize.body)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                if g.isUpcoming(), let d = daysUntilDate(g.d), d >= 0 { Text(countdownLabel(d)).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.gold) }
            }.padding(.horizontal, Space.page).padding(.bottom, Space.s)
        }
        .containerRelativeFrame(.vertical) { h, _ in min(480, max(320, h * 0.46)) }
        .frame(maxWidth: .infinity)
    }

    /// زر التشغيل الأساسي، وجنبه المواقع والتلفزيون.
    @ViewBuilder func playSection(_ g: FavCore.WorkGroup) -> some View {
        if let s = g.site { SiteWorkPlay(g: g, site: s) } else { addonPlay(g) }
    }
    private func addonPlay(_ g: FavCore.WorkGroup) -> some View {
        VStack(spacing: Space.s) {
            if let av = WatchAvail.shared.map[g.key] {
                NavigationLink(value: Route.watchItem(av.item)) { playLabel("شغّل الحين" + (WatchAvail.shared.label(g.key).map { $0 == "متاح" ? "" : " \($0)" } ?? "")) }.buttonStyle(PressScale())
            } else {
                NavigationLink(value: Route.watchWork(g.key)) { playLabel("شاهد عبر إضافاتك") }.buttonStyle(PressScale())
            }
            HStack(spacing: Space.s) {
                SitesLinkButton(query: SitesQuery.forWork(g), title: "من المواقع")   // الخيار الثاني جنب الإضافات (App/SitesViews.swift)
                if TVSync.shared.canPlayOnTV {   // التلفزيون يدوّر الرابط بنفسه
                    TVPlayButton(title: "على التلفزيون", style: .row, send: { await TVSync.shared.playWorkOnTV(key: g.key) })
                }
            }
        }
    }
    private func playLabel(_ t: String) -> some View {
        HStack(spacing: Space.s) { Image(systemName: "play.fill").accessibilityHidden(true); Text(t).lineLimit(1).minimumScaleFactor(0.8) }
            .font(Theme.font(16, .semibold)).foregroundStyle(Theme.onPrimary).frame(maxWidth: .infinity, minHeight: 50).background(Theme.primary, in: Capsule())
    }

    /// الحالات اللي تتغير كثير: أيقونة وكلمة تحتها.
    func quickSection(_ g: FavCore.WorkGroup) -> some View {
        HStack(spacing: Space.s) {
            if !g.isUpcoming() || g.seen {
                Menu {
                    WhenChoices { QuickEdit.setSeen(model, g, $0) }
                    if g.seen { Button("ما شفته", role: .destructive) { QuickEdit.toggleSeen(model, g) } }
                } label: { quickFace(g.seen ? "شفته" : "شفته؟", g.seen ? "checkmark.circle.fill" : "checkmark.circle", g.seen, Theme.ok) }.accessibilityIdentifier("work.seen")
            }
            if !g.seen || g.q {
                quick(g.q ? "بالقائمة" : "للمشاهدة", g.q ? "bookmark.fill" : "bookmark", g.q, Theme.gold) { QuickEdit.toggleQueue(model, g) }
            }
            quick("مفضّل", g.fav ? "heart.fill" : "heart", g.fav, Theme.rose) { Haptic.tap(); apply { $0["fav"] = g.fav ? nil : 1 } }
            if !g.tr.isEmpty { quick("الإعلان", "film", false, Theme.text) { playing = true } }
        }
    }
    func quick(_ t: String, _ icon: String, _ on: Bool, _ tint: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { quickFace(t, icon, on, tint) }.buttonStyle(PressScale()).accessibilityAddTraits(on ? .isSelected : [])
    }
    func quickFace(_ t: String, _ icon: String, _ on: Bool, _ tint: Color) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(on ? tint : Theme.text).frame(height: 26)
            Text(t).font(Theme.font(TextSize.note)).foregroundStyle(on ? Theme.text : Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 58).contentShape(Rectangle())
    }

    /// الممثلات بصورهن: عمرها وقت العمل، وكم عمل لها ما شفته.
    func performersSection(_ g: FavCore.WorkGroup) -> some View {
        Block("الممثلات") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Space.m) {
                    ForEach(g.who) { p in
                        NavigationLink(value: Route.performer(p.id)) { PerformerTile(p: p, width: 124, caption: castCaption(p, g)) }.buttonStyle(PressScale())
                    }
                }
            }.scrollClipDisabled()
        }
    }
    private func castCaption(_ p: Performer, _ g: FavCore.WorkGroup) -> String? {
        let age = ageAtWork(birth: p.birth, workDate: g.d).map { "كان عمرها \($0)" }
        let left = page.counts[p.id].flatMap { $0.unseen > 0 ? "ما شفت لها \($0.unseen)" : nil }
        return left ?? age
    }

    func worksShelf(_ title: String, _ l: [FavCore.WorkGroup]) -> some View {
        Shelf(title: title) { EmptyView() } items: {
            ForEach(l, id: \.key) { r in
                NavigationLink(value: Route.work(r.key)) { WorkCard(g: r) }.buttonStyle(PressScale())
            }
        }.padding(.horizontal, -Space.page)
    }

    /// الوصف والمخرج وصفحته في المصدر.
    @ViewBuilder func infoSection(_ g: FavCore.WorkGroup) -> some View {
        let source = g.u.hasPrefix("https://") ? URL(string: g.u) : nil
        if !g.ds.isEmpty { Text(g.ds).font(Theme.font(TextSize.body)).foregroundStyle(Theme.text.opacity(0.88)).lineSpacing(5) }
        if !g.dr.isEmpty || source != nil {
            FlowLayout(spacing: Space.s) {
                ForEach(directorNames(g.dr), id: \.self) { n in NavigationLink(value: Route.director(n)) { LinkChip(text: "إخراج \(n)", icon: "megaphone") }.buttonStyle(PressScale()) }
                if let source { Link(destination: source) { LinkChip(text: "صفحته في المصدر", icon: "safari") } }
            }
        }
    }

    func ratingSection(_ g: FavCore.WorkGroup) -> some View {
        Block("تقييمي") {
            WorkRateRows(target: .work(g.key), place: .page)
            if g.r == 0, let pr = page.prediction {
                Text("أتوقع تعطيه \(String(format: "%.1f", pr.rating)). \(pr.reasons.first ?? "")").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            FxWorkLine(g: g)
            criterion("perf", "الأداء", g); criterion("photo", "التصوير", g); criterion("story", "القصة", g)
        }
    }
    func criterion(_ k: String, _ l: String, _ g: FavCore.WorkGroup) -> some View {
        HStack { Text(l).foregroundStyle(Theme.muted); Spacer(); StarPicker(value: Double(g.rc[k] ?? 0)) { v in apply { w in var rc = w["rc"]?.object ?? [:]; rc[k] = .int(Int64(v.rounded(.up))); w["rc"] = .object(rc) } } }
    }

    func firstTimeSection(_ ft: [(performer: String, tag: String)]) -> some View {
        Block("جديد عليها") { ForEach(ft.indices, id: \.self) { i in Text("أول مرة لـ\(ft[i].performer) في #\(ft[i].tag)").font(Theme.font(TextSize.body)) } }
    }

    @ViewBuilder func seriesSection(_ g: FavCore.WorkGroup) -> some View {
        if let sid = model.derived.today.seriesOf[g.key], let ser = model.derived.today.series.first(where: { $0.id == sid }) {
            Block("السلسلة: \(ser.title)") {
                ForEach(ser.parts, id: \.n) { p in
                    NavigationLink(value: Route.work(p.g.key)) {
                        HStack(spacing: 14) {
                            Text("\(p.n)").font(Theme.display(20)).foregroundStyle(p.g.key == g.key ? Theme.gold : Theme.muted).frame(minWidth: 26, alignment: .leading)
                            Text(p.g.key == g.key ? "هذا العمل" : p.g.t).lineLimit(1).foregroundStyle(p.g.key == g.key ? Theme.muted : Theme.text)
                            Spacer()
                            if p.g.seen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok).accessibilityLabel("شفته") }
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(p.g.key == g.key)
                }
                if !ser.missing.isEmpty { Text("ناقص: " + ser.missing.map(String.init).joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            }
        }
    }

    func exploreSection(_ g: FavCore.WorkGroup) -> some View {
        Block("استكشف") {
            FlowLayout(spacing: Space.s) {
                if !g.s.isEmpty { NavigationLink(value: Route.studio(g.s)) { LinkChip(text: "صفحة \(g.s)", icon: "building.2") }.buttonStyle(PressScale()) }
                ForEach(g.tg.prefix(24), id: \.self) { t in
                    NavigationLink(value: Route.tag(t)) { MenuChip(text: "#\(t)", chevron: false).frame(minHeight: 44) }.buttonStyle(PressScale())
                }
            }
        }
    }

    /// نموذج: حالته، ملاحظتك، وقوائمه.
    func mineSection(_ g: FavCore.WorkGroup) -> some View {
        Block("حالتي") {
            Card {
                // شاهدته / للمشاهدة / مفضّل أزرار فوق (quickSection)
                if g.seen, !g.wd.isEmpty || g.isOldWatch { Text(g.seenLabel).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                if !model.wlists.isEmpty { listsSection(g) }
                HStack(spacing: Space.m) {
                    TextField("ملاحظتك", text: $note, axis: .vertical).frame(minHeight: 44)
                    if note != g.n { Button("حفظ") { apply { $0["n"] = .string(note) }; Haptic.success() }.buttonStyle(.quiet).controlSize(.small) }
                }
                Toggle("أنصح به", isOn: bind({ $0.rec }) { on, w in w["rec"] = on ? 1 : nil }).frame(minHeight: 44)
                if !g.fromSite { Toggle("قادم", isOn: bind({ $0.upc }) { on, w in w["upc"] = on ? 1 : nil }).frame(minHeight: 44) }
            }
        }
    }

    func listsSection(_ g: FavCore.WorkGroup) -> some View {
        ForEach(model.wlists.indices, id: \.self) { i in
            let id = model.wlists[i]["id"]?.string ?? ""
            Toggle(model.wlists[i]["name"]?.text ?? id, isOn: Binding(get: { g.ls.contains(id) }, set: { on in apply { w in
                var l = (w["ls"]?.array ?? []).compactMap { $0.string }
                if on { if !l.contains(id) { l.append(id) } } else { l.removeAll { $0 == id } }
                w["ls"] = .array(l.map { .string($0) })
            } })).frame(minHeight: 44)
        }
    }

    func bind(_ get: @escaping (FavCore.WorkGroup) -> Bool, _ set: @escaping (Bool, inout JSONObject) -> Void) -> Binding<Bool> {
        Binding(get: { g.map(get) ?? false }, set: { on in apply { set(on, &$0) } })
    }
    /// يطبّق التعديل على كل نسخ العمل عند كل ممثلاته.
    func apply(_ fn: @escaping (inout JSONObject) -> Void) {
        guard let g else { return }
        if g.fromSite { model.editSite(g, fn); return }
        model.save(applyToGroup(g, in: Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), fn))
        if g.seen { model.unseenVideos([g.key]) }
    }
}

/// «سهرة»: مزاج ومدة ⇒ 3 أعمال لم تشاهدها من ممثلات مختلفات، بأسبابها.
struct EveningView: View {
    @Environment(AppModel.self) private var model
    @State private var mood = EveningMood.taste
    @State private var minutes = 0
    @State private var seed: UInt64 = UInt64(Date().timeIntervalSince1970)
    var body: some View {
        let ws = model.works, md = mood, mins = minutes, sd = seed, played = model.sitePlayed(), ig = model.ignored, lean = TakeStore.shared.lean, clips = OneTaste.clips(model.reelSig)
        Computed(key: "\(model.tasteRevision)|\(lean.n)|\(md.rawValue)|\(mins)|\(sd)") { eveningPicks(ws.filter { !ig.hides($0) }, buildWorkTaste(ws, played: OneTaste.joined(playedBonus(played), clips), extra: lean.extra), mood: md, maxMinutes: mins, seed: sd) } content: { list($0) }
            .pageTitle("سهرة الليلة")
    }
    func list(_ picks: [WorkPick]) -> some View {
        ThemedList {
            PageSection("المزاج") { Picker("المزاج", selection: $mood) { ForEach(EveningMood.allCases, id: \.self) { m in Label(m.rawValue, systemImage: m.icon).tag(m) } }.pickerStyle(.inline).labelsHidden() }
            PageSection("الوقت") { WordTabs(selection: $minutes, items: [(0, "أي مدة"), (20, "20 د"), (40, "40 د"), (60, "ساعة")]) }
            PageSection("أفضل 3 لليلة") {
                if picks.isEmpty { Text("لا أعمال مناسبة — جرّب مزاجًا أو مدة أخرى.").foregroundStyle(Theme.muted) }
                ForEach(picks, id: \.g.key) { x in
                    NavigationLink(value: Route.work(x.g.key)) { VStack(alignment: .leading) { WorkRow(g: x.g); Text(x.why.joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } }
                }
                Button { seed &+= 1 } label: { Label("غيّرها", systemImage: "shuffle") }
            }
        }
    }
}
