import SwiftUI
import FavCore

/// الأعمال: موحّدة عبر الممثلات، بتبويبات: لك / الأحدث / للمشاهدة / القادمة / شاهدتها / الأعلى تقييمًا / يومياتي / حسب الممثلة / الاستوديوهات.
struct WorksView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.forYou
    @State private var importingWorks = false
    @State private var limit = 600
    @AppStorage("works_order") private var sortMode = 0
    @State private var query = ""
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var evening = false

    enum Tab: String, CaseIterable, Identifiable {
        case favorites = "المفضّلة", unseen = "ما شفتها", toRate = "بانتظار تقييمي", forYou = "لك", fresh = "الجديد", missed = "فاتتك", latest = "الأحدث", queue = "للمشاهدة", upcoming = "القادمة", seen = "شاهدتها", top = "الأعلى تقييمًا", series = "السلاسل", movies = "الأفلام", diary = "يومياتي", byPerformer = "حسب الممثلة", studios = "الاستوديوهات"
        var id: String { rawValue }
    }

    func matches(_ g: FavCore.WorkGroup, _ q: String) -> Bool {
        if q.isEmpty { return true }
        if norm(g.t).contains(q) || norm(g.s).contains(q) || g.date.hasPrefix(q) { return true }
        return g.who.contains(where: { norm($0.name).contains(q) || norm($0.aliases).contains(q) }) || g.tg.contains(where: { norm($0).contains(q) })
    }

    func items(_ all: [FavCore.WorkGroup]) -> [FavCore.WorkGroup] {
        let q = norm(query)
        var l = all.filter { g in
            if !matches(g, q) { return false }
            switch tab {
            case .favorites: return g.fav
            case .unseen: return !g.seen && !g.isUpcoming()
            case .toRate: return g.seen && g.r == 0
            case .latest: return !g.isUpcoming()
            case .queue: return g.q && !g.seen
            case .upcoming: return g.isUpcoming()
            case .seen, .diary: return g.seen
            case .top: return g.r > 0
            default: return true
            }
        }
        if sortMode == 1 { return l.sorted { $0.r == $1.r ? $0.date > $1.date : $0.r > $1.r } }
        if sortMode == 2 { return l.sorted { ($0.du > 0 ? $0.du : Int.max) < ($1.du > 0 ? $1.du : Int.max) } }
        if sortMode == 3 { return l.sorted { $0.du > $1.du } }
        switch tab {
        case .upcoming: l.sort { $0.date < $1.date }
        case .seen, .diary, .toRate: l.sort { $0.wd > $1.wd }
        case .top: l.sort { $0.r == $1.r ? $0.date > $1.date : $0.r > $1.r }
        default: l.sort { $0.date > $1.date }
        }
        return l
    }

    var body: some View {
        let all = model.works
        VStack(spacing: 0) {
            ChipRow {
                // 4 تبويبات أساسية ظاهرة، والباقي في «المزيد» بدل 13 شريحة أغلبها مخفي على الجنب
                ForEach(Self.primary) { t in Chip(text: t.rawValue, on: tab == t) { tab = t } }
                Menu {
                    ForEach(Tab.allCases.filter { !Self.primary.contains($0) }) { t in
                        Button { Haptic.select(); tab = t } label: { if tab == t { Label(t.rawValue, systemImage: "checkmark") } else { Text(t.rawValue) } }
                    }
                } label: {
                    let secondary = !Self.primary.contains(tab)
                    HStack(spacing: 4) { Text(secondary ? tab.rawValue : "المزيد"); Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)) }
                        .font(Theme.font(13, secondary ? .semibold : .regular))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(secondary ? Theme.gold.opacity(0.18) : Theme.surface, in: Capsule())
                        .overlay(Capsule().stroke(secondary ? Theme.gold : Theme.line))
                        .foregroundStyle(.primary)
                }
            }
            header(all)
            content(all)
        }
        .background(Theme.bg)
        .navigationTitle("الأعمال")
        .onChange(of: tab) { _, _ in limit = 600 }
        .onChange(of: query) { _, _ in limit = 600 }
        .searchable(text: $query, prompt: "عنوان، استوديو، ممثلة، وسم…")
        .refreshable { model.toast = await model.refreshAllWorks(link: true) }
        .toolbar {
            Button { Task { model.toast = await model.refreshAllWorks(link: true) } } label: {
                model.worksUpdating ? AnyView(ProgressView()) : AnyView(Image(systemName: "arrow.triangle.2.circlepath"))
            }.disabled(model.worksUpdating)
            Button { evening = true } label: { Image(systemName: "moon.stars.fill") }
            Button(selecting ? "تم" : "تحديد") { selecting.toggle(); selected = [] }
        }
        .sheet(isPresented: $evening) { NavigationStack { EveningView() } }
        .safeAreaInset(edge: .bottom) { if selecting && !selected.isEmpty { bulkBar } }
        .sheet(isPresented: $importingWorks) { NavigationStack { ImportView().themedScreen() } }
        .overlay { if all.isEmpty { EmptyStateView(icon: "film", title: "لا أعمال بعد", message: "تظهر هنا أعمال ممثلاتك بعد الاستيراد أو التحديث من المصدرين.", actionTitle: model.performers.isEmpty ? "استورد نسخة احتياطية" : nil) { importingWorks = true } } }
    }

    static let primary: [Tab] = [.forYou, .unseen, .latest, .queue, .favorites]

    /// أرقام تفتح قائمتها، والأصفار ما تنعرض.
    func header(_ all: [FavCore.WorkGroup]) -> some View {
        let seen = all.filter { $0.seen && !$0.isUpcoming() }.count, released = all.filter { !$0.isUpcoming() }.count
        let pct = released == 0 ? "—" : "\(safeInt((Double(seen) / Double(released) * 100).rounded()))٪"
        let queued = all.filter { $0.q && !$0.seen }.count, upcoming = all.filter { $0.isUpcoming() }.count
        func tile(_ v: String, _ l: String, _ t: Tab) -> some View {
            Button { Haptic.select(); tab = t } label: { StatTile(value: v, label: l) }.buttonStyle(PressScale())
        }
        return HStack(spacing: 8) {
            tile("\(all.count)", "عمل", .latest)
            if seen > 0 { tile(pct, "شاهدت", .seen) }
            if queued > 0 { tile("\(queued)", "للمشاهدة", .queue) }
            if upcoming > 0 { tile("\(upcoming)", "قادم", .upcoming) }
        }.padding(.horizontal, 16).padding(.vertical, 6)
    }

    @ViewBuilder func content(_ all: [FavCore.WorkGroup]) -> some View {
        switch query.isEmpty ? tab : .latest {
        case .forYou: ForYouList()
        case .fresh: FreshView(embedded: true)
        case .missed: MissedWorksView(embedded: true)
        case .series: SeriesListView(embedded: true)
        case .movies: MoviesView(embedded: true)
        case .byPerformer: ByPerformerList()
        case .studios: StudiosList()
        case .diary: DiaryList(works: items(all))
        default:
            List {
                let l = items(all)
                if l.isEmpty && !all.isEmpty {
                    Text(query.isEmpty ? "ما فيه أعمال بهالقسم الحين" : "ما لقينا شي، جرّب اسم ثاني أو غيّر القسم").foregroundStyle(Theme.muted)
                } else {
                    HStack {
                        Text("\(l.count) عمل").font(Theme.font(13, .semibold)).foregroundStyle(Theme.gold)
                        Spacer()
                        Picker("الترتيب", selection: $sortMode) {
                            Text("ترتيب القسم").tag(0)
                            Text("الأعلى تقييم").tag(1)
                            Text("الأقصر أول").tag(2)
                            Text("الأطول أول").tag(3)
                        }.pickerStyle(.menu)
                    }
                }
                ForEach(l.prefix(limit)) { g in row(g) }
                if l.count > limit {
                    Button { limit += 600 } label: {
                        Label("اعرض أكثر (\(l.count - limit) باقي)", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                    }.listRowBackground(Color.clear)
                }
            }.scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder func row(_ g: FavCore.WorkGroup) -> some View {
        if selecting {
            Button { if selected.contains(g.key) { selected.remove(g.key) } else { selected.insert(g.key) } } label: {
                HStack { Image(systemName: selected.contains(g.key) ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.gold); WorkRow(g: g) }
            }.buttonStyle(.plain).listRowBackground(Theme.surface)
        } else {
            NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.listRowBackground(Theme.surface).workSwipes(g, model)
        }
    }

    var bulkBar: some View {
        HStack(spacing: 14) {
            Text("\(selected.count)").font(Theme.font(15, .bold))
            Button("شاهدتها") { bulk { $0["w"] = 1; $0["wd"] = .string(todayStr()); $0["q"] = nil } }
            Button("للمشاهدة") { bulk { $0["q"] = 1 } }
            Menu("تقييم") { ForEach(1...5, id: \.self) { r in Button("\(r) ★") { bulk { $0["r"] = .int(Int64(r)) } } } }
            Spacer()
            Button("إلغاء المشاهدة") { bulk { $0["w"] = nil; $0["wd"] = nil } }
        }.font(Theme.font(14)).padding(14).background(.ultraThinMaterial)
    }

    /// تعديل جماعي: كل نسخ العمل عند كل ممثلاته، بحفظ واحد.
    func bulk(_ fn: @escaping (inout JSONObject) -> Void) {
        var lib = Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = Set<String>()
        for g in model.works where selected.contains(g.key) {
            for p in applyToGroup(g, in: lib, fn) { lib[p.id] = p; changed.insert(p.id) }
        }
        model.save(changed.compactMap { lib[$0] }); selected = []; selecting = false
    }
}

/// «لك»: أعمال لم تشاهدها مرتبة بذوقك مع أسبابها، وتقييمك المتوقع.
struct ForYouList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let t = buildWorkTaste(model.works)
        let picks = recommendWorks(model.works, t, limit: 80)
        List {
            if !t.sufficient { Text("قيّم أو شاهد 5 أعمال على الأقل ليبدأ «لك» بالتعلم.").foregroundStyle(Theme.muted) }
            if !t.top("st:").isEmpty {
                Section("ذوقك في الأعمال") {
                    Text("استوديوهات: " + t.top("st:").map(\.label).joined(separator: "، ")).font(Theme.font(13))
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
                Text(x.why.joined(separator: " · ")).font(Theme.font(11.5)).foregroundStyle(Theme.gold)
                if let pr = predictWork(x.g, t) { Text("تقييمك المتوقع \(String(format: "%.1f", pr.rating)) ★").font(Theme.font(11)).foregroundStyle(Theme.muted) }
            }
        }.listRowBackground(Theme.surface)
    }
}

struct ByPerformerList: View {
    @Environment(AppModel.self) private var model
    struct RowData: Identifiable { let p: Performer; let seen: Int; let total: Int; var id: String { p.id } }
    var rows: [RowData] {
        model.performers.compactMap { p in
            let ws = model.works.filter { g in !g.isUpcoming() && g.who.contains { $0.id == p.id } }
            return ws.isEmpty ? nil : RowData(p: p, seen: ws.filter(\.seen).count, total: ws.count)
        }.sorted { $0.total > $1.total }
    }
    var body: some View {
        List(rows) { r in
            NavigationLink(value: Route.performer(r.p.id)) {
                HStack {
                    Avatar(p: r.p, size: 40)
                    VStack(alignment: .leading) { Text(r.p.name).font(Theme.font(14, .semibold)); ProgressView(value: Double(r.seen) / Double(r.total)).tint(Theme.gold) }
                    Text("\(r.seen)/\(r.total)").font(Theme.font(12))
                }
            }.listRowBackground(Theme.surface)
        }.scrollContentBackground(.hidden)
    }
}

struct StudiosList: View {
    @Environment(AppModel.self) private var model
    struct RowData: Identifiable { let name: String; let n: Int; let seen: Int; let avg: Double; var id: String { name } }
    var rows: [RowData] {
        var by: [String: [FavCore.WorkGroup]] = [:]
        for g in model.works where !g.s.isEmpty { by[g.s, default: []].append(g) }
        return by.map { k, l in
            let r = l.filter { $0.r > 0 }
            return RowData(name: k, n: l.count, seen: l.filter(\.seen).count, avg: r.isEmpty ? 0 : Double(r.reduce(0) { $0 + $1.r }) / Double(r.count))
        }.sorted { $0.n > $1.n }
    }
    var body: some View {
        List(rows) { r in
            NavigationLink(value: Route.studio(r.name)) {
                HStack {
                    VStack(alignment: .leading) { Text(r.name).font(Theme.font(14, .semibold)); Text("\(r.n) عمل · شاهدت \(r.seen)").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                    Spacer()
                    if r.avg > 0 { Text(String(format: "%.1f ★", r.avg)).font(Theme.font(12)) }
                }
            }.listRowBackground(Theme.surface)
        }.scrollContentBackground(.hidden)
    }
}

struct DiaryList: View {
    let works: [FavCore.WorkGroup]
    var body: some View {
        let months = Dictionary(grouping: works.filter { $0.wd.count >= 7 }) { String($0.wd.prefix(7)) }
        List {
            ForEach(months.keys.sorted(by: >), id: \.self) { m in
                Section("\(m) · \(months[m]!.count)") { ForEach(months[m]!) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.listRowBackground(Theme.surface) } }
            }
        }.scrollContentBackground(.hidden)
    }
}

/// أعمال مصفّاة (استوديو / وسم).
struct FilteredWorksView: View {
    @Environment(AppModel.self) private var model
    let title: String; let filter: (FavCore.WorkGroup) -> Bool
    var body: some View {
        let l = model.works.filter(filter).sorted { $0.date > $1.date }
        List { Section("\(l.count) عمل · شاهدت \(l.filter(\.seen).count)") { ForEach(l) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.listRowBackground(Theme.surface).workSwipes(g, model) } } }
            .scrollContentBackground(.hidden).background(Theme.bg).navigationTitle(title)
    }
}

