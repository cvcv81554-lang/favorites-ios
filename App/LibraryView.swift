import SwiftUI
import FavCore

/// المكتبة: كل الممثلات — بحث، ترتيب، فلاتر ذكية، قوائم، عرض شبكة/قائمة، وتحديد متعدد.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("library.savedFilter.v1") private var savedFilter = Data()
    @State private var query = ""
    private struct Preset: Codable {
        var query: String
        var sort: String
        var favOnly: Bool
        var list: String?
        var smart: String?
        var quick: String?
        // أُضيفت لاحقًا (اختيارية، فالمحفوظ القديم يفك عادي)
        var reversed: Bool?
        var country: String?
    }

    private var savedFilterRows: some View {
        Section("فلتر محفوظ") {
            Button("احفظ البحث والفلاتر الحالية") {
                let preset = Preset(query: query, sort: sort.rawValue, favOnly: favOnly, list: list,
                                    smart: smart?.rawValue, quick: quick?.rawValue, reversed: reversed, country: country)
                if let data = try? JSONEncoder().encode(preset) {
                    savedFilter = data
                    model.toast = "حفظنا الفلتر على هالجهاز"
                }
            }
            if let preset = try? JSONDecoder().decode(Preset.self, from: savedFilter) {
                Button("طبّق الفلتر المحفوظ") {
                    query = preset.query
                    sort = Sort(rawValue: preset.sort) ?? .recent
                    favOnly = preset.favOnly
                    list = preset.list
                    smart = preset.smart.flatMap { Smart(rawValue: $0) }
                    quick = preset.quick.flatMap { Quick(rawValue: $0) }
                    reversed = preset.reversed ?? false
                    country = preset.country
                }
                Button("امسح المحفوظ", role: .destructive) { savedFilter = Data() }
            }
        }
    }
    @State private var sort = Sort.recent
    @State private var favOnly = false
    @State private var list: String?
    @State private var smart: Smart?
    @State private var reversed = false
    @State private var country: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grid = true
    @AppStorage("lib_live_photos") private var livePhotos = true
    @AppStorage("lib_cols") private var cols = 2
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var adding = false
    @State private var filtering = false
    @State private var confirmDelete = false
    /// النتيجة والدول محسوبة في الخلفية (البحث يمر على كل الأعمال) — الرسم يقرأ الجاهز فقط.
    @State private var items: [Performer] = []
    @State private var countries: [(String, Int)] = []
    @State private var shownRun: Run?
    @State private var away = false

    /// ما يغيّر النتيجة: الفلاتر، نسخة المكتبة، والمشتقات (للحالات وعدد غير المشاهد والذوق).
    struct Run: Hashable, Sendable {
        var query = "", sort = Sort.recent, favOnly = false, list: String?, smart: Smart?, quick: Quick?, reversed = false, country: String?
        var rev = 0, derived = 0
    }
    /// لقطة ثابتة من البيانات للحساب خارج خيط الواجهة.
    struct Source: Sendable {
        let performers: [Performer], works: [FavCore.WorkGroup], feats: [String: Features], today: TodayData, profile: TasteProfile, rank: [String]
    }
    var run: Run {
        var h = Hasher()
        if quick != nil || sort == .unseenN || sort == .taste { h.combine(model.derived.today.unseen); h.combine(model.derived.today.returned.count); h.combine(model.derived.profile.analyzed) }
        return Run(query: norm(query), sort: sort, favOnly: favOnly, list: list, smart: smart, quick: quick, reversed: reversed, country: country,
                   rev: model.revision, derived: h.finalize())
    }

    enum Sort: String, CaseIterable, Identifiable { case recent = "آخر تعديل", rating = "التقييم", name = "الاسم", added = "المضافة حديثًا", works = "عدد الأعمال", lastWork = "آخر عمل", unseenN = "الأكثر غير مشاهد", taste = "الأقرب لذوقك", youngest = "الأصغر", elo = "المواجهات", rank = "ترتيبي"; var id: String { rawValue } }
    enum Quick: String, CaseIterable, Identifiable { case active = "نشطة", returned = "رجعت", quiet = "هادئة", stopped = "متوقفة", unseen = "ما شفت أعمالها", incomplete = "ناقصة بيانات"; var id: String { rawValue } }
    @State private var quick: Quick?
    enum Smart: String, CaseIterable, Identifiable {
        case top = "4.5+", unrated = "بلا تقييم", unseen = "لها أعمال لم أشاهدها", upcoming = "لها جديد قادم", recent30 = "أُضيفت خلال 30 يومًا", nophoto = "بلا صور", noworks = "بلا أعمال", nobirth = "بلا تاريخ ميلاد", bday = "عيد ميلادها هذا الشهر", unlinked = "غير مرتبطة بمصدر"
        var id: String { rawValue }
    }

    nonisolated static func passes(_ p: Performer, _ s: Smart, upcomingIds: Set<String> = []) -> Bool {
        switch s {
        case .top: return p.rating >= 4.5
        case .unrated: return p.rating == 0
        case .unseen: return p.works.contains { $0["w"]?.isOn != true }
        case .upcoming: return upcomingIds.contains(p.id)
        case .recent30: return Double(p.added) > (Date().timeIntervalSince1970 - 30 * 86400) * 1000
        case .nophoto: return p.photos.isEmpty
        case .noworks: return p.works.isEmpty
        case .nobirth: return p.birth.isEmpty
        case .bday: return p.birth.count >= 7 && Int(p.birth.dropFirst(5).prefix(2)) == Calendar.current.component(.month, from: Date())
        case .unlinked: return p.stashIds.isEmpty && p.pdbIds.isEmpty
        }
    }

    nonisolated static func passesQuick(_ p: Performer, _ q: Quick, _ src: Source) -> Bool {
        let st = src.today.status[p.id]?.key ?? "unknown"
        switch q {
        case .active: return st == "active" || st == "returned"
        case .returned: return st == "returned"
        case .quiet: return st == "quiet"
        case .stopped: return st == "stopped"
        case .unseen: return (src.today.unseen[p.id] ?? 0) > 0
        case .incomplete: return src.feats[p.id] == nil || p.birth.isEmpty || p.photos.isEmpty || (p.stashIds.isEmpty && p.pdbIds.isEmpty)
        }
    }

    /// عدد الفلاتر المفعّلة (للزر «امسح الفلاتر»).
    var activeFilters: Int {
        [favOnly, list != nil, smart != nil, quick != nil, country != nil, !query.isEmpty].filter { $0 }.count
    }

    func clearFilters() {
        withAnimation(.snappy) { favOnly = false; list = nil; smart = nil; quick = nil; country = nil; query = "" }
    }

    /// الدول الموجودة في مكتبتك، الأكثر أولًا.
    nonisolated static func countries(_ ps: [Performer]) -> [(String, Int)] {
        var c: [String: Int] = [:]
        for p in ps where !p.country.isEmpty { c[p.country, default: 0] += 1 }
        return c.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(40).map { ($0.key, $0.value) }
    }

    nonisolated static func filtered(_ r: Run, _ src: Source) -> [Performer] {
        let q = r.query, sort = r.sort
        // «لها جديد قادم»: مرة وحدة على كل الأعمال بدل بحث لكل ممثلة
        let upIds: Set<String> = r.smart == .upcoming ? Set(src.works.filter { $0.isUpcoming() }.flatMap { $0.who.map(\.id) }) : []
        var l = src.performers.filter { p in
            if r.favOnly && !p.fav { return false }
            if let list = r.list, !p.lists.contains(list) { return false }
            if let country = r.country, p.country != country { return false }
            if let smart = r.smart, !passes(p, smart, upcomingIds: upIds) { return false }
            if let quick = r.quick, !passesQuick(p, quick, src) { return false }
            if q.isEmpty { return true }
            if [p.name, p.aliases, p.country, p.notes].contains(where: { norm($0).contains(q) }) || p.tags.contains(where: { norm($0).contains(q) }) { return true }
            return p.works.contains { norm($0["t"]?.text ?? "").contains(q) || norm($0["s"]?.text ?? "").contains(q) }
        }
        switch sort {
        case .recent: l.sort { $0.updated > $1.updated }
        case .rating: l.sort { $0.rating > $1.rating }
        case .name: l.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .added: l.sort { $0.added > $1.added }
        case .works:
            let n = Dictionary(l.map { ($0.id, $0.raw["works"]?.array?.count ?? 0) }, uniquingKeysWith: { a, _ in a })
            l.sort { (n[$0.id] ?? 0) > (n[$1.id] ?? 0) }
        case .lastWork:
            let today = todayStr()
            let last = Dictionary(l.map { p in (p.id, p.works.compactMap { $0["d"]?.text }.filter { $0 <= today }.max() ?? "") }, uniquingKeysWith: { a, _ in a })
            l.sort { (last[$0.id] ?? "") > (last[$1.id] ?? "") }
        case .unseenN: let u = src.today.unseen; l.sort { (u[$0.id] ?? 0) > (u[$1.id] ?? 0) }
        case .taste:
            let prof = src.profile, feats = src.feats
            let m = Dictionary(l.map { p in (p.id, feats[p.id].map { tasteMatch(similarity(prof, $0)) } ?? -1) }, uniquingKeysWith: { a, _ in a })
            l.sort { (m[$0.id] ?? -1) > (m[$1.id] ?? -1) }
        case .youngest: l.sort { $0.birth > $1.birth }
        case .elo: l.sort { $0.elo > $1.elo }
        case .rank:
            let pos = Dictionary(src.rank.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            l.sort { (pos[$0.id] ?? 99_999) < (pos[$1.id] ?? 99_999) }
        }
        return r.reversed ? Array(l.reversed()) : l
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Space.m) {
                filterBar(items.count)
                if model.performers.isEmpty {
                    EmptyStateView(icon: "person.2", title: "لا ممثلات بعد", message: "أضف ممثلة من المصادر، أو استورد نسختك الاحتياطية من «المزيد».", actionTitle: "أضف ممثلة") { adding = true }.frame(height: 380)
                } else if grid {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: cols == 3 ? 10 : 14), count: cols), spacing: cols == 3 ? 14 : 20) {
                        ForEach(items) { p in cell(p) { PerformerCard(p: p, rotate: livePhotos && !reduceMotion, compact: cols == 3, status: model.derived.today.status[p.id], unseen: model.derived.today.unseen[p.id] ?? 0) } }
                    }.padding(.horizontal, Space.page)
                } else {
                    LazyVStack(spacing: Space.l) { ForEach(items) { p in cell(p) { PerformerRow(p: p, rotate: livePhotos && !reduceMotion, status: model.derived.today.status[p.id], unseen: model.derived.today.unseen[p.id] ?? 0) } } }.padding(.horizontal, Space.page)
                }
                if shownRun == nil && !model.performers.isEmpty { gridSkeleton }
                else if items.isEmpty && !model.performers.isEmpty {
                    EmptyStateView(icon: "magnifyingglass", title: "ما فيه نتائج", message: "ما فيه أحد يطابق البحث والفلاتر الحالية.", actionTitle: activeFilters > 0 ? "امسح الفلاتر" : nil) { clearFilters() }
                }
            }.padding(.bottom, 24)
            .background(alignment: .top) { ScrollWatch(away: $away).frame(width: 1, height: 1) }
        }
        .pausesLivePhotosWhileScrolling()
        .task(id: run) {
            let r = run
            guard shownRun != r else { return }
            // كتابة سريعة أو تعديلات متتالية ⇒ حساب واحد؛ الفلاتر والترتيب فورًا
            if let s = shownRun, s.query != r.query || s.rev != r.rev { do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return } }
            let src = Source(performers: model.performers, works: r.smart == .upcoming ? model.works : [], feats: model.feats, today: model.derived.today,
                             profile: model.derived.profile, rank: r.sort == .rank ? (model.store.kv("my_rank")?.array ?? []).compactMap { $0.string } : [])
            let sameLib = shownRun?.rev == r.rev, had = countries
            let out = await Task.detached(priority: .userInitiated) { (Self.filtered(r, src), sameLib ? had : Self.countries(src.performers)) }.value
            if Task.isCancelled { return }
            // تحديث وصل وهو نازل (نفس الفلاتر والترتيب): كل بطاقة مكانها والجديد آخرها
            var same = shownRun; same?.rev = r.rev; same?.derived = r.derived
            items = away && same == r ? Steady.order(items, out.0) { $0.id } : out.0
            countries = out.1; shownRun = r
        }
        .themedScreen()
        .navigationTitle("المكتبة")
        .sectionsEntry(.library)
        .searchable(text: $query, prompt: "اسم، اسم آخر، بلد، وسم، عمل…")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting { Button("تم") { selecting = false; selected = [] } }
                else {
                    Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("أضف ممثلة")
                    Menu {
                        Section { Button { selecting = true; selected = [] } label: { Label("تحديد", systemImage: "checkmark.circle") } }
                        Section("الشكل") {
                            Button { withAnimation { grid.toggle() } } label: { Label(grid ? "قائمة" : "شبكة", systemImage: grid ? "list.bullet" : "square.grid.2x2") }
                            if grid { Button { withAnimation { cols = cols == 2 ? 3 : 2 } } label: { Label(cols == 2 ? "3 أعمدة" : "عمودين", systemImage: cols == 2 ? "square.grid.3x3" : "square.grid.2x2") } }
                            Toggle(isOn: $livePhotos) { Label("صورهن تتبدّل", systemImage: "photo.stack") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات المكتبة").accessibilityIdentifier("library.menu")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { if selecting && !selected.isEmpty { bulkBar } }
        .sheet(isPresented: $adding) { NavigationStack { AddChooser() } }
        .sheet(isPresented: $filtering) { filterSheet }
        .confirmationDialog("حذف \(selected.count) ممثلة؟ لا يمكن التراجع (إلا من نسخة احتياطية).", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("حذف", role: .destructive) { for id in selected { model.delete(id) }; selected = []; selecting = false }
        }
    }

    @ViewBuilder func cell<C: View>(_ p: Performer, @ViewBuilder _ c: () -> C) -> some View {
        if selecting {
            Button { if selected.contains(p.id) { selected.remove(p.id) } else { selected.insert(p.id) } } label: {
                c().overlay(alignment: .topLeading) { Image(systemName: selected.contains(p.id) ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(Theme.gold).background(.black.opacity(0.6), in: Circle()).padding(8) }
            }.buttonStyle(.plain).accessibilityAddTraits(selected.contains(p.id) ? .isSelected : [])
        } else { NavigationLink(value: Route.performer(p.id)) { c() }.buttonStyle(PressScale()) }
    }

    /// مكان الشبكة لين تجهز أول نتيجة، بنفس شكلها.
    var gridSkeleton: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: cols), spacing: 20) {
            ForEach(0..<(cols * 2), id: \.self) { _ in CardImage { Theme.surface } }
        }.padding(.horizontal, Space.page).shimmer().accessibilityElement(children: .ignore).accessibilityLabel("جاري التحميل")
    }

    /// سطر وين أنا (الكل، المفضلة، قوائمه)، وتحته سطر واحد: العدد والفلترة والترتيب والحالة.
    func filterBar(_ n: Int) -> some View {
        VStack(spacing: 0) {
            ChipRow {
                Chip(text: "الكل", on: !favOnly && list == nil) { clearFilters() }
                Chip(text: "المفضلة", on: favOnly) { favOnly.toggle() }
                ForEach(model.lists, id: \.self) { l in
                    let id = l["id"]?.string ?? ""
                    Chip(text: l["name"]?.text ?? id, on: list == id) { list = list == id ? nil : id }
                }
            }
            ChipRow {
                Text("\(n) ممثلة").font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).contentTransition(.numericText()).padding(.trailing, Space.s)
                let inside = [smart != nil, country != nil].filter { $0 }.count
                Button { Haptic.select(); filtering = true } label: { MenuChip(text: inside > 0 ? "فلترة (\(inside))" : "فلترة", icon: "line.3.horizontal.decrease", on: inside > 0, chevron: false) }
                    .buttonStyle(PressScale()).accessibilityIdentifier("library.filter")
                Menu {
                    Picker("الترتيب", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }
                    Toggle("بالعكس", isOn: $reversed)
                } label: {
                    MenuChip(text: sort.rawValue, icon: reversed ? "arrow.up" : "arrow.down", on: sort != .recent || reversed)
                }.accessibilityLabel("الترتيب: \(sort.rawValue)")
                Menu {
                    Picker("الحالة", selection: $quick) { Text("كل الحالات").tag(Quick?.none); ForEach(Quick.allCases) { Text($0.rawValue).tag(Quick?.some($0)) } }
                } label: { MenuChip(text: quick?.rawValue ?? "الحالة", on: quick != nil) }
            }
        }
    }

    private var filterSheet: some View {
        NavigationStack {
            FormList {
                Section {
                    Picker("البلد", selection: $country) { Text("كل البلدان").tag(String?.none); ForEach(countries, id: \.0) { c in Text("\(countryNameAr(c.0)) (\(c.1))").tag(String?.some(c.0)) } }
                    Picker("قوائم جاهزة", selection: $smart) { Text("بدون").tag(Smart?.none); ForEach(Smart.allCases) { Text($0.rawValue).tag(Smart?.some($0)) } }
                }
                savedFilterRows
            }
            .themedScreen()
            .navigationTitle("فلترة المكتبة").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { filtering = false } }
                ToolbarItem(placement: .cancellationAction) { Button("امسح") { clearFilters() }.disabled(activeFilters == 0) }
            }
        }.presentationDetents([.medium, .large])
    }

    func mergeSelected() {
        let ps = selected.compactMap { model.performer($0) }.sorted { richness($0) > richness($1) }
        guard var base = ps.first else { return }
        for o in ps.dropFirst() { guard let m = mergePerformers(base, o) else { model.toast = "تعذّر الدمج (بوابة +18)"; return }; base = m }
        if model.save(base) { SiteStore.shared.moveWho(ps.dropFirst().map(\.id), to: base.id); for o in ps.dropFirst() { model.delete(o.id) }; model.toast = "دُمجت \(ps.count) سجلات في \(base.name)"; selected = []; selecting = false }
    }

    var bulkBar: some View {
        HStack(spacing: 14) {
            Text("\(selected.count)").font(Theme.font(TextSize.body, .semibold))
            Button("مفضلة") { model.save(selected.compactMap { model.performer($0) }.map { $0.with(["fav": true]) }); Haptic.success() }
            Menu("إلى قائمة") { ForEach(model.lists.indices, id: \.self) { i in
                let id = model.lists[i]["id"]?.string ?? ""
                Button(model.lists[i]["name"]?.text ?? id) {
                    model.save(selected.compactMap { model.performer($0) }.map { p in p.with(["lists": .array(Array(Set(p.lists + [id])).map { .string($0) })]) })
                }
            } }
            Menu("تقييم") { ForEach([5.0, 4.5, 4, 3.5, 3, 2], id: \.self) { v in Button(String(format: "%.1f ★", v)) { model.applyRatingBatch(Array(selected), rating: v); Haptic.success() } } }
            Menu("المزيد") {
                Button("تحديث من المصدرين") { let ids = Array(selected); Task { var n = 0; for id in ids { if let p = model.performer(id) { model.busy = "تحديث \(p.name)…"; if await model.refreshFromSources(p).hasPrefix("تم") { n += 1 } } }; model.toast = "حُدّثت \(n) من \(ids.count)" } }
                if selected.count >= 2 { Button("دمجهن في سجل واحد") { mergeSelected() } }
                Button("إزالة من المفضلة") { model.save(selected.compactMap { model.performer($0) }.map { $0.with(["fav": false]) }) }
            }
            Spacer()
            Button("حذف", role: .destructive) { confirmDelete = true }
        }
        .font(Theme.font(14)).padding(14).background(.ultraThinMaterial)
    }
}

