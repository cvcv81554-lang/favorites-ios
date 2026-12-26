import SwiftUI
import FavCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// نموذج Apple اللغوي على الجهاز (iOS 26 + Apple Intelligence). لا يُرسل شيء خارج الجهاز. غير متوفر ⇒ nil بهدوء.
enum AppleAI {
    static var status: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "available"
            case .unavailable(let r):
                switch r { case .deviceNotEligible: return "جهازك لا يدعم Apple Intelligence"; case .appleIntelligenceNotEnabled: return "فعّل Apple Intelligence من الإعدادات"; case .modelNotReady: return "النموذج يُنزَّل"; @unknown default: return "غير متوفر" }
            @unknown default: return "غير متوفر"
            }
        }
        #endif
        return "يحتاج iOS 26"
    }
    static func ask(_ prompt: String, instructions: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: instructions)
            return try? await session.respond(to: prompt).content
        }
        #endif
        return nil
    }
    /// يحوّل البحث إلى فلاتر؛ القيم تُتحقق من القوائم المسموحة (NLQuery.fromJSON).
    static func parse(_ text: String) async -> NLQuery? {
        guard let r = await ask(text, instructions: nlModelInstructions), let a = r.firstIndex(of: "{"), let b = r.lastIndex(of: "}"),
              let o = (try? JSONValue.parse(String(r[a...b])))?.object else { return nil }
        let q = NLQuery.fromJSON(o); return q.isEmpty ? nil : q
    }
}

/// البحث الشامل: ممثلات وأعمال واستوديوهات ووسوم معًا، أو وصف باللغة الطبيعية («شقراء برازيلية بين 20 و25 تقييمها 4 فما فوق»).
struct FindView: View {
    @Environment(AppModel.self) private var model
    @State private var q = ""
    @State private var nl = NLQuery()
    @State private var byAI = false
    @State private var aiTask: Task<Void, Never>?
    @State private var history: [String] = []
    @State private var clipIndex: [ClipHit] = []
    @State private var found = Found()
    @State private var foundKey: SearchKey?

    /// نتيجة البحث على المكتبة والأعمال والمقاطع — تُحسب في الخلفية مرة لكل كلمة (كانت في كل رسم على خيط الواجهة).
    struct Found: Sendable {
        var perf: [Performer] = [], works: [FavCore.WorkGroup] = [], worksTotal = 0, studios: [String] = [], tags: [String] = [], clips: [ClipHit] = [], missing = 0
    }
    struct SearchKey: Hashable { let q: String; let nl: [String]; let rev: Int; let clips: Int }

