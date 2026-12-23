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
                            Text("@\(c.handle) · \(c.platform.name)").font(Theme.font(12.5)).foregroundStyle(Theme.muted)
                            let unseen = reels.filter { model.reelSig.clips[$0.g.key]?["n"] == nil }.count
                            Text("\(reels.count) مقطع" + (unseen > 0 ? " · \(unseen) لم تشاهدها" : "")).font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.gold)
                        }
                        Spacer()
                        if let u = URL(string: c.platform == .x ? "https://x.com/\(c.handle)" : c.platform == .ig ? "https://www.instagram.com/\(c.handle)/" : c.platform == .rg ? "https://www.redgifs.com/users/\(c.handle)" : "https://bsky.app/profile/\(c.handle)") {
                            Link(destination: u) { Image(systemName: "arrow.up.forward.app").font(.system(size: 20)) }
                        }
                    }.padding(16)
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

struct SocialSavedItem: Identifiable { let c: SocialClip; let file: URL; var id: String { c.key } }

struct SocialSavedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var items: [SocialSavedItem] = []
    @State private var playing: SocialSavedItem?
    @State private var showPlayer = false
    @State private var folders: [String: [String]] = [:]
    @State private var moving: SocialSavedItem?
    @State private var newFolder = ""
    @State private var askName = false
    /// صاحب كل حساب من مكتبتك (منصة:حساب ⇒ الاسم) — كان يُبحث في المكتبة كلها لكل مقطع في كل رسم.
    @State private var owners: [String: String] = [:]
    var body: some View {
        NavigationStack {
            ScrollView {
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle").font(.system(size: 40)).foregroundStyle(Theme.muted)
                        Text("لا مقاطع محفوظة بعد").font(Theme.font(15, .semibold))
                        Text("اضغط «حفظ» على أي مقطع في «الحسابات» لتنزل نسخة على جهازك تعمل بلا إنترنت.").font(Theme.font(12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }.padding(40)
                }
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: []) {
                    ForEach(groups, id: \.0) { grp in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Label(grp.0, systemImage: grp.2 ? "folder.fill" : "person.crop.circle").font(Theme.font(14, .bold)); Spacer(); Text("\(grp.1.count)").font(Theme.font(12)).foregroundStyle(Theme.muted) }.padding(.horizontal, 12)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) { ForEach(grp.1) { it in tile(it) } }
                        }
                    }
                }.padding(.top, 8)
            }
            .background(Theme.bg)
            .navigationTitle("المحفوظة على جهازي").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
            .onAppear(perform: load)
            .fullScreenCover(isPresented: $showPlayer) { if let p = playing { FullVideoView(url: p.file.absoluteString, title: p.c.text.isEmpty ? "@\(p.c.handle)" : p.c.text) } }
            .confirmationDialog("انقل إلى مجلد", isPresented: Binding(get: { moving != nil && !askName }, set: { if !$0 && !askName { moving = nil } }), titleVisibility: .visible) {
                ForEach(folders.keys.sorted(), id: \.self) { f in Button(f) { if let m = moving { SavedFolders.move(model, key: m.c.key, to: f); moving = nil; load() } } }
                Button("مجلد جديد…") { askName = true }
                if let m = moving, SavedFolders.folder(of: m.c.key, model) != nil { Button("بلا مجلد (حسب الحساب)") { SavedFolders.move(model, key: m.c.key, to: nil); moving = nil; load() } }
            }
            .alert("اسم المجلد", isPresented: $askName) {
                TextField("مثلًا: الأفضل", text: $newFolder)
                Button("حفظ") { let n = newFolder.trimmingCharacters(in: .whitespaces); if let m = moving, !n.isEmpty { SavedFolders.move(model, key: m.c.key, to: n) }; newFolder = ""; moving = nil; askName = false; load() }
                Button("إلغاء", role: .cancel) { newFolder = ""; moving = nil; askName = false }
            }
        }
    }
    /// المجلدات أولًا، ثم البقية مجمّعة حسب الحساب/الممثلة.
    var groups: [(String, [SocialSavedItem], Bool)] {
        var out: [(String, [SocialSavedItem], Bool)] = []
        var used = Set<String>()
        for f in folders.keys.sorted() {
            let l = items.filter { folders[f]!.contains($0.c.key) }
            used.formUnion(l.map(\.id)); if !l.isEmpty { out.append((f, l, true)) }
        }
        var byWho: [String: [SocialSavedItem]] = [:]
        for it in items where !used.contains(it.id) {
            let owner = owners["\(it.c.platform.rawValue):\(it.c.handle.lowercased())"] ?? "@\(it.c.handle)"
            byWho[owner, default: []].append(it)
        }
        for (k, v) in byWho.sorted(by: { $0.value.count > $1.value.count }) { out.append((k, v, false)) }
        return out
    }
    func tile(_ it: SocialSavedItem) -> some View {
        Button { playing = it; showPlayer = true } label: {
            Color.black.aspectRatio(9 / 16, contentMode: .fit)
                .overlay { if !it.c.poster.isEmpty { PhotoView(ref: it.c.poster) } }
                .clipped()
                .overlay(alignment: .bottomLeading) { PlatformBadge(p: it.c.platform, size: 16).padding(5).shadow(radius: 3) }
        }.buttonStyle(.plain)
        .contextMenu {
            Button { moving = it } label: { Label("انقل إلى مجلد", systemImage: "folder") }
            Button("إزالة من جهازي", role: .destructive) { Task { model.toast = await SocialSaved.toggle(it.c, model); load() } }
        }
    }
    func load() {
        var o: [String: String] = [:]
        for p in model.performers { for (pl, h) in socialHandles(p) { let k = "\(pl.rawValue):\(h.lowercased())"; if o[k] == nil { o[k] = p.name } } }
        owners = o
        items = SocialSaved.all(model.store).map { SocialSavedItem(c: $0.0, file: $0.1) }; folders = SavedFolders.all(model) }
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
/// • سريع (BGAppRefresh، ~30 ث): الخلاصات (الواجهات الرسمية + X/انستقرام إن سمح الوقت) وحسابات المفضلات في RedGIFs/Bluesky.
/// • عميق (BGProcessing، حين يكون الجهاز خاملًا): جولة حسابات ممثلاتك كلها + تحليل الصور.
enum SocialAuto {
    static let refreshId = "com.favlib.favoritesnative.social"
    static let deepId = "com.favlib.favoritesnative.socialdeep"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshId, using: nil) { task in
            scheduleRefresh()
            let work = Task { @MainActor in
                let n = await run(deep: false)
                if n > 0 { await Background.notify("مقاطع جديدة من مفضلاتك", "\(n) مقطع جديد في «الحسابات»") }
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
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
    static func schedule() { scheduleRefresh(); scheduleDeep() }
    static func scheduleRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: refreshId); r.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(r)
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
