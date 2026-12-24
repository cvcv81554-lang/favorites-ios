import SwiftUI
import FavCore

// «مراجعة البيانات»: صور مو لها، ممثلات انضافت بالغلط، ومعتزلات يبانن نشطات.
// الفحص يقارن صورها بسجلاتها في StashDB/ThePornDB ويحدّث حالة المسيرة من المصدر — كل أسبوع لكل ممثلة (على الواي فاي)،
// أو الحين بطلبك. المنطق كله في FavCore/DataReview.swift. لا حذف تلقائي، و«صلّح الكل» للإصلاحات المؤكدة فقط، وفيه تراجع.

enum DataReviewJob {
    @MainActor static var running = false
    static let weekMs: Double = 7 * 86_400_000

    /// ما جاء من المصدر لممثلة وحدة: سجلات StashDB (مع الدمج)، سجلات ThePornDB، وما فشل جلبه.
    struct Fetched {
        var stash: [StashLookup] = []
        var tpdb: [(tag: String, rec: JSONObject)] = []
        var failed: Set<String> = []
        var isEmpty: Bool { stash.isEmpty && tpdb.isEmpty }
    }

    /// يجلب سجلاتها المربوطة (حتى 4 من كل مصدر).
    static func fetch(_ p: Performer) async -> Fetched {
        var out = Fetched()
        if !Net.shared.keys(.stash).isEmpty {
            for id in p.stashIds.prefix(4) where !Task.isCancelled {
                do { if let r = try await StashDB.lookup(id) { out.stash.append(r) } } catch { out.failed.insert("s:" + id) }
            }
        }
        if !Net.shared.keys(.tpdb).isEmpty {
            for id in p.pdbIds.prefix(4) where !Task.isCancelled {
                do { if let r = try await TPDB.performer(id) { out.tpdb.append((tag: "t:" + id, rec: r)) } } catch { out.failed.insert("t:" + id) }
            }
        }
        return out
    }

    /// يطبّق المجلوب على سجلها الحالي: يتبع سجلات StashDB المدموجة (إن كان آمنًا)، ثم نتيجة الفحص والمسيرة.
    static func apply(_ f: Fetched, to p: Performer, library: [Performer]) -> (performer: Performer, records: [(tag: String, rec: JSONObject)], followed: Int) {
        var cur = p, recs: [(tag: String, rec: JSONObject)] = [], moves: [StashMove] = [], followed = 0
        for l in f.stash {
            let r = followStashMerge(cur, l, library: library)
            if let n = r.performer, let t = l.target {
                cur = n; followed += 1
                if !recs.contains(where: { $0.tag == "s:" + l.targetId }) { recs.append((tag: "s:" + l.targetId, rec: t)) }
            } else {
                if let b = r.blocked { moves.append(b) }
                if !recs.contains(where: { $0.tag == "s:" + l.id }) { recs.append((tag: "s:" + l.id, rec: l.record)) }
            }
        }
        recs += f.tpdb
        return (cur.with(reviewCheckChanges(cur, records: recs, failed: f.failed, moves: moves), touch: false), recs, followed)
    }

    /// بياناتها الوصفية من سجلاتها الصحيحة فقط (لذاكرة attr_cache).
    static func attrs(_ p: Performer, _ recs: [(tag: String, rec: JSONObject)]) -> JSONObject? {
        let good = recs.filter { r in recordVerdictFor(p, r).ok }
        var d: JSONObject? = good.first(where: { $0.tag.hasPrefix("s:") })?.rec
        if let t = good.first(where: { $0.tag.hasPrefix("t:") })?.rec { d = d.map { fillFrom($0, tpdbAsStash(t)) } ?? tpdbAsStash(t) }
        return d
    }
    static func recordVerdictFor(_ p: Performer, _ r: (tag: String, rec: JSONObject)) -> (ok: Bool, strong: Bool, why: String) {
        let tp = r.tag.hasPrefix("t:")
        let al = (r.rec["aliases"]?.array ?? []).map(\.text).joined(separator: ", ")
        let birth = tp ? (r.rec["extras"]?["birthday"]?.text ?? "") : (r.rec["birth_date"]?.text ?? "")
        return recordVerdict(p, name: r.rec["name"]?.text ?? "", aliases: al, birth: birth)
    }

