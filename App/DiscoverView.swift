import SwiftUI
import FavCore

/// حالة الاكتشاف: مرشحات من StashDB (+ من عملن مع مفضلاتك في ThePornDB)، خصائصها، تعلّمك، ومن أخفيت/حفظت.
@Observable
final class DiscoverState {
    var pool: [RecCand] = []
    var candFeats: [String: Features] = [:]
    /// استوديوهات المرشحة ووسوم مشاهدها (من cand_attrs) — لأسباب مثل «تقيّم أعمال X عالي».
    var candExtra: [String: CandExtra] = [:]
    /// أخطاء آخر تحديث لكل مصدر (مفتاح غير صالح، شبكة…) — تُعرض كما هي.
    var errors: [String] = []
    var feedback: [String: Double] = [:]
    var hidden = Set<String>()
    var saved = Set<String>()
    var at: Double = 0
    var msg = ""
    var loading = false
    /// يزيد مع كل تفاعل محفوظ (حفظ/إخفاء/تعلّم) — لإعادة حساب الترتيب في الخلفية.
    /// إصدار طريقة الجمع — رفعه يعيد جمع المرشحات تلقائيًا بعد تحديث التطبيق.
    static let version = 6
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
        let attrs = s.kv("cand_attrs")?.object ?? [:]
        candFeats = attrs.compactMapValues { $0.object.map { featuresOf($0) } }
        candExtra = attrs.compactMapValues { $0.object.map { candExtraOf($0) } }
        feedback = (s.kv("rec_fb")?.object ?? [:]).compactMapValues { $0.number }
        hidden = Set((s.kv("rec_hidden")?.array ?? []).compactMap { $0.string }); saved = Set((s.kv("rec_saved")?.array ?? []).compactMap { $0.string })
        hidden.formUnion(Ignored(json: s.kv("ignored")).suggestionIds)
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
    /// يكمل لو تركت الشاشة: كان الدخول على مرشحة أثناء التحديث يلغيه، فيضيع اللي انجمع ويطلع «توقّف التحديث».
    @MainActor func refresh(_ m: AppModel) async {
        guard !loading else { return }
        await Task { @MainActor in await self.collect(m) }.value
    }
    @MainActor private func collect(_ m: AppModel) async {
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
            guard hasStash || hasTP else { msg = "أضف مفتاح StashDB أو ThePornDB من «المزيد ← المفاتيح»"; return }
            errors = []
            var l: [RecCand] = []
            var cache = m.store.kv("cand_attrs")?.object ?? [:]
            var missing: [String] = []
            async let recentTP: [RecCand] = hasTP ? TPDB.recentPerformers(pages: 2) : []
            if hasStash {
                do {
                    let result = try await StashDB.recPoolFull(seeds: seeds, countries: cc.sorted { $0.value > $1.value }.map(\.key)) { x in Task { @MainActor in if self.loading { self.msg = x } } }
                    l = result.cands.filter { $0.adult && $0.country.uppercased() != "JP" }
                    for (id, d) in result.attrs { cache[id] = .object(Self.keepScenes(d, cache[id])) }
                } catch { missing.append("StashDB"); errors.append("StashDB: " + error.localizedDescription) }
                // مسارات ذوقك (شعر/عرق/صدر تحبه، استوديوهاتك، 18–21، الأشهر) — كل تحديث يجيب الصفحة التالية
                if missing.isEmpty {
                    msg = "أدور على وجوه تناسب ذوقك…"
                    let taste = m.derived.ready ? m.derived.taste : buildTasteModel(m.tasteInputs())
                    var sids = (m.store.kv("disc_studio_ids")?.object ?? [:]).compactMapValues { $0.string }
                    for t in taste.likes.filter({ $0.field == "st" }).prefix(2) where sids[t.key] == nil {
                        if let id = await StashDB.studioId(named: t.label) { sids[t.key] = id }
                    }
                    try? m.store.setKV("disc_studio_ids", .object(sids.mapValues { .string($0) }))
                    var pages = (m.store.kv("disc_pages")?.object ?? [:]).compactMapValues { $0.int }
                    let lanes = StashDB.discoverLanes(taste, studioIds: sids)
                    var laneErr = 0
                    for lane in lanes {
                        try Task.checkCancellation()
                        let page = min(max(1, pages[lane.id] ?? 1), lane.maxPages)
                        do {
                            let list = try await StashDB.lanePage(lane, page: page)
                            pages[lane.id] = list.count < 40 || page >= lane.maxPages ? 1 : page + 1
                            var known = Dictionary(l.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
                            for p in list {
                                guard let c = discoverCandidate(p, lane: lane.lane) else { continue }
                                cache[c.id] = .object(Self.keepScenes(p, cache[c.id]))
                                if let i = known[c.id] { l[i].lanes.insert(lane.lane) } else { known[c.id] = l.count; l.append(c) }
                            }
                        } catch { laneErr += 1 }
                    }
                    if laneErr == lanes.count && !lanes.isEmpty { errors.append("StashDB: ما ردّت مسارات الذوق، جرّب بعدين") }
                    try? m.store.setKV("disc_pages", .object(pages.mapValues { .int(Int64($0)) }))
                }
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
                if remote.isEmpty { missing.append("ThePornDB"); errors.append("ThePornDB: ما وصلنا شي — تأكد من المفتاح أو الشبكة") }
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
            // وسوم واستوديوهات مشاهد الأقرب (StashDB، حتى 24، تُحفظ 14 يومًا)
            if hasStash {
                msg = "أحلل مشاهد المرشحات…"
                let nowMs = Date().timeIntervalSince1970
                let need = ranked.filter { c in
                    guard !c.id.hasPrefix("tp:") else { return false }
                    let t = cache[c.id]?["_tt"]?.number ?? 0
                    return nowMs - t > 14 * 86400
                }.prefix(24).map(\.id)
                let sums = await boundedMap(Array(need), limit: 3) { id -> (String, [String], [String])? in
                    guard !Task.isCancelled, let s = await StashDB.sceneSummary(id) else { return nil }
                    return (id, s.tags, s.studios)
                }
                for case let (id, tags, studios)? in sums {
                    var o = cache[id]?.object ?? [:]
                    o["_tg"] = .array(tags.map { .string($0) }); o["_st"] = .array(studios.map { .string($0) }); o["_tt"] = .double(nowMs)
                    cache[id] = .object(o)
                }
            }
            let keep = Set(pool.map(\.id))
            cache = cache.filter { keep.contains($0.key) }
            // ترميز وكتابة مئات السجلات وتحويلها لصفات: خارج خيط الواجهة (كانت توقف التمرير لحظة نهاية التحديث)
            let store = m.store, snapPool = pool, snapAt = at, snapCache = cache, snapFirst = firstSeen.filter { keep.contains($0.key) }
            let (newFeats, newExtra) = await Task.detached(priority: .utility) { () -> ([String: Features], [String: CandExtra]) in
                try? store.setKV("rec_pool", .array(snapPool.map(\.json))); try? store.setKV("rec_pool_at", .double(snapAt)); try? store.setKV("rec_ver", .double(Double(Self.version)))
                try? store.setKV("cand_attrs", .object(snapCache))
                try? store.setKV("rec_first", .object(snapFirst.mapValues { .double($0) }))
                return (snapCache.compactMapValues { $0.object.map { featuresOf($0) } }, snapCache.compactMapValues { $0.object.map { candExtraOf($0) } })
            }.value
            try? m.store.setKV("rec_seed_cursor", .int(Int64(cursor)))
            try? m.store.setKV("rec_last_new", .array(lastNew.sorted().map { .string($0) }))
            candFeats = newFeats
            candExtra = newExtra
            msg = "التحقق من أعمار 18–21 من مصدر ثانٍ…"
            if hasTP { await verifyYoung(m) }
            persist(m.store)
            diag = ["favs": m.performers.filter { $0.fav || $0.rating >= 4 }.count, "favData": favLinked.filter { m.feats[$0.id] != nil }.count,
                    "favLinked": favLinked.count, "stashSeeds": seeds.count, "tpdbSeeds": tpUsed, "pool": pool.count,
                    "analyzed": pool.filter { candFeats[$0.id] != nil }.count]
            m.derived.refresh(m, force: true)
            msg = missing.isEmpty ? "" : "ما وصلنا تحديث من " + missing.joined(separator: " و")
        } catch { msg = "توقّف التحديث، جرّب مرة ثانية"; errors.append(error.localizedDescription) }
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

    /// سجل جديد للمرشحة مع إبقاء ملخص مشاهدها المحفوظ (_tg/_st/_tt) حتى لا يُعاد طلبه كل تحديث.
    static func keepScenes(_ d: JSONObject, _ old: JSONValue?) -> JSONObject {
        var o = d
        if let prev = old?.object { for k in ["_tg", "_st", "_tt"] { if let v = prev[k] { o[k] = v } } }
        return o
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

extension AppModel {
    /// مدخلات ملف «ذوقك»: المكتبة، الأعمال، صفاتها، سجل المشغّل (كمّلت/تخطيت) والمقاطع اللي عجبتك.
    @MainActor func tasteInputs() -> TasteInputs {
        let hist = WatchHistory.shared.entries.values.map {
            TasteWatch(performerIds: $0.item.performerIds, workKey: $0.item.workKey, pos: $0.pos, len: $0.len, done: $0.done, updated: $0.updated)
        }
        let aff = reelSig.aff.filter { !$0.key.hasPrefix("d") }
        var i = TasteInputs(performers: performers, works: works, feats: feats, history: hist, clipLiked: Set(reelLiked(reelSig)), clipAff: aff)
        i.played = sitePlayed()
        return i
    }
    /// اللي شغّله من المواقع هنا وعلى التلفزيون (`siteData.played`، docs/PLAN-NEXT.md). التخزين عند قسم المواقع (App/SitesStore.swift).
    @MainActor func sitePlayed() -> [TastePlayed] {
        SiteStore.shared.marks.played.compactMap { $0.who.isEmpty ? nil : TastePlayed(who: $0.who, watched: Double(max(0, $0.watched)), dur: Double(max(0, $0.dur)), at: Double($0.at) / 1000) }
    }
}

struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @State private var showFilter = false
    @State private var swiping: SwipeBatch?
    @State private var showDiag = false
    @Environment(\.openRoute) private var openRoute
    var st: DiscoverState { model.discover }

    /// يُقرأ من Keychain عند الظهور فقط (كان يُسأل مرتين في كل رسم).
    @State private var hasKeys = true
    static func keysPresent() -> Bool { !Keychain.get(APIKeyName.stash.rawValue).isEmpty || !Keychain.get(APIKeyName.tpdb.rawValue).isEmpty }

    /// المسارات بعد الفلاتر — محسوبة في الخلفية (حساب عمر مئات المرشحات كان يتكرر مع كل رسالة تقدّم أثناء التحديث).
    struct Lanes: Sendable {
        var scored: [Scored] = [], young: [Scored] = [], main: [Scored] = [], costar: [Scored] = [], alike: [Scored] = [], saved: [Scored] = []
        init(_ all: [Scored], filter: DiscoverFilter, feats: [String: Features], saved kept: Set<String>, verify: [String: String]) {
            scored = all.filter { filter.accepts($0, feats[$0.id] ?? [:]) }
            young = discoverYoung(scored).filter { verify[$0.id] != "x" }
            main = Array(scored.filter { !kept.contains($0.id) }.prefix(12))
            let used = Set(main.map(\.id))
            costar = scored.filter { !used.contains($0.id) && $0.why.contains { $0.hasPrefix("اشتغلت مع") } }
            alike = scored.filter { !used.contains($0.id) && $0.why.contains { $0.hasPrefix("تشبه ") } }
            saved = scored.filter { kept.contains($0.id) }
        }
    }
    @State private var lanes: Lanes?
    @State private var lanesKey = 0
    var laneKey: Int {
        var h = Hasher()
        for s in model.derived.scored { h.combine(s.id); h.combine(s.match) }
        h.combine(st.revision); h.combine(st.candFeats.count); h.combine(st.youngVerify.count); h.combine(todayStr())
        return h.finalize()
    }

    var body: some View {
        let taste = model.derived.taste
        let all = model.derived.scored
        let _ = st.revision
        let filter = DiscoverFilter(model.store.kv("disc_filter"))
        let scored = lanes?.scored ?? [], young = lanes?.young ?? [], main = lanes?.main ?? []
        let costar = lanes?.costar ?? [], alike = lanes?.alike ?? [], saved = lanes?.saved ?? []
        ScrollView {
            // المرشحات أول، ثم ذوقك في سطر، ثم باقي الرفوف
            LazyVStack(alignment: .leading, spacing: Space.section) {
                if st.loading || !st.errors.isEmpty { statusBlock }
                if all.isEmpty && !hasKeys {
                    EmptyStateView(icon: "key", title: "اربط مصدر عشان نجيب لك وجوه جديدة", message: Self.keyNote, actionTitle: "افتح المفاتيح") { openRoute(.section("keys")) }
                } else if (st.loading && all.isEmpty) || (lanes == nil && !all.isEmpty) { skeleton("مقترحات لك"); skeleton("من 18 إلى 21") }
                else {
                    if !main.isEmpty { bigPicks(main, all: scored) }
                    if !all.isEmpty { actionRow(scored, filter) }
                    if scored.isEmpty && !all.isEmpty {
                        EmptyStateView(icon: "line.3.horizontal.decrease.circle", title: "ما فيه أحد يطابق فلاترك", message: "", actionTitle: "صفّر الفلاتر واعرض الترشيحات") {
                            try? model.store.setKV("disc_filter", DiscoverFilter().json)
                            st.revision += 1
                            model.derived.refresh(model, force: true)
                        }
                    }
                }
                VStack(spacing: Space.l) {
                    TasteRow(taste: taste)
                    if !hasKeys && !all.isEmpty {
                        NavigationLink(value: Route.section("keys")) { NavRowFace(icon: "key.fill", title: "اربط مصدر عشان نجيب لك وجوه جديدة", note: "مفتاح StashDB أو ThePornDB — يبقى في جهازك") }.buttonStyle(PressScale())
                    }
                }.padding(.horizontal, Space.page)
                if lanes != nil && !(st.loading && all.isEmpty) {
                    youngLane(young)
                    lane("اشتغلن مع مفضلاتك", nil, Array(costar.prefix(12)), all: costar)
                    lane("يشبهن مفضلاتك", "من الصفات الموثّقة", Array(alike.prefix(12)), all: alike)
                    lane("حفظتها لبعدين", nil, Array(saved.prefix(12)), all: saved)
                }
                VStack(spacing: Space.l) {
                    discoverTile("ثنائيات تتمناها", "person.2.wave.2", "\(model.derived.today.dreams.count) ثنائي") { AnyView(DreamPairsView()) }
                    discoverTile("خمّن مين", "questionmark.circle.fill", "لعبة من صورك") { AnyView(GuessGameView()) }
                }.padding(.horizontal, Space.page)
                if hasKeys && !st.loading { lastUpdate(total: all.count, shown: scored.count) }
                if showDiag || (lanes != nil && model.derived.ready && hasKeys && !st.loading && scored.count < 4) { diagCard(model.derived.profile, shown: scored.count) }
            }.padding(.vertical, Space.m)
        }
        .accessibilityIdentifier("discover.scroll")
        .themedScreen()
        .navigationTitle("اكتشف")
        .sectionsEntry(.discover)
        .toolbar {
            NavigationLink { SimulatorView(st: st, profile: model.derived.profile).themedScreen() } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("ماذا لو؟")
            NavigationLink { TasteMapView().themedScreen() } label: { Image(systemName: "map") }.accessibilityLabel("خريطة الذوق")
            Button { Task { await st.refresh(model) } } label: { st.loading ? AnyView(ProgressView()) : AnyView(Image(systemName: "arrow.clockwise")) }.disabled(st.loading).accessibilityLabel("تحديث المرشحات")
        }
        .task(id: laneKey) {
            let k = laneKey
            guard lanes == nil || lanesKey != k else { return }
            let all = model.derived.scored, filter = DiscoverFilter(model.store.kv("disc_filter")), feats = st.candFeats, kept = st.saved, verify = st.youngVerify
            let l = await Task.detached(priority: .userInitiated) { Lanes(all, filter: filter, feats: feats, saved: kept, verify: verify) }.value
            if !Task.isCancelled { lanes = l; lanesKey = k }
        }
        .onAppear { hasKeys = Self.keysPresent(); if st.pool.isEmpty { st.load(model.store) } }
        .onDisappear { st.persistSeen(model.store, recompute: true) }
        .task {
            // الذاكرة 12 ساعة — وفورًا أول مرة بعد تحديث طريقة الجمع
            let stale = Date().timeIntervalSince1970 - st.at > 12 * 3600 || (model.store.kv("rec_ver")?.number ?? 0) < Double(DiscoverState.version)
            if (stale || st.pool.isEmpty) && !st.loading && Self.keysPresent() { await st.refresh(model) }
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

    static let keyNote = "أضف مفتاح StashDB أو ThePornDB (أو الاثنين) من «المزيد ← المفاتيح». المفتاح يبقى في جهازك، ويُرسل بس للتلفزيون المربوط."

    /// المقترحات وحدة وحدة بصورة كبيرة: اسحب لللي بعدها.
    func bigPicks(_ l: [Scored], all: [Scored]) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionHeader("مقترحات لك") {
                if all.count > l.count { NavigationLink { DiscoverAllView(title: "مقترحات لك", note: nil, items: all).themedScreen() } label: { MoreLabel(text: "الكل (\(all.count))") } }
            }.padding(.horizontal, Space.page)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Space.m) {
                    ForEach(l) { s in
                        NavigationLink(value: Route.candidate(s.c)) { BigCandidate(s: s) }.buttonStyle(PressScale())
                            .contextMenu { CandActions(s: s) }
                            .containerRelativeFrame(.horizontal) { w, _ in min(420, w * 0.84) }
                            .onAppear { st.markSeen(s.id, model.store) }
                    }
                }.scrollTargetLayout()
            }
            .contentMargins(.horizontal, Space.page, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
    }

    /// زر أساسي واحد (المراجعة بالسحب) وجنبه الفلاتر.
    func actionRow(_ scored: [Scored], _ filter: DiscoverFilter) -> some View {
        HStack(spacing: Space.s) {
            Button { swiping = SwipeBatch(items: scored.filter { !st.saved.contains($0.id) }) } label: { PrimaryLabel(text: "مراجعة بالسحب (\(scored.count))", icon: "hand.draw.fill") }
                .buttonStyle(PressScale()).disabled(scored.isEmpty)
            Button { showFilter = true } label: { MenuChip(text: filter.isDefault ? "فلاتر" : "فلاتر مفعّلة", icon: "line.3.horizontal.decrease", on: !filter.isDefault, chevron: false) }.buttonStyle(PressScale())
        }.padding(.horizontal, Space.page)
    }

    /// تحميل ⇒ وش يسوي الحين؛ خطأ ⇒ نصه وزر إعادة.
    var statusBlock: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if st.loading { HStack(spacing: Space.s) { ProgressView(); Text(st.msg.isEmpty ? "أجمع المرشحات…" : st.msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } }
            ForEach(st.errors, id: \.self) { e in Label(e, systemImage: "exclamationmark.triangle.fill").font(Theme.font(TextSize.small)).foregroundStyle(Theme.rose) }
            if !st.loading { Button("جرّب مرة ثانية") { Task { await st.refresh(model) } }.font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 44) }
        }.padding(.horizontal, Space.page)
    }

    /// آخر الصفحة: متى تحدثت، وكم معروضة، و«ليش ما تطلع اقتراحات؟».
    func lastUpdate(total: Int, shown: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(st.at == 0 ? "ما جمعنا مرشحات للحين — اسحب للأسفل" : "آخر تحديث \(Date(timeIntervalSince1970: st.at).formatted(.relative(presentation: .named)))، يتجدد كل 12 ساعة")
            if total > 0 { Text("\(shown) معروضة من \(total) مرشحة") }
            if st.errors.isEmpty && !st.msg.isEmpty { Text(st.msg) }
            Button(showDiag ? "إخفاء التشخيص" : "ليش ما تطلع اقتراحات؟") { showDiag.toggle() }.foregroundStyle(Theme.text).frame(minHeight: 44)
        }.font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).padding(.horizontal, Space.page)
    }

    /// «لماذا لا تظهر اقتراحات؟» — أين تنقطع السلسلة بالأرقام.
    func diagCard(_ p: TasteProfile, shown: Int) -> some View {
        let d = st.diag
        let t = model.derived.taste
        let favs = model.performers.filter { $0.fav || $0.rating >= 4 }
        let linked = favs.filter { !$0.stashIds.isEmpty || !$0.pdbIds.isEmpty }.count
        let analyzed = st.pool.filter { st.candFeats[$0.id] != nil }.count
        return Block("تشخيص الاقتراحات") {
            diagRow("ممثلات لهن إشارة ذوق (تقييم/مفضلة/مشاهدة)", "\(t.performersUsed)", t.performersUsed >= 3)
            diagRow("مفضلاتك المرتبطة بمصدر", "\(linked)", linked >= 3)
            diagRow("لها بيانات موثّقة", "\(p.analyzed)", p.sufficient)
            diagRow("بذور StashDB / ThePornDB (آخر تحديث)", "\(d["stashSeeds"] ?? 0) / \(d["tpdbSeeds"] ?? 0)", (d["stashSeeds"] ?? 0) + (d["tpdbSeeds"] ?? 0) > 0 || st.at == 0)
            diagRow("المرشحات المجموعة", "\(st.pool.count)", st.pool.count > 0)
            diagRow("منها محلَّلة الصفات", "\(analyzed)", analyzed > 0)
            diagRow("مستبعدة مؤقتًا (تكررت بلا تفاعل)", "\(model.derived.cooledCount)", true)
            diagRow("معروضة الآن", "\(shown)", shown > 0)
            if !t.sufficient { Text("الحل: قيّم 3 ممثلات على الأقل أو علّمهن مفضلة، واربطهن بمصدر من ملفاتهن.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            else if st.pool.isEmpty { Text("الحل: اسحب للأسفل لجمع المرشحات.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
        }.padding(.horizontal, Space.page)
    }
    func diagRow(_ k: String, _ v: String, _ ok: Bool) -> some View {
        HStack { Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(ok ? Theme.ok : Theme.rose).font(.system(size: 13)); Text(k).font(Theme.font(12.5)); Spacer(); Text(v).font(Theme.font(12.5, .semibold)) }
    }

    func skeleton(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionHeader(title: title).padding(.horizontal, Space.page)
            HStack(spacing: Space.m) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: Radius.m).fill(Theme.surface).frame(width: 132, height: 198)
                        RoundedRectangle(cornerRadius: 4).fill(Theme.surface).frame(width: 100, height: 12)
                    }
                }
            }.padding(.leading, Space.l).frame(maxWidth: .infinity, alignment: .leading).clipped()
        }.accessibilityElement(children: .ignore).accessibilityLabel("جاري التحميل")
    }

    @ViewBuilder func youngLane(_ l: [Scored]) -> some View {
        if l.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionHeader(title: "من 18 إلى 21")
                Text(st.pool.isEmpty ? "تطلع هنا بعد أول جمع للمرشحات." : "ما فيه أحد بتاريخ كامل بين 18 و21 يطابق فلاترك الحين — تتجدد تلقائيًا.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }.padding(.horizontal, Space.page)
        } else {
            lane("من 18 إلى 21", "تاريخ ميلاد كامل فقط", Array(l.prefix(12)), all: l, always: true,
                 allNote: "تظهر بس اللي تاريخ ميلادها كامل (يوم وشهر وسنة) وعمرها اليوم بين 18 و21. التاريخ الناقص أو المجهول ما يطلع هنا.")
        }
    }

    func discoverTile(_ title: String, _ icon: String, _ sub: String, _ dest: @escaping () -> AnyView) -> some View {
        NavigationLink { dest().themedScreen() } label: {
            NavRowFace(icon: icon, title: title, note: sub)
        }.buttonStyle(PressScale())
    }

    /// رف مرشحات. [always]: رابط «الكل» يطلع حتى لو كلهن ظاهرات (فيه شرح القسم).
    @ViewBuilder func lane(_ title: String, _ sub: String?, _ l: [Scored], all: [Scored], always: Bool = false, allNote: String? = nil) -> some View {
        if !l.isEmpty {
            Shelf(title: title, note: sub ?? "") {
                if always || all.count > l.count { NavigationLink { DiscoverAllView(title: title, note: allNote, items: all).themedScreen() } label: { MoreLabel(text: "الكل (\(all.count))") } }
            } items: {
                ForEach(l) { s in
                    NavigationLink(value: Route.candidate(s.c)) { CandCard(s: s) }.buttonStyle(PressScale())
                        .contextMenu { CandActions(s: s) }
                        .onAppear { st.markSeen(s.id, model.store) }
                }
            }
        }
    }
}

