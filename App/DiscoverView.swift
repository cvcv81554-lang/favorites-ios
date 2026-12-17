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
    /// يزيد مع كل تفاعل محفوظ (حفظ/إخفاء/تعلّم) — لإعادة حساب الترتيب في الخلفية.
    /// إصدار طريقة الجمع — رفعه يعيد جمع المرشحات تلقائيًا بعد تحديث التطبيق.
    static let version = 5
    var revision = 0
    var loaded = false
    /// مرات ظهور كل مرشحة (n) وآخر ظهور (t) — لتبريد التكرار.
    var seen: [String: [String: Double]] = [:]
    var seenRevision = 0
    @ObservationIgnored private var sessionSeen = Set<String>()
    @ObservationIgnored private var unsavedSeen = 0
    /// تشخيص آخر تحديث (للبطاقة «لماذا لا تظهر اقتراحات؟»).
    var diag: [String: Int] = [:]

    /// تسجيل ظهور مرة واحدة لكل جلسة.
    func markSeen(_ id: String, _ s: Store) {
        guard sessionSeen.insert(id).inserted else { return }
        var v = seen[id] ?? [:]
        v["n"] = (v["n"] ?? 0) + 1; v["t"] = Date().timeIntervalSince1970
        seen[id] = v
        unsavedSeen += 1
        if unsavedSeen >= 12 { persistSeen(s) }
    }
    /// يحفظ سجل الظهور (آخر 60 يومًا) ويُطلق إعادة الترتيب — عند مغادرة «اكتشف» لا أثناء التصفح.
    func persistSeen(_ s: Store, recompute: Bool = false) {
        let cut = Date().timeIntervalSince1970 - 60 * 86400
        seen = seen.filter { ($0.value["t"] ?? 0) >= cut }
        try? s.setKV("rec_seen", .object(seen.mapValues { .object($0.mapValues { .double($0) }) }))
        unsavedSeen = 0
        if recompute { seenRevision += 1 }
    }

    func load(_ s: Store) {
        loaded = true
        pool = (s.kv("rec_pool")?.array ?? []).compactMap { RecCand(json: $0) }
        at = s.kv("rec_pool_at")?.number ?? 0
        candFeats = (s.kv("cand_attrs")?.object ?? [:]).compactMapValues { $0.object.map { featuresOf($0) } }
        feedback = (s.kv("rec_fb")?.object ?? [:]).compactMapValues { $0.number }
        hidden = Set((s.kv("rec_hidden")?.array ?? []).compactMap { $0.string }); saved = Set((s.kv("rec_saved")?.array ?? []).compactMap { $0.string })
        firstSeen = (s.kv("rec_first")?.object ?? [:]).compactMapValues { $0.number }
        lastNew = Set((s.kv("rec_last_new")?.array ?? []).compactMap { $0.string })
        seen = (s.kv("rec_seen")?.object ?? [:]).compactMapValues { $0.object?.compactMapValues { $0.number } }
        youngVerify = (s.kv("young_verify")?.object ?? [:]).compactMapValues { $0.string }
    }
    func persist(_ s: Store) {
        revision += 1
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
        // بيانات مفضلاتك أولًا (بدونها يبقى ملف الذوق فارغًا وتختفي كل النسب) — تُجلب تلقائيًا الآن
        let favLinked = m.performers.filter { !$0.isMinor && ($0.fav || $0.rating >= 4) && (!$0.stashIds.isEmpty || !$0.pdbIds.isEmpty) }
        if favLinked.contains(where: { m.feats[$0.id] == nil }) {
            msg = "جلب بيانات مفضلاتك…"
            _ = await m.refreshAttributes(limit: 40)
        }
        firstSeen = (m.store.kv("rec_first")?.object ?? [:]).compactMapValues { $0.number }
        let all = favLinked.flatMap { p in p.stashIds.prefix(1).map { ($0, seedWeight(p)) } }.sorted { $0.1 > $1.1 }
        var cursor = m.store.kv("rec_seed_cursor")?.int ?? 0
        var seeds = Array(all.prefix(6))
        let rest = Array(all.dropFirst(6))
        if !rest.isEmpty { for k in 0..<min(8, rest.count) { seeds.append(rest[(cursor + k) % rest.count]) }; cursor = (cursor + 8) % rest.count }
        var cc: [String: Int] = [:]; for p in favLinked where !p.country.isEmpty { cc[p.country.uppercased(), default: 0] += 1 }
        do {
            let hasStash = !Keychain.get(APIKeyName.stash.rawValue).isEmpty
            let hasTP = !Keychain.get(APIKeyName.tpdb.rawValue).isEmpty
            guard hasStash || hasTP else { msg = "اربط StashDB أو ThePornDB من الإعدادات"; return }
            var l: [RecCand] = []
            var cache = m.store.kv("cand_attrs")?.object ?? [:]
            var missing: [String] = []
            async let recentTP: [RecCand] = hasTP ? TPDB.recentPerformers(pages: 2) : []
            if hasStash {
                do {
                    let result = try await StashDB.recPoolFull(seeds: seeds, countries: cc.sorted { $0.value > $1.value }.map(\.key)) { x in Task { @MainActor in if self.loading { self.msg = x } } }
                    l = result.cands.filter { $0.adult && $0.country.uppercased() != "JP" }
                    for (id, d) in result.attrs { cache[id] = .object(d) }
                } catch { missing.append("StashDB") }
            }
            var tpUsed = 0
            if hasTP {
                msg = "أجمع ترشيحات ThePornDB…"
                var remote = await recentTP
                let linked = favLinked.filter { !$0.pdbIds.isEmpty && !$0.isMinor }.sorted { seedWeight($0) > seedWeight($1) }
                let seedsTP = linked.prefix(8).compactMap { p -> (String, String)? in
                    guard let id = p.pdbIds.first else { return nil }
                    return (id, p.stashIds.first ?? p.id)
                }
                let batches = await boundedMap(seedsTP, limit: 3) { seed in
                    await Self.related(seed.0, seed: seed.1)
                }
                tpUsed = batches.filter { !$0.isEmpty }.count
                remote += batches.flatMap { $0 }
                if remote.isEmpty { missing.append("ThePornDB") }
                var positions = Dictionary(l.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
                var identities: [String: Int] = [:]
                for (i, c) in l.enumerated() where c.birth.count == 10 { identities[norm(c.name) + "|" + c.birth] = i }
                for c in remote where c.adult && c.country.uppercased() != "JP" {
                    let identity = norm(c.name) + "|" + c.birth
                    if let i = positions[c.id] ?? identities[identity] {
                        l[i].withSeeds.formUnion(c.withSeeds)
                        l[i].lanes.formUnion(c.lanes)
                    } else {
                        positions[c.id] = l.count
                        if c.birth.count == 10 { identities[identity] = l.count }
                        l.append(c)
                    }
                }
            }
            try Task.checkCancellation()
            guard !l.isEmpty else { msg = "ما وصلنا ترشيحات موثّقة. تأكد من اتصال المصادر وجرّب التحديث"; return }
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
            let targets = ranked.filter { hasTP && $0.id.hasPrefix("tp:") && cache[$0.id] == nil }.prefix(18)
            let profiles = await boundedMap(Array(targets), limit: 3) { c -> (String, JSONObject?) in
                guard !Task.isCancelled, let tp = try? await TPDB.performer(String(c.id.dropFirst(3))) else { return (c.id, nil) }
                let d = tpdbAsStash(tp)
                guard "tp:" + (tp["id"]?.text ?? "") == c.id, let birth = d["birth_date"]?.text, !birth.isEmpty else { return (c.id, nil) }
                if !adultOk(["birth": .string(birth)]) || birthAgreement(c.birth, birth) == false { return (c.id, [:]) }
                return (c.id, d)
            }
            try Task.checkCancellation()
            for (id, attributes) in profiles {
                guard let d = attributes else { continue }
                if d.isEmpty { hidden.insert(id); pool.removeAll { $0.id == id } }
                else { cache[id] = .object(d) }
            }
            let keep = Set(pool.map(\.id))
            cache = cache.filter { keep.contains($0.key) }
            try? m.store.setKV("rec_pool", .array(pool.map(\.json))); try? m.store.setKV("rec_pool_at", .double(at)); try? m.store.setKV("rec_ver", .double(Double(Self.version)))
            try? m.store.setKV("cand_attrs", .object(cache))
            try? m.store.setKV("rec_first", .object(firstSeen.filter { keep.contains($0.key) }.mapValues { .double($0) }))
            try? m.store.setKV("rec_seed_cursor", .int(Int64(cursor)))
            try? m.store.setKV("rec_last_new", .array(lastNew.sorted().map { .string($0) }))
            candFeats = cache.compactMapValues { $0.object.map { featuresOf($0) } }
            msg = "التحقق من أعمار 18–21 من مصدر ثانٍ…"
            if hasTP { await verifyYoung(m) }
            persist(m.store)
            diag = ["favs": m.performers.filter { $0.fav || $0.rating >= 4 }.count, "favData": favLinked.filter { m.feats[$0.id] != nil }.count,
                    "favLinked": favLinked.count, "stashSeeds": seeds.count, "tpdbSeeds": tpUsed, "pool": pool.count,
                    "analyzed": pool.filter { candFeats[$0.id] != nil }.count]
            m.derived.refresh(m, force: true)
            msg = missing.isEmpty ? "" : "ما وصلنا تحديث من " + missing.joined(separator: " و")
        } catch { msg = "توقّف التحديث، جرّب مرة ثانية" }
    }

    /// 18–21: نتحقق من تاريخ الميلاد في ThePornDB أيضًا. اختلاف التاريخين ⇒ تُستبعد من القسم؛ تطابقهما ⇒ «مؤكد من مصدرين».
    /// (kv: young_verify = {id: "2" مؤكد | "1" مصدر واحد | "x" متعارض}). البوابة الأساسية لا تتغير.
    // Use dates supplied with the cast before admitting anyone to the pool.
    nonisolated static func related(_ id: String, seed: String) async -> [RecCand] {
        guard let key = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let page = try? await TPDB.get("/performers/\(key)/scenes?page=1&per_page=50") else { return [] }
        var result: [String: RecCand] = [:]
        var missing = Set<String>()
        for scene in page["data"]?.array ?? [] {
            for person in scene["performers"]?.array ?? [] {
                let p = person["parent"]?.object ?? person.object ?? [:]
                let extras = p["extras"]?.object ?? person["extras"]?.object ?? person["extra"]?.object ?? [:]
                guard let other = p["id"]?.text, !other.isEmpty, other != id else { continue }
                let gender = extras["gender"]?.text.lowercased() ?? ""
                let birth = extras["birthday"]?.text ?? ""
                if !birth.isEmpty && !adultOk(["birth": .string(birth)]) { continue }
                if gender.isEmpty || (gender == "female" && birth.isEmpty) { missing.insert(other); continue }
                guard gender == "female", let name = p["name"]?.text, !name.isEmpty else { continue }
                var c = RecCand(id: "tp:" + other, name: name, birth: birth,
                                country: extras["birthplace_code"]?.text ?? "", image: p["image"]?.text ?? "")
                c.withSeeds.insert(seed)
                c.lanes.insert("tpdb")
                result[other] = c
            }
        }
        for other in missing.sorted().filter({ result[$0] == nil }).prefix(3) {
            guard var c = await TPDB.verifiedProfile(other) else { continue }
            c.withSeeds.insert(seed)
            c.lanes.insert("tpdb")
            result[other] = c
        }
        return Array(result.values)
    }

    @MainActor func verifyYoung(_ m: AppModel) async {
        var v = (m.store.kv("young_verify")?.object ?? [:]).compactMapValues { $0.string }
        let young = pool.filter { $0.young18to21 && !$0.id.hasPrefix("tp:") && v[$0.id] == nil }.prefix(30)
        let checks = await boundedMap(Array(young), limit: 3) { c -> (String, String?) in
            guard !Task.isCancelled, let l = try? await TPDB.search(c.name) else { return (c.id, nil) }
            let same = l.filter { norm($0.name) == norm(c.name) && !$0.birth.isEmpty }
            let agree = same.compactMap { birthAgreement(c.birth, $0.birth) }
            return (c.id, agree.contains(true) ? "2" : agree.contains(false) ? "x" : "1")
        }
        for (id, check) in checks { if let check { v[id] = check } }
        for c in pool where c.young18to21 && c.id.hasPrefix("tp:") && v[c.id] == nil { v[c.id] = "1" }
        youngVerify = v
        try? m.store.setKV("young_verify", .object(v.mapValues { .string($0) }))
    }
    var youngVerify: [String: String] = [:]
}

struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @State private var ignore = Set<String>()
    @State private var showFilter = false
    @State private var swiping: SwipeBatch?
    @State private var showDiag = false
    /// «70٪ فأكثر فقط» — اختياري الآن؛ الافتراضي ترتيب كامل من الأعلى للأقل مع النسبة على كل مرشحة.
    @AppStorage("disc_only70") private var only70 = false
    var st: DiscoverState { model.discover }

    var body: some View {
        let favs = model.performers.filter { $0.fav || $0.rating >= 4 }
        // الترتيب والملف يُحسبان في الخلفية (Derived) — هنا القراءة فقط
        let profile = model.derived.profile
        let all = model.derived.scored
        // فلاترك + (اختياريًا) حد 70٪. الترتيب من الخلفية (هجين ومتنوع) يبقى كما هو.
        let _ = st.revision
        let filter = DiscoverFilter(model.store.kv("disc_filter"))
        let scored = all.filter { (!only70 || $0.match >= minTasteMatch) && filter.accepts($0, st.candFeats[$0.id] ?? [:]) }
        let pending = all.filter { $0.match < 0 }.count
        let strong = all.filter { $0.match >= minTasteMatch }.count
        let young = scored.filter { $0.c.young18to21 && st.youngVerify[$0.id] != "x" }
        let shelves = sections(scored, young: young)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                profileCard(profile, favs: favs.count)
                HStack(spacing: 10) {
                    discoverTile("ثنائيات تتمناها", "person.2.wave.2", "\(model.derived.today.dreams.count) ثنائي") { AnyView(DreamPairsView()) }
                    discoverTile("خمّن مين", "questionmark.circle.fill", "لعبة من صورك") { AnyView(GuessGameView()) }
                }.padding(.horizontal, 16)
                if st.pool.isEmpty {
                    Card {
                        Text("ابدأ الاكتشاف").font(Theme.font(16, .bold))
                        Text("يجمع مرشحات من StashDB (من عملن مع مفضلاتك، الوجوه الجديدة، ومن بلدانك) ومن ThePornDB، ويرتبها بذوقك.").font(Theme.font(13)).foregroundStyle(Theme.muted)
                        Button { Task { await st.refresh(model) } } label: { Label("جمع المرشحات", systemImage: "person.2.badge.plus") }.buttonStyle(.borderedProminent)
                    }
                }
                statusCard(total: all.count, shown: scored.count, pending: pending, strong: strong)
                if showDiag || (model.derived.ready && scored.count < 6) { diagCard(profile, shown: scored.count) }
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
                if scored.isEmpty && !all.isEmpty {
                    Button("صفّر الفلاتر واعرض الترشيحات") {
                        only70 = false
                        try? model.store.setKV("disc_filter", DiscoverFilter().json)
                        st.revision += 1
                        model.derived.refresh(model, force: true)
                    }.buttonStyle(.bordered)
                }
                youngLane(young)
                ForEach(shelves, id: \.title) { shelf in lane(shelf.title, shelf.items) }
                if !st.msg.isEmpty { Text(st.msg).font(Theme.font(12.5)).foregroundStyle(Theme.muted).padding(.horizontal, 16) }
            }.padding(.vertical, 12)
        }
        .accessibilityIdentifier("discover.scroll")
        .background(Theme.bg)
        .navigationTitle("اكتشف")
        .toolbar {
            NavigationLink { SimulatorView(st: st, profile: profile).themedScreen() } label: { Image(systemName: "slider.horizontal.3") }
            NavigationLink { TasteMapView().themedScreen() } label: { Image(systemName: "map") }
            Button { Task { await st.refresh(model) } } label: { st.loading ? AnyView(ProgressView()) : AnyView(Image(systemName: "arrow.clockwise")) }
        }
        .onAppear { if st.pool.isEmpty { st.load(model.store) }; ignore = Set((model.store.kv("taste_ignore")?.array ?? []).compactMap { $0.string }) }
        .onDisappear { st.persistSeen(model.store, recompute: true) }
        .task {
            // تحديث تلقائي كل 12 ساعة — وفورًا أول مرة بعد تحديث التطبيق (المرشحات القديمة جُمعت بلا بذور ThePornDB ولا تحقق 18–21)
            let stale = Date().timeIntervalSince1970 - st.at > 12 * 3600 || (model.store.kv("rec_ver")?.number ?? 0) < Double(DiscoverState.version)
            if (stale || st.pool.isEmpty) && !st.loading && (!Keychain.get(APIKeyName.stash.rawValue).isEmpty || !Keychain.get(APIKeyName.tpdb.rawValue).isEmpty) { await st.refresh(model) }
        }
        .refreshable { await st.refresh(model) }
        .sheet(isPresented: $showFilter, onDismiss: { st.revision += 1 }) { NavigationStack { DiscoverFilterView(countries: countryList) } }
        .fullScreenCover(item: $swiping) { b in SwipeDiscoverView(items: b.items) }
        .environment(st)
    }

    var countryList: [String] {
        var cc: [String: Int] = [:]
        for c in st.pool where !c.country.isEmpty { cc[c.country.uppercased(), default: 0] += 1 }
        return cc.sorted { $0.value > $1.value }.map(\.key)
    }

    struct SuggestionSection {
        let title: String
        let items: [Scored]
    }

    func sections(_ scored: [Scored], young: [Scored]) -> [SuggestionSection] {
        var used = Set(young.map(\.id))
        var shelves: [SuggestionSection] = []
        func take(_ title: String, _ candidates: [Scored], count: Int = 10) {
            var items: [Scored] = []
            for candidate in candidates where used.insert(candidate.id).inserted {
                items.append(candidate)
                if items.count == count { break }
            }
            if !items.isEmpty { shelves.append(SuggestionSection(title: title, items: items)) }
        }
        take("حفظتها لبعدين", scored.filter { st.saved.contains($0.id) })
        let remaining = scored.filter { !used.contains($0.id) }
        let pf = portfolio(remaining)
        take("الأقرب لذوقك", pf.highConfidence + pf.safe, count: 6)
        take("اختيار اليوم", pickOfDay(remaining), count: 6)
        take("جديد عليك", remaining.filter { st.lastNew.contains($0.id) })
        take("اشتغلوا مع مفضلاتك", remaining.filter { !$0.c.withSeeds.isEmpty })
        take("جرّب شي مختلف", pf.unexpected + pf.newTerritory)
        take("وجوه جديدة", remaining.filter { $0.c.lanes.contains("debut") })
        take("من بلدك المفضّل", remaining.filter { $0.c.lanes.contains("country") })
        take("من أحدث إصدارات ThePornDB", remaining.filter { $0.c.lanes.contains("tpdbnew") })
        take("ترشيحات ثانية", remaining, count: 12)
        return shelves
    }

    /// اختيار اليوم: ثابت طوال اليوم، من المطابقات 70٪+ فقط، ومتنوع البلدان.
    func pickOfDay(_ scored: [Scored]) -> [Scored] {
        let byId = Dictionary(scored.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return dailyPick(scored.map(\.c)).compactMap { byId[$0.id] }
    }

    func statusCard(total: Int, shown: Int, pending: Int, strong: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(st.at == 0 ? "لم تُجمع مرشحات بعد" : "آخر تحديث \(Date(timeIntervalSince1970: st.at).formatted(.relative(presentation: .named))) · يتجدد تلقائيًا كل 12 ساعة")
                .font(Theme.font(12)).foregroundStyle(Theme.muted)
            if total > 0 {
                Text("\(shown) معروضة من \(total) مرشحة · \(strong) منها 70٪ فأكثر\(pending > 0 ? " · \(pending) بلا دليل كافٍ" : "")").font(Theme.font(12)).foregroundStyle(Theme.gold)
            }
            HStack {
                Toggle("70٪ فأكثر فقط", isOn: $only70).font(Theme.font(12.5)).fixedSize()
                Spacer()
                Button(showDiag ? "إخفاء التشخيص" : "تشخيص") { showDiag.toggle() }.font(Theme.font(12.5))
            }
        }.padding(.horizontal, 16)
    }

    /// «لماذا لا تظهر اقتراحات؟» — أين تنقطع السلسلة بالأرقام.
    func diagCard(_ p: TasteProfile, shown: Int) -> some View {
        let d = st.diag
        let favs = model.performers.filter { $0.fav || $0.rating >= 4 }
        let linked = favs.filter { !$0.stashIds.isEmpty || !$0.pdbIds.isEmpty }.count
        let analyzed = st.pool.filter { st.candFeats[$0.id] != nil }.count
        return Card {
            Text("تشخيص الاقتراحات").font(Theme.font(15, .semibold))
            diagRow("مفضلاتك (مفضلة أو 4+)", "\(favs.count)", favs.count >= 3)
            diagRow("مرتبطة بمصدر", "\(linked)", linked >= 3)
            diagRow("لها بيانات موثّقة (ملف الذوق)", "\(p.analyzed)", p.sufficient)
            diagRow("بذور StashDB / ThePornDB (آخر تحديث)", "\(d["stashSeeds"] ?? 0) / \(d["tpdbSeeds"] ?? 0)", (d["stashSeeds"] ?? 0) + (d["tpdbSeeds"] ?? 0) > 0 || st.at == 0)
            diagRow("المرشحات المجموعة", "\(st.pool.count)", st.pool.count > 0)
            diagRow("منها محلَّلة الصفات", "\(analyzed)", analyzed > 0)
            diagRow("مستبعدة مؤقتًا (تكررت بلا تفاعل)", "\(model.derived.cooledCount)", true)
            diagRow("معروضة الآن", "\(shown)", shown > 0)
            if !st.msg.isEmpty { Text(st.msg).font(Theme.font(12)).foregroundStyle(Theme.rose) }
            if !p.sufficient { Text("الحل: افتح 3 مفضلات على الأقل ← «تحديث من المصدرين»، أو اضغط «تحديث بيانات مفضلاتك».").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            else if st.pool.isEmpty { Text("الحل: اسحب للأسفل لجمع المرشحات (يحتاج مفتاح StashDB).").font(Theme.font(12)).foregroundStyle(Theme.muted) }
        }.padding(.horizontal, 16)
    }
    func diagRow(_ k: String, _ v: String, _ ok: Bool) -> some View {
        HStack { Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(ok ? Theme.ok : Theme.rose).font(.system(size: 13)); Text(k).font(Theme.font(12.5)); Spacer(); Text(v).font(Theme.font(12.5, .semibold)) }
    }

    @ViewBuilder func youngLane(_ l: [Scored]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: Route.young) {
                HStack { Text("18–21 الآن").font(Theme.font(17, .bold)); Text("(تاريخ كامل موثّق)").font(Theme.font(11)).foregroundStyle(Theme.muted); Spacer(); Text("الكل").font(Theme.font(13)); Image(systemName: "chevron.forward").font(.system(size: 12)) }
            }.buttonStyle(.plain).padding(.horizontal, 16)
            if l.isEmpty { Text("ما فيه ترشيحات بتاريخ كامل تطابق فلاترك الحين.").font(Theme.font(12)).foregroundStyle(Theme.muted).padding(.horizontal, 16) }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) { ForEach(l.prefix(12)) { s in NavigationLink(value: Route.candidate(s.c)) { CandCard(s: s) }.buttonStyle(.plain) } }.padding(.horizontal, 16)
                }
            }
        }
    }

    func discoverTile(_ title: String, _ icon: String, _ sub: String, _ dest: @escaping () -> AnyView) -> some View {
        NavigationLink { dest().themedScreen() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.gold)
                Text(title).font(Theme.font(14, .bold)).foregroundStyle(.primary)
                Text(sub).font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
        }.buttonStyle(.plain)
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
                NavigationLink(value: Route.taste) { Text("الملف الكامل").font(Theme.font(13, .semibold)) }
                NavigationLink { TasteSettingsView().themedScreen() } label: { Image(systemName: "gearshape") }
            }
            Text("من البيانات الموثّقة في StashDB وThePornDB فقط — لا شيء يُستنتج من الصور.").font(Theme.font(11)).foregroundStyle(Theme.muted)
        }.padding(.horizontal, 16)
    }

    @ViewBuilder func lane(_ title: String, _ l: [Scored]) -> some View {
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Theme.font(17, .bold)).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) { ForEach(l.prefix(12)) { s in NavigationLink(value: Route.candidate(s.c)) { CandCard(s: s) }.buttonStyle(.plain).onAppear { st.markSeen(s.id, model.store) } } }.padding(.horizontal, 16)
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
            if let w = s.why.first ?? s.c.reasons.first { Text(w).font(Theme.font(10.5)).foregroundStyle(Theme.muted).lineLimit(2) }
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
                if !c.reasons.isEmpty { Card { Text("لماذا اقترحناها").font(Theme.font(15, .semibold)); ForEach(c.reasons, id: \.self) { Text("• \($0)").font(Theme.font(13)) } } }
                if let pred {
                    Card {
                        HStack { Text("تقييمك المتوقع").font(Theme.font(15, .semibold)); Spacer(); ConfidenceBadge(value: pred.confidence) }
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
                    Toggle(fieldNames[k] ?? k, isOn: Binding(get: { !ignore.contains(k) }, set: { if $0 { ignore.remove(k) } else { ignore.insert(k) }; try? model.store.setKV("taste_ignore", .array(ignore.sorted().map { .string($0) })); model.derived.refresh(model, force: true) }))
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
                    try? model.store.setKV("intel_answers", .object(a)); model.derived.refresh(model, force: true); model.toast = "حُفظت"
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
                if ps.count < 3 { EmptyStateView(icon: "map", title: "لا تكفي البيانات", message: "تحتاج 3 مفضلات لها بيانات وصفية (عندك \(ps.count)). أجيبها لك من المصادر؟", actionTitle: "حدّث بيانات مفضلاتك") { Task { let n = await model.refreshAttributes(); model.flash("حُدّثت بيانات \(n) ممثلة") } }.frame(height: 340) }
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
                        Text("\(y.year)").font(Theme.font(15, .bold))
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
