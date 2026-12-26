import SwiftUI
import AVKit
import BackgroundTasks
import FavCore

// إضافات «الحسابات»: الحفظ على الجهاز، التحليل (بصمة الصورة للمكرر + التعرّف بالوجه)،
// صف «الجديد»، صفحة الحساب الشبكية، المحفوظة، وفحص الخلفية للمفضلات.

// MARK: المحفوظة على جهازك

/// نسخة من المقطع في Documents/SavedClips — تعمل بلا إنترنت وتبقى بعد انتهاء رابطه. (kv: social_saved)
enum SocialSaved {
    static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SavedClips", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func file(_ key: String) -> URL { dir.appendingPathComponent(key.replacingOccurrences(of: ":", with: "_") + ".mp4") }
    static func entries(_ store: Store) -> [SocialClip] { (store.kv("social_saved")?.array ?? []).compactMap(SocialClip.init) }
    /// المحفوظة التي ملفها موجود فعلًا.
    static func all(_ store: Store) -> [(SocialClip, URL)] {
        entries(store).compactMap { c in let f = file(c.key); return FileManager.default.fileExists(atPath: f.path) ? (c, f) : nil }
    }
    static func isSaved(_ store: Store, _ key: String) -> Bool { FileManager.default.fileExists(atPath: file(key).path) }

    /// حفظ/إزالة. بث HLS (Bluesky) لا يُحفظ كملف.
    @MainActor static func toggle(_ c: SocialClip, _ m: AppModel) async -> String {
        var list = entries(m.store)
        if isSaved(m.store, c.key) {
            try? FileManager.default.removeItem(at: file(c.key))
            list.removeAll { $0.key == c.key }
            try? m.store.setKV("social_saved", .array(list.map(\.json)))
            return "أُزيل من جهازك"
        }
        if isHLS(c.video) { return "محفوظ في «المحفوظة» (مقاطع Bluesky بث، لا تُنزَّل كملف)" }
        guard let u = URL(string: c.video) else { return "رابط غير صالح" }
        var req = URLRequest(url: u)
        if u.host?.lowercased().contains("redgifs.com") == true { req.setValue(SocialUA.value, forHTTPHeaderField: "User-Agent") }
        // من الذاكرة المؤقتة إن كان محمّلًا مسبقًا، وإلا تنزيل
        if let cached = ClipCache.cached(c.video) {
            try? FileManager.default.copyItem(at: cached, to: file(c.key))
        } else {
            guard let (tmp, res) = try? await URLSession.shared.download(for: req), ((res as? HTTPURLResponse)?.statusCode ?? 0) < 400 else { return "تعذّر التنزيل — جرّب لاحقًا" }
            try? FileManager.default.moveItem(at: tmp, to: file(c.key))
        }
        guard isSaved(m.store, c.key) else { return "تعذّر الحفظ" }
        list.removeAll { $0.key == c.key }; list.insert(c, at: 0)
        try? m.store.setKV("social_saved", .array(list.map(\.json)))
        return "حُفظ على جهازك ✓"
    }
}

// MARK: التحليل: بصمة الصورة (للمكرر بين المنصات) والتعرّف بالوجه

extension AppModel {
    @MainActor static var socialAnalyzing = false