    var body: some View {
        let nq = norm(q)
        let nlMode = !nl.isEmpty
        let perf = found.perf, works = found.works, studios = found.studios, tags = found.tags, clips = found.clips
        let secs = nlMode || nq.isEmpty ? [] : AppSection.catalog(model).filter { $0.matches(nq) }
        let key = SearchKey(q: nq, nl: nl.labels + [nl.text], rev: model.revision, clips: clipIndex.count)
        ThemedList {
            if !secs.isEmpty { PageSection("الأقسام والإعدادات") { ForEach(secs) { $0.link } } }
            if nlMode {
                PageSection(byAI ? "فهمت (بنموذج Apple على جهازك)" : "فهمت") {
                    FlowLayout { ForEach(nl.labels, id: \.self) { l in Button { nl = nl.without(l) } label: { Label(l, systemImage: "xmark.circle.fill").font(Theme.font(TextSize.note)).padding(.horizontal, 14).frame(minHeight: 38).background(Theme.glass, in: Capsule()) }.buttonStyle(.plain) } }
                    let missing = found.missing
                    if missing > 0 && (!nl.hair.isEmpty || !nl.eth.isEmpty || !nl.eyes.isEmpty || nl.tattoos != nil || nl.breast != nil) {
                        Text("\(missing) ممثلة بلا بيانات وصفية بعد فلا تظهر — حدّث بيانات مفضلاتك من «اكتشف».").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                }
            }
            if !perf.isEmpty { PageSection("الممثلات (\(perf.count))") { ForEach(perf.prefix(60)) { p in NavigationLink(value: Route.performer(p.id)) { PerformerRow(p: p) } } } }
            if !works.isEmpty { PageSection("الأعمال (\(found.worksTotal))") { ForEach(works) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } } } }
            if !studios.isEmpty { PageSection("الاستوديوهات") { ForEach(studios.prefix(20), id: \.self) { s in NavigationLink(value: Route.studio(s)) { Text(s) } } } }
            if !tags.isEmpty { PageSection("الوسوم") { ForEach(tags.prefix(20), id: \.self) { t in NavigationLink(value: Route.tag(t)) { Text("#\(t)") } } } }
            if !clips.isEmpty {
                PageSection("مقاطع الحسابات (\(clips.count))") {
                    ForEach(clips) { h in
                        let row = HStack(spacing: 10) {
                            PlatformBadge(p: h.clip.platform, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.who).font(Theme.font(TextSize.body, .semibold)).lineLimit(1)
                                if !h.clip.text.isEmpty { Text(h.clip.text).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2) }
                            }
                        }
                        if let pid = h.pid { NavigationLink(value: Route.performer(pid)) { row } }
                        else if let u = URL(string: h.clip.link), !h.clip.link.isEmpty { Link(destination: u) { row }.foregroundStyle(.primary) }
                        else { row }
                    }
                }
            }
            if q.isEmpty {
                Section { Button { LinkInbox.shared.paste() } label: { Label("الصق رابط: ممثلة، عمل، أو فيديو من موقع", systemImage: "doc.on.clipboard") }.accessibilityIdentifier("find.paste") }
            }
            if q.isEmpty && !history.isEmpty {
                PageSection("عمليات البحث الأخيرة") {
                    FlowLayout { ForEach(history, id: \.self) { h in Button { q = h } label: { Label(h, systemImage: "clock.arrow.circlepath").font(Theme.font(TextSize.note)).padding(.horizontal, 14).frame(minHeight: 38).background(Theme.glass, in: Capsule()) }.buttonStyle(.plain) } }
                    Button("مسح السجل", role: .destructive) { history = []; try? model.store.setKV("search_hist", .array([])) }.font(Theme.font(TextSize.note))
                }
            }
            if q.isEmpty { Section { Text("اكتب اسمًا أو عملًا أو استوديو أو وسمًا… أو صف ما تريد: «شقراء برازيلية بين 20 و25 تقييمها 4 فما فوق».").foregroundStyle(Theme.muted) } }
            else if foundKey != key && perf.isEmpty && works.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            else if perf.isEmpty && works.isEmpty && studios.isEmpty && tags.isEmpty && secs.isEmpty && clips.isEmpty { Text("لا نتائج").foregroundStyle(Theme.muted) }
        }
        .navigationTitle("بحث")
        .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "اسم، عمل، استوديو… أو وصف")
        .onChange(of: q) { _, v in update(v) }
        .onSubmit(of: .search) { remember(q) }
        .onAppear { history = (model.store.kv("search_hist")?.array ?? []).compactMap { $0.string }; }
        .task { if clipIndex.isEmpty { clipIndex = await ClipHit.index(model) } }
        .task(id: key) {
            if foundKey == key { return }
            if foundKey != nil { do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return } }   // كتابة سريعة ⇒ بحث واحد
            let ps = model.performers, ws = model.allWorks, feats = model.feats, clips = clipIndex, query = nl
            let r = await Task.detached(priority: .userInitiated) { Self.search(nq, query, ps, ws, feats, clips) }.value
            if !Task.isCancelled { found = r; foundKey = key }
        }
    }

    nonisolated static func search(_ nq: String, _ nl: NLQuery, _ ps: [Performer], _ ws: [FavCore.WorkGroup], _ feats: [String: Features], _ clips: [ClipHit]) -> Found {
        var r = Found()
        if !nl.isEmpty {
            let t = norm(nl.text)
            r.perf = nlSort(nl, ps.filter { p in nlMatch(nl, p, feats[p.id] ?? [:]) && (t.isEmpty || norm(p.name).contains(t)) })
            r.missing = ps.filter { feats[$0.id] == nil }.count
            return r
        }
        if nq.isEmpty { return r }
        r.perf = ps.filter { p in
            if norm(p.name).contains(nq) || norm(p.aliases).contains(nq) || norm(p.country).contains(nq) { return true }
            return p.tags.contains { norm($0).contains(nq) }
        }
        // الاستوديوهات والوسوم تتكرر في آلاف الأعمال: كل اسم يُفحص مرة وحدة
        let studios = Set(ws.map(\.s)).filter { !$0.isEmpty && norm($0).contains(nq) }
        let hits = ws.filter { studios.contains($0.s) || norm($0.t).contains(nq) }.sorted { $0.date > $1.date }
        r.works = Array(hits.prefix(40)); r.worksTotal = hits.count
        r.studios = studios.sorted()
        r.tags = Set(ws.flatMap(\.tg)).filter { norm($0).contains(nq) }.sorted()
        if nq.count >= 2 { r.clips = Array(clips.lazy.filter { $0.text.contains(nq) }.prefix(30)) }
        return r
    }

    /// سجل البحث على جهازك فقط (آخر 12).
    func remember(_ v: String) {
        let t = v.trimmingCharacters(in: .whitespaces); guard t.count >= 2 else { return }
        history = [t] + history.filter { $0 != t }.prefix(11)
        try? model.store.setKV("search_hist", .array(history.map { .string($0) }))
    }

    func update(_ v: String) {
        // اسم موجود في مكتبتك ⇒ بحث بالاسم، لا وصف
        let nv = norm(v)
        let isName = nv.count >= 3 && model.performers.contains { norm($0.name).contains(nv) || norm($0.aliases).contains(nv) }
        nl = isName ? NLQuery() : parseQuery(v); byAI = false
        aiTask?.cancel()
        guard !isName, v.split(separator: " ").count >= 2, AppleAI.status == "available" else { return }
        aiTask = Task { try? await Task.sleep(nanoseconds: 700_000_000); if Task.isCancelled { return }
            if let a = await AppleAI.parse(v), !Task.isCancelled { await MainActor.run { nl = a; byAI = true } } }
    }
}

