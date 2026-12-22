import SwiftUI
import Charts
import FavCore

// نظام التقييم 2.0 — قسم «التقييم»: الجلسات، قارن، مراجعة تقييماتك، الإحصائيات والترتيبات، حمض الذوق، الإعدادات.
// وصفحات الممثلة: سجل التقييم، الفترات، وتحليلات أعمالها.

/// الأعمال لكل ممثلة (عشان ما نفلتر كل الأعمال لكل وحدة).
func worksByPerformer(_ ws: [FavCore.WorkGroup]) -> [String: [FavCore.WorkGroup]] {
    var out: [String: [FavCore.WorkGroup]] = [:]
    for g in ws { for p in g.who { out[p.id, default: []].append(g) } }
    return out
}

func reviewItems(_ ps: [Performer], _ ws: [FavCore.WorkGroup], _ cmp: [Comparison], dismissed: [String: Int64]) -> [ReviewSuggestion] {
    let ratings = Dictionary(ps.map { ($0.id, $0.rating) }, uniquingKeysWith: { a, _ in a })
    let contra = contradictions(cmp, ratings: ratings)
    let byP = worksByPerformer(ws)
    var n: [String: Int] = [:]; for c in cmp { n[c.a, default: 0] += 1; n[c.b, default: 0] += 1 }
    let now = nowMs()
    var out: [ReviewSuggestion] = []
    for p in ps where !p.isMinor && (p.rating > 0 || p.ratedCriteriaCount > 0) {
        let mine = byP[p.id] ?? []
        let conf = ratingConfidenceScore(p, works: mine, comparisons: n[p.id] ?? 0, contradiction: contra[p.id] != nil, now: now)
        for s in reviewSuggestions(p, works: mine, confidence: conf, contradiction: contra[p.id], now: now) {
            if let until = dismissed[s.id], until > now { continue }
            out.append(s)
        }
    }
    return out
}

struct RatingHubView: View {
    @Environment(AppModel.self) private var model
    @State private var count = 10
    @State private var custom = ""
    @State private var criterion = "beauty"
    @State private var running: RatingSession?
    @State private var review: [ReviewSuggestion] = []