    /// مرة في اليوم والتطبيق مفتوح على واي فاي: 40 ممثلة ما انفحصت من أسبوع (اللي ما انفحصت أبدًا أولًا، ثم المفضلات).
    @MainActor static func runIfDue(_ m: AppModel) async {
        let now = Date().timeIntervalSince1970
        guard !running, !DataSaver.expensive, now - (m.store.kv("review_run_at")?.number ?? 0) > 86_400 else { return }
        try? m.store.setKV("review_run_at", .double(now))
        _ = await run(m, ids: nil, limit: 40)
    }

    /// يفحص [ids] (أو المستحقات) — يحفظ photoCheck وcareer في سجلها بلا تغيير «آخر تعديل»، ويحدّث بياناتها الوصفية.
    @MainActor static func run(_ m: AppModel, ids: [String]?, limit: Int, progress: ((String) -> Void)? = nil) async -> Int {
        guard !running else { return 0 }
        running = true; defer { running = false }
        let nowMs = Date().timeIntervalSince1970 * 1000
        let todo: [Performer]
        if let ids { todo = ids.compactMap { m.performer($0) }.filter { !$0.isMinor } }
        else {
            todo = Array(m.performers.filter { !$0.isMinor && !$0.recordTags.isEmpty && nowMs - $0.photoCheckedAt > weekMs }
                .sorted { ($0.photoCheckedAt, $0.fav ? 0 : 1, -$0.rating) < ($1.photoCheckedAt, $1.fav ? 0 : 1, -$1.rating) }
                .prefix(limit))
        }
        var attrsNew: JSONObject = [:]
        var n = 0, followed = 0
        var batch: [(id: String, got: Fetched)] = []
        // الحفظ على نسختها الحالية وقت الكتابة: تقييم أو ملاحظة كتبتها أثناء الجلب ما تنمسح
        func flush() {
            var lib = m.performers, out: [Performer] = [], facts: [(id: String, source: String, facts: JSONObject)] = []
            for b in batch {
                guard let i = lib.firstIndex(where: { $0.id == b.id }) else { continue }
                let r = apply(b.got, to: lib[i], library: lib)
                lib[i] = r.performer; followed += r.followed; out.append(r.performer)
                for x in r.records where recordVerdictFor(r.performer, x).ok || !recordVerdictFor(r.performer, x).strong {
                    facts.append((b.id, x.tag.hasPrefix("t:") ? "ThePornDB" : "StashDB", x.tag.hasPrefix("t:") ? tpdbAsStash(x.rec) : x.rec))
                }
                if let d = attrs(r.performer, r.records) { attrsNew[b.id] = ["t": .double(nowMs), "d": .object(d)] }
            }
            if !out.isEmpty { m.save(out, by: .source) }
            m.noteSourceFacts(facts)
            batch.removeAll()
        }
        for (i, p) in todo.enumerated() {
            if Task.isCancelled { break }
            progress?("\(p.name) (\(i + 1)/\(todo.count))")
            let got = await fetch(p)
            guard !got.isEmpty else { continue }
            batch.append((id: p.id, got: got))
            n += 1
            if batch.count >= 10 { flush() }
        }
        flush()
        if followed > 0 { DiagLog.shared.info("مراجعة البيانات: تبعنا \(followed) سجل دمجه StashDB") }
        if n > 0 {
            if !attrsNew.isEmpty { try? m.store.setKV("attr_cache", .object((m.store.kv("attr_cache")?.object ?? [:]).merging(attrsNew) { _, x in x })) }
            m.reload()
        }
        return n
    }