    /// يحلل صور المقاطع الجديدة (حتى [limit] في المرة): بصمة dHash لكل صورة (kv: social_hash)،
    /// وإن كانت بصمات الوجوه جاهزة: صاحب المقطع غير معروف ⇒ مقارنة الوجه بممثلاتك (kv: social_faces).
    /// على الجهاز فقط، ولا يُقبل إلا تطابق قوي (≥ 45٪) في صورة فيها وجه أو وجهان.
    @MainActor func analyzeSocial(limit: Int = 60) async {
        guard !Self.socialAnalyzing, !DemoData.enabled else { return }
        Self.socialAnalyzing = true; defer { Self.socialAnalyzing = false }
        var hashes = store.kv("social_hash")?.object ?? [:]
        var faces = store.kv("social_faces")?.object ?? [:]
        let profiles = (store.kv("face_prof")?.object ?? [:]).compactMapValues { $0.array?.compactMap { $0.number.map(Float.init) } }
        let canFace = FaceEngine.ready && !profiles.isEmpty
        var known = Set<String>()
        for p in performers { for (pl, h) in socialHandles(p) { known.insert("\(pl.rawValue):\(h.lowercased())") } }
        let cache = store.kv("social_cache")?.object ?? [:]
        let inAccounts = Set(cache.values.flatMap { ($0.array ?? []).compactMap { $0["k"]?.string } })
        let all = ((store.kv("social_feed")?.array ?? []) + cache.values.flatMap { $0.array ?? [] }).compactMap(SocialClip.init)
            .filter { !$0.poster.isEmpty && clipAlive($0) }.sorted { $0.ts > $1.ts }
        var done = 0
        for c in all {
            if done >= limit || Task.isCancelled { break }
            let needHash = hashes[c.key] == nil
            let author = "\(c.platform.rawValue):\(c.handle.lowercased())"
            let needFace = canFace && faces[c.key] == nil && !inAccounts.contains(c.key) && !known.contains(author)
            guard needHash || needFace, let u = URL(string: c.poster) else { continue }
            done += 1
            var req = URLRequest(url: u, timeoutInterval: 15)
            if u.host?.lowercased().contains("redgifs.com") == true { req.setValue(SocialUA.value, forHTTPHeaderField: "User-Agent") }
            guard let (data, res) = try? await URLSession.shared.data(for: req), ((res as? HTTPURLResponse)?.statusCode ?? 0) < 400 else { continue }
            let (h, emb): (UInt64?, ([Float], Int)?) = await Task.detached(priority: .utility) {
                (UIImage(data: data).flatMap(dHash), needFace ? FaceEngine.embed(data) : nil)
            }.value
            if needHash { hashes[c.key] = .string(h.map { String($0, radix: 16) } ?? "") }
            if needFace {
                var hit: (String, Double)?
                if let e = emb, e.1 <= 2 {
                    for (pid, v) in profiles { let s = FaceEngine.cos(e.0, v); if s >= FaceEngine.same, s > (hit?.1 ?? 0) { hit = (pid, s) } }
                }
                faces[c.key] = hit.map { ["p": .string($0.0), "s": .double($0.1)] } ?? ["p": ""]
            }
        }
        // تنظيف: لا تكبر الذاكرة بلا حد
        let alive = Set(all.map(\.key))
        if hashes.count > 3000 { hashes = hashes.filter { alive.contains($0.key) } }
        if faces.count > 3000 { faces = faces.filter { alive.contains($0.key) } }
        try? store.setKV("social_hash", .object(hashes))
        try? store.setKV("social_faces", .object(faces))
    }
}

// MARK: صف «الجديد» (مثل الستوري)

struct SocialStoriesRow: View {
    let stories: [SocialStory]
    let who: [String: Performer]
    let onTap: (SocialStory) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(stories) { s in
                    Button { Haptic.tap(); onTap(s) } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .bottomTrailing) {
                                Group { if let p = who[s.whoId], !p.cover.isEmpty { Avatar(p: p, size: 52) } else { PlatformBadge(p: s.platform, size: 52) } }
                                    .padding(3)
                                    .overlay(Circle().strokeBorder(s.platform.brand, lineWidth: 2.5))
                                if s.unseen > 1 {
                                    Text("\(min(s.unseen, 99))").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1.5).background(Theme.rose, in: Capsule()).offset(x: 2, y: 2)
                                }
                            }
                            Text(s.title).font(Theme.font(10.5, s.inLibrary ? .semibold : .regular)).foregroundStyle(.white).lineLimit(1).frame(width: 62)
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 12)
        }
        .shadow(color: .black.opacity(0.4), radius: 4)
    }
}