    var body: some View {
        let cur = RatingSession(json: model.store.kv("rt_sessions")?["current"])
        ThemedList {
            if let cur, !cur.finished {
                Section {
                    Button { running = cur } label: {
                        HStack {
                            Image(systemName: "play.circle.fill").font(.system(size: 26)).foregroundStyle(Theme.gold)
                            VStack(alignment: .leading) {
                                Text("كمّل آخر جلسة").font(Theme.font(15, .semibold))
                                Text("\(cur.title) · \(cur.index) من \(cur.ids.count)").font(Theme.font(12)).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
            }
            Section {
                Picker("عدد الممثلات", selection: $count) { Text("5").tag(5); Text("10").tag(10); Text("20").tag(20); Text("مخصص").tag(0) }.pickerStyle(.segmented)
                if count == 0 { TextField("العدد", text: $custom).keyboardType(.numberPad) }
                Picker("المعيار (لجلسة معيار واحد)", selection: $criterion) { ForEach(ratingCriteriaOrder, id: \.self) { Text(criterionLabel($0)).tag($0) } }
                ForEach(SessionKind.allCases) { k in
                    Button { start(k) } label: { Label(k.label, systemImage: k.icon) }
                }
            } header: { Text("جلسات التقييم") } footer: { Text("الجلسة تنحفظ لو قفلت التطبيق، وترجع لنفس المكان.") }
            Section("أدوات") {
                NavigationLink { CompareRatingView().themedScreen() } label: { Label("قارن", systemImage: "rectangle.split.2x1") }
                NavigationLink { RatingReviewView().themedScreen() } label: { Label("مراجعة تقييماتك" + (review.isEmpty ? "" : " (\(review.count))"), systemImage: "exclamationmark.bubble") }
                NavigationLink { RatingStatsView().themedScreen() } label: { Label("الإحصائيات والترتيبات", systemImage: "chart.bar.xaxis") }
                NavigationLink { RatingTasteView().themedScreen() } label: { Label("حمض الذوق", systemImage: "sparkles") }
                NavigationLink { RatingSettingsView().themedScreen() } label: { Label("إعدادات التقييم", systemImage: "gearshape") }
            }
        }
        .navigationTitle("التقييم")
        .navigationDestination(item: $running) { s in RatingSessionRunner(session: s).themedScreen() }
        .task(id: model.revision) { review = await model.ratingReviewItems() }
    }

    func start(_ k: SessionKind) { Task { await startAsync(k) } }

    func startAsync(_ k: SessionKind) async {
        let n = count == 0 ? max(1, Int(custom) ?? 10) : count
        var rng = SystemRandomNumberGenerator()
        let reviewIds = Set(review.map(\.pid))
        let low: Set<String> = k == .lowConfidence ? await model.lowConfidenceIds() : []
        let ids = buildSession(k, lib: model.performers, count: n, criterion: criterion, review: reviewIds, lowConf: low, using: &rng)
        guard !ids.isEmpty else { model.toast = "ما فيه ممثلات لهذي الجلسة"; return }
        let s = RatingSession(id: UUID().uuidString, kind: k, ids: ids, criterion: k == .criterion ? criterion : "", started: nowMs())
        model.saveSession(s)
        running = s
    }
}

extension RatingSession: Identifiable, Hashable {
    public func hash(into h: inout Hasher) { h.combine(id) }
}

extension AppModel {
    func saveSession(_ s: RatingSession) {
        var o = store.kv("rt_sessions")?.object ?? [:]
        o["current"] = s.json
        try? store.setKV("rt_sessions", .object(o))
    }
    /// اقتراحات المراجعة لكل المكتبة (بدون اللي أخفيتها). تنحسب بالخلفية (المكتبة الكبيرة تاخذ وقت).
    func ratingReviewItems() async -> [ReviewSuggestion] {
        let cmp = ratingComparisons, ps = performers, ws = works
        let dismissed = (store.kv("rt_review_dismissed")?.object ?? [:]).compactMapValues { $0.number.map { Int64($0) } }
        return await Task.detached(priority: .userInitiated) { reviewItems(ps, ws, cmp, dismissed: dismissed) }.value
    }
    /// الممثلات اللي ثقتها أقل من 50.
    func lowConfidenceIds() async -> Set<String> {
        let cmp = ratingComparisons, ps = performers, ws = works
        return await Task.detached(priority: .userInitiated) {
            let byP = worksByPerformer(ws)
            let ratings = Dictionary(ps.map { ($0.id, $0.rating) }, uniquingKeysWith: { a, _ in a })
            let contra = contradictions(cmp, ratings: ratings)
            var n: [String: Int] = [:]; for c in cmp { n[c.a, default: 0] += 1; n[c.b, default: 0] += 1 }
            return Set(ps.filter { $0.rating > 0 && ratingConfidenceScore($0, works: byP[$0.id] ?? [], comparisons: n[$0.id] ?? 0, contradiction: contra[$0.id] != nil).score < 50 }.map(\.id))
        }.value
    }
}

/// تشغيل جلسة: ممثلة ورا ممثلة (أو مقارنات).
struct RatingSessionRunner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var session: RatingSession
    var body: some View {
        Group {
            if session.kind == .compare {
                CompareRatingView(poolIds: session.ids)
            } else if let id = session.ids[safe: session.index] {
                VStack(spacing: 0) {
                    HStack {
                        Text(session.title).font(Theme.font(13, .semibold))
                        Spacer()
                        Text("\(session.index + 1) من \(session.ids.count)").font(Theme.font(13)).environment(\.layoutDirection, .leftToRight)
                        Button("تخطّي الممثلة") { advance(rated: false) }.font(Theme.font(12.5)).buttonStyle(.borderless)
                    }.padding(.horizontal, 14).padding(.vertical, 8).background(Theme.surface)
                    RatingStudioView(pid: id, only: session.kind == .criterion ? session.criterion : nil, onFinish: { advance() })
                        .id(id)
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 50)).foregroundStyle(Theme.ok)
                    Text("خلصت الجلسة").font(Theme.font(20, .bold))
                    Text("قيّمت \(session.done.count) من \(session.ids.count)").foregroundStyle(Theme.muted)
                    Button("تم") { dismiss() }.buttonStyle(.borderedProminent).tint(Theme.gold)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(session.title).navigationBarTitleDisplayMode(.inline)
    }
    /// اللي تتخطاها ما تنحسب «قيّمت».
    func advance(rated: Bool = true) {
        if rated, let id = session.ids[safe: session.index], !session.done.contains(id) { session.done.append(id) }
        session.index += 1
        model.saveSession(session)
    }
}

// MARK: - قارن

struct CompareRatingView: View {
    @Environment(AppModel.self) private var model
    var poolIds: [String]? = nil
    @State private var mode: CompareMode = .general
    @State private var criterion = "beauty"
    @State private var pair: (String, String)?
    @State private var showRanking = false
    @State private var swapA = 0
    @State private var swapB = 0
    @State private var done = 0
    private var engine: RatingMediaEngine { RatingMediaEngine.shared }

    var key: String { mode == .criterion ? criterion : "all" }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Picker("النوع", selection: $mode) { ForEach(CompareMode.allCases) { Text($0.label).tag($0) } }.pickerStyle(.menu)
                if mode == .criterion {
                    Picker("المعيار", selection: $criterion) { ForEach(ratingCriteriaOrder, id: \.self) { Text(criterionLabel($0)).tag($0) } }.pickerStyle(.menu)
                }
                Text(mode == .criterion ? "مين أفضل بالنسبة لك في «\(criterionLabel(criterion))»؟" : "مين أفضل بالنسبة لك؟").font(Theme.font(16, .semibold))
                if let pr = pair, let pa = model.performer(pr.0), let pb = model.performer(pr.1) {
                    HStack(alignment: .top, spacing: 10) {
                        side(pa, swap: $swapA)
                        side(pb, swap: $swapB)
                    }
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Button { record(.a) } label: { Text("الأولى أفضل").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Theme.gold)
                            Button { record(.b) } label: { Text("الثانية أفضل").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Theme.gold)
                        }
                        HStack(spacing: 8) {
                            Button { record(.tie) } label: { Text("متساويتان").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                            Button { record(.unsure) } label: { Text("ما أقدر أحدد").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                            Button { next() } label: { Text("تخطّي").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                        }
                    }.font(Theme.font(14, .semibold))
                    Text("التقييم السابق مخفي، والطرفين بترتيب عشوائي. المقارنات ما تغيّر نجومها.").font(Theme.font(11)).foregroundStyle(Theme.muted)
                } else {
                    EmptyStateView(icon: "rectangle.split.2x1", title: "ما فيه زوج مناسب", message: "جرّب نوع ثاني، أو قيّم ممثلات أكثر.")
                }
                if done > 0 { Text("قارنت \(done) مرة في هذي الجلسة").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                NavigationLink { CompareRankingView(criterion: key).themedScreen() } label: { Label("ترتيبك من المقارنات", systemImage: "list.number").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
            }.padding(14)
        }
        .navigationTitle("قارن")
        .onAppear { if pair == nil { next() } }
        .onChange(of: mode) { _, _ in next() }
        .onChange(of: criterion) { _, _ in next() }
    }

    func side(_ p: Performer, swap: Binding<Int>) -> some View {
        let crit = mode == .criterion ? criterion : "beauty"
        let _ = engine.revision
        let g = engine.gallery(p, criterion: crit, among: [crit], model: model)
        let photos = g.photos
        let pick = photos.isEmpty ? nil : photos[swap.wrappedValue % photos.count]
        let ref = pick?.item.url ?? p.cover
        return VStack(spacing: 6) {
            Group {
                if let box = pick?.focus { RegionPhoto(ref: ref, box: box) } else { PhotoView(ref: ref, smart: true, trusted: true) }
            }.frame(height: 300).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 16))
                .id(ref)
            Text(p.name).font(Theme.font(14, .semibold)).lineLimit(1)
            if photos.count > 1 {
                Button { swap.wrappedValue += 1 } label: { Label("غيّر الصورة", systemImage: "arrow.triangle.2.circlepath") }.font(Theme.font(11.5)).buttonStyle(.borderless)
            }
        }
        .task(id: "\(p.id)|\(crit)|\(engine.netEpoch)") { if engine.flagged[p.id] == nil { await engine.refreshFlags(p, model: model) }; await engine.prepare(p, model: model); await engine.analyze(p, criterion: crit, model: model, limit: 10) }
    }

    func pool() -> [Performer] {
        if let poolIds { return poolIds.compactMap { model.performer($0) } }
        return model.performers
    }

    func next() {
        var rng = SystemRandomNumberGenerator()
        swapA = 0; swapB = 0
        let hist = model.ratingComparisons
        if mode == .era {
            // حسب الفترة: ممثلتين بدأن مسيرتهن بنفس الفترة تقريبًا
            let l = pool().filter { $0.rating > 0 }
            var by: [Int: [Performer]] = [:]
            for p in l { if let y = MediaSubject(p).careerStart { by[y / 3, default: []].append(p) } }
            let groups = by.values.filter { $0.count >= 2 }
            if let g = groups.randomElement(using: &rng), let x = pickComparePair(g, mode: .general, history: hist, using: &rng) { pair = (x.0.id, x.1.id) } else { pair = nil }
            return
        }
        pair = pickComparePair(pool(), mode: mode, history: hist, criterion: key, using: &rng).map { ($0.0.id, $0.1.id) }
    }

    func record(_ r: CompareResult) {
        guard let pr = pair else { return }
        let a = pr.0, b = pr.1
        var l = model.store.kv("rt_cmp")?.array ?? []
        l.append(Comparison(id: UUID().uuidString, a: a, b: b, k: key, r: r, t: nowMs()).json)
        if l.count > 5000 { l.removeFirst(l.count - 5000) }
        try? model.store.setKV("rt_cmp", .array(l))
        // Elo القديم يتحدّث للمقارنة العامة (نفس «المواجهة»)
        if key == "all", r == .a || r == .b, let pa = model.performer(a), let pb = model.performer(b) {
            let (w, lo) = r == .a ? (pa, pb) : (pb, pa)
            let (ew, el) = eloUpdate(winner: w.elo, loser: lo.elo)
            model.save([w.with(["elo": .double(ew), "duels": .int(Int64(duelsOf(w) + 1)), "dw": .int(Int64((w.raw["dw"]?.int ?? 0) + 1))], touch: false),
                        lo.with(["elo": .double(el), "duels": .int(Int64(duelsOf(lo) + 1))], touch: false)])
        }
        done += 1; Haptic.tap()
        next()
    }
}

struct CompareRankingView: View {
    @Environment(AppModel.self) private var model
    let criterion: String
    var body: some View {
        let cmp = model.ratingComparisons
        let bt = bradleyTerry(cmp, criterion: criterion)
        let ranked = bt.sorted { $0.value > $1.value }.compactMap { x in model.performer(x.key).map { ($0, x.value) } }
        let ratings = Dictionary(model.performers.map { ($0.id, $0.rating) }, uniquingKeysWith: { a, _ in a })
        let contra = criterion == "all" ? contradictions(cmp, ratings: ratings) : [:]
        ThemedList {
            if !contra.isEmpty {
                Section("تناقضات تحتاج نظرة") {
                    ForEach(Array(contra.values).sorted { $0.count > $1.count }, id: \.id) { c in
                        if let p = model.performer(c.id) {
                            NavigationLink(value: Route.rate(p.id)) {
                                VStack(alignment: .leading, spacing: 2) { Text(p.name).font(Theme.font(14, .semibold)); Text(c.text).font(Theme.font(12)).foregroundStyle(Theme.muted) }
                            }
                        }
                    }
                }
            }
            Section {
                ForEach(Array(ranked.enumerated()), id: \.element.0.id) { i, x in
                    NavigationLink(value: Route.performer(x.0.id)) {
                        HStack {
                            Text("\(i + 1)").font(Theme.font(14, .bold)).frame(width: 30)
                            Text(x.0.name).font(Theme.font(14))
                            Spacer()
                            Text(String(format: "%.0f", 50 + 20 * log(x.1))).font(Theme.font(12)).foregroundStyle(Theme.muted)
                            if x.0.rating > 0 { Stars(value: x.0.rating, size: 10) }
                        }
                    }
                }
                if ranked.isEmpty { Text("قارن ممثلات أكثر عشان يطلع ترتيب").foregroundStyle(Theme.muted) }
            } header: { Text(criterion == "all" ? "الترتيب العام من مقارناتك" : "ترتيب «\(criterionLabel(criterion))»") } footer: {
                Text("طريقة Bradley-Terry: نفس المقارنات تعطي نفس الترتيب دايم. مستقل عن نجومك.")
            }
        }.navigationTitle("ترتيبك من المقارنات")
    }
}

// MARK: - مراجعة تقييماتك

struct RatingReviewView: View {
    @Environment(AppModel.self) private var model
    @State private var tick = 0
    @State private var items: [ReviewSuggestion] = []
    @State private var loading = true
    var body: some View {
        let byP = Dictionary(grouping: items, by: \.pid)
        ThemedList {
            if loading { ProgressView() } else if items.isEmpty { Text("ما فيه تقييمات تحتاج مراجعة").foregroundStyle(Theme.muted) }
            ForEach(byP.keys.sorted { (byP[$0]?.count ?? 0) > (byP[$1]?.count ?? 0) }, id: \.self) { pid in
                if let p = model.performer(pid) {
                    Section {
                        ForEach(byP[pid] ?? []) { s in
                            HStack {
                                Text(s.text).font(Theme.font(13))
                                Spacer()
                                Button { dismissItem(s) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).foregroundStyle(Theme.muted)
                            }
                        }
                        NavigationLink(value: Route.rate(pid)) { Label("راجع التقييم", systemImage: "star.leadinghalf.filled").font(Theme.font(13.5, .semibold)) }
                    } header: {
                        HStack { Text(p.name); Spacer(); Stars(value: p.rating, size: 10) }
                    }
                }
            }
        }
        .navigationTitle("مراجعة تقييماتك")
        .task(id: "\(tick)|\(model.revision)") { items = await model.ratingReviewItems(); loading = false }
    }
    func dismissItem(_ s: ReviewSuggestion) {
        var o = model.store.kv("rt_review_dismissed")?.object ?? [:]
        o[s.id] = .int(nowMs() + 90 * 86_400_000)   // يرجع بعد 90 يوم لو لسا ينطبق
        try? model.store.setKV("rt_review_dismissed", .object(o))
        tick += 1
    }
}

// MARK: - الإحصائيات والترتيبات

struct RatingStatsView: View {
    @Environment(AppModel.self) private var model
    @State private var rankBy = "rating"
    @State private var reviewCount = 0
    var body: some View {
        // كل الحسابات في الخلفية (كانت تمر على المكتبة والأعمال كلها داخل كل رسم)
        let ps = model.performers, ws = model.works, by = rankBy, store = model.store
        Computed(key: "\(model.revision)|\(by)") { () -> (RatingStats, [(Performer, String)]) in
            let cmp = comparisons(store.kv("rt_cmp"))
            return (ratingStats(ps, comparisons: cmp.count), Self.ranking(by, ps, ws, cmp))
        } content: { page($0.0, $0.1) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("الإحصائيات")
            .task { reviewCount = Set(await model.ratingReviewItems().map(\.pid)).count }
    }

    func page(_ st: RatingStats, _ ranking: [(Performer, String)]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    StatTile(value: "\(st.rated)", label: "مقيّمات")
                    StatTile(value: "\(st.unrated)", label: "بدون تقييم")
                    StatTile(value: "\(st.complete)", label: "تقييم كامل")
                    StatTile(value: String(format: "%.2f", st.average), label: "متوسط المكتبة")
                    StatTile(value: "\(st.comparisons)", label: "مقارنات")
                    StatTile(value: "\(reviewCount)", label: "تحتاج مراجعة")
                }
                Card {
                    Text("توزيع النجوم").font(Theme.font(15, .semibold))
                    Chart(st.distribution.sorted { $0.key < $1.key }, id: \.key) { x in
                        BarMark(x: .value("النجوم", x.key.formatted()), y: .value("العدد", x.value)).foregroundStyle(Theme.gold)
                    }.frame(height: 160)
                }
                Card {
                    Text("متوسط كل معيار").font(Theme.font(15, .semibold))
                    ForEach(ratingCriteriaOrder.filter { st.criterionCount[$0] != nil }, id: \.self) { k in
                        BarRow(label: criterionLabel(k), value: st.criterionAverage[k] ?? 0, max: 5, text: String(format: "%.1f (%d)", st.criterionAverage[k] ?? 0, st.criterionCount[k] ?? 0))
                    }
                    if let top = st.criterionAverage.max(by: { $0.value < $1.value }) { Text("أكثر معيار تعطيه تقييم عالي: \(criterionLabel(top.key))").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                }
                if st.monthly.count >= 2 {
                    Card {
                        Text("تطوّر تقييماتك شهريًا").font(Theme.font(15, .semibold))
                        Chart(st.monthly, id: \.month) { m in
                            LineMark(x: .value("الشهر", m.month), y: .value("المتوسط", m.avg)).foregroundStyle(Theme.gold)
                            PointMark(x: .value("الشهر", m.month), y: .value("المتوسط", m.avg)).foregroundStyle(Theme.gold)
                        }.chartYScale(domain: 0...5).frame(height: 170)
                    }
                }
                Card {
                    HStack {
                        Text("الترتيب").font(Theme.font(15, .semibold))
                        Spacer()
                        Picker("", selection: $rankBy) {
                            Text("التقييم العام").tag("rating"); Text("المقارنات").tag("bt"); Text("متوسط أعمالها").tag("works"); Text("الثقة").tag("conf")
                            ForEach(ratingCriteriaOrder, id: \.self) { Text(criterionLabel($0)).tag($0) }
                        }.pickerStyle(.menu)
                    }
                    ForEach(Array(ranking.prefix(30).enumerated()), id: \.element.0.id) { i, x in
                        NavigationLink(value: Route.performer(x.0.id)) {
                            HStack { Text("\(i + 1)").font(Theme.font(13, .bold)).frame(width: 26); Text(x.0.name).font(Theme.font(13.5)).lineLimit(1); Spacer(); Text(x.1).font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
                        }.buttonStyle(.plain)
                    }
                }
                if !st.improved.isEmpty || !st.declined.isEmpty {
                    Card {
                        Text("أكثر تحسّن ونزول في تقييماتك").font(Theme.font(15, .semibold))
                        ForEach(st.improved.prefix(5), id: \.id) { x in deltaRow(x.id, x.delta) }
                        ForEach(st.declined.prefix(5), id: \.id) { x in deltaRow(x.id, x.delta) }
                    }
                }
            }.padding(14)
        }
    }

    @ViewBuilder func deltaRow(_ id: String, _ d: Double) -> some View {
        if let p = model.performer(id) {
            NavigationLink(value: Route.performer(id)) {
                HStack { Text(p.name).font(Theme.font(13.5)); Spacer(); Text((d > 0 ? "+" : "") + d.formatted()).font(Theme.font(13, .semibold)).foregroundStyle(d > 0 ? Theme.ok : Theme.rose).environment(\.layoutDirection, .leftToRight) }
            }.buttonStyle(.plain)
        }
    }

    nonisolated static func ranking(_ rankBy: String, _ ps: [Performer], _ ws: [FavCore.WorkGroup], _ cmp: [Comparison]) -> [(Performer, String)] {
        let l = ps.filter { !$0.isMinor }
        switch rankBy {
        case "rating": return l.filter { $0.rating > 0 }.sorted { $0.rating > $1.rating }.map { ($0, $0.rating.formatted() + "★") }
        case "bt":
            let bt = bradleyTerry(cmp)
            return l.filter { bt[$0.id] != nil }.sorted { bt[$0.id]! > bt[$1.id]! }.map { ($0, String(format: "%.0f", 50 + 20 * log(bt[$0.id]!))) }
        case "works":
            let byP = worksByPerformer(ws)
            let a = Dictionary(l.map { ($0.id, worksAnalytics($0.id, byP[$0.id] ?? [])) }, uniquingKeysWith: { x, _ in x })
            return l.filter { (a[$0.id]?.rated ?? 0) >= 2 }.sorted { a[$0.id]!.average > a[$1.id]!.average }.map { ($0, String(format: "%.1f★ (%d)", a[$0.id]!.average, a[$0.id]!.rated)) }
        case "conf":
            let byP = worksByPerformer(ws)
            var n: [String: Int] = [:]; for x in cmp { n[x.a, default: 0] += 1; n[x.b, default: 0] += 1 }
            let contra = contradictions(cmp, ratings: Dictionary(l.map { ($0.id, $0.rating) }, uniquingKeysWith: { a, _ in a }))
            let c = Dictionary(l.filter { $0.rating > 0 }.map { ($0.id, ratingConfidenceScore($0, works: byP[$0.id] ?? [], comparisons: n[$0.id] ?? 0, contradiction: contra[$0.id] != nil).score) }, uniquingKeysWith: { x, _ in x })
            return l.filter { c[$0.id] != nil }.sorted { c[$0.id]! > c[$1.id]! }.map { ($0, "\(c[$0.id]!)%") }
        default:
            return l.filter { criterionValue($0, rankBy) > 0 }.sorted { criterionValue($0, rankBy) > criterionValue($1, rankBy) }.map { ($0, criterionValue($0, rankBy).formatted() + "★") }
        }
    }
}

// MARK: - حمض الذوق (المعايير)

struct RatingTasteView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let lib = model.performers
        let inf = criteriaInfluence(lib)
        let t10 = topCriteriaTraits(lib, top: 10), t20 = topCriteriaTraits(lib, top: 20)
        ThemedList {
            Section {
                if inf.isEmpty { Text("قيّم بالمعايير 5 ممثلات أو أكثر عشان يطلع التحليل").foregroundStyle(Theme.muted) }
                ForEach(inf, id: \.key) { x in
                    BarRow(label: criterionLabel(x.key), value: max(0, x.r), max: 1, text: String(format: "%.2f (%d)", x.r, x.n))
                }
            } header: { Text("أكثر المعايير ارتباطًا بتقييمك النهائي") } footer: { Text("وصف لاختياراتك، مو أوزان: طريقة حساب النجوم ما تتغير.") }
            traits("المشترك بين أعلى 10 عندك", t10)
            traits("المشترك بين أعلى 20 عندك", t20)
            Section("أكثر") {
                NavigationLink(value: Route.taste) { Label("حمض الذوق حسب صفاتهن (الشعر، البلد، الطول…)", systemImage: "dna") }
                NavigationLink(value: Route.intelligence) { Label("التحليل الذكي والتوقعات", systemImage: "brain") }
            }
        }.navigationTitle("حمض الذوق")
    }
    @ViewBuilder func traits(_ title: String, _ l: [(key: String, topAvg: Double, allAvg: Double)]) -> some View {
        if !l.isEmpty {
            Section(title) {
                ForEach(l.prefix(6), id: \.key) { x in
                    HStack {
                        Text(criterionLabel(x.key)).font(Theme.font(13.5))
                        Spacer()
                        Text(String(format: "%.1f مقابل %.1f", x.topAvg, x.allAvg)).font(Theme.font(12.5)).foregroundStyle(x.topAvg > x.allAvg ? Theme.ok : Theme.muted)
                    }
                }
            }
        }
    }
}

