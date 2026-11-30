import SwiftUI
import FavCore

/// حالة الاكتشاف: مرشحات من StashDB (+ من عملن مع مفضلاتك في ThePornDB)، خصائصها، تعلّمك، ومن أخفيت/حفظت.
@Observable
final class DiscoverState {
    var pool: [RecCand] = []
    var candFeats: [String: Features] = [:]
    var feedback: [String: Double] = [:]
    var hidden = Set<String>()
    var saved = Set<String>()
    var at: Double = 0
    var msg = ""
    var loading = false

    func load(_ s: Store) {
        pool = (s.kv("rec_pool")?.array ?? []).compactMap { RecCand(json: $0) }
        at = s.kv("rec_pool_at")?.number ?? 0
        candFeats = (s.kv("cand_attrs")?.object ?? [:]).compactMapValues { $0.object.map { featuresOf($0) } }
        feedback = (s.kv("rec_fb")?.object ?? [:]).compactMapValues { $0.number }
        hidden = Set((s.kv("rec_hidden")?.array ?? []).compactMap { $0.string }); saved = Set((s.kv("rec_saved")?.array ?? []).compactMap { $0.string })
        firstSeen = (s.kv("rec_first")?.object ?? [:]).compactMapValues { $0.number }
        lastNew = Set((s.kv("rec_last_new")?.array ?? []).compactMap { $0.string })
    }
    func persist(_ s: Store) {
        try? s.setKV("rec_fb", .object(feedback.mapValues { .double($0) }))
        try? s.setKV("rec_hidden", .array(hidden.sorted().map { .string($0) })); try? s.setKV("rec_saved", .array(saved.sorted().map { .string($0) }))
    }

    /// متى ظهرت كل مرشحة أول مرة (لمسار «جديد منذ آخر تحديث» ولتطوّر المجموعة).
    var firstSeen: [String: Double] = [:]
    var lastNew = Set<String>()