/// ورقة العمل: المشاهدة وتاريخها، للمشاهدة، قادم، التقييم ومعاييره، أنصح به، مفضل، ملاحظة، قوائم الأعمال، الممثلات، والإعلان.
struct WorkSheetView: View {
    @Environment(AppModel.self) private var model
    let key: String
    @State private var note = ""
    @State private var playing = false

    var g: FavCore.WorkGroup? { model.works.first { $0.key == key } }

    var body: some View {
        if let g {
            List {
                infoSection(g)
                stateSection(g)
                ratingSection(g)
                Section("ملاحظة") {
                    TextField("ملاحظتك", text: $note, axis: .vertical)
                    Button("حفظ الملاحظة") { apply { $0["n"] = .string(note) } }
                }
                if !model.wlists.isEmpty { listsSection(g) }
                Section("الممثلات") { ForEach(g.who) { p in NavigationLink(value: Route.performer(p.id)) { HStack { Avatar(p: p, size: 36); Text(p.name); Spacer(); if let a = ageAtWork(birth: p.birth, workDate: g.d) { Text("كان عمرها \(a)").font(Theme.font(12)).foregroundStyle(Theme.muted) } } } } }
                if let ft = model.derived.today.firstTime[g.key], !ft.isEmpty {
                    Section("جديد عليها") { ForEach(ft.indices, id: \.self) { i in Label("أول مرة لـ\(ft[i].performer) في #\(ft[i].tag)", systemImage: "sparkle").font(Theme.font(13)) } }
                }
                if let sid = model.derived.today.seriesOf[g.key], let ser = model.derived.today.series.first(where: { $0.id == sid }) {
                    Section("السلسلة: \(ser.title)") {
                        ForEach(ser.parts, id: \.n) { p in
                            if p.g.key == g.key { HStack { Text("\(p.n)").bold().foregroundStyle(Theme.gold); Text("هذا العمل").foregroundStyle(Theme.muted) } }
                            else { NavigationLink(value: Route.work(p.g.key)) { HStack { Text("\(p.n)").bold().foregroundStyle(Theme.gold); Text(p.g.t).lineLimit(1); Spacer(); if p.g.seen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok) } } } }
                        }
                        if !ser.missing.isEmpty { Text("ناقص: " + ser.missing.map(String.init).joined(separator: "، ")).font(Theme.font(12)).foregroundStyle(Theme.gold) }
                    }
                }
                let rel = relatedWorks(g)
                if !rel.isEmpty {
                    Section("أعمال قريبة منه") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 10) { ForEach(rel, id: \.key) { r in NavigationLink(value: Route.work(r.key)) { WorkCard(g: r) }.buttonStyle(.plain) } }
                        }.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                }
                if !g.s.isEmpty || !g.tg.isEmpty {
                    Section("استكشف") {
                        if !g.s.isEmpty { NavigationLink(value: Route.studio(g.s)) { Label("صفحة \(g.s)", systemImage: "building.2") } }
                        ForEach(g.tg.prefix(6), id: \.self) { t in NavigationLink(value: Route.tag(t)) { Text("#\(t)") } }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Theme.bg)
            .navigationTitle("العمل").navigationBarTitleDisplayMode(.inline)
            .onAppear { note = g.n }
            .fullScreenCover(isPresented: $playing) { FullVideoView(url: g.tr, title: g.t) }
        } else { EmptyStateView(icon: "film", title: "العمل غير موجود", message: "") }
    }

    /// أعمال قريبة: نفس الممثلات أولًا، ثم نفس الاستوديو والوسوم المشتركة.
    func relatedWorks(_ g: FavCore.WorkGroup) -> [FavCore.WorkGroup] {
        let ids = Set(g.who.map(\.id)), tags = Set(g.tg.map(norm)), st = norm(g.s)
        return model.works.filter { $0.key != g.key && !$0.isUpcoming() }.map { o -> (FavCore.WorkGroup, Double) in
            let shareP = Double(o.who.filter { ids.contains($0.id) }.count) * 3
            let shareT = Double(o.tg.filter { tags.contains(norm($0)) }.count) * 0.6
            return (o, shareP + shareT + (norm(o.s) == st && !st.isEmpty ? 1.2 : 0) + (o.seen ? -0.5 : 0))
        }.filter { $0.1 >= 2 }.sorted { $0.1 > $1.1 }.prefix(10).map(\.0)
    }

    func infoSection(_ g: FavCore.WorkGroup) -> some View {
        Section {
            Group {
                if !g.tr.isEmpty { InlineTrailer(url: g.tr, poster: g.p) { playing = true } }
                else { PhotoView(ref: g.p, whole: true) }
            }.frame(height: 200).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 14)).listRowInsets(EdgeInsets())
            Text(g.t).font(Theme.font(19, .bold))
            Text([g.s, g.date, g.du > 0 ? "\(g.du) دقيقة" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(Theme.muted)
            if let av = WatchAvail.shared.map[g.key] {
                NavigationLink(value: Route.watchItem(av.item)) { Label("شغّل الحين" + (WatchAvail.shared.label(g.key).map { $0 == "متاح" ? "" : " · \($0)" } ?? ""), systemImage: "play.fill").font(Theme.font(14, .bold)) }.buttonStyle(.borderless).tint(Theme.ok)
            } else {
                NavigationLink(value: Route.watchWork(g.key)) { Label("شاهد عبر إضافاتك", systemImage: "play.tv").font(Theme.font(14, .semibold)) }.buttonStyle(.borderless)
            }
            SitesLinkButton(query: SitesQuery.forWork(g))   // «من المواقع» (App/SitesViews.swift) — الخيار الثاني جنب الإضافات
            if TVSync.shared.canPlayOnTV {   // التلفزيون يدوّر الرابط بنفسه
                TVPlayButton(style: .row, send: { await TVSync.shared.playWorkOnTV(key: g.key) })
            }
            if !g.dr.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "megaphone").foregroundStyle(Theme.muted)
                    ForEach(directorNames(g.dr), id: \.self) { n in NavigationLink(value: Route.director(n)) { Text(n).font(Theme.font(13)) }.buttonStyle(.borderless).fixedSize() }
                }
            }
            if !g.ds.isEmpty { Text(g.ds).font(Theme.font(13)) }
            if !g.tr.isEmpty { Button { playing = true } label: { Label("تشغيل الإعلان", systemImage: "play.circle.fill") } }
            if g.u.hasPrefix("https://"), let u = URL(string: g.u) { Link(destination: u) { Label("صفحته في المصدر", systemImage: "safari") } }
        }
    }

    func stateSection(_ g: FavCore.WorkGroup) -> some View {
        Section("حالتي") {
            Toggle("شاهدته", isOn: bind({ $0.seen }) { on, w in if on { w["w"] = 1; w["wd"] = .string(todayStr()); w["q"] = nil } else { w["w"] = nil; w["wd"] = nil } })
            if g.seen { Text("تاريخ المشاهدة: \(g.wd)").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            Toggle("للمشاهدة", isOn: bind({ $0.q }) { on, w in w["q"] = on ? 1 : nil })
            Toggle("قادم", isOn: bind({ $0.upc }) { on, w in w["upc"] = on ? 1 : nil })
            Toggle("أنصح به", isOn: bind({ $0.rec }) { on, w in w["rec"] = on ? 1 : nil })
            Toggle("مفضل", isOn: bind({ $0.fav }) { on, w in w["fav"] = on ? 1 : nil })
        }
    }

    func ratingSection(_ g: FavCore.WorkGroup) -> some View {
        Section("تقييمي") {
            HStack { Text("التقييم"); Spacer(); StarPicker(value: Double(g.r)) { v in apply { $0["r"] = .int(Int64(v.rounded(.up))) } } }
            if g.r == 0, let pr = predictWork(g, buildWorkTaste(model.works)) {
                Text("المتوقع \(String(format: "%.1f", pr.rating)) ★ — \(pr.reasons.first ?? "")").font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            criterion("perf", "الأداء", g); criterion("photo", "التصوير", g); criterion("story", "القصة", g)
        }
    }
    func criterion(_ k: String, _ l: String, _ g: FavCore.WorkGroup) -> some View {
        HStack { Text(l); Spacer(); StarPicker(value: Double(g.rc[k] ?? 0)) { v in apply { w in var rc = w["rc"]?.object ?? [:]; rc[k] = .int(Int64(v.rounded(.up))); w["rc"] = .object(rc) } } }
    }

    func listsSection(_ g: FavCore.WorkGroup) -> some View {
        Section("قوائم الأعمال") {
            ForEach(model.wlists.indices, id: \.self) { i in
                let id = model.wlists[i]["id"]?.string ?? ""
                Toggle(model.wlists[i]["name"]?.text ?? id, isOn: Binding(get: { g.ls.contains(id) }, set: { on in apply { w in
                    var l = (w["ls"]?.array ?? []).compactMap { $0.string }
                    if on { if !l.contains(id) { l.append(id) } } else { l.removeAll { $0 == id } }
                    w["ls"] = .array(l.map { .string($0) })
                } }))
            }
        }
    }

    func bind(_ get: @escaping (FavCore.WorkGroup) -> Bool, _ set: @escaping (Bool, inout JSONObject) -> Void) -> Binding<Bool> {
        Binding(get: { g.map(get) ?? false }, set: { on in apply { set(on, &$0) } })
    }
    /// يطبّق التعديل على كل نسخ العمل عند كل ممثلاته.
    func apply(_ fn: @escaping (inout JSONObject) -> Void) {
        guard let g else { return }
        model.save(applyToGroup(g, in: Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), fn))
    }
}