// MARK: صفحة الحساب (شبكة مقاطعه)

struct SocialGridTarget: Identifiable { let id: String; let title: String }

struct SocialAccountGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: SocialGridTarget
    let st: ReelsState
    let onPick: (String) -> Void
    @State private var reels: [Reel] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                if let first = reels.first, let c = st.socialMeta[first.g.key] {
                    HStack(spacing: 14) {
                        ZStack(alignment: .bottomTrailing) {
                            Group { if let p = first.g.who.first, !p.cover.isEmpty { Avatar(p: p, size: 64) } else { PlatformBadge(p: c.platform, size: 64) } }
                            PlatformBadge(p: c.platform, size: 22).offset(x: 3, y: 3)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(target.title).font(Theme.font(19, .bold))
                            Text("@\(c.handle)، \(c.platform.name)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                            let unseen = reels.filter { model.reelSig.clips[$0.g.key]?["n"] == nil }.count
                            Text("\(reels.count) مقطع" + (unseen > 0 ? "، \(unseen) لم تشاهدها" : "")).font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if let u = URL(string: c.platform == .x ? "https://x.com/\(c.handle)" : c.platform == .ig ? "https://www.instagram.com/\(c.handle)/" : c.platform == .rg ? "https://www.redgifs.com/users/\(c.handle)" : "https://bsky.app/profile/\(c.handle)") {
                            Link(destination: u) { Image(systemName: "arrow.up.forward.app").font(.system(size: 20)) }
                        }
                    }.padding(Space.page)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(reels) { r in
                        Button { onPick(r.id); dismiss() } label: {
                            Color.black.aspectRatio(9 / 16, contentMode: .fit)
                                .overlay { if !r.g.p.isEmpty { PhotoView(ref: r.g.p) } }
                                .clipped()
                                .overlay(alignment: .bottomLeading) {
                                    if let c = st.socialMeta[r.g.key], c.views > 0 {
                                        Label(compactNum(c.views), systemImage: "play.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).padding(5).shadow(radius: 3)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if model.reelSig.clips[r.g.key]?["n"] == nil { Circle().fill(Theme.rose).frame(width: 8, height: 8).padding(6) }
                                }
                        }.buttonStyle(.plain)
                    }
                }
            }
            .background(Theme.bg)
            .navigationTitle(target.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
            .task { reels = st.socialReels(model, focus: ("pf", target.id), seed: 0) }
        }
    }
}

// MARK: المحفوظة على جهازي

/// مقطع محفوظ: نسخته على الجهاز، أو رابطه (إعلان عمل، أو بث ما ينزل كملف).
struct SocialSavedItem: Identifiable {
    let facts: ClipFacts, url: String, poster: String, title: String, clip: SocialClip?, onDevice: Bool
    var id: String { facts.key }
}

struct SocialSavedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("clips_saved_by") private var by = ClipGroups.By.who.rawValue
    @State private var items: [SocialSavedItem] = []
    @State private var shown: [Shown] = []
    @State private var loaded = false
    @State private var playing: SocialSavedItem?
    @State private var folders: [String: [String]] = [:]
    @State private var moving: SocialSavedItem?
    @State private var newFolder = ""
    @State private var askName = false
    private struct Shown: Identifiable { let id: String, title: String, items: [SocialSavedItem], folder: Bool }

    var body: some View {
        NavigationStack {
            ScrollView {
                if loaded && items.isEmpty {
                    EmptyNote(icon: "arrow.down.circle", title: "ما حفظت مقاطع للحين", message: "اضغط «حفظ» على أي مقطع. مقاطع الحسابات تنزل نسخة على جهازك وتشتغل بلا إنترنت.")
                }
                LazyVStack(alignment: .leading, spacing: Space.l) {
                    if !items.isEmpty {
                        WordTabs(selection: $by, items: [(ClipGroups.By.who.rawValue, "ممثلة"), (ClipGroups.By.tag.rawValue, "وسم"), (ClipGroups.By.mood.rawValue, "مزاج")]).padding(.horizontal, Space.m)
                    }
                    ForEach(shown) { g in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Label(g.title, systemImage: g.folder ? "folder.fill" : icon).font(Theme.font(TextSize.body, .semibold)); Spacer(); Text("\(g.items.count)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }.padding(.horizontal, 12)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) { ForEach(g.items) { it in tile(it) } }
                        }
                    }
                }.padding(.top, 8)
            }
            .background(Theme.bg)
            .navigationTitle("المقاطع المحفوظة").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
            .onAppear(perform: load)
            .onChange(of: by) { arrange() }
            .fullScreenCover(item: $playing) { p in FullVideoView(url: p.url, title: p.title) }
            .confirmationDialog("انقل إلى مجلد", isPresented: Binding(get: { moving != nil && !askName }, set: { if !$0 && !askName { moving = nil } }), titleVisibility: .visible) {
                ForEach(folders.keys.sorted(), id: \.self) { f in Button(f) { if let m = moving { SavedFolders.move(model, key: m.id, to: f); moving = nil; load() } } }
                Button("مجلد جديد…") { askName = true }
                if let m = moving, SavedFolders.folder(of: m.id, model) != nil { Button("بلا مجلد") { SavedFolders.move(model, key: m.id, to: nil); moving = nil; load() } }
            }
            .alert("اسم المجلد", isPresented: $askName) {
                TextField("مثلًا: الأفضل", text: $newFolder)
                Button("حفظ") { let n = newFolder.trimmingCharacters(in: .whitespaces); if let m = moving, !n.isEmpty { SavedFolders.move(model, key: m.id, to: n) }; newFolder = ""; moving = nil; askName = false; load() }
                Button("إلغاء", role: .cancel) { newFolder = ""; moving = nil; askName = false }
            }
        }
    }
    private var icon: String { by == ClipGroups.By.who.rawValue ? "person.crop.circle" : by == ClipGroups.By.tag.rawValue ? "number" : "sparkles" }

    /// مجلداته أولًا كما هي، ثم الباقي مجموعات لحالها.
    private func arrange() {
        let kind = ClipGroups.By(rawValue: by) ?? .who, of = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Shown] = [], filed = Set<String>()
        for f in folders.keys.sorted() {
            let keys = Set(folders[f] ?? []), l = items.filter { keys.contains($0.id) }
            filed.formUnion(l.map(\.id))
            if !l.isEmpty { out.append(Shown(id: "f:" + f, title: f, items: l, folder: true)) }
        }
        let names = Array(Set(items.flatMap { $0.facts.who }.compactMap { model.performer($0)?.name }))
        for g in ClipGroups.make(items.map(\.facts), by: kind, filed: filed, names: names) {
            let title: String
            if g.id.isEmpty { title = "غيرها" } else {
                switch kind {
                case .who: title = model.performer(g.id)?.name ?? g.id
                case .tag: title = SiteTags.title(g.id)
                case .mood: title = ClipGroups.moodTitle(g.id)
                }
            }
            out.append(Shown(id: "\(kind.rawValue):" + g.id, title: title, items: g.keys.compactMap { of[$0] }, folder: false))
        }
        shown = out
    }
    private func tile(_ it: SocialSavedItem) -> some View {
        Button { playing = it } label: {
            Color.black.aspectRatio(9 / 16, contentMode: .fit)
                .overlay { if !it.poster.isEmpty { PhotoView(ref: it.poster) } }
                .clipped()
                .overlay(alignment: .bottomLeading) { if let c = it.clip { PlatformBadge(p: c.platform, size: 16).padding(5).shadow(radius: 3) } }
        }.buttonStyle(.plain).accessibilityLabel(it.title)
        .contextMenu {
            Button { moving = it } label: { Label("انقل إلى مجلد", systemImage: "folder") }
            Button(role: .destructive) { remove(it) } label: { Label(it.onDevice ? "إزالة من جهازي" : "شيله من المحفوظة", systemImage: "trash") }
        }
    }
    private func remove(_ it: SocialSavedItem) {
        if model.reelSig.clips[it.id]?["s"] == 1 {
            var g = FavCore.WorkGroup(key: it.id); g.who = it.facts.who.compactMap { model.performer($0) }
            model.reelSig = toggleSave(model.reelSig, g); model.saveReelSig()
        }
        guard it.onDevice, let c = it.clip else { load(); return }
        Task { model.toast = await SocialSaved.toggle(c, model); load() }
    }
    private func load() {
        var o: [String: Performer] = [:]
        for p in model.performers { for (pl, h) in socialHandles(p) { let k = "\(pl.rawValue):\(h.lowercased())"; if o[k] == nil { o[k] = p } } }
        // حساب مو في المكتبة: مجموعته باسم الحساب
        func who(_ c: SocialClip) -> [String] { [o["\(c.platform.rawValue):\(c.handle.lowercased())"]?.id ?? "@\(c.handle)"] }
        func item(_ c: SocialClip, _ url: String, _ device: Bool) -> SocialSavedItem {
            SocialSavedItem(facts: ClipFacts(c, who: who(c)), url: url, poster: c.poster, title: c.text.isEmpty ? "@\(c.handle)" : c.text, clip: c, onDevice: device)
        }
        var l = SocialSaved.all(model.store).map { item($0.0, $0.1.absoluteString, true) }
        let have = Set(l.map(\.id)), marked = reelSaved(model.reelSig).filter { !have.contains($0) }
        var cached: [String: SocialClip] = [:]
        if marked.contains(where: { $0.hasPrefix("soc:") }) {
            let cache = model.store.kv("social_cache")?.object ?? [:]
            for v in cache.values.flatMap({ $0.array ?? [] }) + (model.store.kv("social_feed")?.array ?? []) { if let c = SocialClip(v), clipAlive(c) { cached[c.key] = c } }
        }
        for k in marked {
            if let c = cached[k] { if o["\(c.platform.rawValue):\(c.handle.lowercased())"] != nil { l.append(item(c, c.video, false)) } }
            else if let g = model.work(k), !g.tr.isEmpty {
                l.append(SocialSavedItem(facts: ClipFacts(key: k, text: g.t, who: g.who.map(\.id), studio: g.s, tags: g.tg), url: g.tr, poster: g.p, title: g.t, clip: nil, onDevice: false))
            }
        }
        items = l; folders = SavedFolders.all(model); loaded = true
        arrange()
    }
}