/// «ذوقك» في سطر واحد يفتح ملف الذوق الكامل.
struct TasteRow: View {
    let taste: TasteModel
    private var line: String {
        if !taste.sufficient { return "قيّم 3 ممثلات على الأقل عشان أفهم ذوقك" }
        let l = taste.likes.prefix(3).map(TasteWeights.name)
        return l.isEmpty ? "للحين ما فيه نمط واضح — ذوقك متنوع" : l.joined(separator: "، ")
    }
    var body: some View {
        NavigationLink(value: Route.taste) { NavRowFace(icon: "sparkles", title: "ذوقك", note: line) }.buttonStyle(PressScale()).accessibilityIdentifier("discover.taste")
    }
}

/// صف بطاقة مضغوط يفتح شاشة: أيقونة، عنوان، سطر، وسهم.
struct NavRowFace: View {
    let icon: String, title: String, note: String
    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(Theme.muted).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text)
                Text(note).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: Space.s)
            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// أوزان ذوقك (في ملف الذوق): اللي تحبه واللي تقيّمه أقل، وتحديث البيانات، وضبط التحليل.
struct TasteWeights: View {
    @Environment(AppModel.self) private var model
    let taste: TasteModel
    nonisolated static func name(_ t: TasteTrait) -> String {
        t.field == "st" ? (t.label.hasPrefix("استوديو") ? t.label : "استوديو \(t.label)") : t.field == "tg" ? "#\(t.label)" : t.label
    }
    var body: some View {
        Section {
            if !taste.sufficient {
                Text("قيّم 3 ممثلات على الأقل (أو علّمهن مفضلة) عشان أفهم ذوقك. التقييم العالي والمنخفض كلهم يفيدون.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            } else {
                let likes = Array(taste.likes.prefix(6))
                if likes.isEmpty { Text("للحين ما فيه نمط واضح — ذوقك متنوع.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                ForEach(likes) { t in BarRow(label: Self.name(t), value: t.weight, max: 1, text: "+\(Int((t.weight * 100).rounded()))") }
            }
        } header: { ListHeader("ذوقك من \(taste.performersUsed) ممثلة و\(taste.worksUsed) عمل") } footer: {
            Text("الأوزان من تقييماتك العالية مقابل المنخفضة، ومفضلاتك، واللي كمّلته أو تخطيته، والمقاطع اللي عجبتك.").font(Theme.font(TextSize.small))
        }
        if taste.sufficient && !taste.dislikes.isEmpty {
            PageSection("تقيّمها أقل") {
                ForEach(Array(taste.dislikes.prefix(4))) { t in
                    HStack { Text(Self.name(t)).font(Theme.font(TextSize.note)); Spacer(); Text("\(Int((t.weight * 100).rounded()))").font(Theme.font(TextSize.small)).foregroundStyle(Theme.rose) }
                }
            }
        }
        Section {
            Button { Task { let n = await model.refreshAttributes(); model.toast = "حُدّثت بيانات \(n) ممثلة" } } label: { Label("تحديث بيانات مكتبتك", systemImage: "arrow.down.circle") }
            NavigationLink { TasteSettingsView().themedScreen() } label: { Label("ضبط التحليل", systemImage: "gearshape") }
        }
    }
}

/// أزرار المرشحة: إضافة / لبعدين / مو ذوقي (تُحفظ وتنتقل للتلفزيون).
struct CandActions: View {
    @Environment(AppModel.self) private var model
    let s: Scored
    var body: some View {
        Button { Task { model.toast = await model.addCandidate(s.c, feats: model.discover.candFeats[s.id] ?? [:]); Haptic.success() } } label: { Label("أضفها لمكتبتي", systemImage: "plus.circle") }
        Button { model.discover.saved.insert(s.id); model.discover.persist(model.store); model.toast = "حفظتها لبعدين" } label: { Label("لبعدين", systemImage: "bookmark") }
        Button(role: .destructive) { model.rejectCandidate(s.c, feats: model.discover.candFeats[s.id] ?? [:]); model.toast = "ما راح تطلع لك مرة ثانية" } label: { Label("مو ذوقي", systemImage: "hand.thumbsdown") }
    }
}

/// قائمة كاملة بصفحات (30 كل مرة).
struct DiscoverAllView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let note: String?
    let items: [Scored]
    @State private var limit = 30
    var body: some View {
        let hidden = model.discover.hidden
        let l = items.filter { !hidden.contains($0.id) }
        ThemedList {
            if let note { Text(note).font(Theme.font(12)).foregroundStyle(Theme.muted) }
            ForEach(l.prefix(limit)) { s in
                NavigationLink(value: Route.candidate(s.c)) { CandRow(s: s) }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { model.rejectCandidate(s.c, feats: model.discover.candFeats[s.id] ?? [:]) } label: { Label("مو ذوقي", systemImage: "hand.thumbsdown") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { Task { model.toast = await model.addCandidate(s.c, feats: model.discover.candFeats[s.id] ?? [:]) } } label: { Label("أضف", systemImage: "plus") }.tint(Theme.ok)
                    }
                    .contextMenu { CandActions(s: s) }
            }
            if l.count > limit { Button("عرض المزيد (\(l.count - limit))") { limit += 30 }.font(Theme.font(14, .semibold)) }
            if l.isEmpty { Text("ما فيه أحد هنا الحين").foregroundStyle(Theme.muted) }
        }.navigationTitle(title)
    }
}

struct CandRow: View {
    let s: Scored
    var body: some View {
        HStack(spacing: 12) {
            Group { if s.c.image.isEmpty { Theme.surface } else { PhotoView(ref: s.c.image) } }.frame(width: 48, height: 72).clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(s.c.name).font(Theme.font(15, .semibold))
                Text([s.c.age.map { "\($0) سنة" } ?? "", s.c.country.isEmpty ? "" : countryNameAr(s.c.country), s.c.careerStart.map { "منذ \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: "، ")).font(Theme.font(12)).foregroundStyle(Theme.muted)
                if let w = s.why.first { Text(w).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer()
            Text(s.match < 0 ? "—" : "\(Int((s.match * 100).rounded()))٪").font(Theme.display(17)).foregroundStyle(s.match >= minTasteMatch ? Theme.text : Theme.muted)
        }
    }
}

/// بطاقة مرشحة: نفس شكل `PerformerTile`، ونسبة التطابق فوق الصورة والسبب تحتها.
struct CandCard: View {
    let s: Scored
    fileprivate var line: String { [s.c.age.map { "\($0) سنة" } ?? "", s.c.country.isEmpty ? "" : countryNameAr(s.c.country)].filter { !$0.isEmpty }.joined(separator: "، ") }
    private var match: String? { s.match >= 0 ? "\(Int((s.match * 100).rounded()))٪" : nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardImage(width: 132) { PhotoView(ref: s.c.image) }
                .overlay(alignment: .topLeading) { if let match { ImageBadge(text: match, tint: s.match >= minTasteMatch ? Theme.gold : .white) } }
            VStack(alignment: .leading, spacing: 1) {
                Text(s.c.name).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(line.isEmpty ? " " : line).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
                Text(s.why.first ?? "").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
        }
        .frame(width: 132, alignment: .topLeading).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([s.c.name, line, match.map { "تطابق \($0)" } ?? "", s.why.first ?? ""].filter { !$0.isEmpty }.joined(separator: "، "))
    }
}

/// مرشحة وحدة بصورة كبيرة: الاسم والسبب على ذوبان الصورة.
struct BigCandidate: View {
    let s: Scored
    var body: some View {
        let facts = [s.c.age.map { "\($0) سنة" } ?? "", s.c.country.isEmpty ? "" : countryNameAr(s.c.country)].filter { !$0.isEmpty }.joined(separator: "، ")
        Color.clear.aspectRatio(0.82, contentMode: .fit)
            .overlay { PhotoView(ref: s.c.image, smart: true) }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.6), location: 0.76), .init(color: .black.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(s.c.name).font(Theme.display(28)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
                        Spacer(minLength: Space.s)
                        if s.match >= 0 { Text("\(Int((s.match * 100).rounded()))٪").font(Theme.display(20)).foregroundStyle(Theme.gold) }
                    }
                    if !facts.isEmpty { Text(facts).font(Theme.font(TextSize.body)).foregroundStyle(.white.opacity(0.85)) }
                    if let why = s.why.first { Text(why).font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.75)).lineLimit(2).multilineTextAlignment(.leading) }
                }.padding(Space.l)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([s.c.name, facts, s.match >= 0 ? "تطابق \(Int((s.match * 100).rounded()))٪" : "", s.why.first ?? ""].filter { !$0.isEmpty }.joined(separator: "، "))
    }
}

/// صفحة مرشحة: السبب، التنبيهات، بياناتها الموثّقة، تقييمك المتوقع، وإضافة/لبعدين/مو ذوقي.
struct CandidateScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let c: RecCand
    var st: DiscoverState { model.discover }
    @State private var busy = false
    @State private var pred: Prediction?

    var body: some View {
        let f = st.candFeats[c.id] ?? [:]
        let x = st.candExtra[c.id] ?? CandExtra()
        let s = model.derived.scored.first { $0.id == c.id }
        ScrollView {
            candidateHero(s)
            VStack(alignment: .leading, spacing: Space.section) {
                HStack(spacing: Space.s) {
                    Button { Task { await add(f) } } label: { Text("أضفها لمكتبتي").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }.buttonStyle(.primary).disabled(busy || !c.adult)
                    Button { st.saved.insert(c.id); st.persist(model.store); model.toast = "حفظتها لبعدين" } label: { Text("لبعدين") }.buttonStyle(.quiet)
                    Button(role: .destructive) { model.rejectCandidate(c, feats: f); dismiss() } label: { Text("مو ذوقي") }.buttonStyle(.quiet)
                }
                let why = s?.why ?? c.reasons
                if !why.isEmpty { Block("ليش نقترحها") { lines(why) } }
                if let d = s?.diff, !d.isEmpty { Block("انتبه") { lines(d) } }
                let facts = factLines(f, x)
                if !facts.isEmpty { Block("بياناتها") { lines(facts) } }
                if let pred {
                    Block {
                        SectionHeader("تقييمك المتوقع") { ConfidenceBadge(value: pred.confidence) }
                        HStack { Stars(value: pred.rating, size: 14); Text(String(format: "%.1f", pred.rating)).font(Theme.font(15, .bold)) }
                        lines(pred.reasons)
                        if pred.neighbors.count > 1 {
                            Text("الأقرب لها في مكتبتك: " + pred.neighbors.prefix(3).map { "\($0.0.name) (\($0.0.rating.formatted())★)" }.joined(separator: "، ")).font(Theme.font(12)).foregroundStyle(Theme.muted)
                        }
                        if pred.confidence < 0.4 { Text("التوقع مبدئي: بياناتها أو تقييماتك المشابهة قليلة.").font(Theme.font(11.5)).foregroundStyle(Theme.rose) }
                    }
                }
                Text(c.id.hasPrefix("tp:") ? "المصدر: ThePornDB" : "المصدر: StashDB").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }.padding(.horizontal, Space.page).padding(.vertical, Space.l)
        }
        .noTopEdgeEffect().ignoresSafeArea(edges: .top).pageTint(c.image)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(c.name).navigationBarTitleDisplayMode(.inline)
        .task(id: "\(model.tasteRevision)|\(f.count)") {
            let lib = model.performers, feats = model.feats
            let r = await Task.detached(priority: .userInitiated) { f.isEmpty ? nil : predictRating(f, samples: samples(lib, feats)) }.value
            if !Task.isCancelled { pred = r }
        }
        .onAppear { if st.pool.isEmpty { st.load(model.store) } }
    }

    func candidateHero(_ s: Scored?) -> some View {
        ZStack(alignment: .bottomLeading) {
            PhotoView(ref: c.image, smart: true)
            HeroFade(from: 0.5)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(c.name).font(Theme.display(38)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                Text([c.age.map { "\($0) سنة" } ?? "", c.country.isEmpty ? "" : countryNameAr(c.country), c.careerStart.map { "من \($0)" } ?? "", c.scenes.map { "\($0) مشهد" } ?? ""].filter { !$0.isEmpty }.joined(separator: "، "))
                    .font(Theme.font(TextSize.body)).foregroundStyle(.white.opacity(0.8))
                if let s, s.match >= 0 { Text("\(Int((s.match * 100).rounded()))٪ تطابق مع ذوقك").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.gold) }
            }.padding(.horizontal, Space.page).padding(.bottom, Space.s)
        }
        .containerRelativeFrame(.vertical) { h, _ in min(620, max(400, h * 0.6)) }
        .frame(maxWidth: .infinity)
    }
    func lines(_ l: [String]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) { ForEach(l, id: \.self) { Text($0).font(Theme.font(TextSize.body)).foregroundStyle(Theme.text.opacity(0.9)) } }
    }

    func factLines(_ f: Features, _ x: CandExtra) -> [String] {
        var o: [String] = []
        for k in ["hair_color", "ethnicity", "eye_color", "breast_type"] { if let v = f[k]?.str { o.append("\(fieldNames[k] ?? k): \(attrLabel(k, v))") } }
        if let h = f["height"]?.num { o.append("الطول: \(Int(h)) سم") }
        if let cup = f["cup"]?.num { o.append("الصدر: \(cupBand(cup) == "S" ? "صغير" : cupBand(cup) == "M" ? "متوسط" : "كبير")") }
        if let t = f["tattoos"]?.str { o.append(attrLabel("tattoos", t)) }
        if !x.studios.isEmpty { o.append("استوديوهات: " + x.studios.prefix(4).joined(separator: "، ")) }
        if !x.tags.isEmpty { o.append("وسوم مشاهدها: " + x.tags.prefix(6).joined(separator: "، ")) }
        return o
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
        FormList {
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
    @State private var res: [(c: RecCand, before: Int, after: Int)] = []
    @State private var loaded = false
    var body: some View {
        let base = userFieldWeights((model.store.kv("intel_answers")?.object ?? [:]).compactMapValues { $0.string })
        let trial = base.merging(w) { _, b in b }
        FormList {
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
                if !loaded { ProgressView() } else if res.isEmpty { Text("اجمع المرشحات من «اكتشف» أولًا.").foregroundStyle(Theme.muted) }
                ForEach(res, id: \.c.id) { r in
                    HStack { Text("\(r.after + 1).").frame(width: 30); Text(r.c.name); Spacer()
                        let d = r.before - r.after
                        Text(d > 0 ? "↑\(d)" : d < 0 ? "↓\(-d)" : "—").foregroundStyle(d > 0 ? Theme.ok : d < 0 ? Theme.rose : Theme.muted)
                    }.font(Theme.font(13))
                }
            }
        }
        .navigationTitle("ماذا لو؟")
        .task(id: [st.revision, st.pool.count, trial.hashValue]) {
            if loaded { do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return } }   // سحب المؤشر ⇒ حساب واحد لما يهدأ
            let pool = st.pool, lib = model.performers, hidden = st.hidden, feats = st.candFeats, prof = profile
            let r = await Task.detached(priority: .userInitiated) { Array(simulate(rankRecs(pool, lib, hidden: hidden), feats: feats, profile: prof, base: base, trial: trial).prefix(25)) }.value
            if !Task.isCancelled { res = r; loaded = true }
        }
    }
}