/// لون حالة المسيرة (نشطة أخضر، رجعت ذهبي، هادئة رمادي، متوقفة وردي).
enum StatusDot {
    static func color(_ s: CareerStatus) -> Color? {
        switch s { case .active: return Theme.ok; case .returned: return Theme.gold; case .quiet: return Theme.muted; case .stopped: return Theme.rose; case .unknown: return nil }
    }
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

/// صف ممثلة في القوائم: نفس معلومات `PerformerTile` ونفس الشكل.
struct PerformerRow: View {
    let p: Performer
    var rotate = false
    var status: CareerStatus? = nil
    var unseen = 0
    private var line: String {
        [p.age.map { "\($0) سنة" } ?? "", p.country.isEmpty ? "" : countryNameAr(p.country), "\(p.works.count) عمل", unseen > 0 ? "\(unseen) ما شفتها" : ""].facts()
    }
    var body: some View {
        HStack(spacing: Space.m) {
            Group { if p.cover.isEmpty { PhotoView(ref: "") } else { LivePortrait(p: p, enabled: rotate) } }
                .frame(width: 60, height: 80).clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(p.name).font(Theme.font(16, .semibold)).foregroundStyle(Theme.text)
                HStack(spacing: 5) {
                    if let status, let c = StatusDot.color(status) { Circle().fill(c).frame(width: 7, height: 7) }
                    Text(line).lineLimit(2)
                }.font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: Space.s)
            VStack(alignment: .trailing, spacing: Space.xs) {
                if p.fav { Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(Theme.rose) }
                if p.rating > 0 { Stars(value: p.rating, size: 10) }
            }
        }
        .contentShape(Rectangle())
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .performerMenu(p)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([p.name, line, status?.label ?? "", p.rating > 0 ? "التقييم \(p.rating.formatted()) من 5" : "", p.fav ? "مفضلة" : ""].facts())
    }
}

