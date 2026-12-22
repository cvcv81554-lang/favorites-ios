import SwiftUI
import AVKit
import Charts
import FavCore

// المحتوى الجديد: حالة المسيرة، الخط الزمني وأرقامها، أعمال فاتتك، الأفلام الكاملة، المخرجون، إعلان العمل داخل صفحته،
// الجديد في مكتبتك، صفحة الاستوديو، ملف ذوقك. كل الحسابات الثقيلة خارج خيط الواجهة.

private func dateLabel(_ d: String) -> String { d.isEmpty ? "" : String(d.prefix(10)) }
private func pct(_ x: Double) -> String { "\(Int((x * 100).rounded()))٪" }

// MARK: 1) حالة المسيرة

struct CareerStatusView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = "returned"
    @State private var rows: [(Performer, CareerStatus)] = []
    @State private var loading = true
    var body: some View {
        let shown = rows.filter { $0.1.key == tab }
        List {
            Section {
                ChipRow {
                    ForEach([("returned", "رجعوا"), ("active", "نشطات"), ("quiet", "هادئات"), ("stopped", "متوقفات")], id: \.0) { k in
                        Chip(text: "\(k.1) (\(rows.filter { $0.1.key == k.0 }.count))", on: tab == k.0) { tab = k.0 }
                    }
                }.listRowInsets(EdgeInsets())
                Text(explain).font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            if loading { LoadingRows(count: 4).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
            else if shown.isEmpty { Text("لا أحد هنا الآن").foregroundStyle(Theme.muted) }
            ForEach(shown, id: \.0.id) { r in
                NavigationLink(value: Route.performer(r.0.id)) {
                    HStack(spacing: 12) {
                        Avatar(p: r.0, size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.0.name).font(Theme.font(15, .semibold))
                            Text(r.1.label + detail(r.1)).font(Theme.font(12)).foregroundStyle(color(r.1))
                        }
                    }
                }
            }
        }
        .navigationTitle("حالة المسيرة")
        .task {
            let lib = model.performers, feats = model.feats
            rows = await Task.detached(priority: .userInitiated) {
                lib.filter { !$0.isMinor }.map { ($0, careerStatus($0, activeFlag: feats[$0.id]?["active"]?.str, endYear: feats[$0.id]?["career_end_year"]?.num.map { Int($0) })) }
                    .filter { $0.1 != .unknown }
                    .sorted { a, b in
                        if case .returned(_, let x) = a.1, case .returned(_, let y) = b.1 { return x > y }
                        return (a.0.fav ? 1 : 0, a.0.rating) > (b.0.fav ? 1 : 0, b.0.rating)
                    }
            }.value
            loading = false
        }
    }
    var explain: String {
        switch tab {
        case "returned": return "رجعت بعمل جديد بعد سنتين أو أكثر بلا أعمال."
        case "active": return "لها عمل خلال آخر 12 شهرًا (أو عمل قادم)."
        case "quiet": return "آخر عمل قبل سنة إلى سنتين."
        default: return "لا أعمال منذ أكثر من سنتين، أو المصدر يقول إنها اعتزلت."
        }
    }
    func detail(_ s: CareerStatus) -> String {
        switch s {
        case .returned(_, let back): return " · رجعت \(dayString(back).prefix(7))"
        case .quiet(let l): return " · آخر عمل \(dayString(l).prefix(7))"
        default: return ""
        }
    }
    func color(_ s: CareerStatus) -> Color {
        switch s { case .active: return Theme.ok; case .returned: return Theme.gold; case .stopped: return Theme.rose; default: return Theme.muted }
    }
}

// MARK: 2+3) في صفحة الممثلة: حالتها، أرقامها، خطها الزمني، أفلامها