/// فهرس مقاطع «الحسابات» للبحث (النص + الحساب + الاسم)، يُبنى مرة عند فتح البحث.
struct ClipHit: Identifiable, Sendable {
    let clip: SocialClip
    let pid: String?
    let who: String
    let text: String
    var id: String { clip.key }
    @MainActor static func index(_ m: AppModel) async -> [ClipHit] {
        let ps = m.performers, store = m.store
        return await Task.detached(priority: .userInitiated) { build(ps, store) }.value
    }
    private static func build(_ ps: [Performer], _ store: Store) -> [ClipHit] {
        var out: [ClipHit] = [], seen = Set<String>(), byHandle: [String: Performer] = [:]
        for p in ps { for (pl, h) in socialHandles(p) { byHandle["\(pl.rawValue):\(h.lowercased())"] = p } }
        func add(_ c: SocialClip, _ owner: Performer?) {
            guard seen.insert(c.key).inserted else { return }
            let p = owner ?? byHandle["\(c.platform.rawValue):\(c.handle.lowercased())"]
            if p?.isMinor == true { return }
            let who = p?.name ?? (c.name.isEmpty ? "@" + c.handle : c.name)
            out.append(ClipHit(clip: c, pid: p?.id, who: who, text: norm([c.text, c.handle, c.name, p?.name ?? ""].joined(separator: " "))))
        }
        let cache = store.kv("social_cache")?.object ?? [:]
        for p in ps { for v in cache[p.id]?.array ?? [] { if let c = SocialClip(v) { add(c, p) } } }
        for v in store.kv("social_feed")?.array ?? [] { if let c = SocialClip(v) { add(c, nil) } }
        for c in SocialSaved.entries(store) { add(c, nil) }
        return out.sorted { $0.clip.ts > $1.clip.ts }
    }
}