// MARK: - الإعدادات

struct RatingSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var s = RatingSettings()
    @State private var loaded = false
    @State private var ytKey = ""
    @State private var cache = 0
    private var engine: RatingMediaEngine { RatingMediaEngine.shared }
    var body: some View {
        Form {
            Section("التقييم") {
                Toggle("التقييم التفصيلي (وإلا السريع)", isOn: $s.detailed)
                Toggle("أخفي التقييم السابق (يقلل التحيّز)", isOn: $s.hidePrevious)
                Toggle("تفاصيل الجسم الثمانية", isOn: $s.bodyDetails)
                Toggle("انتقل للمعيار التالي بعد التقييم", isOn: $s.autoNext)
                Toggle("أظهر مؤشر الثقة", isOn: $s.showConfidence)
                Toggle("أظهر اقتراحات المراجعة", isOn: $s.showReview)
            }
            Section {
                Stepper("عدد الصور لكل معرض: \(s.photos)", value: $s.photos, in: 4...20)
                Stepper("عدد المقاطع: \(s.videos)", value: $s.videos, in: 0...8)
                Picker("سرعة تغيير الصور", selection: $s.slideSeconds) {
                    Text("بدون").tag(0.0); Text("ثانية").tag(1.0); Text("ثانيتين").tag(2.0); Text("3 ثواني").tag(3.0); Text("5 ثواني").tag(5.0); Text("6 ثواني").tag(6.0); Text("10 ثواني").tag(10.0)
                }
                Toggle("شغّل المقاطع تلقائيًا", isOn: $s.autoplay)
                Toggle("اكتم الصوت", isOn: $s.muted)
                Toggle("صور ومعاينات الأعمال (فيها مشاهد صريحة)", isOn: $s.workMedia)
                Toggle("مقابلات يوتيوب", isOn: $s.youtube)
                Toggle("التحميل على Wi‑Fi بس", isOn: $s.wifiOnly)
                Toggle("جهّز المعيار التالي مسبقًا", isOn: $s.prefetch)
                Toggle("أظهر مصدر الصورة وتاريخها", isOn: $s.showSource)
            } header: { Text("الوسائط") } footer: { Text("صور ومعاينات الأعمال مطفية من البداية. لما تشغّلها، نستخدم بس الأعمال اللي هي الوحيدة فيها.") }
            Section {
                SecureField("مفتاح YouTube Data API (اختياري)", text: $ytKey).textInputAutocapitalization(.never)
                Button("احفظ المفتاح") { Keychain.set("vkte_yt", ytKey.trimmingCharacters(in: .whitespaces)); model.toast = ytKey.isEmpty ? "انمسح المفتاح" : "انحفظ المفتاح" }
            } header: { Text("يوتيوب") } footer: { Text("بدون مفتاح نقرأ نتائج البحث العامة. المفتاح ينحفظ في سلسلة المفاتيح بالجهاز بس، وما يدخل النسخ الاحتياطي.") }
            Section {
                LabeledContent("حجم الذاكرة المؤقتة", value: ByteCountFormatter.string(fromByteCount: Int64(cache), countStyle: .file))
                Stepper("الحد الأقصى: \(s.cacheMB) ميغا", value: $s.cacheMB, in: 50...2000, step: 50)
                Button("نظّف الذاكرة المؤقتة", role: .destructive) { engine.clearCache(); cache = engine.cacheSize(); model.toast = "انمسحت الذاكرة المؤقتة (تقييماتك واختياراتك باقية)" }
                NavigationLink { MediaFeedbackManager().themedScreen() } label: { Text("الصور المثبتة والمستبعدة") }
            } header: { Text("التخزين") } footer: { Text("التنظيف يمسح الصور المحفوظة مؤقتًا ونتائج التحليل بس. التقييمات والملاحظات والتثبيتات والاستبعادات ما تنمسح.") }
        }
        .navigationTitle("إعدادات التقييم")
        .onAppear { if !loaded { s = engine.settings(model); ytKey = Keychain.get("vkte_yt"); cache = engine.cacheSize(); loaded = true } }
        .onChange(of: s) { _, v in if loaded { try? model.store.setKV("rt_settings", v.json) } }
    }
}

