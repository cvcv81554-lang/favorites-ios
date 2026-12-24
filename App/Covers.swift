import SwiftUI
import Vision
import FavCore

// «أفضل غلاف»: يفحص صورها المحفوظة والمعروفة من مصدرها على الجهاز، ويقترح غلاف أوضح، ويطلّع الضعيفة عشان تنظّفها.
// غلاف اخترته بنفسك ما يتغيّر لحاله أبدًا. ملف covers.json ذاكرة تنبني من جديد؛ kv covers_cfg = الإعداد واللي قلت له «خل الحالي».

@MainActor @Observable final class CoverEngine {
    static let shared = CoverEngine()

    private struct Saved: Codable {
        var facts: [String: CoverFacts] = [:]
        /// ممثلة ⇒ بصمة صورها وقت ما انفحصت كلها.
        var done: [String: String] = [:]
    }
    private(set) var facts: [String: CoverFacts] = [:]
    private(set) var running = false
    private(set) var left = 0
    /// يزيد مع كل ممثلة تخلص.
    private(set) var rev = 0
    @ObservationIgnored private var done: [String: String] = [:]
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var failed: [String: Date] = [:]
    /// صورها ما تحمّلت كلها: ما نبدأ بها كل مرة ونترك الباقي.
    @ObservationIgnored private var later: [String: Date] = [:]
    nonisolated private static let file = "covers.json"
    private init() {}

    // MARK: الإعداد

    static func auto(_ s: Store) -> Bool { s.kv("covers_cfg")?["auto"]?.bool ?? true }
    static func setAuto(_ s: Store, _ on: Bool) { var o = s.kv("covers_cfg")?.object ?? [:]; o["auto"] = .bool(on); try? s.setKV("covers_cfg", .object(o)) }
    /// قال «خل الحالي» لهالاقتراح: ما نعيده.
    static func refused(_ s: Store) -> [String: String] { (s.kv("covers_cfg")?["no"]?.object ?? [:]).compactMapValues(\.string) }
    static func refuse(_ s: Store, _ pid: String, _ ref: String) {
        var o = s.kv("covers_cfg")?.object ?? [:], no = o["no"]?.object ?? [:]
        no[pid] = .string(ref); o["no"] = .object(no)
        try? s.setKV("covers_cfg", .object(o))
        shared.rev += 1
    }

    // MARK: الفحص

    func load() async {
        guard !loaded else { return }
        let s = await Task.detached(priority: .utility) { WatchFiles.read(Self.file, Saved.self) }.value ?? Saved()
        guard !loaded else { return }
        facts = s.facts.filter { $0.value.v == CoverFacts.version }; done = s.done; loaded = true; rev += 1
    }
    private func save() { WatchFiles.write(Self.file, Saved(facts: facts, done: done), delay: 1) }

    /// صورها المرشحة: المحفوظة، والمعروفة من مصدرها (اللي جمعها نظام التقييم)، بنفس بوابات معارض التقييم. بلا أي طلب جديد للمصادر.
    nonisolated static func candidates(_ p: Performer, _ st: RatingSettings) -> [String] {
        let subject = MediaSubject(p), fb = p.mediaFeedback, notHer = Set((p.raw["notHer"]?.array ?? []).compactMap(\.string))
        var seen = Set<String>(), out: [String] = []
        for u in p.photos where (u.hasPrefix("file:") || u.hasPrefix("https://")) && seen.insert(u).inserted { out.append(u) }
        if p.photos.count >= 30 { return out }   // ممتلئة: صورة جديدة من المصدر تطيّح وحدة من صوره
        let src = RatingMediaEngine.readSources(p.id)
        for m in ["stash", "tpdb"].flatMap({ src[$0]?.items ?? [] }) where m.kind == .photo {
            guard !(m.rec.map { notHer.contains((m.source == "stash" ? "s:" : "t:") + $0) } ?? false),
                  hardReject(m, subject, fb, criterion: "", settings: st) == nil, seen.insert(m.url).inserted else { continue }
            out.append(m.url)
            if out.count >= 40 { break }
        }
        return out
    }
    private nonisolated static func sig(_ l: [String]) -> String { stableKey(l.joined(separator: "|")) + "\(CoverFacts.version)" }

