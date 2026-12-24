import SwiftUI
import AVKit
import Network
import FavCore
#if canImport(Translation)
import Translation
#endif

// إضافات «المقاطع»: الجديد منذ آخر زيارة، الخلطات، مؤقت الإيقاف، صورة داخل صورة، الترجمة، توفير البيانات،
// حالة المصادر، مجلدات المحفوظات، الحسابات المتكررة، وملخص الأسبوع.

// MARK: الإعدادات

struct ReelsPlus {
    var saver = true
    var lastVisit: Double = 0
    init(_ v: JSONValue?) {
        saver = v?["sv"]?.bool ?? true
        lastVisit = v?["lv"]?.number ?? 0
    }
    var json: JSONValue { .object(["sv": .bool(saver), "lv": .double(lastVisit)]) }
    @MainActor static func load(_ m: AppModel) -> ReelsPlus { ReelsPlus(m.store.kv("reels_plus")) }
    @MainActor func save(_ m: AppModel) { try? m.store.setKV("reels_plus", json) }
}

/// خلطات تصفية المقاطع (فوق الخلاصة).
enum ReelMix: String, CaseIterable, Identifiable {
    case all = "الكل", newOnly = "الجديد", favs = "مفضلاتي فقط", returned = "رجعوا", firstTime = "جديد عليها", studios = "استوديوهاتي"
    var id: String { rawValue }
    var icon: String {
        switch self { case .all: return "square.stack"; case .newOnly: return "calendar.badge.plus"; case .favs: return "heart"; case .returned: return "arrow.uturn.backward"; case .firstTime: return "sparkle"; case .studios: return "building.2" }
    }
    @MainActor func accepts(_ r: Reel, _ m: AppModel, meta: SocialClip?, lastVisit: Double) -> Bool {
        let t = m.derived.today
        switch self {
        case .all: return true
        case .newOnly: return ReelNew.isNew(r, meta: meta, since: lastVisit)
        case .favs: return r.g.who.contains { m.performer($0.id)?.fav == true }
        case .returned: let ids = Set(t.returned.map(\.0.id)); return r.g.who.contains { ids.contains($0.id) }
        case .firstTime: return t.firstTime[r.g.key] != nil
        case .studios:
            let fol = Set((m.store.kv("my_studios")?.array ?? []).compactMap { $0.string.map(norm) })
            return !r.g.s.isEmpty && fol.contains(norm(r.g.s))
        }
    }
}

enum ReelNew {
    /// جديد منذ آخر زيارة: مقطع حساب نُشر بعدها، أو عمل أُضيف لمكتبتك بعدها.
    static func isNew(_ r: Reel, meta: SocialClip?, since: Double) -> Bool {
        guard since > 0 else { return false }
        if let c = meta { return c.ts > since }
        return Double(r.g.a) / 1000 > since
    }
}

// MARK: توفير البيانات

enum DataSaver {
    /// شبكة مكلفة (بيانات الجوال/نقطة اتصال) أو «وضع البيانات المنخفضة».
    /// لين يوصل أول خبر عن الشبكة نحسبها غالية.
    nonisolated(unsafe) static var expensive = true
    static let monitor = NWPathMonitorBox()
    @MainActor static func active(_ m: AppModel) -> Bool { ReelsPlus.load(m).saver && expensive }
}
final class NWPathMonitorBox: @unchecked Sendable {
    private let mon = NWPathMonitor()
    init() {
        mon.pathUpdateHandler = { p in DataSaver.expensive = p.isExpensive || p.isConstrained }
        mon.start(queue: DispatchQueue(label: "favorites.datasaver"))
    }
}

// MARK: صورة داخل صورة