/// خريطة الذوق: مفضلاتك في بعدين (تحليل المكوّنات الرئيسية) — المتقاربات خصائصًا متقاربات في الخريطة.
struct TasteMapView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let lib = model.performers, ws = model.works, feats = model.feats
        Computed(key: model.tasteRevision) { () -> ([Performer], [(Double, Double)], [TasteYear]) in
            let ps = lib.filter { ($0.fav || $0.rating >= 4) && feats[$0.id] != nil }
            return (ps, tasteMap(ps.map { feats[$0.id]! }), tasteOverTime(lib, ws, feats))
        } content: { map($0.0, $0.1, $0.2) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg).navigationTitle("خريطة الذوق")
    }
    func map(_ ps: [Performer], _ pts: [(Double, Double)], _ years: [TasteYear]) -> some View {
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
                    Block("\(y.year)") {
                        Text("أضفت \(y.added)، شاهدت \(y.watched)").font(Theme.font(12.5))
                        if !y.traits.isEmpty { Text("الغالب: " + y.traits.joined(separator: "، ")).font(Theme.font(12.5)) }
                        if !y.studios.isEmpty { Text("استوديوهات: " + y.studios.joined(separator: "، ")).font(Theme.font(12)).foregroundStyle(Theme.muted) }
                    }
                }
            }.padding(Space.page)
        }
    }
}

struct SwipeBatch: Identifiable { let id = UUID(); let items: [Scored] }