// MARK: فحص الخلفية: مقاطع مفضلاتك الجديدة (RedGIFs وBluesky — واجهات رسمية تعمل في الخلفية)

enum SocialBackground {
    /// حتى 8 حسابات للمفضلات في كل مرة يسمح بها iOS. يعيد عدد المقاطع الجديدة.
    static func check(_ store: Store) async -> Int {
        let cfg = SocialCfg(store.kv("social_cfg"))
        guard cfg.on, cfg.notify else { return 0 }
        let now = Date().timeIntervalSince1970
        var checked = (store.kv("social_checked")?.object ?? [:]).compactMapValues { $0.number }
        let favs = store.loadAll().filter { $0.fav && !$0.isMinor }
        let platforms = Set([SocialPlatform.rg, .bsky].filter { cfg.enabled($0) })
        let queue = socialQueue(favs, checked: checked, platforms: platforms, now: now, every: 3 * 3600, limit: 8)
        guard !queue.isEmpty else { return 0 }
        var cache = store.kv("social_cache")?.object ?? [:]
        var added = 0
        for t in queue {
            if Task.isCancelled { break }
            let r: ([SocialClip], String?)
            if t.platform == .rg { r = await RedGifs.account(t.handle) } else { r = await Bluesky.account(t.handle) }
            guard r.1 == nil || !r.0.isEmpty else { continue }
            checked[t.stateKey] = now
            let old = (cache[t.pid]?.array ?? []).compactMap(SocialClip.init)
            let oldKeys = Set(old.map(\.key))
            if !old.isEmpty { added += r.0.filter { !oldKeys.contains($0.key) }.count }   // أول جلب لا يُعد «جديدًا»
            cache[t.pid] = .array(mergeClips(old, r.0, keep: 40, now: now).map(\.json))
        }
        try? store.setKV("social_cache", .object(cache))
        try? store.setKV("social_checked", .object(checked.mapValues { .double($0) }))
        return added
    }
}