/// يشغّل المقطع في نافذة عائمة تبقى فوق التطبيق (وفوق التطبيقات الأخرى) وأنت تتصفح.
@MainActor final class PiPManager: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = PiPManager()
    private var player: AVPlayer?
    private var layer: AVPlayerLayer?
    private var holder: UIView?
    private var pip: AVPictureInPictureController?
    private var obs: NSKeyValueObservation?
    var active: Bool { pip?.isPictureInPictureActive == true }

    func start(url: URL, at seconds: Double, muted: Bool) -> Bool {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return false }
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let p = AVPlayer(playerItem: AVPlayerItem(asset: mediaAsset(url)))
        p.isMuted = muted
        let l = AVPlayerLayer(player: p); l.frame = CGRect(x: 0, y: 0, width: 160, height: 284); l.videoGravity = .resizeAspect
        let h = UIView(frame: CGRect(x: 0, y: 0, width: 2, height: 2)); h.alpha = 0.02; h.isUserInteractionEnabled = false; h.clipsToBounds = true
        h.layer.addSublayer(l)
        let win = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows }.flatMap { $0 }
        (win.first { $0.isKeyWindow } ?? win.first)?.addSubview(h)
        guard let c = AVPictureInPictureController(playerLayer: l) else { h.removeFromSuperview(); return false }
        c.delegate = self
        player = p; layer = l; holder = h; pip = c
        if seconds > 0 { p.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) }
        p.play()
        obs = c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { ctl, _ in
            if ctl.isPictureInPicturePossible { DispatchQueue.main.async { ctl.startPictureInPicture() } }
        }
        return true
    }
    func stop() {
        obs = nil
        pip?.stopPictureInPicture(); pip = nil
        player?.pause(); player = nil; layer = nil
        holder?.removeFromSuperview(); holder = nil
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in self.stop() }
    }
}

// MARK: الترجمة (على جهازك، iOS 17.4+)

struct TranslateCaption: ViewModifier {
    @Binding var show: Bool
    let text: String
    func body(content: Content) -> some View {
        #if canImport(Translation)
        if #available(iOS 17.4, *) { content.translationPresentation(isPresented: $show, text: text) } else { content }
        #else
        content
        #endif
    }
}
/// نص ليس عربيًا في أغلبه ⇒ يستحق زر «ترجم».
func needsTranslation(_ s: String) -> Bool {
    let letters = s.unicodeScalars.filter { CharacterSet.letters.contains($0) }
    guard letters.count >= 8 else { return false }
    let arabic = letters.filter { (0x0600...0x06FF).contains($0.value) }.count
    return Double(arabic) / Double(letters.count) < 0.4
}

// MARK: حالة المصادر

/// سجل صحة كل منصة (kv: social_health {p: {ok, fail, err, n}}) — يُكتب من جولات الجلب.
enum SourceHealth {
    @MainActor static func record(_ m: AppModel, _ p: SocialPlatform, ok: Bool, err: String = "") {
        var all = m.store.kv("social_health")?.object ?? [:]
        var o = all[p.rawValue]?.object ?? [:]
        let now = Date().timeIntervalSince1970
        if ok { o["ok"] = .double(now); o["n"] = .int(0); o["err"] = .string("") }
        else { o["fail"] = .double(now); o["n"] = .int(Int64((o["n"]?.int ?? 0) + 1)); o["err"] = .string(err) }
        all[p.rawValue] = .object(o)
        try? m.store.setKV("social_health", .object(all))
    }
    /// إيقاف مؤقت: 3 إخفاقات متتالية ⇒ لا محاولة لساعة (بدل تكرار الفشل على الفاضي).
    @MainActor static func paused(_ m: AppModel, _ p: SocialPlatform) -> Bool {
        guard let o = m.store.kv("social_health")?[p.rawValue]?.object else { return false }
        return (o["n"]?.int ?? 0) >= 3 && Date().timeIntervalSince1970 - (o["fail"]?.number ?? 0) < 3600
    }
    @MainActor static func reset(_ m: AppModel, _ p: SocialPlatform) {
        var all = m.store.kv("social_health")?.object ?? [:]; all[p.rawValue] = nil; try? m.store.setKV("social_health", .object(all))
    }
}