    /// تجديد المرشحات (من المصادر الرسمية فقط) — تتطور مع الوقت:
    /// • البذور تتناوب على كل مفضلاتك (لا العشر الأولى دائمًا) فتظهر وجوه من زوايا مختلفة من ذوقك؛
    /// • المجموعة تُدمج مع السابقة (تُحفظ 45 يومًا) بدل أن تُستبدل؛
    /// • البيانات الوصفية تأتي مع كل مرشحة فيُحلَّل الجميع، لا أعلى 30 فقط.
    /// بوابة +18 قبل أي صورة أو تحليل.
    @MainActor func refresh(_ m: AppModel) async {
        guard !loading else { return }
        loading = true; defer { loading = false }
        firstSeen = (m.store.kv("rec_first")?.object ?? [:]).compactMapValues { $0.number }
        let all = m.performers.filter { $0.fav || $0.rating >= 4 }.flatMap { p in p.stashIds.prefix(1).map { ($0, seedWeight(p)) } }.sorted { $0.1 > $1.1 }
        var cursor = m.store.kv("rec_seed_cursor")?.int ?? 0
        var seeds = Array(all.prefix(6))
        let rest = Array(all.dropFirst(6))
        if !rest.isEmpty { for k in 0..<min(8, rest.count) { seeds.append(rest[(cursor + k) % rest.count]) }; cursor = (cursor + 8) % rest.count }
        var cc: [String: Int] = [:]; for p in m.performers where !p.country.isEmpty { cc[p.country.uppercased(), default: 0] += 1 }
        do {
            let got = try await StashDB.recPoolFull(seeds: seeds, countries: cc.sorted { $0.value > $1.value }.map(\.key)) { x in Task { @MainActor in self.msg = x } }
            var l = got.cands
            var cache = m.store.kv("cand_attrs")?.object ?? [:]
            for (id, d) in got.attrs { cache[id] = .object(d) }
            // ThePornDB (مصدر ثانٍ): وجوه من أحدث الإصدارات
            msg = "أحدث الإصدارات في ThePornDB…"
            for c in await TPDB.recentPerformers(pages: 2) where !l.contains(where: { norm($0.name) == norm(c.name) }) { l.append(c) }
            // ThePornDB: من عملن مع مفضلاتك هناك (يُدمج بالاسم مع StashDB)
            for p in m.performers.filter({ $0.fav }).shuffled().prefix(6) {
                guard let t = p.pdbIds.first, let co = try? await TPDB.coStars(t) else { continue }
                for (id, v) in co where !l.contains(where: { norm($0.name) == norm(v.0) }) {
                    var c = RecCand(id: "tp:\(id)", name: v.0); c.withSeeds.insert(p.stashIds.first ?? p.id); c.lanes.insert("tpdb"); l.append(c)
                }
            }
            // دمج مع المجموعة السابقة (تتطور بدل أن تُستبدل) — آخر 45 يومًا، حتى 900 مرشحة
            let now = Date().timeIntervalSince1970
            let fresh = Set(l.map(\.id))
            lastNew = Set(l.map(\.id).filter { firstSeen[$0] == nil })
            for id in fresh where firstSeen[id] == nil { firstSeen[id] = now }
            var byId = Dictionary(l.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for c in pool where byId[c.id] == nil && now - (firstSeen[c.id] ?? now) < 45 * 86400 { byId[c.id] = c }
            pool = Array(byId.values.filter(\.adult).sorted { (firstSeen[$0.id] ?? 0) > (firstSeen[$1.id] ?? 0) }.prefix(900))
            at = now
            // خصائص ThePornDB للأقرب ممن لا خصائص لهن (حتى 25)
            msg = "تحليل المرشحات…"
            let ranked = rankRecs(pool, m.performers, hidden: hidden)
            var n = 0
            for c in ranked where c.id.hasPrefix("tp:") && cache[c.id] == nil {
                if n >= 45 { break }
                if let tp = try? await TPDB.performer(String(c.id.dropFirst(3))) {
                    let d = tpdbAsStash(tp)
                    if adultOk(["birth": d["birth_date"] ?? .null]) { cache[c.id] = .object(d) } else { hidden.insert(c.id) }
                }
                n += 1
            }
            let keep = Set(pool.map(\.id))
            cache = cache.filter { keep.contains($0.key) }
            try? m.store.setKV("rec_pool", .array(pool.map(\.json))); try? m.store.setKV("rec_pool_at", .double(at))
            try? m.store.setKV("cand_attrs", .object(cache))
            try? m.store.setKV("rec_first", .object(firstSeen.filter { keep.contains($0.key) }.mapValues { .double($0) }))
            try? m.store.setKV("rec_seed_cursor", .int(Int64(cursor)))
            try? m.store.setKV("rec_last_new", .array(lastNew.sorted().map { .string($0) }))
            candFeats = cache.compactMapValues { $0.object.map { featuresOf($0) } }
            persist(m.store)
            msg = ""
        } catch { msg = error.localizedDescription }
    }
}

struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @State private var ignore = Set<String>()
    @State private var showFilter = false
    @State private var swiping: SwipeBatch?
    var st: DiscoverState { model.discover }