/// إدارة المثبت والمستبعد لكل الممثلات (مع التراجع).
struct MediaFeedbackManager: View {
    @Environment(AppModel.self) private var model
    private var engine: RatingMediaEngine { RatingMediaEngine.shared }
    var body: some View {
        let _ = engine.revision
        let ps = model.performers.filter { !$0.mediaFeedback.isEmpty }
        ThemedList {
            if ps.isEmpty { Text("ما فيه صور مثبتة أو مستبعدة").foregroundStyle(Theme.muted) }
            ForEach(ps) { p in
                let f = p.mediaFeedback
                Section(p.name) {
                    ForEach(f.pins.sorted { $0.key < $1.key }, id: \.key) { k, ids in
                        LabeledContent("مثبت في \(criterionLabel(k))", value: "\(ids.count)")
                    }
                    ForEach(f.excluded.sorted { $0.key < $1.key }, id: \.key) { id, why in
                        HStack {
                            thumb(p, id)
                            Text(MediaFeedbackKind(rawValue: why)?.label ?? why).font(Theme.font(13))
                            Spacer()
                            Button("رجّعها") { engine.restore([id], p, model: model) }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    ForEach(f.excludedFrom.sorted { $0.key < $1.key }, id: \.key) { k, ids in
                        ForEach(ids, id: \.self) { id in
                            HStack { thumb(p, id); Text("مو مناسبة لـ \(criterionLabel(k))").font(Theme.font(13)); Spacer(); Button("رجّعها") { engine.restore([id], p, model: model) }.buttonStyle(.bordered).controlSize(.small) }
                        }
                    }
                }
            }
        }.navigationTitle("المثبت والمستبعد")
    }
    @ViewBuilder func thumb(_ p: Performer, _ id: String) -> some View {
        if let m = engine.item(p, id) { PhotoView(ref: m.thumb.isEmpty ? m.url : m.thumb, trusted: true).frame(width: 40, height: 50).clipShape(RoundedRectangle(cornerRadius: 6)) }
        else { RoundedRectangle(cornerRadius: 6).fill(Theme.surface).frame(width: 40, height: 50) }
    }
}

// MARK: - سجل التقييم (صفحة الممثلة)

struct RatingHistoryView: View {
    @Environment(AppModel.self) private var model
    let pid: String
    @State private var pick: [Int] = []
    var body: some View {
        let p = model.performer(pid)
        let h = p?.ratingHistory ?? []
        ThemedList {
            if h.count >= 2 {
                Section {
                    Chart(Array(h.enumerated()), id: \.offset) { i, e in
                        LineMark(x: .value("التغيير", i + 1), y: .value("التقييم", e.rating)).foregroundStyle(Theme.gold)
                        PointMark(x: .value("التغيير", i + 1), y: .value("التقييم", e.rating)).foregroundStyle(Theme.gold)
                    }.chartYScale(domain: 0...5).frame(height: 160)
                    LabeledContent("عدد مرات إعادة التقييم", value: "\(max(0, h.filter { $0.source != .base }.count - 1))")
                    if let m = mostChangedCriteria(h).first { LabeledContent("أكثر معيار تغيّر", value: "\(criterionLabel(m.key)) (\(m.changes))") }
                    Button("تراجع عن آخر تعديل") { if model.undoLastRating(pid) { Haptic.tap(); pick = [] } }
                }
            }
            if pick.count == 2, let a = h[safe: pick[0]], let b = h[safe: pick[1]] {
                Section("مقارنة تقييمين") { diff(a, b) }
            }
            Section {
                if h.isEmpty { Text("السجل يبدأ من أول تعديل بعد التحديث").foregroundStyle(Theme.muted) }
                ForEach(Array(h.enumerated().reversed()), id: \.offset) { i, e in
                    HStack(alignment: .top) {
                        Button { toggle(i) } label: { Image(systemName: pick.contains(i) ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.gold) }.buttonStyle(.borderless)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Stars(value: e.rating, size: 11); Text(e.rating > 0 ? e.rating.formatted() : "بدون").font(Theme.font(13, .semibold)); Spacer(); Text(e.source.label).font(Theme.font(11)).foregroundStyle(Theme.muted) }
                            Text(Date(timeIntervalSince1970: Double(e.t) / 1000).formatted(date: .abbreviated, time: .shortened)).font(Theme.font(11)).foregroundStyle(Theme.muted)
                            if let prev = h[safe: i - 1] {
                                let ch = changes(prev, e)
                                if !ch.isEmpty { Text(ch).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(3) }
                            }
                        }
                        Spacer()
                        if i != h.count - 1 { Button("استعد") { if model.restoreRatingEntry(pid, e) { Haptic.success() } }.buttonStyle(.bordered).controlSize(.small) }
                    }
                }
            } header: { Text("السجل") } footer: { Text("التعديلات المتتالية في نفس الجلسة (15 دقيقة) تنجمع في سطر واحد. اختر سطرين للمقارنة.") }
        }.navigationTitle("سجل التقييم")
    }
    func toggle(_ i: Int) { if let k = pick.firstIndex(of: i) { pick.remove(at: k) } else { pick.append(i); if pick.count > 2 { pick.removeFirst() } } }
    func changes(_ a: RatingEntry, _ b: RatingEntry) -> String {
        var l: [String] = []
        for k in ratingCriteriaOrder {
            let x = a.criteria[k] ?? a.body[k] ?? 0, y = b.criteria[k] ?? b.body[k] ?? 0
            if x != y { l.append("\(criterionLabel(k)) \(x > 0 ? x.formatted() : "—")←\(y > 0 ? y.formatted() : "—")") }
        }
        for k in Set(a.notes.keys).union(b.notes.keys) where a.notes[k] != b.notes[k] { l.append("ملاحظة \(criterionLabel(k))") }
        return l.joined(separator: " · ")
    }
    @ViewBuilder func diff(_ a: RatingEntry, _ b: RatingEntry) -> some View {
        let (x, y) = a.t <= b.t ? (a, b) : (b, a)
        LabeledContent("التقييم العام", value: "\(x.rating.formatted()) ← \(y.rating.formatted())")
        ForEach(ratingCriteriaOrder, id: \.self) { k in
            let u = x.criteria[k] ?? x.body[k] ?? 0, v = y.criteria[k] ?? y.body[k] ?? 0
            if u != v { LabeledContent(criterionLabel(k), value: "\(u > 0 ? u.formatted() : "—") ← \(v > 0 ? v.formatted() : "—")") }
        }
    }
}