    /// المهمة الخلفية (iOS يقرر الوقت): 6 ممثلات فقط في المرة، بلا واجهة.
    static func backgroundPass() async {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Favorites", isDirectory: true)
        guard let store = try? Store(directory: base) else { return }
        Net.shared.keys = { Keychain.get($0.rawValue) }
        let nowMs = Date().timeIntervalSince1970 * 1000
        var lib = store.loadAll()
        let todo = lib.filter { !$0.isMinor && !$0.recordTags.isEmpty && nowMs - $0.photoCheckedAt > weekMs }
            .sorted { ($0.photoCheckedAt, $0.fav ? 0 : 1) < ($1.photoCheckedAt, $1.fav ? 0 : 1) }.prefix(6)
        for p in todo where !Task.isCancelled {
            let got = await fetch(p), known = lib
            guard !got.isEmpty else { continue }
            // على النسخة الموجودة الآن في القاعدة (ممكن فتحت التطبيق وقيّمت أثناء الجلب)
            let saved = (try? store.update([p.id]) { apply(got, to: $0, library: known).performer }) ?? []
            if let n = saved.first, let i = lib.firstIndex(where: { $0.id == n.id }) { lib[i] = n }
        }
    }
}

// MARK: - التراجع (آخر إصلاح فقط)

enum ReviewUndo {
    /// الحقول اللي تغيّرها الإصلاحات — التراجع يرجّع هذي بس، وما يلمس باقي سجلها.
    static let fields = ["photos", "thumb", "photoSrc", "stashIds", "stashId", "pdbIds", "pdbId", "notHer", "careerManual", "coverBy", "coverWas"]
    static let ttlMs: Double = 86_400_000

    /// يحفظ نسخة السجلات قبل الإصلاح، ومعرّفات المحذوفات (تروح لسلة الاسترجاع المحلية).
    /// [after] = السجلات بعد الإصلاح: لو تعدّلت بعدها ما نرجّعها (عشان ما نمسح تعديل أحدث).
    @MainActor static func remember(_ m: AppModel, before: [Performer], after: [Performer] = [], deleted: [String] = []) {
        guard !before.isEmpty || !deleted.isEmpty else { return }
        let upd = Dictionary(after.map { ($0.id, JSONValue.int($0.updated)) }, uniquingKeysWith: { a, _ in a })
        try? m.store.setKV("review_undo", ["at": .double(Date().timeIntervalSince1970 * 1000), "recs": .array(before.map { .object($0.raw) }),
                                           "upd": .object(upd), "del": .array(deleted.map { .string($0) })])
    }
    @MainActor static func current(_ m: AppModel) -> JSONValue? {
        guard let u = m.store.kv("review_undo"), Date().timeIntervalSince1970 * 1000 - (u["at"]?.number ?? 0) < ttlMs else { return nil }
        return u
    }
    @MainActor static func available(_ m: AppModel) -> Bool {
        guard let u = current(m) else { return false }
        return !(u["recs"]?.array ?? []).isEmpty || !(u["del"]?.array ?? []).isEmpty
    }
    @MainActor static func undo(_ m: AppModel) -> Bool {
        guard let u = current(m) else { try? m.store.setKV("review_undo", .null); return false }
        let at = u["at"]?.number ?? 0
        let upd = u["upd"]?.object ?? [:]
        let recs: [Performer] = (u["recs"]?.array ?? []).compactMap { v in
            guard let b = v.object.map({ Performer($0) }), let cur = m.performer(b.id) else { return nil }
            // تعدّلت بعد الإصلاح؟ نخليها (النسخ القديمة بلا upd: نسمح بدقيقة بعد اللقطة).
            if let f = upd[b.id]?.number { if Double(cur.updated) > f { return nil } }
            else if Double(cur.updated) > at + 60_000 { return nil }
            var ch: JSONObject = [:]
            for k in fields where cur.raw[k] != b.raw[k] { ch[k] = b.raw[k] ?? .null }
            return ch.isEmpty ? nil : cur.with(ch)
        }
        var ok = recs.isEmpty || m.save(recs, by: .undo)
        let del = Set((u["del"]?.array ?? []).compactMap { $0.string })
        if !del.isEmpty {
            let back = m.bin.filter { del.contains($0.id) }
            if !back.isEmpty, m.save(back.map { $0.with([:]) }, by: .restore) { try? m.writeBin(m.bin.filter { !del.contains($0.id) }) } else if !back.isEmpty { ok = false }
        }
        try? m.store.setKV("review_undo", .null)
        return ok
    }
}