    var body: some View {
        let favs = model.performers.filter { $0.fav || $0.rating >= 4 }
        let fs = favs.compactMap { model.feats[$0.id] }
        let weights = favs.filter { model.feats[$0.id] != nil }.map { tasteWeight(fav: $0.fav, rating: $0.rating) }
        let profile = buildProfile(fs, total: favs.count, weights: weights, ignore: ignore)
        let ranked = rankRecs(st.pool, model.performers, hidden: st.hidden)
        let all = scoreCandidates(ranked, feats: st.candFeats, profile: profile, feedback: st.feedback, fieldWeights: userFieldWeights((model.store.kv("intel_answers")?.object ?? [:]).compactMapValues { $0.string }))
        // لا اقتراح بتطابق أقل من 70٪ (ولا مرشحة غير محلَّلة) + فلاترك
        let filter = DiscoverFilter(model.store.kv("disc_filter"))
        let scored = all.filter { $0.match >= minTasteMatch && filter.accepts($0, st.candFeats[$0.id] ?? [:]) }
            .sorted { $0.match != $1.match ? $0.match > $1.match : $0.score > $1.score }
        let pending = all.filter { $0.match < 0 }.count
        let pf = portfolio(scored)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                profileCard(profile, favs: favs.count)
                if st.pool.isEmpty {
                    Card {
                        Text("ابدأ الاكتشاف").font(Theme.font(16, .bold))
                        Text("يجمع مرشحات من StashDB (من عملن مع مفضلاتك، الوجوه الجديدة، ومن بلدانك) ومن ThePornDB، ويرتبها بذوقك.").font(Theme.font(13)).foregroundStyle(Theme.muted)
                        Button { Task { await st.refresh(model) } } label: { Label("جمع المرشحات", systemImage: "sparkles") }.buttonStyle(.borderedProminent)
                    }
                }
                statusCard(total: all.count, shown: scored.count, pending: pending)
                HStack(spacing: 10) {
                    Button { swiping = SwipeBatch(items: scored.filter { !st.saved.contains($0.id) }) } label: {
                        Label("مراجعة بالسحب (\(scored.count))", systemImage: "hand.draw.fill").font(Theme.font(14, .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 16).padding(.vertical, 10).background(Theme.gold, in: Capsule())
                    }.disabled(scored.isEmpty)
                    Button { showFilter = true } label: {
                        Label(filter.isDefault ? "فلاتر" : "فلاتر مفعّلة", systemImage: "line.3.horizontal.decrease.circle\(filter.isDefault ? "" : ".fill")").font(Theme.font(14, .semibold))
                            .padding(.horizontal, 14).padding(.vertical, 10).background(Theme.surface, in: Capsule())
                    }
                }.padding(.horizontal, 16)
                lane("جديد منذ آخر تحديث", scored.filter { st.lastNew.contains($0.id) })
                youngLane(scored.filter { $0.c.young18to21 })
                lane("اختيار اليوم", pickOfDay(scored))
                lane("ثقة عالية", pf.highConfidence)
                lane("الأقرب لذوقك (آمن)", pf.safe)
                lane("مفاجأة ذات معنى", pf.unexpected)
                lane("أرض جديدة — خارج المألوف", pf.newTerritory)
                lane("وجوه جديدة", scored.filter { $0.c.lanes.contains("debut") })
                lane("من بلدك المفضل", scored.filter { $0.c.lanes.contains("country") })
                lane("عملن مع مفضلاتك في ThePornDB", scored.filter { $0.c.lanes.contains("tpdb") })
                lane("من أحدث الإصدارات (ThePornDB)", scored.filter { $0.c.lanes.contains("tpdbnew") })
                if !st.saved.isEmpty { lane("محفوظة لاحقًا", scored.filter { st.saved.contains($0.id) }) }
                if !st.msg.isEmpty { Text(st.msg).font(Theme.font(12.5)).foregroundStyle(Theme.muted).padding(.horizontal, 16) }
            }.padding(.vertical, 12)
        }
        .background(Theme.bg)
        .navigationTitle("اكتشف")
        .toolbar {
            NavigationLink { SimulatorView(st: st, profile: profile) } label: { Image(systemName: "slider.horizontal.3") }
            NavigationLink { TasteMapView() } label: { Image(systemName: "map") }
            Button { Task { await st.refresh(model) } } label: { st.loading ? AnyView(ProgressView()) : AnyView(Image(systemName: "arrow.clockwise")) }
        }
        .onAppear { if st.pool.isEmpty { st.load(model.store) }; ignore = Set((model.store.kv("taste_ignore")?.array ?? []).compactMap { $0.string }) }
        .task { if Date().timeIntervalSince1970 - st.at > 12 * 3600 && !st.loading && !Keychain.get(APIKeyName.stash.rawValue).isEmpty { await st.refresh(model) } }
        .refreshable { await st.refresh(model) }
        .sheet(isPresented: $showFilter) { NavigationStack { DiscoverFilterView(countries: countryList) } }
        .fullScreenCover(item: $swiping) { b in SwipeDiscoverView(items: b.items) }
        .environment(st)
    }

    var countryList: [String] {
        var cc: [String: Int] = [:]
        for c in st.pool where !c.country.isEmpty { cc[c.country.uppercased(), default: 0] += 1 }
        return cc.sorted { $0.value > $1.value }.map(\.key)
    }

    /// اختيار اليوم: ثابت طوال اليوم، من المطابقات 70٪+ فقط، ومتنوع البلدان.
    func pickOfDay(_ scored: [Scored]) -> [Scored] {
        let byId = Dictionary(scored.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return dailyPick(scored.map(\.c)).compactMap { byId[$0.id] }
    }

    func statusCard(total: Int, shown: Int, pending: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(st.at == 0 ? "لم تُجمع مرشحات بعد" : "آخر تحديث \(Date(timeIntervalSince1970: st.at).formatted(.relative(presentation: .named))) · يتجدد تلقائيًا كل 12 ساعة")
                .font(Theme.font(12)).foregroundStyle(Theme.muted)
            if total > 0 {
                Text("\(shown) مطابقة 70٪ فأكثر من \(total) مرشحة\(pending > 0 ? " · \(pending) بلا بيانات كافية للحكم" : "")").font(Theme.font(12)).foregroundStyle(Theme.gold)
            }
        }.padding(.horizontal, 16)
    }

    @ViewBuilder func youngLane(_ l: [Scored]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: Route.young) {
                HStack { Text("18–21 الآن").font(Theme.font(17, .bold)); Text("(تاريخ كامل موثّق)").font(Theme.font(11)).foregroundStyle(Theme.muted); Spacer(); Text("الكل").font(Theme.font(13)); Image(systemName: "chevron.left").font(.system(size: 12)) }
            }.buttonStyle(.plain).padding(.horizontal, 16)
            if l.isEmpty { Text("لا مطابقات 70٪+ بين 18 و21 حاليًا — تتجدد تلقائيًا.").font(Theme.font(12)).foregroundStyle(Theme.muted).padding(.horizontal, 16) }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) { ForEach(l.prefix(12)) { s in NavigationLink(value: Route.candidate(s.c)) { CandCard(s: s) }.buttonStyle(.plain) } }.padding(.horizontal, 16)
                }
            }
        }
    }

    func profileCard(_ p: TasteProfile, favs: Int) -> some View {
        Card {
            HStack { Text("ملف ذوقك").font(Theme.font(17, .bold)); Spacer(); Text("\(p.analyzed) من \(favs) مفضلة").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            if !p.sufficient {
                Text("يحتاج 3 مفضلات مرتبطة بمصدر لها بيانات وصفية.").font(Theme.font(13)).foregroundStyle(Theme.muted)
            } else {
                ForEach(p.strongCats.prefix(6), id: \.field) { c in BarRow(label: "\(fieldNames[c.field] ?? c.field): \(attrLabel(c.field, c.top.key))", value: c.share, max: 1, text: "\(Int((c.share * 100).rounded()))٪") }
                ForEach(describeProfile(p).filter { !$0.contains("٪ من") }, id: \.self) { Text("• \($0)").font(Theme.font(12.5)) }
            }
            HStack {
                Button { Task { let n = await model.refreshAttributes(); model.toast = "حُدّثت بيانات \(n) ممثلة" } } label: { Label("تحديث بيانات مفضلاتك", systemImage: "arrow.down.circle") }.font(Theme.font(13))
                Spacer()
                NavigationLink { TasteSettingsView() } label: { Image(systemName: "gearshape") }
            }
            Text("من البيانات الموثّقة في StashDB وThePornDB فقط — لا شيء يُستنتج من الصور.").font(Theme.font(11)).foregroundStyle(Theme.muted)
        }.padding(.horizontal, 16)
    }

    @ViewBuilder func lane(_ title: String, _ l: [Scored]) -> some View {
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Theme.font(17, .bold)).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) { ForEach(l.prefix(12)) { s in NavigationLink(value: Route.candidate(s.c)) { CandCard(s: s) }.buttonStyle(.plain) } }.padding(.horizontal, 16)
                }
            }
        }
    }
}