// MARK: - الفترات (صفحة الممثلة)

struct RatingErasView: View {
    @Environment(AppModel.self) private var model
    let pid: String
    @State private var from = 0
    @State private var to = 0
    private var engine: RatingMediaEngine { RatingMediaEngine.shared }
    var body: some View {
        let p = model.performer(pid)
        let eras = p?.eras ?? []
        let first = p?.firstAdultYear
        let thisYear = Calendar.current.component(.year, from: Date())
        ThemedList {
            if first == nil {
                Text("تقييم الفترات يحتاج تاريخ ميلاد كامل، عشان نتأكد إن كل فترة كانت فيها 18 وفوق.").foregroundStyle(Theme.muted)
            }
            if eras.count >= 2 {
                Section {
                    Chart(eras) { e in
                        BarMark(x: .value("الفترة", e.label), y: .value("التقييم", e.rating)).foregroundStyle(e.id == p?.pinnedEra ? Theme.rose : Theme.gold)
                    }.chartYScale(domain: 0...5).frame(height: 160)
                    if let b = bestEra(eras) { LabeledContent("أفضل فترة عندك", value: "\(b.label) · \(b.rating.formatted())★") }
                }
            }
            Section("فتراتها") {
                ForEach(eras) { e in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(e.label).font(Theme.font(15, .semibold))
                            if e.id == p?.pinnedEra { Image(systemName: "pin.fill").foregroundStyle(Theme.rose) }
                            Spacer()
                            Text("\(worksIn(e)) عمل").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                        }
                        StarPicker(value: e.rating) { v in save(EraRating(from: e.from, to: e.to, rating: v, note: e.note, t: nowMs())) }
                        eraPhotos(e)
                        HStack {
                            Button(e.id == p?.pinnedEra ? "ألغِ التثبيت" : "ثبّتها كفترتي المفضلة") { pin(e) }.font(Theme.font(12)).buttonStyle(.borderless)
                            Spacer()
                            Button("احذف", role: .destructive) { save(EraRating(from: e.from, to: e.to, rating: 0, t: nowMs())) }.font(Theme.font(12)).buttonStyle(.borderless)
                        }
                    }
                }
                if eras.isEmpty { Text("ما قيّمت فترات للحين").foregroundStyle(Theme.muted) }
            }
            if let p, let first, first <= thisYear {
                Section("أضف فترة") {
                    let sug: [(Int, Int)] = suggestedEras(p).filter { s in !eras.contains { $0.from == s.0 && $0.to == s.1 } }
                    ForEach(sug, id: \.0) { s in
                        Button(eraLabel(s.0, s.1) + " (من سنوات أعمالها)") { from = s.0; to = s.1 }
                    }
                    let fromYears: [Int] = Array(first...thisYear)
                    let toYears: [Int] = Array(min(thisYear, max(first, from))...thisYear)
                    Picker("من", selection: $from) { ForEach(fromYears, id: \.self) { y in Text(String(y)).tag(y) } }
                    Picker("إلى", selection: $to) { ForEach(toYears, id: \.self) { y in Text(String(y)).tag(y) } }
                    Button("أضفها وقيّمها") { save(EraRating(from: from, to: max(from, to), rating: 4, t: nowMs())) }.disabled(from < first)
                }
                .onAppear { if from == 0 { from = max(first, thisYear - 2); to = thisYear } }
            }
        }
        .navigationTitle("تقييم الفترات")
        .task { if let p { await engine.prepare(p, model: model) } }
    }
    func eraLabel(_ a: Int, _ b: Int) -> String { a == b ? String(a) : "\(a)–\(b)" }
    func worksIn(_ e: EraRating) -> Int {
        model.works.filter { g in g.who.contains { $0.id == pid } && (Int(g.date.prefix(4)).map { $0 >= e.from && $0 <= e.to } ?? false) }.count
    }
    /// صور من نفس الفترة بس (وكلها بعد الـ18 بالتاريخ).
    @ViewBuilder func eraPhotos(_ e: EraRating) -> some View {
        if let p = model.performer(pid) {
            let st = engine.settings(model), subj = MediaSubject(p), fb = p.mediaFeedback
            let l = engine.items(p).filter { m in
                m.kind == .photo && (Int(m.date.prefix(4)).map { $0 >= e.from && $0 <= e.to } ?? false) && hardReject(m, subj, fb, criterion: "beauty", settings: st) == nil
            }.prefix(8)
            if !l.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(Array(l)) { m in PhotoView(ref: m.url, smart: true, trusted: true).frame(width: 64, height: 80).clipShape(RoundedRectangle(cornerRadius: 8)) } }
                }
            }
        }
    }
    func save(_ e: EraRating) {
        guard let p = model.performer(pid) else { return }
        if let n = setEra(p, e) { model.save(n) } else { model.toast = "الفترة لازم تكون بعد ما صار عمرها 18" }
    }
    func pin(_ e: EraRating) {
        guard let p = model.performer(pid) else { return }
        model.save(p.with(["eraPin": p.pinnedEra == e.id ? .null : .string(e.id)]))
    }
}