struct PerformerExtraCards: View {
    enum Mode { case overview, career, media }
    @Environment(AppModel.self) private var model
    let p: Performer
    var mode: Mode = .overview
    @State private var picks: [StartPick] = []
    @State private var status: CareerStatus = .unknown
    @State private var nums: PerformerNumbers?
    @State private var events: [TimelineEvent] = []
    @State private var allEvents = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch mode {
            case .overview:
                PerformerPulseCard(p: p)
                if let n = nums, n.total > 0 { numbersCard(n) }
                if !picks.isEmpty { startHereCard }
            case .career:
                ActivityHeatmap(p: p)
                if !events.isEmpty { timelineCard }
            case .media: PerformerMoviesCard(p: p)
            }
        }
        .task(id: p.id + "\(p.works.count)") {
            guard mode != .media else { return }
            let pp = p, flag = model.feats[p.id]?["active"]?.str, endY = model.feats[p.id]?["career_end_year"]?.num.map { Int($0) }, log = (model.store.kv("news_log")?.array ?? []).compactMap { $0.object }
            let ws = model.works, pid = p.id
            let r = await Task.detached(priority: .userInitiated) { (careerStatus(pp, activeFlag: flag, endYear: endY), performerNumbers(pp), performerTimeline(pp, newsLog: log), startHere(pid, ws)) }.value
            status = r.0; nums = r.1; events = r.2; picks = r.3
        }
    }

    var startHereCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ابدأ من هنا").font(Theme.font(17, .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) { ForEach(picks) { s in NavigationLink(value: Route.work(s.g.key)) { WorkCard(g: s.g, caption: s.label) }.buttonStyle(.plain) } }
            }
        }
    }

    func numbersCard(_ n: PerformerNumbers) -> some View {
        Card {
            HStack {
                Text("أرقامها").font(Theme.font(15, .semibold))
                Spacer()
                if status != .unknown {
                    Text(status.label).font(Theme.font(12, .semibold)).padding(.horizontal, 10).padding(.vertical, 4)
                        .background(statusColor.opacity(0.18), in: Capsule()).foregroundStyle(statusColor)
                }
            }
            HStack(spacing: 0) {
                stat("\(n.total)", "عمل"); stat("\(n.seen)", "شاهدت")
                stat(n.perYear >= 1 ? String(format: "%.0f", n.perYear) : String(format: "%.1f", n.perYear), "في السنة")
                stat("\(n.activeYears)", n.activeYears == 1 ? "سنة نشاط" : "سنوات نشاط")
            }
            if n.avgDuration > 0 || n.avgRating > 0 {
                Text([n.avgDuration > 0 ? "متوسط مدة أعمالها \(n.avgDuration) دقيقة" : "", n.avgRating > 0 ? String(format: "متوسط تقييمك %.1f★", n.avgRating) : "", n.upcoming > 0 ? "\(n.upcoming) قادم" : ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            if !n.topTags.isEmpty {
                Text("أكثر ما يتكرر في أعمالها").font(Theme.font(12)).foregroundStyle(Theme.muted)
                FlowLayout { ForEach(n.topTags, id: \.0) { t in NavigationLink(value: Route.tag(t.0)) { Text("#\(t.0) · \(t.1)").font(Theme.font(12)).padding(.horizontal, 9).padding(.vertical, 4).background(Theme.bg, in: Capsule()) }.buttonStyle(.plain) } }
            }
        }
    }
    var statusColor: Color {
        switch status { case .active: return Theme.ok; case .returned: return Theme.gold; case .stopped: return Theme.rose; default: return Theme.muted }
    }
    func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) { Text(v).font(Theme.font(19, .bold)).foregroundStyle(Theme.gold); Text(l).font(Theme.font(11)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity)
    }

    var timelineCard: some View {
        Card {
            Text("خطها الزمني").font(Theme.font(15, .semibold))
            let list = allEvents ? events : Array(events.prefix(7))
            ForEach(list) { e in
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 0) {
                        Image(systemName: icon(e.kind)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.gold)
                            .frame(width: 26, height: 26).background(Theme.gold.opacity(0.14), in: Circle())
                        if e.id != list.last?.id { Rectangle().fill(Theme.line).frame(width: 1.5).frame(minHeight: 14) }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.title).font(Theme.font(13.5, .semibold))
                        if !e.detail.isEmpty { Text(e.detail).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(2) }
                        Text(String(e.date.prefix(e.kind == .peak ? 4 : 10))).font(Theme.font(11)).foregroundStyle(Theme.muted.opacity(0.8))
                    }
                    Spacer(minLength: 0)
                }
            }
            if events.count > 7 { Button(allEvents ? "أقل" : "كل الأحداث (\(events.count))") { withAnimation { allEvents.toggle() } }.font(Theme.font(12.5)) }
        }
    }
    func icon(_ k: TimelineEvent.Kind) -> String {
        switch k {
        case .start: return "flag"; case .first: return "star"; case .studio: return "building.2"; case .milestone: return "number"
        case .peak: return "chart.line.uptrend.xyaxis"; case .look: return "paintbrush"; case .name: return "textformat"
        case .returned: return "arrow.uturn.backward"; case .last: return "clock"; case .upcoming: return "calendar.badge.plus"
        }
    }
}

// MARK: 5) الأفلام الكاملة (ThePornDB) — ذاكرة kv: movies_cache {performerId: [movie]}, movies_at {performerId: t}