struct CandCard: View {
    let s: Scored
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group { if s.c.image.isEmpty { Theme.surface } else { PhotoView(ref: s.c.image) } }.frame(width: 140, height: 186).clipShape(RoundedRectangle(cornerRadius: 14))
            Text(s.c.name).font(Theme.font(13.5, .semibold)).lineLimit(1)
            Text("\(s.match < 0 ? "—" : "\(Int((s.match * 100).rounded()))٪ تطابق") · \(s.c.country)").font(Theme.font(11)).foregroundStyle(Theme.gold)
            if let w = s.why.first { Text(w).font(Theme.font(10.5)).foregroundStyle(Theme.muted).lineLimit(2) }
        }.frame(width: 140)
    }
}

/// صفحة مرشحة: معلوماتها، أسباب الاقتراح، الاختلافات، تقييمك المتوقع، وإضافة/حفظ/ليست ذوقي.
struct CandidateScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let c: RecCand
    var st: DiscoverState { model.discover }
    @State private var busy = false

    var body: some View {
        let f = st.candFeats[c.id] ?? [:]
        let pred = f.isEmpty ? nil : predictRating(f, samples: samples(model.performers, model.feats))
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Group { if c.image.isEmpty { Theme.surface } else { PhotoView(ref: c.image) } }.frame(height: 420).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 22))
                Text(c.name).font(Theme.font(26, .bold))
                Text([c.age.map { "\($0) سنة" } ?? "", c.country, c.careerStart.map { "منذ \($0)" } ?? "", c.scenes.map { "\($0) مشهد" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(Theme.muted)
                Text(c.id.hasPrefix("tp:") ? "المصدر: ThePornDB" : "المصدر: StashDB").font(Theme.font(12)).foregroundStyle(Theme.muted)
                if !c.reasons.isEmpty { Card { Text("لماذا اقترحناها").font(Theme.font(15, .semibold)).foregroundStyle(Theme.gold); ForEach(c.reasons, id: \.self) { Text("• \($0)").font(Theme.font(13)) } } }
                if let pred {
                    Card {
                        HStack { Text("تقييمك المتوقع").font(Theme.font(15, .semibold)).foregroundStyle(Theme.gold); Spacer(); ConfidenceBadge(value: pred.confidence) }
                        HStack { Stars(value: pred.rating, size: 14); Text(String(format: "%.1f", pred.rating)).font(Theme.font(15, .bold)) }
                        ForEach(pred.reasons, id: \.self) { Text("• \($0)").font(Theme.font(12.5)) }
                        if !pred.missing.isEmpty { Text("بيانات ناقصة: \(pred.missing.joined(separator: "، "))").font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
                    }
                }
                HStack(spacing: 10) {
                    Button { Task { await add(f) } } label: { Label("إضافة لمكتبتي", systemImage: "plus.circle.fill") }.buttonStyle(.borderedProminent).disabled(busy || !c.adult)
                    Button { st.saved.insert(c.id); st.persist(model.store); model.toast = "حُفظت لاحقًا" } label: { Label("لاحقًا", systemImage: "bookmark") }.buttonStyle(.bordered)
                    Button(role: .destructive) { model.rejectCandidate(c, feats: f); dismiss() } label: { Text("ليست ذوقي") }.buttonStyle(.bordered)
                }
            }.padding(16)
        }
        .background(Theme.bg).navigationTitle(c.name).navigationBarTitleDisplayMode(.inline)
        .onAppear { if st.pool.isEmpty { st.load(model.store) } }
    }

    @MainActor func add(_ f: Features) async {
        busy = true
        model.toast = await model.addCandidate(c, feats: f)
        Haptic.success()
        busy = false
    }
}