// MARK: التحديث التلقائي والتطبيق مغلق

/// «الحسابات» تتحدث في الخلفية: iOS يقرر التوقيت الفعلي (نطلب كل ساعة، وغالبًا يأتي أقل حسب استخدامك والبطارية).
/// • سريع (ضمن التحديث الخلفي العام، ~30 ث): الخلاصات (الواجهات الرسمية + X/انستقرام إن سمح الوقت) وحسابات المفضلات في RedGIFs/Bluesky.
/// • عميق (BGProcessing، حين يكون الجهاز خاملًا): جولة حسابات ممثلاتك كلها + تحليل الصور.
enum SocialAuto {
    static let deepId = "com.favlib.favoritesnative.socialdeep"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: deepId, using: nil) { task in
            scheduleDeep()
            let work = Task { @MainActor in
                let n = await run(deep: true)
                if n > 0 { await Background.notify("مقاطع جديدة من مفضلاتك", "\(n) مقطع جديد في «الحسابات»") }
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }
    static func schedule() { scheduleDeep() }
    /// السريع: ضمن التحديث الخلفي العام (Background).
    @MainActor static func quick() async {
        let n = await run(deep: false)
        if n > 0 { await Background.notify("مقاطع جديدة من مفضلاتك", "\(n) مقطع جديد في «الحسابات»") }
    }
    static func scheduleDeep() {
        let r = BGProcessingTaskRequest(identifier: deepId)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 3600); r.requiresNetworkConnectivity = true; r.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(r)
    }

    /// يعيد عدد مقاطع المفضلات الجديدة (للإشعار).
    @MainActor static func run(deep: Bool) async -> Int {
        guard let m = AppModel.shared, SocialCfg(m.store.kv("social_cfg")).on else { return 0 }
        let favIds = Set(m.performers.filter(\.fav).map(\.id))
        func favKeys() -> Set<String> {
            let cache = m.store.kv("social_cache")?.object ?? [:]
            return Set(cache.filter { favIds.contains($0.key) }.values.flatMap { ($0.array ?? []).compactMap { $0["k"]?.string } })
        }
        let before = favKeys()
        try? m.store.setKV("social_hourly", .double(Date().timeIntervalSince1970))
        var n = await SocialBackground.check(m.store)          // المفضلات في RedGIFs/Bluesky (سريع)
        if Task.isCancelled { return n }
        _ = await m.refreshSocialFeed(force: true)             // الخلاصات
        if deep && !Task.isCancelled {
            _ = await m.refreshSocial()
            await m.analyzeSocial(limit: 40)
            n = max(n, favKeys().subtracting(before).count)
        }
        // المهمة الطويلة (غالبًا ليلًا والجهاز على الشاحن) فرصة للنسخ الاحتياطي المستحق
        if deep && !Task.isCancelled { await AutoBackup.runIfDue(m) }
        if !Task.isCancelled { await WeeklyClipSummary.runIfDue(m) }
        if deep && !Task.isCancelled { await SitePrep.shared.background(seconds: 240) }
        return n
    }
}