    /// من حلقة التطبيق كل كم دقيقة: دفعة صغيرة وهو ما يلمس الشاشة.
    func idle(_ m: AppModel) async {
        guard job == nil, !DemoData.enabled, !ProcessInfo.processInfo.isLowPowerModeEnabled, !PlayerActivity.shared.playing,
              Date().timeIntervalSince(TouchClock.last) > 20, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return }
        start(m, limit: 25)
        while job != nil, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Date().timeIntervalSince(TouchClock.last) < 3 || !UIState.active || PlayerActivity.shared.playing { stop() }
        }
    }
    func start(_ m: AppModel, limit: Int = .max) {
        guard job == nil else { return }
        running = true
        job = Task { await run(m, limit: limit); running = false; job = nil }
    }
    func stop() { job?.cancel() }

    private func run(_ m: AppModel, limit: Int) async {
        await load()
        let st = RatingSettings(m.store.kv("rt_settings")), now = Date(), wait = later, manual = limit == .max
        let people = m.performers.filter { p in !p.photos.isEmpty && (manual || !(wait[p.id].map { $0 > now } ?? false)) }, was = done
        // المفضلات والأعلى تقييمًا أول
        let todo = await Task.detached(priority: .utility) { () -> [(String, [String], String)] in
            people.sorted { ($0.fav ? 10 : 0) + $0.rating > ($1.fav ? 10 : 0) + $1.rating }.compactMap { p in
                if Task.isCancelled { return nil }
                let l = Self.candidates(p, st), s = Self.sig(l)
                return was[p.id] == s ? nil : (p.id, l, s)
            }
        }.value
        left = todo.count
        var n = 0
        for (pid, refs, sig) in todo {
            if Task.isCancelled || n >= limit { break }
            n += 1
            var all = true
            for r in refs where facts[r] == nil {
                if Task.isCancelled { break }
                if r.hasPrefix("https://"), !(URL(string: r).map(PhotoView.isTrusted) ?? false) { continue }   // مضيف ما نعرفه: ما نطلبه لحالنا
                if let t = failed[r], t > Date() { all = false; continue }
                if !manual, DataSaver.expensive, r.hasPrefix("https://") { all = false; continue }   // لحاله: على الواي فاي بس
                if let f = await Self.look(r, m.store) { facts[r] = f } else { failed[r] = Date().addingTimeInterval(3600); all = false }
            }
            if Task.isCancelled { break }
            left -= 1
            if all { done[pid] = sig } else { later[pid] = Date().addingTimeInterval(3600) }
            if let p = m.performer(pid) { await change(p, refs, st, m) }
            if Task.isCancelled { done[pid] = nil; break }   // لمس الشاشة وحنا نتأكد: يرجع لها المرة الجاية
            if n % 5 == 0 { rev += 1; save() }
        }
        // صور ما عادت عند أحد تنشال، فالملف ما يكبر بلا حد
        if facts.count > 12_000 { let live = Set(m.performers.flatMap(\.photos)); facts = facts.filter { live.contains($0.key) } }
        left = max(0, left); rev += 1
        save()
    }

    /// صورة وحدة في الذاكرة بحجم 640، برا خيط الواجهة.
    private nonisolated static func look(_ ref: String, _ store: Store) async -> CoverFacts? {
        guard let img = await ImageLoader.load(ref, px: 640, store: store, priority: .low) else { return nil }
        return await Task.detached(priority: .utility) { () -> CoverFacts? in
            autoreleasepool {
                var a = MediaAnalyzer.analyze(img)
                guard a.ok, let cg = img.cgImage else { return nil }
                if ref.hasPrefix("file:"), let u = store.photoURL(ref), let s = MediaAnalyzer.fileSize(u) { a.w = s.0; a.h = s.1 }
                var look: Double?, utility = false
                if #available(iOS 18.0, *) {
                    let r = VNCalculateImageAestheticsScoresRequest()
                    if (try? VNImageRequestHandler(cgImage: cg, orientation: MediaAnalyzer.orientation(img.imageOrientation)).perform([r])) != nil, let o = r.results?.first {
                        look = Double(o.overallScore); utility = o.isUtility
                    }
                }
                return CoverFacts(a, look: look, utility: utility)
            }
        }.value
    }

    // MARK: التغيير لحاله

    @ObservationIgnored private var mine: (rev: Int, ids: Set<String>)?
    private func editedByMe(_ m: AppModel) async -> Set<String> {
        let rev = m.revision, store = m.store
        if let c = mine, c.rev == rev { return c.ids }
        await m.historyReady()   // السجل ينكتب ورا الحفظ: تعديله قبل لحظات لازم يكون فيه
        let ids = await Task.detached(priority: .utility) { store.photosEditedByMe() }.value
        mine = (rev, ids)
        return ids
    }
    /// ما اختار غلافها، والفرق كبير، وما قال «خل الحالي»: يتغيّر، ويطلع في «اللي غيّرته» مع تراجع. 20 في اليوم بالكثير.
    private func change(_ p: Performer, _ refs: [String], _ st: RatingSettings, _ m: AppModel) async {
        guard Self.auto(m.store), p.raw["coverBy"] == nil, !CoverPick.chosen(p),
              let pick = CoverPick.better(current: p.cover, facts, candidates: refs, min: CoverPick.sure), Self.refused(m.store)[p.id] != pick.ref else { return }
        let edited = await editedByMe(m)
        // [refs] من أول الفحص: ممكن قال بعدها «مو لها» أو شالها
        guard let seen = m.performer(p.id) else { return }
        let still = await Task.detached(priority: .utility) { Self.candidates(seen, st).contains(pick.ref) }.value
        guard still, !Task.isCancelled, let now = m.performer(p.id), now.photos == p.photos, now.raw["coverBy"] == nil, !CoverPick.chosen(now, history: edited) else { return }
        let day = todayStr(), used = m.store.kv("covers_day")
        let n = used?["d"]?.string == day ? used?["n"]?.int ?? 0 : 0
        guard n < 20 else { return }
        if m.save(CoverPick.set(now, pick.ref, by: "auto"), by: .source) { try? m.store.setKV("covers_day", ["d": .string(day), "n": .int(Int64(n + 1))]) }
    }
}