/// ضبط التحليل: الخصائص التي تُحسب.
struct TasteSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var ignore = Set<String>()
    var body: some View {
        List {
            Section("الخصائص المحسوبة في تحليل ذوقك") {
                ForEach(catFields + numFields, id: \.self) { k in
                    Toggle(fieldNames[k] ?? k, isOn: Binding(get: { !ignore.contains(k) }, set: { if $0 { ignore.remove(k) } else { ignore.insert(k) }; try? model.store.setKV("taste_ignore", .array(ignore.sorted().map { .string($0) })) }))
                }
            }
        }
        .navigationTitle("ضبط التحليل")
        .onAppear { ignore = Set((model.store.kv("taste_ignore")?.array ?? []).compactMap { $0.string }) }
    }
}

/// محاكي «ماذا لو؟»: أوزان مؤقتة للخصائص وأثرها على الترتيب — لا يُحفظ شيء إلا إن اخترت.
struct SimulatorView: View {
    @Environment(AppModel.self) private var model
    let st: DiscoverState; let profile: TasteProfile
    @State private var w: [String: Double] = [:]
    var body: some View {
        let base = userFieldWeights((model.store.kv("intel_answers")?.object ?? [:]).compactMapValues { $0.string })
        let trial = base.merging(w) { _, b in b }
        let res = simulate(rankRecs(st.pool, model.performers, hidden: st.hidden), feats: st.candFeats, profile: profile, base: base, trial: trial)
        List {
            Section("أوزان مؤقتة (ماذا لو؟)") {
                ForEach(catFields + ["height", "age"], id: \.self) { k in
                    HStack { Text(fieldNames[k] ?? k).frame(width: 110, alignment: .leading); Slider(value: Binding(get: { w[k] ?? base[k] ?? 1 }, set: { w[k] = $0 }), in: 0...2); Text(String(format: "×%.1f", w[k] ?? base[k] ?? 1)).font(Theme.font(12)) }
                }
                Button("حفظ كأوزاني") {
                    var a = (model.store.kv("intel_answers")?.object ?? [:])
                    for (k, v) in w { a[k] = .string(v >= 1.3 ? "more" : v <= 0.6 ? "less" : "same") }
                    try? model.store.setKV("intel_answers", .object(a)); model.toast = "حُفظت"
                }.disabled(w.isEmpty)
                Button("إعادة") { w = [:] }
            }
            Section("الترتيب بعد المحاكاة") {
                if res.isEmpty { Text("اجمع المرشحات من «اكتشف» أولًا.").foregroundStyle(Theme.muted) }
                ForEach(res.prefix(25), id: \.c.id) { r in
                    HStack { Text("\(r.after + 1).").frame(width: 30); Text(r.c.name); Spacer()
                        let d = r.before - r.after
                        Text(d > 0 ? "↑\(d)" : d < 0 ? "↓\(-d)" : "—").foregroundStyle(d > 0 ? Theme.ok : d < 0 ? Theme.rose : Theme.muted)
                    }.font(Theme.font(13))
                }
            }
        }
        .navigationTitle("ماذا لو؟")
    }
}