// MARK: - بطاقات صفحة الممثلة

/// تقييمها مقابل أعمالها + روابط السجل والفترات. الحسابات بالخلفية (صفحة الممثلة تنرسم كثير).
struct RatingProfileCards: View {
    @Environment(AppModel.self) private var model
    let p: Performer
    @State private var a = WorksAnalytics()
    @State private var conf = RatingConfidence(score: 0, reasons: [])
    @State private var sim: [(id: String, distance: Double, shared: Int)] = []
    var body: some View {
        let st = RatingMediaEngine.shared.settings(model)
        VStack(spacing: Space.l) {
            Card {
                HStack {
                    Text("التقييم").font(Theme.font(15, .semibold))
                    Spacer()
                    if st.showConfidence { ConfidenceChip(conf: conf) }
                }
                HStack(spacing: 8) {
                    NavigationLink(value: Route.rate(p.id)) { Label(p.ratedCriteriaCount > 0 ? "كمّل/عدّل التقييم" : "قيّمها بالتفصيل", systemImage: "star.leadinghalf.filled").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(Theme.gold)
                    NavigationLink(value: Route.ratingHistory(p.id)) { Label("السجل", systemImage: "clock.arrow.circlepath") }.buttonStyle(.bordered)
                    NavigationLink(value: Route.ratingEras(p.id)) { Label("الفترات", systemImage: "calendar") }.buttonStyle(.bordered)
                }.font(Theme.font(12.5, .semibold))
                if p.ratingIsManual, let m = p.criteriaMean {
                    Text("تقييمها العام \(p.rating.formatted())★ انحط يدويًا، ومتوسط معاييرها \(m.formatted())★").font(Theme.font(11.5)).foregroundStyle(Theme.gold)
                }
            }
            if a.rated > 0 || a.seen > 0 {
                Card {
                    Text("تقييمك لها مقابل أعمالها").font(Theme.font(15, .semibold))
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        StatTile(value: a.rated > 0 ? String(format: "%.1f", a.average) : "—", label: "متوسط أعمالها")
                        StatTile(value: "\(a.rated)", label: "قيّمت")
                        StatTile(value: "\(a.favs)", label: "مفضلة")
                        StatTile(value: a.rated > 0 ? "\(Int((a.likedShare * 100).rounded()))%" : "—", label: "أعجبتك")
                        StatTile(value: a.bestYear.map(String.init) ?? "—", label: "أفضل سنة")
                        StatTile(value: a.consistency, label: "ثبات المستوى")
                    }
                    if let b = a.best.first { NavigationLink(value: Route.work(b.key)) { Text("أفضل أعمالها: \(b.t) (\(b.stars.formatted())★)").font(Theme.font(12.5)).lineLimit(1) }.buttonStyle(.plain) }
                    if let w = a.worst.first { NavigationLink(value: Route.work(w.key)) { Text("أقل أعمالها: \(w.t) (\(w.stars.formatted())★)").font(Theme.font(12.5)).lineLimit(1) }.buttonStyle(.plain) }
                    if let s = a.studios.first { Text("أفضل استوديو لها عندك: \(s.name) (\(String(format: "%.1f", s.avg))★ من \(s.n))").font(Theme.font(12.5)) }
                    if a.years.count >= 2 {
                        Chart(a.years, id: \.year) { y in
                            LineMark(x: .value("السنة", String(y.year)), y: .value("المتوسط", y.avg)).foregroundStyle(Theme.gold)
                            PointMark(x: .value("السنة", String(y.year)), y: .value("المتوسط", y.avg)).foregroundStyle(Theme.gold)
                        }.chartYScale(domain: 0...5).frame(height: 120)
                    }
                    if a.rated >= 3, p.rating > 0, abs(a.average - p.rating) >= 1 {
                        Text("الفرق بين تقييمك لها ولأعمالها \(String(format: "%.1f", abs(a.average - p.rating))) نجمة").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                    }
                }
            }
            if !sim.isEmpty {
                Card {
                    Text("الأقرب لها في تقييماتك").font(Theme.font(15, .semibold))
                    ForEach(sim, id: \.id) { s in
                        if let o = model.performer(s.id) {
                            NavigationLink(value: Route.performer(o.id)) {
                                HStack { Text(o.name).font(Theme.font(13)); Spacer(); Text("فرق \(String(format: "%.1f", s.distance)) في \(s.shared) معايير").font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .task(id: "\(p.id)|\(model.revision)") {
            let pp = p, ws = model.works, ps = model.performers
            conf = await model.ratingConfidenceAsync(pp)
            let r = await Task.detached(priority: .utility) { (worksAnalytics(pp.id, worksByPerformer(ws)[pp.id] ?? []), similarByRatings(pp, ps)) }.value
            a = r.0; sim = r.1
        }
    }
}