/// إضافة: من المصادر (موصى به) أو يدويًا.
struct AddChooser: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pasted: String?
    @State private var resolving = false
    var body: some View {
        FormList {
            Section {
                PasteButton(payloadType: String.self) { s in Task { await resolve(s.first ?? "") } }
                    .tint(Theme.gold)
                Text("انسخ اسمها أو رابط ملفها (StashDB أو ThePornDB) من أي مكان، ثم الصق هنا").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                if resolving { ProgressView() }
            }
            NavigationLink { SourceSearchView(initial: "", linkTo: nil).themedScreen() } label: { Label("من المصادر (StashDB + ThePornDB)", systemImage: "magnifyingglass") }
            NavigationLink { EditPerformerView(existing: nil).themedScreen() } label: { Label("إدخال يدوي", systemImage: "square.and.pencil") }
        }
        .navigationTitle("إضافة ممثلة").toolbar { Button("إغلاق") { dismiss() } }
        .navigationDestination(item: $pasted) { q in SourceSearchView(initial: q, linkTo: nil) }
    }
    /// رابط StashDB ⇒ اسمها من المصدر؛ رابط ThePornDB ⇒ الاسم من الرابط؛ غير ذلك ⇒ نص البحث نفسه.
    @MainActor func resolve(_ raw: String) async {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        resolving = true; defer { resolving = false }
        if let u = URL(string: t), let h = u.host?.lowercased() {
            let parts = u.pathComponents.filter { $0 != "/" }
            if h.hasSuffix("stashdb.org"), parts.count >= 2, parts[0] == "performers", let d = try? await StashDB.performer(parts[1]), let n = d["name"]?.text { pasted = n; return }
            if h.hasSuffix("theporndb.net"), parts.count >= 2, parts[0] == "performers" { pasted = parts[1].replacingOccurrences(of: "-", with: " "); return }
        }
        pasted = String(t.prefix(80))
    }
}