enum MovieCache {
    @MainActor static func get(_ m: AppModel, _ pid: String) -> [MovieItem]? {
        (m.store.kv("movies_cache")?[pid]?.array).map { $0.compactMap(MovieItem.init) }
    }
    @MainActor static func all(_ m: AppModel) -> [(MovieItem, [Performer])] {
        let cache = m.store.kv("movies_cache")?.object ?? [:]
        var by: [String: (MovieItem, [Performer])] = [:]
        for (pid, v) in cache {
            guard let p = m.performer(pid), !p.isMinor else { continue }
            for mv in (v.array ?? []).compactMap(MovieItem.init) {
                var e = by[mv.id] ?? (mv, []); if !e.1.contains(where: { $0.id == p.id }) { e.1.append(p) }; by[mv.id] = e
            }
        }
        return by.values.sorted { $0.0.date > $1.0.date }
    }
    /// يجلب أفلامها من ThePornDB ويحفظها. يعيد رسالة خطأ أو nil.
    @MainActor static func fetch(_ m: AppModel, _ p: Performer) async -> String? {
        guard let tid = p.pdbIds.first, !tid.isEmpty else { return "غير مربوطة بـ ThePornDB" }
        do {
            let list = try await TPDB.movies(performerId: tid, name: p.name)
            var cache = m.store.kv("movies_cache")?.object ?? [:]
            cache[p.id] = .array(list.prefix(80).map(\.json))
            try? m.store.setKV("movies_cache", .object(cache))
            var at = m.store.kv("movies_at")?.object ?? [:]; at[p.id] = .double(Date().timeIntervalSince1970)
            try? m.store.setKV("movies_at", .object(at))
            return nil
        } catch { return error.localizedDescription }
    }
}

struct PerformerMoviesCard: View {
    @Environment(AppModel.self) private var model
    let p: Performer
    @State private var movies: [MovieItem]?
    @State private var busy = false
    @State private var err: String?
    var body: some View {
        if !p.pdbIds.isEmpty {
            Card {
                HStack {
                    Text("أفلامها الكاملة").font(Theme.font(15, .semibold)); Spacer()
                    if busy { ProgressView() } else { Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }.font(Theme.font(13)) }
                }
                if let movies {
                    if movies.isEmpty { Text("لا أفلام كاملة لها في ThePornDB — أعمالها مشاهد منفصلة.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) { ForEach(movies.prefix(20)) { mv in NavigationLink { MovieDetailView(movie: mv).themedScreen() } label: { MovieTile(m: mv) }.buttonStyle(.plain) } }
                    }
                } else if !busy {
                    Button { Task { await load() } } label: { Label("اعرض أفلامها من ThePornDB", systemImage: "film.stack") }.font(Theme.font(13))
                }
                if let err { Text(err).font(Theme.font(12)).foregroundStyle(Theme.rose) }
            }
            .onAppear { if movies == nil { movies = MovieCache.get(model, p.id) } }
        }
    }
    func load() async {
        busy = true; err = nil
        err = await MovieCache.fetch(model, p)
        movies = MovieCache.get(model, p.id) ?? (err == nil ? [] : nil)
        busy = false
    }
}

struct MovieTile: View {
    let m: MovieItem
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PhotoView(ref: m.poster).frame(width: 110, height: 160).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(m.title).font(Theme.font(12, .semibold)).lineLimit(2).frame(width: 110, alignment: .leading)
            Text(String(m.date.prefix(4))).font(Theme.font(11)).foregroundStyle(Theme.muted)
        }
    }
}

struct MovieDetailView: View {
    @Environment(AppModel.self) private var model
    let movie: MovieItem
    @State private var playing = false
    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    PhotoView(ref: movie.poster).frame(width: 120, height: 175).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(movie.title).font(Theme.font(18, .bold))
                        Text([movie.studio, dateLabel(movie.date), movie.duration > 0 ? "\(movie.duration) دقيقة" : "", movie.scenes > 0 ? "\(movie.scenes) مشاهد" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Theme.font(12.5)).foregroundStyle(Theme.muted)
                        if !movie.directors.isEmpty { NavigationLink(value: Route.director(movie.directors[0])) { Label("إخراج " + movie.directors.joined(separator: "، "), systemImage: "megaphone").font(Theme.font(12.5)) } }
                    }
                }.listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                if !movie.details.isEmpty { Text(movie.details).font(Theme.font(13)) }
                if !movie.trailer.isEmpty { Button { playing = true } label: { Label("تشغيل الإعلان", systemImage: "play.circle.fill") } }
                if let u = URL(string: movie.url), movie.url.hasPrefix("https://") { Link(destination: u) { Label("صفحته في المصدر", systemImage: "safari") } }
            }
            Section("الممثلات") {
                ForEach(Array(zip(movie.performers.indices, movie.performers)), id: \.0) { i, name in
                    let pid = i < movie.performerIds.count ? movie.performerIds[i] : ""
                    if let p = model.performers.first(where: { $0.pdbIds.contains(pid) || norm($0.name) == norm(name) }) {
                        NavigationLink(value: Route.performer(p.id)) { HStack { Avatar(p: p, size: 34); Text(p.name) } }
                    } else {
                        HStack { Text(name); Spacer(); NavigationLink(value: Route.sources(name)) { Text("إضافة").font(Theme.font(12.5)) }.fixedSize() }
                    }
                }
            }
        }
        .navigationTitle("فيلم").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $playing) { FullVideoView(url: movie.trailer, title: movie.title) }
    }
}