/// اقتراح لممثلة وحدة.
private struct CoverRow: Identifiable, Sendable { let p: Performer; let ref: String; var id: String { p.id } }
private struct WeakRow: Identifiable, Sendable { let pid: String, name: String, ref: String; let why: CoverPick.Weak; var id: String { pid + "|" + ref } }

struct CoversView: View {
    @Environment(AppModel.self) private var model
    @State private var engine = CoverEngine.shared
    @State private var tab = 0
    @State private var auto = true
    @State private var picked = Set<String>()
    @State private var confirm = false
    struct Found: Sendable { fileprivate var better: [CoverRow] = [], changed: [Performer] = [], weak: [WeakRow] = [] }

    var body: some View {
        let ps = model.performers, facts = engine.facts, no = CoverEngine.refused(model.store), st = RatingSettings(model.store.kv("rt_settings"))
        VStack(spacing: 0) {
            WordTabs(selection: $tab, items: [(0, "اقتراحات"), (1, "غيّرتها"), (2, "ضعيفة")]).padding(.horizontal, Space.page).padding(.vertical, Space.xs)
            Computed(key: "\(model.revision)|\(engine.rev)") { Self.find(ps, facts, no, st) } content: { page($0) }
        }
        .themedScreen()
        .navigationTitle("أفضل غلاف").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(engine.running ? "وقّف" : "افحص") { if engine.running { engine.stop() } else { engine.start(model) } }.font(Theme.font(TextSize.body, .semibold))
            }
        }
        .task { auto = CoverEngine.auto(model.store); await engine.load() }
        .onChange(of: auto) { _, v in CoverEngine.setAuto(model.store, v) }
    }

    nonisolated private static func find(_ ps: [Performer], _ facts: [String: CoverFacts], _ no: [String: String], _ st: RatingSettings) -> Found {
        var f = Found()
        for p in ps where !p.photos.isEmpty {
            if p.raw["coverBy"]?.string == "auto" { f.changed.append(p) }
            else if facts[p.cover] != nil, let b = CoverPick.better(current: p.cover, facts, candidates: CoverEngine.candidates(p, st)), no[p.id] != b.ref { f.better.append(CoverRow(p: p, ref: b.ref)) }
            for w in CoverPick.weak(p.photos, cover: p.cover, facts) { f.weak.append(WeakRow(pid: p.id, name: p.name, ref: w.ref, why: w.why)) }
        }
        f.better.sort { ($0.p.fav ? 10 : 0) + $0.p.rating > ($1.p.fav ? 10 : 0) + $1.p.rating }
        return f
    }

    private var progress: String {
        if engine.running { return engine.left > 0 ? "أفحص الصور… باقي \(engine.left)" : "أجهّز…" }
        return engine.facts.isEmpty ? "ما انفحص شي للحين. اضغط «افحص»، أو اتركه يفحص لحاله وأنت ما تستخدم الجوال." : "انفحصت \(engine.facts.count) صورة"
    }

    @ViewBuilder private func page(_ f: Found) -> some View {
        switch tab {
        case 0:
            ThemedList {
                SwiftUI.Section {
                    Toggle("غيّر الغلاف لحاله لو ما اخترته أنا", isOn: $auto)
                } footer: { Text("غلاف اخترته بنفسك ما نلمسه، نقترح بس. المقارنة على الوضوح وظهور الوجه، وكلها على جهازك.\n\(progress)").font(Theme.font(TextSize.small)) }
                if f.better.isEmpty { EmptyNote(icon: "photo.badge.checkmark", title: engine.running ? "للحين أفحص" : engine.facts.isEmpty ? "ما انفحصت الصور للحين" : "أغلفتك هي الأوضح", message: engine.running || engine.facts.isEmpty ? "الاقتراحات تطلع هنا أول بأول." : "ما لقيت أوضح منها في اللي انفحص.") }
                ForEach(f.better.prefix(200)) { suggestion($0) }
            }
        case 1:
            if f.changed.isEmpty { EmptyStateView(icon: "photo.badge.checkmark", title: "ما تغيّر شي لحاله", message: "لو لقينا غلاف أوضح بكثير لممثلة ما اخترت غلافها، يتغيّر ويطلع هنا وتقدر ترجّعه.") }
            else {
                ThemedList {
                    Button("رجّعها كلها") { undoAll(f.changed) }.buttonStyle(.quiet).controlSize(.small)
                    ForEach(f.changed) { p in
                        HStack(spacing: Space.m) {
                            picture(p.raw["coverWas"]?.string ?? "", "قبل"); picture(p.cover, "الحين")
                            VStack(alignment: .leading, spacing: Space.s) {
                                Text(p.name).font(Theme.font(TextSize.body, .semibold)).lineLimit(2)
                                Button("رجّع اللي قبل") { if let u = CoverPick.undo(p) { model.save(u); Haptic.tap() } }.buttonStyle(.quiet).controlSize(.small)
                                Button("زين") { model.save(p.with(["coverBy": "me", "coverWas": .null], touch: false)); Haptic.tap() }.buttonStyle(.borderless).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.muted).frame(minHeight: 36)
                            }
                        }
                    }
                }
            }
        default: weakPage(f.weak)
        }
    }

    private func picture(_ ref: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            CardImage(width: 84) { PhotoView(ref: ref, smart: true) }
            Text(label).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
        }.accessibilityElement(children: .ignore).accessibilityLabel("الغلاف \(label)")
    }
    private func suggestion(_ r: CoverRow) -> some View {
        HStack(spacing: Space.m) {
            picture(r.p.cover, "الحالي"); picture(r.ref, "المقترح")
            VStack(alignment: .leading, spacing: Space.s) {
                Text(r.p.name).font(Theme.font(TextSize.body, .semibold)).lineLimit(2)
                Button("استخدمه") {
                    let old = r.p
                    model.save(CoverPick.set(model.performer(old.id) ?? old, r.ref, by: "me")); Haptic.success()
                    model.flash("تغيّر غلاف \(old.name)") { if let now = model.performer(old.id) { model.save(CoverPick.set(now, old.cover, by: "me"), by: .undo) } }
                }.buttonStyle(.primary).controlSize(.small)
                Button("خل الحالي") { CoverEngine.refuse(model.store, r.p.id, r.ref); Haptic.tap() }.buttonStyle(.borderless).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.muted).frame(minHeight: 36)
            }
        }
    }
    private func undoAll(_ l: [Performer]) { model.save(l.compactMap { CoverPick.undo($0) }); Haptic.success(); model.flash("رجعت الأغلفة السابقة") }

    @ViewBuilder private func weakPage(_ l: [WeakRow]) -> some View {
        if l.isEmpty { EmptyStateView(icon: "photo", title: engine.running ? "للحين أفحص" : engine.facts.isEmpty ? "ما انفحصت الصور للحين" : "ما فيه صور ضعيفة في اللي انفحص", message: progress) }
        else {
            let shown = Array(l.prefix(400))
            ThemedList {
                SwiftUI.Section {
                    HStack {
                        Button(picked.count == shown.count ? "ألغِ الاختيار" : "اختر الكل") { picked = picked.count == shown.count ? [] : Set(shown.map(\.id)) }
                        Spacer()
                        Button("احذف (\(picked.count))", role: .destructive) { confirm = true }.disabled(picked.isEmpty)
                    }.buttonStyle(.borderless)
                } footer: { Text("مغبّشة أو صغيرة أو مكررة. الغلاف ما يدخل هنا، ومن كل مكررتين تبقى الأوضح.").font(Theme.font(TextSize.small)) }
                ForEach(shown) { w in
                    Button { if !picked.insert(w.id).inserted { picked.remove(w.id) }; Haptic.select() } label: {
                        HStack(spacing: Space.m) {
                            PhotoView(ref: w.ref).frame(width: 60, height: 80).clipShape(RoundedRectangle(cornerRadius: Radius.s))
                            VStack(alignment: .leading, spacing: Space.xs) { Text(w.name).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text); Text(w.why.title).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                            Spacer()
                            Image(systemName: picked.contains(w.id) ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(picked.contains(w.id) ? Theme.gold : Theme.muted)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(picked.contains(w.id) ? .isSelected : [])
                }
            }
            .confirmationDialog("تحذف \(picked.count) صورة؟", isPresented: $confirm, titleVisibility: .visible) { Button("احذف", role: .destructive) { clean(shown.filter { picked.contains($0.id) }) } }
        }
    }
    /// تنشال من سجلاتهن؛ التراجع يرجّع كل صورة في آخر صورها.
    private func clean(_ l: [WeakRow]) {
        let by = Dictionary(grouping: l, by: \.pid).mapValues { $0.map(\.ref) }
        let out = by.compactMap { pid, refs -> Performer? in
            guard let p = model.performer(pid) else { return nil }
            let keep = p.photos.filter { !refs.contains($0) || $0 == p.cover }
            return p.with(["photos": .array(keep.map { .string($0) })])
        }
        guard model.save(out) else { return }
        picked = []; Haptic.success()
        model.flash("انحذفت \(l.count) صورة") {
            model.save(by.compactMap { pid, refs in
                model.performer(pid).map { p in p.with(["photos": .array((p.photos + refs.filter { !p.photos.contains($0) }).map { .string($0) })]) }
            }, by: .undo)
        }
    }
}
