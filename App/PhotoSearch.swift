import SwiftUI
import BackgroundTasks
import FavCore

// «ابحث في صورك بالوصف»: النموذج يُنزّل مرة بموافقته (108 م.ب)، والفهرسة على دفعات صغيرة: وأنت في الشاشة، أو والجوال على الشاحن.
// كل شي على الجهاز. النموذج والمجزّئ والفهرس في FavCore (ClipModel، ClipSearch). بلا أي تعرّف على وجوه.

@MainActor @Observable final class PhotoSearch {
    static let shared = PhotoSearch()
    nonisolated static let taskId = "com.favlib.favoritesnative.photos"
    private(set) var ready = ClipFiles.ready(PhotoSearch.modelDir)
    private(set) var downloading: Double?
    private(set) var failed = ""
    private(set) var indexing = false
    private(set) var done = 0
    private(set) var total = 0
    @ObservationIgnored private var index: PhotoIndex?
    @ObservationIgnored private let clip = ClipModel(dir: PhotoSearch.modelDir)
    @ObservationIgnored private var stop = false

    /// خارج نسخ iCloud (ينّزل وينبني من جديد).
    nonisolated static let home: URL = {
        var d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PhotoSearch", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true; try? d.setResourceValues(v)
        return d
    }()
    nonisolated static var modelDir: URL { home.appendingPathComponent("model", isDirectory: true) }
    nonisolated private static var indexURL: URL { home.appendingPathComponent("photos.clp") }
    static var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(ClipFiles.bytes), countStyle: .file) }

    // MARK: النموذج

    static let unavailable = "نموذج الوصف ما يشتغل على جوالك، فالبحث بالوصف مو متاح."

    func install() async {
        guard downloading == nil, !ready else { return }
        downloading = 0; failed = ""
        defer { downloading = nil }
        let tmp = Self.home.appendingPathComponent("download", isDirectory: true)
        try? FileManager.default.removeItem(at: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var got = 0
        for f in ClipFiles.all {
            let before = got
            let watch = FaceEngine.Progress { p in Task { @MainActor in if self.downloading != nil { self.downloading = (Double(before) + p * Double(f.size)) / Double(ClipFiles.bytes) } } }
            guard let r = try? await URLSession.shared.download(from: f.url, delegate: watch), (r.1 as? HTTPURLResponse)?.statusCode == 200 else { failed = "ما نزل النموذج. تأكد من النت وجرّب مرة ثانية."; return }
            let to = tmp.appendingPathComponent(f.path)
            let ok = await Task.detached { () -> Bool in
                try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                return (try? FileManager.default.moveItem(at: r.0, to: to)) != nil && ClipFiles.check(f, at: to)
            }.value
            guard ok else { failed = "الملف اللي نزل مو نفس الأصلي، فما ركّبناه."; return }
            got += f.size
        }
        downloading = 1
        do { try await ClipFiles.compile(from: tmp, into: Self.modelDir) } catch { failed = "ما تركّب النموذج على جهازك."; return }
        // ما نقول «جاهز» إلا بعد ما يشتغل فعلًا على هذا الجوال
        let clip = clip
        guard await Task.detached(priority: .userInitiated, operation: { clip.works() }).value else { remove(); failed = Self.unavailable; return }
        ready = ClipFiles.ready(Self.modelDir)
        Self.schedule()
    }
    func remove() {
        stop = true
        free(); index = nil; done = 0
        try? FileManager.default.removeItem(at: Self.modelDir); try? FileManager.default.removeItem(at: Self.indexURL)
        ready = false
    }
    func rest() { stop = true; free() }
    /// في الخلفية: ينتظر صورة أو كلمة تنحسب، وأول تحميل للنموذج يطوّل.
    private func free() { let c = clip; Task.detached(priority: .utility) { c.unload() } }

    // MARK: الفهرس

    private func loaded() async -> PhotoIndex {
        if let index { return index }
        let i = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: Self.indexURL)).flatMap { PhotoIndex(data: $0) } ?? PhotoIndex() }.value
        index = i
        return i
    }
    private func write(_ i: PhotoIndex) async { await Task.detached(priority: .utility) { try? i.data.write(to: Self.indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }.value }

    /// صور البالغات فقط، المفضلات أول.
    private static func refs(_ m: AppModel) -> [String] {
        var seen = Set<String>()
        return m.performers.filter { !$0.isMinor }.sorted { ($0.fav ? 1 : 0, $0.rating) > ($1.fav ? 1 : 0, $1.rating) }.flatMap(\.photos).filter { r in
            (r.hasPrefix("file:") || (r.hasPrefix("https://") && URL(string: r).map(PhotoView.isTrusted) == true)) && seen.insert(r).inserted
        }
    }

    /// يفهرس حتى [limit] صورة، ويحفظ كل 60. صورة من النت ما تنّزل على بيانات الجوال.
    func build(_ m: AppModel, limit: Int = .max) async {
        guard ready, !indexing, !DemoData.enabled else { return }
        indexing = true; stop = false
        defer { indexing = false }
        var ix = await loaded()
        let all = Self.refs(m)
        ix.keep(Set(all.map(PhotoIndex.key)))
        total = all.count; done = all.filter(ix.has).count
        var n = 0, fails = 0, bad = 0
        for ref in all where !ix.has(ref) {
            if stop || Task.isCancelled || n >= limit || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { break }
            let local = ref.hasPrefix("file:")
            if !local, DataSaver.expensive { continue }
            guard let img = await ImageLoader.load(ref, px: 640, store: m.store, priority: .low), let cg = img.cgImage else {
                if local { ix.add(ref, []) }   // ملف تالف: ما نعيده كل مرة. صورة نت ما وصلت نعيدها بعدين
                fails += 1
                if fails > 12 && n == 0 { break }
                continue
            }
            let clip = clip
            guard let v = await Task.detached(priority: .utility, operation: { try? clip.embed(cg) }).value else {
                // ولا صورة نجحت: العطل من النموذج، فما نعلّم صوره «خلصت»
                bad += 1
                if n == 0 { if bad >= 3 { failed = Self.unavailable; break }; continue }
                ix.add(ref, []); continue
            }
            ix.add(ref, v)
            failed = ""
            n += 1; done += 1
            if n % 60 == 0 { index = ix; await write(ix) }
        }
        index = ix
        await write(ix)
    }

    struct Hit: Identifiable, Sendable { let performerId: String; let ref: String; let score: Float; var id: String { ref } }
    func search(_ caption: String, _ m: AppModel) async -> [Hit]? {
        let ix = await loaded(), clip = clip
        guard let q = await Task.detached(priority: .userInitiated, operation: { try? clip.embed(caption) }).value else { return nil }
        var owner: [UInt64: (String, String)] = [:]
        for p in m.performers where !p.isMinor { for r in p.photos { owner[PhotoIndex.key(r)] = owner[PhotoIndex.key(r)] ?? (p.id, r) } }
        return await Task.detached(priority: .userInitiated) { ix.search(q, limit: 90).filter { $0.score > 0.14 }.compactMap { h in owner[h.key].map { Hit(performerId: $0.0, ref: $0.1, score: h.score) } } }.value
    }

    /// العربي ⇒ جملة إنجليزية: نموذج Apple على الجهاز لو متوفر، وإلا القاموس.
    static func caption(_ text: String) async -> (prompt: String, unknown: [String])? {
        if text.allSatisfy(\.isASCII) { return ("a photo of " + text, []) }
        if AppleAI.status == "available", let r = await AppleAI.ask(text, instructions: clipTranslateInstructions) {
            let line = r.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'.")) ?? ""
            if line.lowercased().hasPrefix("a photo"), line.count < 200, line.allSatisfy(\.isASCII) { return (line, []) }
        }
        return clipPrompt(text)
    }

    // MARK: وقت الفراغ

    nonisolated static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { task in
            let work = Task { @MainActor in
                if let m = AppModel.shared { await shared.build(m); shared.rest() }
                if shared.done < shared.total { schedule() }
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }
    /// على الشاحن بس.
    nonisolated static func schedule() {
        let r = BGProcessingTaskRequest(identifier: taskId)
        r.requiresExternalPower = true; r.requiresNetworkConnectivity = true; r.earliestBeginDate = Date(timeIntervalSinceNow: 1800)
        try? BGTaskScheduler.shared.submit(r)
    }
    /// والتطبيق مفتوح على الشاحن: دفعة صغيرة كل كم دقيقة.
    func idle(_ m: AppModel) async {
        guard ready, !indexing else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        guard [.charging, .full].contains(UIDevice.current.batteryState), !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        await build(m, limit: 40)
        clip.unload()
    }
}

struct PhotoSearchView: View {
    @Environment(AppModel.self) private var model
    private var ps: PhotoSearch { .shared }
    @State private var text = ""
    @State private var hits: [PhotoSearch.Hit] = []
    @State private var note = ""
    @State private var busy = false
    @State private var opened: PhotoSearch.Hit?
    @State private var confirmRemove = false

    var body: some View {
        Group { if ps.ready { results } else { intro } }
            .background(Theme.bg)
            .navigationTitle("ابحث في صورك").navigationBarTitleDisplayMode(.inline)
            .onDisappear { ps.rest() }
    }

    private var intro: some View {
        ScrollView {
            VStack(spacing: Space.l) {
                EmptyStateText(icon: "text.magnifyingglass", title: "اكتب وصف، ونطلّع الصورة", message: "مثل «شقراء بفستان أحمر على الشاطئ». يحتاج نموذج يتركّب مرة وحدة، وبعدها كل شي على جهازك وما تطلع منه أي صورة.")
                if let p = ps.downloading {
                    ProgressView(value: p).tint(Theme.gold)
                    Text(p >= 1 ? "نركّبه على جهازك…" : "\(Int(p * 100))٪ من \(PhotoSearch.sizeText)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                } else {
                    Button { Task { await ps.install(); if ps.ready { await ps.build(model) } } } label: { PrimaryLabel(text: "نزّل النموذج (\(PhotoSearch.sizeText))", icon: "arrow.down.circle") }.buttonStyle(PressScale())
                }
                if !ps.failed.isEmpty { Text(ps.failed).font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose).multilineTextAlignment(.center) }
                Text("MobileCLIP-S0 من Apple، برخصتها للاستخدام الشخصي. نجرّبه على جوالك بعد التنزيل، ولو ما اشتغل نقول لك ونحذفه.").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
            }.padding(Space.xl).padding(.top, Space.xxl)
        }
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                if ps.indexing || ps.done < ps.total {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ProgressView(value: Double(ps.done), total: Double(max(1, ps.total))).tint(Theme.gold)
                        Text("جهّزنا \(ps.done) من \(ps.total) صورة. يكمل وأنت هنا، أو والجوال على الشاحن.").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                    }
                }
                if !ps.failed.isEmpty { Text(ps.failed).font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose) }
                if busy { ProgressView().frame(maxWidth: .infinity).padding(Space.xl) }
                if !note.isEmpty { Text(note).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                if hits.isEmpty && !busy && note.isEmpty {
                    EmptyStateText(icon: "photo.on.rectangle.angled", title: "وش تدوّر؟", message: "لون اللبس، المكان، الشعر، الوضعية، الإضاءة. كلمتين أو ثلاث تكفي.").frame(maxWidth: .infinity).padding(.top, Space.xxl)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Space.s)], spacing: Space.m) {
                    ForEach(hits) { h in
                        if let p = model.performer(h.performerId) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Button { opened = h } label: { CardImage { PhotoView(ref: h.ref) } }.buttonStyle(PressScale()).accessibilityLabel("صورة \(p.name)")
                                NavigationLink(value: Route.performer(p.id)) { Text(p.name).font(Theme.font(TextSize.small)).foregroundStyle(Theme.text).lineLimit(1).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }.padding(Space.l)
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "شقراء بفستان أحمر…")
        .onSubmit(of: .search) { Task { await run() } }
        .task { await ps.build(model) }
        .toolbar { Menu { Button("احذف النموذج والفهرس", role: .destructive) { confirmRemove = true } } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات") }
        .confirmationDialog("نحذف النموذج (\(PhotoSearch.sizeText)) والفهرس؟", isPresented: $confirmRemove, titleVisibility: .visible) { Button("احذف", role: .destructive) { ps.remove(); hits = [] } }
        .fullScreenCover(item: $opened) { h in
            if let p = model.performer(h.performerId) { PhotoViewer(p: p, start: p.photos.firstIndex(of: h.ref) ?? 0) }
        }
    }

    private func run() async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        busy = true; note = ""; defer { busy = false }
        guard let c = await PhotoSearch.caption(t) else { hits = []; note = "ما فهمت الوصف. جرّب كلمات عن اللبس أو اللون أو المكان، أو اكتبه بالإنجليزي."; return }
        guard let r = await ps.search(c.prompt, model) else { hits = []; note = PhotoSearch.unavailable; return }
        hits = r
        note = r.isEmpty ? "ما لقينا صورة قريبة من الوصف" : c.unknown.isEmpty ? "" : "ما فهمت: " + c.unknown.joined(separator: "، ")
    }
}