/// «سهرة»: مزاج ومدة ⇒ 3 أعمال لم تشاهدها من ممثلات مختلفات، بأسبابها.
struct EveningView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var mood = EveningMood.taste
    @State private var minutes = 0
    @State private var seed: UInt64 = UInt64(Date().timeIntervalSince1970)
    var body: some View {
        let picks = eveningPicks(model.works, buildWorkTaste(model.works), mood: mood, maxMinutes: minutes, seed: seed)
        List {
            Section("المزاج") { Picker("المزاج", selection: $mood) { ForEach(EveningMood.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline).labelsHidden() }
            Section("الوقت") { Picker("", selection: $minutes) { Text("أي مدة").tag(0); Text("20 د").tag(20); Text("40 د").tag(40); Text("ساعة").tag(60) }.pickerStyle(.segmented) }
            Section("أفضل 3 لليلة") {
                if picks.isEmpty { Text("لا أعمال مناسبة — جرّب مزاجًا أو مدة أخرى.").foregroundStyle(Theme.muted) }
                ForEach(picks, id: \.g.key) { x in
                    NavigationLink(value: Route.work(x.g.key)) { VStack(alignment: .leading) { WorkRow(g: x.g); Text(x.why.joined(separator: " · ")).font(Theme.font(11.5)).foregroundStyle(Theme.gold) } }
                }
                Button { seed &+= 1 } label: { Label("غيّرها", systemImage: "shuffle") }
            }
        }
        .navigationTitle("سهرة").routes().toolbar { Button("إغلاق") { dismiss() } }
    }
}