/// إدارة القوائم: إنشاء، إعادة تسمية، حذف (الأعضاء يبقون).
struct ListsManager: View {
    var pushed = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    var body: some View {
        ThemedList {
            PageSection("قائمة جديدة") {
                HStack { TextField("اسم القائمة", text: $newName).fieldFace(); Button("إضافة") {
                    let n = newName.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
                    model.setLists(model.lists + [["id": .string("L" + UUID().uuidString.prefix(8)), "name": .string(n)]]); newName = ""
                }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            PageSection("قوائمي") {
                if model.lists.isEmpty { EmptyNote(icon: "folder", title: "ما عندك قوائم للحين", message: "سمّ قائمة فوق، وأضف لها من ملف أي ممثلة.") }
                ForEach(model.lists, id: \.self) { l in
                    let id = l["id"]?.string ?? ""
                    let members = model.performers.filter { $0.lists.contains(id) }
                    NavigationLink { MemberList(title: l["name"]?.text ?? id, members: members) } label: { HStack { Text(l["name"]?.text ?? id); Spacer(); Text("\(members.count)").foregroundStyle(Theme.muted) } }
                }
                .onDelete { idx in model.setLists(model.lists.enumerated().filter { !idx.contains($0.offset) }.map(\.element)) }
            }
            if pushed { PageSection("قوائم الأعمال") { NavigationLink(value: Route.section("worklists")) { SectionRowFace(title: "قوائم الأعمال", icon: "list.and.film", note: "في «محفوظاتي»") } } }
        }
        .pageTitle("القوائم").toolbar { if !pushed { Button("تم") { dismiss() } } }
    }
}