struct MoviesView: View {
    @Environment(AppModel.self) private var model
    var embedded = false
    @State private var items: [(MovieItem, [Performer])] = []
    @State private var busy: String?
    @State private var q = ""
    var body: some View {
        let shown = q.isEmpty ? items : items.filter { norm($0.0.title).contains(norm(q)) || $0.1.contains { norm($0.name).contains(norm(q)) } }
        List {
            Section {
                Button { Task { await refresh() } } label: { Label(busy ?? "حدّث أفلام مفضلاتك من ThePornDB", systemImage: "arrow.clockwise") }.disabled(busy != nil)
                Text("الفيلم الكامل يجمع عدة مشاهد في إصدار واحد. يُجلب لمفضلاتك المربوطة بـ ThePornDB (حتى 25 في المرة).").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }
            if shown.isEmpty && busy == nil { Text(items.isEmpty ? "لا أفلام محفوظة بعد — اضغط تحديث." : "لا نتائج").foregroundStyle(Theme.muted) }
            ForEach(shown, id: \.0.id) { e in
                NavigationLink { MovieDetailView(movie: e.0).themedScreen() } label: {
                    HStack(spacing: 12) {
                        PhotoView(ref: e.0.poster).frame(width: 56, height: 80).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.0.title).font(Theme.font(14.5, .semibold)).lineLimit(2)
                            Text([e.1.map(\.name).prefix(3).joined(separator: "، "), e.0.studio, String(e.0.date.prefix(4))].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(2)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(embedded ? "الأعمال" : "الأفلام الكاملة")
        .modifier(OptionalSearch(on: !embedded, text: $q, prompt: "فيلم أو ممثلة"))
        .onAppear { items = MovieCache.all(model) }
    }
    func refresh() async {
        let at = model.store.kv("movies_at")?.object ?? [:]
        let now = Date().timeIntervalSince1970
        let todo = model.performers.filter { !$0.isMinor && ($0.fav || $0.rating >= 4) && !$0.pdbIds.isEmpty && now - (at[$0.id]?.number ?? 0) > 3 * 86400 }
            .sorted { ($0.fav ? 1 : 0, $0.rating) > ($1.fav ? 1 : 0, $1.rating) }.prefix(25)
        var errs = 0
        for (i, p) in todo.enumerated() {
            busy = "جلب \(p.name) (\(i + 1)/\(todo.count))…"
            if let e = await MovieCache.fetch(model, p) { errs += 1; if e.contains("مفتاح") || e.contains("كثيرة") { busy = e; break } }
        }
        items = MovieCache.all(model)
        busy = nil
        if todo.isEmpty { busy = nil }
        _ = errs
    }
}

// MARK: 4) أعمال فاتتك

struct MissedWorksView: View {
    @Environment(AppModel.self) private var model
    var embedded = false
    @State private var items: [MissedWork]?
    var body: some View {
        List {
            Section { Text("أعمال صدرت لمفضلاتك ومن تقيّمها عاليًا، ما شاهدتها ولا حطيتها في «للمشاهدة» أو قائمة — الأهم لك أولًا.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            if let items {
                if items.isEmpty { Text("ما فاتك شي — كل أعمال مفضلاتك شفتها").foregroundStyle(Theme.muted) }
                ForEach(items) { m in
                    NavigationLink(value: Route.work(m.g.key)) {
                        VStack(alignment: .leading, spacing: 4) {
                            WorkRow(g: m.g)
                            if !m.why.isEmpty { Text(m.why.joined(separator: " · ")).font(Theme.font(11.5)).foregroundStyle(Theme.gold).lineLimit(2) }
                        }
                    }
                    .swipeActions {
                        Button { setQueue(m.g) } label: { Label("للمشاهدة", systemImage: "text.badge.plus") }.tint(Theme.gold)
                    }
                }
            } else { LoadingRows(count: 5).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(embedded ? "الأعمال" : "أعمال فاتتك")
        .task(id: model.tasteRevision) {
            let ws = model.works
            items = await Task.detached(priority: .userInitiated) { missedWorks(ws) }.value
        }
    }
    func setQueue(_ g: FavCore.WorkGroup) {
        model.save(applyToGroup(g, in: Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) { $0["q"] = 1 })
        items?.removeAll { $0.g.key == g.key }
    }
}

// MARK: 6) المخرجون

struct DirectorsView: View {
    @Environment(AppModel.self) private var model
    @State private var stats: [DirectorStat]?
    @State private var sort = 0
    var body: some View {
        List {
            Section {
                Picker("ترتيب", selection: $sort) { Text("تحب شغلهم").tag(0); Text("الأكثر أعمالًا").tag(1) }.pickerStyle(.segmented)
                Text("من أعمال مكتبتك التي يذكر مصدرها المخرج (StashDB / ThePornDB). الأعمال القديمة تكتمل تدريجيًا مع تحديث أعمال الممثلات.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }
            if let stats {
                if stats.isEmpty { Text("لا مخرجين بعد — حدّث أعمال مفضلاتك من صفحاتهن.").foregroundStyle(Theme.muted) }
                let l = sort == 0 ? stats.sorted { $0.affinity > $1.affinity } : stats
                ForEach(l.prefix(150)) { d in
                    NavigationLink(value: Route.director(d.name)) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text(d.name).font(Theme.font(15, .semibold)); Spacer(); Text("\(d.works.count) عمل").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                            Text([d.rated > 0 ? String(format: "تقييمك %.1f★", d.avgRating) : "", d.seen > 0 ? "شاهدت \(d.seen)" : "", d.favShare > 0 ? "مفضلاتك في \(pct(d.favShare))" : ""]
                                .filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(12)).foregroundStyle(Theme.gold)
                            if !d.performers.isEmpty { Text(d.performers.prefix(3).joined(separator: "، ")).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(1) }
                        }
                    }
                }
            } else { LoadingRows(count: 5).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .navigationTitle("المخرجون")
        .task(id: model.tasteRevision) { let ws = model.works; stats = await Task.detached { directorStats(ws) }.value }
    }
}

struct DirectorView: View {
    @Environment(AppModel.self) private var model
    let name: String
    var body: some View {
        let all = model.works, key = norm(name)
        Computed(key: model.tasteRevision) { all.filter { g in !g.dr.isEmpty && directorNames(g.dr).contains { norm($0) == key } }.sorted { $0.date > $1.date } } content: { list($0) }
            .navigationTitle(name)
    }
    func list(_ ws: [FavCore.WorkGroup]) -> some View {
        var pc: [String: (Performer, Int)] = [:]
        for g in ws { for p in g.who { pc[p.id] = (p, (pc[p.id]?.1 ?? 0) + 1) } }
        let top = pc.values.sorted { $0.1 > $1.1 }.prefix(12).map(\.0)
        return List {
            if !top.isEmpty {
                Section("أكثر من عملت معه في مكتبتك") {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { ForEach(top) { p in NavigationLink(value: Route.performer(p.id)) { MiniPerformer(p: p) }.buttonStyle(.plain) } } }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
            }
            Section("\(ws.count) عمل · شاهدت \(ws.filter(\.seen).count)") { ForEach(ws) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } } }
        }
    }
}

// MARK: 7) إعلان العمل داخل صفحته (صامت ويتكرر، والضغط يفتحه كاملًا)

struct InlineTrailer: View {
    @Environment(AppModel.self) private var model
    let url: String
    let poster: String
    var onTap: () -> Void
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var ready = false
    var body: some View {
        ZStack {
            PhotoView(ref: poster, whole: true).opacity(ready ? 0 : 1)
            if let player { PlayerLayerView(player: player, fill: true).opacity(ready ? 1 : 0) }
            VStack { Spacer(); HStack { Label("إعلان", systemImage: "play.fill").font(Theme.font(11.5, .semibold)).padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.55), in: Capsule()); Spacer() }.padding(8) }
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .onAppear { start() }
        .onDisappear { player?.pause(); player = nil; looper = nil; ready = false }
    }
    func start() {
        guard player == nil, avPlayable(url), let u = URL(string: url), !UIAccessibility.isReduceMotionEnabled, UIAccessibility.isVideoAutoplayEnabled, !DataSaver.active(model) else { return }
        let item = AVPlayerItem(asset: mediaAsset(u))
        let q = AVQueuePlayer(); q.isMuted = true
        looper = AVPlayerLooper(player: q, templateItem: item)
        player = q; q.play()
        Task { for _ in 0..<40 { try? await Task.sleep(nanoseconds: 250_000_000); if q.timeControlStatus == .playing { ready = true; return } } }
    }
}

// MARK: 8) الجديد في مكتبتك

struct FreshView: View {
    @Environment(AppModel.self) private var model
    var embedded = false
    @State private var days = 14
    @State private var items: [FreshWork]?
    var body: some View {
        List {
            Section {
                Picker("المدة", selection: $days) { Text("أسبوع").tag(7); Text("أسبوعين").tag(14); Text("شهر").tag(30) }.pickerStyle(.segmented)
                Text("ما صدر لممثلات مكتبتك مؤخرًا، مرتبًا بما يهمك: كم من مفضلاتك فيه، تقييماتهن، والاستوديوهات التي تتابعها. المصادر لا تنشر أرقام مشاهدات، فالترتيب من مكتبتك أنت.")
                    .font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }
            if let items {
                if items.isEmpty { Text("لا إصدارات في هذه المدة").foregroundStyle(Theme.muted) }
                ForEach(items) { f in
                    NavigationLink(value: Route.work(f.g.key)) {
                        VStack(alignment: .leading, spacing: 3) { WorkRow(g: f.g); if !f.why.isEmpty { Text(f.why).font(Theme.font(11.5)).foregroundStyle(Theme.gold) } }
                    }
                }
            } else { LoadingRows(count: 5).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(embedded ? "الأعمال" : "الجديد في مكتبتك")
        .task(id: "\(days)|\(model.tasteRevision)") {
            let ws = model.works, d = days
            let fol = Set((model.store.kv("my_studios")?.array ?? []).compactMap { $0.string.map(norm) })
            items = await Task.detached { freshInLibrary(ws, followedStudios: fol, days: d) }.value
        }
    }
}

// MARK: 9) صفحة الاستوديو

struct StudioPageView: View {
    @Environment(AppModel.self) private var model
    let name: String
    @State private var st: StudioStats?
    @State private var latest: [JSONObject]?
    @State private var loadingLatest = false
    @State private var err: String?
    @State private var followed = false
    @State private var allWorks = false
    @State private var net: (parent: String?, sisters: [String], children: [String])?
    @State private var netBusy = false
    /// عدد أعمالك لكل استوديو، وممثلات مكتبتك بالاسم (كانت تمر على المكتبة كلها لكل صف).
    @State private var studioCounts: [String: Int] = [:]
    @State private var libByName: [String: Performer] = [:]
    var body: some View {
        List {
            if let st {
                Section {
                    HStack(spacing: 0) {
                        cell("\(st.works.count)", "عمل في مكتبتك"); cell("\(st.seen)", "شاهدت")
                        cell(st.avgRating > 0 ? String(format: "%.1f★", st.avgRating) : "—", "تقييمك")
                        cell(st.firstYear.map { f in st.lastYear.map { $0 == f ? "\(f)" : "\(f)–\(String($0).suffix(2))" } ?? "\(f)" } ?? "—", "السنوات")
                    }
                    Toggle(isOn: Binding(get: { followed }, set: { setFollow($0) })) { Label("تابع إصداراته الجديدة", systemImage: "bell") }
                }
                if !st.topPerformers.isEmpty {
                    Section("أكثر ممثلاتك معه") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) { ForEach(st.topPerformers, id: \.0.id) { e in NavigationLink(value: Route.performer(e.0.id)) { MiniPerformer(p: e.0, caption: "\(e.1) عمل") }.buttonStyle(.plain) } }
                        }.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                }
                if !st.topTags.isEmpty || !st.directors.isEmpty {
                    Section("طابعه") {
                        if !st.topTags.isEmpty { FlowLayout { ForEach(st.topTags, id: \.0) { t in NavigationLink(value: Route.tag(t.0)) { Text("#\(t.0)").font(Theme.font(12)).padding(.horizontal, 9).padding(.vertical, 4).background(Theme.bg, in: Capsule()) }.buttonStyle(.plain) } } }
                        ForEach(st.directors, id: \.0) { d in NavigationLink(value: Route.director(d.0)) { HStack { Label(d.0, systemImage: "megaphone"); Spacer(); Text("\(d.1)").foregroundStyle(Theme.muted) } } }
                    }
                }
                Section {
                    if let net {
                        if let par = net.parent { NavigationLink(value: Route.studio(par)) { Label("من شبكة \(par)", systemImage: "point.3.connected.trianglepath.dotted") } }
                        let sib = net.parent == nil ? net.children : net.sisters
                        if !sib.isEmpty {
                            Text(net.parent == nil ? "مواقعه (\(sib.count))" : "مواقع أخوات (\(sib.count))").font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.muted)
                            ForEach(sib.prefix(30), id: \.self) { n in
                                let c = studioCounts[norm(n)] ?? 0
                                NavigationLink(value: Route.studio(n)) { HStack { Text(n); Spacer(); if c > 0 { Text("\(c) في مكتبتك").font(Theme.font(12)).foregroundStyle(Theme.gold) } } }
                            }
                        }
                        if net.parent == nil && sib.isEmpty { Text("استوديو مستقل (ليس ضمن شبكة في StashDB)").font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
                    } else if netBusy { ProgressView() }
                    else { Button { Task { await loadNet() } } label: { Label("اعرض شبكته ومواقعه الأخوات", systemImage: "point.3.connected.trianglepath.dotted") } }
                } header: { Text("الشبكة") }
                Section {
                    if let latest {
                        if latest.isEmpty { Text("لم يُعثر عليه في StashDB").foregroundStyle(Theme.muted) }
                        ForEach(latest.indices, id: \.self) { i in latestRow(latest[i]) }
                    } else if loadingLatest { ProgressView() }
                    else { Button { Task { await loadLatest() } } label: { Label("أحدث إصداراته من StashDB", systemImage: "sparkles.rectangle.stack") } }
                    if let err { Text(err).font(Theme.font(12)).foregroundStyle(Theme.rose) }
                } header: { Text("آخر إصداراته") }
                Section("في مكتبتك") {
                    ForEach(allWorks ? st.works : Array(st.works.prefix(15))) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } }
                    if st.works.count > 15 && !allWorks { Button("كل الأعمال (\(st.works.count))") { allWorks = true } }
                }
            } else { LoadingRows(count: 5).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .navigationTitle(name)
        .task(id: model.tasteRevision) {
            let ws = model.works, n = name, ps = model.performers
            let r = await Task.detached(priority: .userInitiated) { () -> (StudioStats, [String: Int], [String: Performer]) in
                var by: [String: Int] = [:]
                for g in ws where !g.s.isEmpty { by[g.s, default: 0] += 1 }
                return (studioStats(n, ws), Dictionary(by.map { (norm($0.key), $0.value) }, uniquingKeysWith: +),
                        Dictionary(ps.map { (norm($0.name), $0) }, uniquingKeysWith: { a, _ in a }))
            }.value
            if Task.isCancelled { return }
            st = r.0; studioCounts = r.1; libByName = r.2
            followed = (model.store.kv("my_studios")?.array ?? []).contains { norm($0.string ?? "") == norm(name) }
            if latest == nil, let feed = model.store.kv("studio_feed")?[name]?.array { latest = feed.compactMap { $0.object } }
            if net == nil, let c = model.store.kv("studio_net")?[name]?.object {
                net = (c["p"]?.string, (c["s"]?.array ?? []).compactMap(\.string), (c["c"]?.array ?? []).compactMap(\.string))
            }
        }
    }
    func cell(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) { Text(v).font(Theme.font(17, .bold)).foregroundStyle(Theme.gold).lineLimit(1).minimumScaleFactor(0.7); Text(l).font(Theme.font(10.5)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity)
    }
    @ViewBuilder func latestRow(_ w: JSONObject) -> some View {
        let names = (w["who"]?.array ?? []).compactMap(\.string)
        let inLib = names.compactMap { libByName[norm($0)] }
        HStack(spacing: 10) {
            PhotoView(ref: w["p"]?.text ?? "", whole: true).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(w["t"]?.text ?? "").font(Theme.font(13.5, .semibold)).lineLimit(2)
                Text([names.prefix(2).joined(separator: "، "), w["d"]?.text ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                if !inLib.isEmpty { Text("في مكتبتك: " + inLib.map(\.name).joined(separator: "، ")).font(Theme.font(11)).foregroundStyle(Theme.gold).lineLimit(1) }
            }
        }
    }
    func loadLatest() async {
        loadingLatest = true; err = nil
        do {
            let r = try await StashDB.studioLatest(name, limit: 20)
            latest = r.works
            var feed = model.store.kv("studio_feed")?.object ?? [:]; feed[name] = .array(r.works.map { .object($0) })
            try? model.store.setKV("studio_feed", .object(feed))
        } catch { err = error.localizedDescription }
        loadingLatest = false
    }
    func loadNet() async {
        netBusy = true; err = nil
        do {
            let r = try await StashDB.studioNetwork(name)
            net = (r.parent, r.sisters, r.children)
            var c = model.store.kv("studio_net")?.object ?? [:]
            var o: [String: JSONValue] = ["s": .array(r.sisters.map { .string($0) }), "c": .array(r.children.map { .string($0) })]
            if let p = r.parent { o["p"] = .string(p) }
            c[name] = .object(o); try? model.store.setKV("studio_net", .object(c))
        } catch { err = error.localizedDescription }
        netBusy = false
    }
    func setFollow(_ on: Bool) {
        var l = (model.store.kv("my_studios")?.array ?? []).compactMap(\.string).filter { norm($0) != norm(name) }
        if on { l.append(name) }
        try? model.store.setKV("my_studios", .array(l.map { .string($0) }))
        followed = on
    }
}

// MARK: 10) ملف ذوقك

struct TasteView: View {
    @Environment(AppModel.self) private var model
    @State private var extras: TasteExtras?
    var body: some View {
        let prof = model.derived.profile
        List {
            Section {
                Text("مبني على مفضلاتك وما قيّمته 4★ فأكثر — من البيانات الموثّقة في المصادر وأعمالك المشاهدة فقط.").font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            if prof.sufficient {
                Section("شكلها وخلفيتها (\(prof.analyzed) ممثلة)") {
                    ForEach(["hair_color", "ethnicity", "eye_color", "country", "breast_type", "tattoos"], id: \.self) { f in
                        if let c = prof.cats[f], c.n >= 3 {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(fieldNames[f] ?? f).font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.muted)
                                ForEach(c.topN(3), id: \.0) { v in bar(attrLabel(f, v.0), v.1) }
                            }.padding(.vertical, 2)
                        }
                    }
                }
            } else {
                Section { Text("أضف بيانات مفضلاتك من «اكتشف» (3 على الأقل) ليظهر ملف شكلها.").foregroundStyle(Theme.muted) }
            }
            if let e = extras, e.basis > 0 {
                if !e.ageBuckets.isEmpty {
                    Section("عمرها وقت التصوير (في الأعمال التي أحببتها)") {
                        Chart(e.ageBuckets, id: \.0) { b in BarMark(x: .value("العمر", b.0), y: .value("النسبة", b.1 * 100)).foregroundStyle(Theme.gold) }.frame(height: 150)
                    }
                }
                if !e.studios.isEmpty { Section("استوديوهاتك") { ForEach(e.studios, id: \.0) { s in NavigationLink(value: Route.studio(s.0)) { bar(s.0, s.1) } } } }
                if !e.tags.isEmpty {
                    Section("أكثر ما يتكرر فيما أحببته") {
                        FlowLayout { ForEach(e.tags, id: \.0) { t in NavigationLink(value: Route.tag(t.0)) { Text("#\(t.0) \(pct(t.1))").font(Theme.font(12)).padding(.horizontal, 9).padding(.vertical, 4).background(Theme.bg, in: Capsule()) }.buttonStyle(.plain) } }
                        if e.avgDuration > 0 { Text("متوسط مدة ما تحبه \(e.avgDuration) دقيقة").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                    }
                }
            }
            ExceptionsSection()
            let recs = model.derived.scored.filter { $0.match < 0 || $0.match >= minTasteMatch }.prefix(8)
            if !recs.isEmpty {
                Section("قريبات من ذوقك وما أضفتهن") {
                    ForEach(Array(recs)) { s in
                        NavigationLink(value: Route.candidate(s.c)) {
                            HStack(spacing: 10) {
                                PhotoView(ref: s.c.image).frame(width: 44, height: 44).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack { Text(s.c.name).font(Theme.font(14.5, .semibold)); if s.match >= 0 { Text(pct(s.match)).font(Theme.font(11.5, .bold)).foregroundStyle(Theme.gold) } }
                                    if !s.why.isEmpty { Text(s.why.prefix(2).joined(separator: " · ")).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(2) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("ملف ذوقك")
        .task(id: model.tasteRevision) { let ws = model.works; extras = await Task.detached { tasteExtras(ws) }.value }
    }
    func bar(_ label: String, _ share: Double) -> some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.font(13)).frame(width: 110, alignment: .leading).lineLimit(1)
            GeometryReader { g in Capsule().fill(Theme.gold.opacity(0.75)).frame(width: max(4, g.size.width * share)) }.frame(height: 8)
            Text(pct(share)).font(Theme.font(11.5)).foregroundStyle(Theme.muted).frame(width: 40, alignment: .trailing)
        }
    }
}

/// بحث اختياري (حين تُضمَّن الشاشة داخل شاشة لها بحثها لا نضيف بحثًا ثانيًا).
struct OptionalSearch: ViewModifier {
    let on: Bool; @Binding var text: String; let prompt: String
    func body(content: Content) -> some View { if on { content.searchable(text: $text, prompt: prompt) } else { content } }
}