struct SourceHealthView: View {
    @Environment(AppModel.self) private var model
    @State private var signed: [SocialPlatform: Bool] = [:]
    @State private var running = false
    @State private var msg = ""
    var body: some View {
        let h = model.store.kv("social_health")?.object ?? [:]
        let cfg = SocialCfg(model.store.kv("social_cfg"))
        let diag = (model.store.kv("social_diag")?["lines"]?.array ?? []).compactMap(\.string)
        ThemedList {
            Section {
                ForEach(SocialPlatform.allCases, id: \.self) { p in
                    let o = h[p.rawValue]?.object ?? [:]
                    let okAt = o["ok"]?.number ?? 0, failAt = o["fail"]?.number ?? 0, n = o["n"]?.int ?? 0
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            PlatformBadge(p: p, size: 26)
                            Text(p.name).font(Theme.font(TextSize.body, .semibold))
                            Spacer()
                            Text(state(p, cfg: cfg, okAt: okAt, failAt: failAt, n: n).0).font(Theme.font(12, .semibold)).foregroundStyle(state(p, cfg: cfg, okAt: okAt, failAt: failAt, n: n).1)
                        }
                        if okAt > 0 { Text("آخر جلب ناجح: \(agoText(okAt))").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                        if failAt > okAt, let e = o["err"]?.string, !e.isEmpty { Text(e).font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose) }
                        if let line = diag.first(where: { $0.hasPrefix(p.name) }) { Text(line).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                        if SourceHealth.paused(model, p) { Button("استأنف الآن") { SourceHealth.reset(model, p) }.font(Theme.font(TextSize.note)) }
                    }.padding(.vertical, 2)
                }
            } footer: { Text("بعد 3 إخفاقات متتالية تتوقف المنصة ساعة تلقائيًا بدل تكرار الفشل. تويتر وانستقرام يُجلبان والتطبيق مفتوح فقط (iOS يوقف صفحات الويب في الخلفية).").font(Theme.font(TextSize.note)) }
            Section {
                Button { Task { running = true; msg = await model.refreshSocialFeed(force: true); running = false } } label: { HStack { Label("جلب الآن", systemImage: "arrow.clockwise"); if running { Spacer(); ProgressView() } } }.disabled(running)
                if !msg.isEmpty { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                NavigationLink(value: Route.social) { Label("إعدادات الحسابات وتسجيل الدخول", systemImage: "gearshape") }
            }
            FrequentAccountsSection()
        }
        .navigationTitle("حالة المصادر")
        .task { for p in SocialPlatform.allCases { signed[p] = await SocialSession.signedIn(p) } }
    }
    func state(_ p: SocialPlatform, cfg: SocialCfg, okAt: Double, failAt: Double, n: Int) -> (String, Color) {
        if !cfg.enabled(p) { return ("متوقفة", Theme.muted) }
        if signed[p] == false { return ("سجّل الدخول", Theme.gold) }
        if SourceHealth.paused(model, p) { return ("متوقفة مؤقتًا", Theme.rose) }
        if failAt > okAt { return ("مشكلة", Theme.rose) }
        if okAt > 0 { return ("تعمل", Theme.ok) }
        return ("لم تُجرَّب", Theme.muted)
    }
}

// MARK: حسابات تتكرر (ليست في مكتبتك)