// MARK: - الشاشة

@MainActor func loadFaceOdd(_ m: AppModel) -> [String: [String]] {
    (m.store.kv("face_odd")?.object ?? [:]).mapValues { ($0.array ?? []).compactMap { $0.string } }
}

/// الملاحظات محسوبة خارج خيط الواجهة. nil = المكتبة تغيّرت أثناء الحساب (الشاشة تعيده بنفسها مع revision).
@MainActor func loadReviewIssues(_ m: AppModel) async -> [ReviewIssue]? {
    let ps = m.performers, odd = loadFaceOdd(m), rev = m.revision
    let l = await Task.detached(priority: .userInitiated) { reviewIssues(ps, faceOdd: odd) }.value
    return rev == m.revision ? l : nil
}

struct DataReviewView: View {
    @Environment(AppModel.self) private var model
    @State private var issues: [ReviewIssue] = []
    @State private var busy: String?
    @State private var job: Task<Void, Never>?
    @State private var confirmAll = false
    @State private var canUndo = false
    @State private var changes = 0

    var body: some View {
        ThemedList {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(issues.isEmpty ? "ما فيه شي للمراجعة" : "\(issues.count) ملاحظة").font(Theme.display(18))
                    Text(subtitle).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }.padding(.vertical, 4)
                let safe = issues.filter(\.safe)
                if !safe.isEmpty {
                    Button { confirmAll = true } label: { Label("صلّح الكل (\(safe.count) إصلاح مؤكد)", systemImage: "wand.and.stars") }
                        .disabled(busy != nil)
                }
                if canUndo {
                    Button { if ReviewUndo.undo(model) { Haptic.success(); model.toast = "رجّعنا آخر إصلاح" }; refresh() } label: { Label("تراجع عن آخر إصلاح", systemImage: "arrow.uturn.backward") }
                }
                if let busy {
                    HStack { ProgressView(); Text(busy).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted); Spacer(); Button("إيقاف") { job?.cancel() }.font(Theme.font(TextSize.note)) }
                } else {
                    Button { start { p in await DataReviewJob.run(model, ids: model.performers.filter { !$0.recordTags.isEmpty }.map(\.id), limit: .max, progress: p) } } label: {
                        Label("افحص صورهم ومسيرتهم الحين", systemImage: "arrow.triangle.2.circlepath")
                    }
                    if FaceEngine.ready {
                        Button { start { p in await FaceEngine.scanOdd(model, limit: 40, progress: p) } } label: { Label("افحص الوجوه على جهازك (40 ممثلة)", systemImage: "face.smiling") }
                    }
                }
            } footer: {
                Text("الفحص يقارن كل صورة بسجلها هي في StashDB وThePornDB، ويحدّث «معتزلة/نشطة» من المصدر. يصير وحده كل أسبوع على الواي فاي. ما نحذف أي ممثلة بدون ما تختار.").font(Theme.font(TextSize.note))
            }
            ForEach(ReviewGroup.allCases, id: \.self) { g in
                let gi = issues.filter { $0.kind.group == g }
                if !gi.isEmpty {
                    PageSection("\(g.title) (\(gi.count))") {
                        ForEach(ReviewKind.allCases.filter { $0.group == g }, id: \.self) { k in
                            let ki = gi.filter { $0.kind == k }
                            if !ki.isEmpty {
                                NavigationLink { ReviewKindView(kind: k).themedScreen() } label: {
                                    HStack {
                                        Text(k.title).font(Theme.font(14.5))
                                        Spacer()
                                        let s = ki.filter(\.safe).count
                                        if s > 0 { Text("\(s) مؤكد").font(Theme.font(TextSize.note)).foregroundStyle(Theme.ok) }
                                        Text("\(ki.count)").font(Theme.font(13, .bold)).foregroundStyle(Theme.muted)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Section {
                NavigationLink(value: Route.section("changes")) { HStack { Text("تغيّرات المصادر"); Spacer(); if changes > 0 { Text("\(changes)").foregroundStyle(Theme.muted) } } }
            } footer: { Text("وين بياناتك تختلف عن StashDB وThePornDB والمواقع.").font(Theme.font(TextSize.note)) }
            let dups = duplicateGroups(model.performers).count
            if dups > 0 {
                Section {
                    NavigationLink { DuplicatesView().themedScreen() } label: { HStack { Text("سجلات مكررة لنفس الممثلة"); Spacer(); Text("\(dups)").foregroundStyle(Theme.muted) } }
                }
            }
        }
        .navigationTitle("مراجعة البيانات")
        .confirmationDialog("نطبّق \(issues.filter(\.safe).count) إصلاح مؤكد؟", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("صلّح الكل") { fixAll() }
        } message: { Text("نشيل الصور اللي من سجلات مو لها، ونفك ربط السجلات اللي ميلادها مختلف. ما نحذف أي ممثلة، وتقدر تتراجع.") }
        .task(id: model.revision) { refresh() }
        .onDisappear { job?.cancel() }
    }

    var subtitle: String {
        let checked = model.performers.filter { $0.photoCheckedAt > 0 }.count
        let linked = model.performers.filter { !$0.recordTags.isEmpty }.count
        return "انفحصت \(checked) من \(linked) ممثلة مربوطة بمصدر"
    }

    /// الحساب على المكتبة كاملة خارج خيط الواجهة.
    func refresh() {
        canUndo = ReviewUndo.available(model)
        Task { if let l = await loadReviewIssues(model) { issues = l }; changes = await model.sourceDiffs().count }
    }

    func start(_ work: @escaping @MainActor (@escaping (String) -> Void) async -> Int) {
        busy = "…"
        job = Task { @MainActor in
            let n = await work { s in busy = s }
            busy = nil
            model.toast = n > 0 ? "انفحصت \(n) ممثلة" : "ما قدرنا نفحص (تأكد من مفاتيح المصادر والنت)"
            refresh()
        }
    }

    func fixAll() {
        let safe = issues.filter(\.safe)
        let ids = Set(safe.map(\.performerId))
        let before = ids.compactMap { model.performer($0) }
        let fixed = before.compactMap { applyReviewFixes($0, safe) }
        guard !fixed.isEmpty else { return }
        ReviewUndo.remember(model, before: before.filter { b in fixed.contains { $0.id == b.id } }, after: fixed)
        if model.save(fixed) { Haptic.success(); model.toast = "صلّحنا \(fixed.count) ممثلة — تقدر تتراجع" }
        refresh()
    }
}

/// ملاحظات نوع واحد: لكل ملاحظة الإصلاح المناسب أو «خلّها».
struct ReviewKindView: View {
    @Environment(AppModel.self) private var model
    let kind: ReviewKind
    @State private var issues: [ReviewIssue] = []
    @State private var confirmDelete: ReviewIssue?

    var body: some View {
        ThemedList {
            if issues.isEmpty { Label("خلصت هذي القائمة", systemImage: "checkmark.circle").foregroundStyle(Theme.ok) }
            ForEach(issues.prefix(150)) { i in
                if let p = model.performer(i.performerId) { row(i, p) }
            }
            if issues.count > 150 { Text("و\(issues.count - 150) غيرها — صلّح هذول أول").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
        }
        .navigationTitle(kind.title)
        .toolbar {
            if issues.count > 1 && !actionsDelete {
                Menu {
                    Button("خلّها كلها (ما تطلع مرة ثانية)") { keep(issues) }
                    if issues.contains(where: \.safe) { Button("صلّح المؤكد منها") { fix(issues.filter(\.safe)) } }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .confirmationDialog("نحذف «\(confirmDelete.flatMap { model.performer($0.performerId)?.name } ?? "")» من مكتبتك؟", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("احذفها", role: .destructive) { if let i = confirmDelete { remove(i) }; confirmDelete = nil }
        } message: { Text("تروح لسلة الاسترجاع، وتقدر تتراجع من «مراجعة البيانات».") }
        .task(id: model.revision) { refresh() }
    }

    var actionsDelete: Bool { kind.group == .identity && kind != .mergedRecord }

    @ViewBuilder func row(_ i: ReviewIssue, _ p: Performer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                NavigationLink { PerformerReviewView(id: p.id).themedScreen() } label: {
                    HStack(spacing: 10) {
                        Avatar(p: p, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(Theme.font(TextSize.body, .semibold))
                            Text(i.detail).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(3)
                        }
                    }
                }
            }
            if !i.photo.isEmpty {
                HStack(spacing: 8) {
                    PhotoView(ref: i.photo).frame(width: 72, height: 96).clipShape(RoundedRectangle(cornerRadius: 9))
                    if !i.otherId.isEmpty, let o = model.performer(i.otherId) {
                        VStack { Avatar(p: o, size: 48); Text(o.name).font(Theme.font(TextSize.note)).lineLimit(1) }.frame(width: 70)
                    }
                    Spacer()
                }
            }
            HStack(spacing: 14) {
                switch i.kind {
                case .foreignPhoto, .sharedPhoto, .unknownPhoto, .faceMismatch:
                    Button("احذف الصورة", role: .destructive) { fix([i]) }
                case .wrongRecord:
                    Button("فك الربط وشيل صوره", role: .destructive) { fix([i]) }
                case .mergedRecord:
                    EmptyView()   // الربط من صفحتها، والدمج من «سجلات مكررة» (تطلع هناك)
                case .autoAdded, .weakRecord, .nameClash:
                    Button("احذفها", role: .destructive) { confirmDelete = i }
                case .careerSource:
                    Button("هي نشطة") { setManual(p, "active", i) }
                    Button("صح، معتزلة") { setManual(p, "retired", i) }
                }
                Button("خلّها") { keep([i]) }
                if i.safe { Spacer(); Text("مؤكد").font(Theme.font(TextSize.note)).foregroundStyle(Theme.ok) }
            }
            .buttonStyle(.borderless).font(Theme.font(13))
        }.padding(.vertical, 4)
    }

    func refresh() { Task { if let l = await loadReviewIssues(model) { issues = l.filter { $0.kind == kind } } } }

    func fix(_ list: [ReviewIssue]) {
        let before = Set(list.map(\.performerId)).compactMap { model.performer($0) }
        let fixed = before.compactMap { applyReviewFixes($0, list) }
        guard !fixed.isEmpty else { return }
        ReviewUndo.remember(model, before: before.filter { b in fixed.contains { $0.id == b.id } }, after: fixed)
        if model.save(fixed) { Haptic.success(); model.toast = "تم — تقدر تتراجع من «مراجعة البيانات»" }
        refresh()
    }
    func keep(_ list: [ReviewIssue]) {
        let ps = Set(list.map(\.performerId)).compactMap { model.performer($0) }
        model.save(ps.map { keepReview($0, list) })
        refresh()
    }
    func setManual(_ p: Performer, _ v: String, _ i: ReviewIssue) {
        let n = p.with(["careerManual": .string(v)])
        ReviewUndo.remember(model, before: [p], after: [n])
        model.save(n)
        refresh()
    }
    func remove(_ i: ReviewIssue) {
        ReviewUndo.remember(model, before: [], deleted: [i.performerId])
        model.delete(i.performerId)
        model.toast = "انحذفت — تقدر تتراجع"
        refresh()
    }
}

/// صورها وحالة كل صورة: مؤكدة من سجلها / من سجل ثاني / مجهولة. رجّعها من سجلها المؤكد، احذف، أو اختر غلاف ثاني.
struct PerformerReviewView: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var issues: [ReviewIssue] = []
    @State private var busy = false

    var body: some View {
        let p = model.performer(id)
        ThemedList {
            if let p {
                Section {
                    HStack(spacing: 12) {
                        Avatar(p: p, size: 54)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.name).font(Theme.font(16, .bold))
                            Text(p.photoCheckedAt > 0 ? "آخر فحص: \(Date(timeIntervalSince1970: p.photoCheckedAt / 1000).formatted(date: .abbreviated, time: .omitted))" : "ما انفحصت للحين")
                                .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                            let cs = careerSourceText(p)
                            if !cs.isEmpty { Text(cs).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                        }
                    }
                    Button { Task { busy = true; _ = await DataReviewJob.run(model, ids: [id], limit: 1); busy = false; refresh() } } label: {
                        Label(busy ? "نفحص…" : "افحصها الحين", systemImage: "arrow.triangle.2.circlepath")
                    }.disabled(busy || p.recordTags.isEmpty)
                    if verifiedPhotos(p).contains(where: { $0.hasPrefix("https://") }) {
                        Button { refetch(p) } label: { Label("رجّع صورها من سجلها المؤكد", systemImage: "checkmark.seal") }
                    }
                    NavigationLink(value: Route.performer(p.id)) { Label("افتح صفحتها", systemImage: "person.crop.circle") }
                } footer: {
                    if p.recordTags.isEmpty { Text("ما هي مربوطة بمصدر — اربطها من صفحتها عشان نقدر نتأكد من صورها.").font(Theme.font(TextSize.note)) }
                }
                PageSection("صورها (\(p.photos.count))") {
                    let verified = Set(verifiedPhotos(p))
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(p.photos, id: \.self) { ref in
                            let issue = issues.first { $0.photo == ref }
                            VStack(spacing: 4) {
                                PhotoView(ref: ref).frame(height: 132).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(issue != nil ? Theme.rose : verified.contains(ref) ? Theme.ok : Theme.line, lineWidth: 2))
                                Text(ref == p.cover ? "الغلاف" : issue.map { $0.kind.short } ?? (verified.contains(ref) ? (ref.hasPrefix("https://") ? "مؤكدة" : "من معرضك") : "—"))
                                    .font(Theme.font(TextSize.note)).foregroundStyle(issue != nil ? Theme.rose : Theme.muted).lineLimit(1)
                                Menu {
                                    if ref != p.cover { Button("اجعلها الغلاف") { cover(p, ref) } }
                                    Button("احذفها", role: .destructive) { removePhoto(p, ref) }
                                    if let issue { Button("خلّها (هي لها)") { model.save(keepReview(p, [issue])); refresh() } }
                                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
                            }
                        }
                    }.padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("مراجعة صورها")
        .task(id: model.revision) { refresh() }
    }

    func refresh() { Task { if let l = await loadReviewIssues(model) { issues = l.filter { $0.performerId == id } } } }
    func refetch(_ p: Performer) {
        guard let n = refetchVerified(p) else { return }
        ReviewUndo.remember(model, before: [p], after: [n])
        if model.save(n) { Haptic.success(); model.toast = "رجعت صورها من سجلها المؤكد (\(n.photos.count))" }
    }
    func cover(_ p: Performer, _ ref: String) {
        var l = p.photos.filter { $0 != ref }; l.insert(ref, at: 0)
        let n = p.with(["photos": .array(l.map { .string($0) }), "thumb": .string(ref), "coverBy": "me", "coverWas": .null])   // اختاره بنفسه: «رجّعها كلها» ما يلمسه
        ReviewUndo.remember(model, before: [p], after: [n])
        model.save(n)
    }
    func removePhoto(_ p: Performer, _ ref: String) {
        let l = p.photos.filter { $0 != ref }
        var ch: JSONObject = ["photos": .array(l.map { .string($0) })]
        if p.thumb == ref || p.thumb.isEmpty { ch["thumb"] = .string(l.first ?? "") }
        let n = p.with(ch)
        ReviewUndo.remember(model, before: [p], after: [n])
        model.save(n)
    }
}