/// خريطة الذوق: مفضلاتك في بعدين (تحليل المكوّنات الرئيسية) — المتقاربات خصائصًا متقاربات في الخريطة.
struct TasteMapView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ps = model.performers.filter { ($0.fav || $0.rating >= 4) && model.feats[$0.id] != nil }
        let pts = tasteMap(ps.map { model.feats[$0.id]! })
        let years = tasteOverTime(model.performers, model.works, model.feats)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if ps.count < 3 { EmptyStateView(icon: "map", title: "لا تكفي البيانات", message: "تحتاج 3 مفضلات لها بيانات وصفية.").frame(height: 300) }
                else {
                    GeometryReader { geo in
                        ZStack {
                            ForEach(ps.indices, id: \.self) { i in
                                NavigationLink(value: Route.performer(ps[i].id)) { Avatar(p: ps[i], size: 34) }
                                    .position(x: geo.size.width / 2 + CGFloat(pts[i].0) * (geo.size.width / 2 - 24), y: geo.size.height / 2 + CGFloat(pts[i].1) * (geo.size.height / 2 - 24))
                            }
                        }
                    }.frame(height: 380).background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
                }
                Text("ذوقك عبر الزمن").font(Theme.font(17, .bold))
                ForEach(years, id: \.year) { y in
                    Card {
                        Text("\(y.year)").font(Theme.font(15, .bold)).foregroundStyle(Theme.gold)
                        Text("أضفت \(y.added) · شاهدت \(y.watched)").font(Theme.font(12.5))
                        if !y.traits.isEmpty { Text("الغالب: " + y.traits.joined(separator: "، ")).font(Theme.font(12.5)) }
                        if !y.studios.isEmpty { Text("استوديوهات: " + y.studios.joined(separator: "، ")).font(Theme.font(12)).foregroundStyle(Theme.muted) }
                    }
                }
            }.padding(16)
        }.background(Theme.bg).navigationTitle("خريطة الذوق")
    }
}

struct SwipeBatch: Identifiable { let id = UUID(); let items: [Scored] }