struct FrequentAccountsSection: View {
    @Environment(AppModel.self) private var model
    @State private var rows: [(platform: SocialPlatform, handle: String, name: String, count: Int, face: Performer?)] = []
    var body: some View {
        Section {
            if rows.isEmpty { Text("لا حسابات متكررة خارج مكتبتك").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            ForEach(rows, id: \.handle) { r in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        PlatformBadge(p: r.platform, size: 22)
                        Text(r.name.isEmpty ? "@\(r.handle)" : r.name).font(Theme.font(TextSize.body, .semibold)).lineLimit(1)
                        Spacer()
                        Text("\(r.count) مقطع").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                    HStack {
                        if let p = r.face {
                            Button { link(r.platform, r.handle, to: p) } label: { Label("اربطه بـ\(p.name) (تطابق الوجه)", systemImage: "faceid") }.buttonStyle(.quiet).font(Theme.font(TextSize.note))
                        }
                        NavigationLink(value: Route.sources(r.name.isEmpty ? r.handle : r.name)) { Label("ابحث عنها في المصادر", systemImage: "magnifyingglass") }.font(Theme.font(TextSize.note))
                    }
                }
            }
        } header: { ListHeader("حسابات تتكرر عليك") } footer: { Text("حسابات ليست لممثلة في مكتبتك وظهرت لك 4 مرات فأكثر. إن طابق وجهها ممثلة عندك تقدر تربط الحساب بها.").font(Theme.font(TextSize.note)) }
        .task { rows = compute() }
    }
    func compute() -> [(platform: SocialPlatform, handle: String, name: String, count: Int, face: Performer?)] {
        var known = Set<String>()
        for p in model.performers { for (pl, h) in socialHandles(p) { known.insert("\(pl.rawValue):\(h.lowercased())") } }
        let faces = (model.store.kv("social_faces")?.object ?? [:]).compactMapValues { $0["p"]?.string }
        var c: [String: (SocialPlatform, String, String, Int, [String: Int])] = [:]
        for v in model.store.kv("social_feed")?.array ?? [] {
            guard let s = SocialClip(v), !s.handle.isEmpty else { continue }
            let k = "\(s.platform.rawValue):\(s.handle.lowercased())"
            if known.contains(k) { continue }
            var e = c[k] ?? (s.platform, s.handle, s.name, 0, [:])
            e.3 += 1
            if let pid = faces[s.key] { e.4[pid, default: 0] += 1 }
            c[k] = e
        }
        return c.values.filter { $0.3 >= 4 }.sorted { $0.3 > $1.3 }.prefix(15).map { e -> (platform: SocialPlatform, handle: String, name: String, count: Int, face: Performer?) in
            let face = e.4.filter { $0.value >= 2 }.max { $0.value < $1.value }.flatMap { model.performer($0.key) }
            return (e.0, e.1, e.2, e.3, face)
        }
    }
    func link(_ pl: SocialPlatform, _ handle: String, to p: Performer) {
        let change: JSONObject
        if pl == .x || pl == .ig {
            var accs = p.raw["accounts"]?.array ?? []
            accs.append(.object(["p": .string(pl == .x ? "x" : "instagram"), "v": .string(handle)]))
            change = ["accounts": .array(accs)]
        } else {
            var soc = p.raw["social"]?.array ?? []
            soc.append(.object(["p": .string(pl.rawValue), "h": .string(handle)]))
            change = ["social": .array(soc)]
        }
        if model.save(p.with(change)) { model.toast = "رُبط @\(handle) بـ\(p.name)"; rows.removeAll { $0.handle == handle } }
    }
}

// MARK: مجلدات المحفوظات

/// المجلدات (kv: saved_folders {اسم: [مفاتيح]}) — والمقاطع بلا مجلد تُجمع تلقائيًا حسب الحساب.
enum SavedFolders {
    @MainActor static func all(_ m: AppModel) -> [String: [String]] { (m.store.kv("saved_folders")?.object ?? [:]).mapValues { ($0.array ?? []).compactMap(\.string) } }
    @MainActor static func move(_ m: AppModel, key: String, to folder: String?) {
        var f = all(m)
        for k in f.keys { f[k]?.removeAll { $0 == key } }
        if let folder, !folder.isEmpty { f[folder, default: []].append(key) }
        f = f.filter { !$0.value.isEmpty || $0.key == folder }
        try? m.store.setKV("saved_folders", .object(f.mapValues { .array($0.map { .string($0) }) }))
    }
    @MainActor static func folder(of key: String, _ m: AppModel) -> String? { all(m).first { $0.value.contains(key) }?.key }
}

// MARK: ملخص الأسبوع

enum WeeklyClipSummary {
    /// مرة في الأسبوع: «وصلك N مقطع جديد من M من مفضلاتك».
    @MainActor static func runIfDue(_ m: AppModel) async {
        let now = Date().timeIntervalSince1970
        guard now - (m.store.kv("weekly_sum_at")?.number ?? 0) >= 7 * 86400, SocialCfg(m.store.kv("social_cfg")).on else { return }
        let cache = m.store.kv("social_cache")?.object ?? [:]
        var clips = 0, who = Set<String>()
        for p in m.performers where p.fav && !p.isMinor {
            let n = (cache[p.id]?.array ?? []).compactMap(SocialClip.init).filter { now - $0.ts < 7 * 86400 }.count
            if n > 0 { clips += n; who.insert(p.id) }
        }
        try? m.store.setKV("weekly_sum_at", .double(now))
        guard clips > 0 else { return }
        await Background.notify("ملخص أسبوعك في المقاطع", "وصلك \(clips) مقطع جديد من \(who.count) من مفضلاتك")
    }
}
