import SwiftUI
import LocalAuthentication
import CryptoKit
import BackgroundTasks
import WidgetKit
import FavCore

/// الخصوصية: قفل برمز (مُجزّأ بملح) أو Face ID، غطاء عند مغادرة التطبيق، تمويه الصور، والوضع الخاص للويدجت.
@Observable
final class Privacy {
    var locked = true   // مقفل حتى تُحمَّل الإعدادات
    var hasPin = false
    var bio = true
    var cover = true
    var blur = false
    var widgetPrivate = false
    var autoLockMin = 0
    var showCover = false
    /// شاشات خاصة مفتوحة الحين (FxGate): الغطاء عليها دايم، حتى لو مقفّل في الإعدادات.
    @ObservationIgnored var held = 0
    private var leftAt: Date?
    private weak var store: Store?
    private var fails = 0
    private var lockedUntil: Date?

    func load(_ s: Store) {
        store = s
        let p = s.kv("privacy")?.object ?? [:]
        bio = p["bio"]?.bool ?? true; cover = p["cover"]?.bool ?? true; blur = p["blur"]?.bool ?? false
        widgetPrivate = p["wp"]?.bool ?? false; autoLockMin = p["al"]?.int ?? 0
        hasPin = !Keychain.get("pin2").isEmpty
        locked = hasPin
        // عداد المحاولات الخاطئة ومهلة القفل محفوظان في Keychain: إغلاق التطبيق لا يصفّرهما
        let f = Keychain.get("pin_fails").split(separator: ":").map(String.init)
        fails = Int(f.first ?? "") ?? 0
        if f.count > 1, let t = Double(f[1]), t > Date().timeIntervalSince1970 { lockedUntil = Date(timeIntervalSince1970: t) }
    }
    func persist() {
        try? store?.setKV("privacy", ["bio": .bool(bio), "cover": .bool(cover), "blur": .bool(blur), "wp": .bool(widgetPrivate || hasPin), "al": .int(Int64(autoLockMin))])
    }

    static func hash(_ pin: String, salt: String) -> String { SHA256.hash(data: Data("\(salt)|\(pin)".utf8)).map { String(format: "%02x", $0) }.joined() }

    func setPin(_ pin: String) {
        if pin.isEmpty { Keychain.set("pin2", ""); hasPin = false; persist(); return }
        let salt = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        Keychain.set("pin2", "\(salt):\(Self.hash(pin, salt: salt)):\(pin.count)")
        hasPin = true; widgetPrivate = true; persist()
    }
    var pinLength: Int { Int(Keychain.get("pin2").split(separator: ":").last ?? "4") ?? 4 }

    /// التحقق: بعد 5 محاولات خاطئة قفل مؤقت يتزايد (حتى 5 دقائق).
    func check(_ pin: String) -> Bool {
        if let u = lockedUntil, u > Date() { return false }
        let parts = Keychain.get("pin2").split(separator: ":").map(String.init)
        guard parts.count >= 2 else { return false }   // رمز تالف ⇒ لا فتح
        if Self.hash(pin, salt: parts[0]) == parts[1] { fails = 0; lockedUntil = nil; saveFails(); locked = false; return true }
        fails += 1
        if fails >= 5 { lockedUntil = Date().addingTimeInterval(Double(min(300, 30 * (fails - 4)))) }
        saveFails()
        return false
    }
    private func saveFails() { Keychain.set("pin_fails", "\(fails):\(lockedUntil?.timeIntervalSince1970 ?? 0)") }
    var waitSeconds: Int { max(0, Int((lockedUntil ?? .distantPast).timeIntervalSinceNow.rounded(.up))) }

    /// [done]: يفتح شاشة خاصة بس، مو التطبيق.
    func biometric(_ done: (() -> Void)? = nil) {
        guard hasPin, bio else { return }
        let c = LAContext(); var err: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else { return }
        c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "فتح المفضلة") { ok, _ in
            if ok { DispatchQueue.main.async { if let done { done() } else { self.locked = false } } }
        }
    }

    func onPhase(_ p: ScenePhase) {
        switch p {
        case .active:
            showCover = false
            if hasPin, let t = leftAt, Date().timeIntervalSince(t) >= Double(autoLockMin * 60) { locked = true }
            leftAt = nil
        case .inactive: if cover || hasPin || held > 0 { showCover = true }
        case .background: if cover || hasPin || held > 0 { showCover = true }; if leftAt == nil { leftAt = Date() }
        @unknown default: break
        }
    }
}

/// بوابة القفل والغطاء حول التطبيق كله.
struct LockGate<Content: View>: View {
    @Environment(AppModel.self) private var model
    /// النسخة اللي في [LockWindow]: القفل والغطاء بس، بدون رسائل.
    var inWindow = false
    @ViewBuilder var content: Content
    var body: some View {
        let pv = model.privacy
        ZStack {
            content
            if pv.locked { PinEntry(bio: { pv.biometric() }).transition(.opacity) }
            else if pv.showCover { ZStack { Theme.bg.ignoresSafeArea(); Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(Theme.muted) } }
            if let t = model.toast, !pv.locked, !inWindow {   // الرسائل فيها أسماء: ما تطلع فوق شاشة القفل
                VStack { Spacer(); ToastBar(text: t).padding(.bottom, 90).padding(.horizontal, 20) }.id(t)
            }
            if let b = model.busy, !pv.locked, !inWindow {
                VStack { HStack(spacing: 10) { ProgressView(); Text(b).font(Theme.font(13)).lineLimit(1) }.padding(10).background(.ultraThinMaterial, in: Capsule()); Spacer() }.padding(.top, 8)
            }
        }
        // الرمز يُقرأ بعد ظهور الواجهة، والقفل يرجع بعد الخلفية: نطلب Face ID في الحالتين بدل انتظار ضغطة
        .onChange(of: pv.locked && pv.hasPin, initial: true) { _, ask in
            guard ask, inWindow else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            pv.biometric()
        }
        .task { if !inWindow { LockWindow.shared.start(model) } }
    }

}

/// لوحة الرمز: للتطبيق كله، وللشاشات الخاصة ([done] بعد ما يصح).
struct PinEntry: View {
    @Environment(AppModel.self) private var model
    let bio: () -> Void
    var done: () -> Void = {}
    @State private var entry = ""
    @State private var wrong = false
    var body: some View {
        let pv = model.privacy
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "lock").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.muted)
            Text(pv.waitSeconds > 0 ? "انتظر \(pv.waitSeconds) ثانية" : "أدخل الرمز").font(Theme.display(22))
            HStack(spacing: 14) { ForEach(0..<pv.pinLength, id: \.self) { i in Circle().fill(i < entry.count ? Theme.gold : Theme.glass).frame(width: 14, height: 14) } }
                .modifier(Shake(on: wrong))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(84)), count: 3), spacing: 14) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "bio", "0", "del"], id: \.self) { k in key(k, pv) }
            }
            .environment(\.layoutDirection, .leftToRight)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg.ignoresSafeArea())
    }

    @ViewBuilder func key(_ k: String, _ pv: Privacy) -> some View {
        Button {
            if k == "del" { if !entry.isEmpty { entry.removeLast() }; return }
            if k == "bio" { bio(); return }
            entry += k; wrong = false
            if entry.count == pv.pinLength { if pv.check(entry) { done() } else { wrong = true }; entry = "" }
        } label: {
            Group {
                if k == "del" { Image(systemName: "delete.left") } else if k == "bio" { Image(systemName: "faceid") } else { Text(k).font(Theme.font(28, .medium)) }
            }
            .frame(width: 76, height: 76).background(k.count == 1 ? Theme.glass : .clear, in: Circle()).contentShape(Circle())
        }.buttonStyle(PressScale()).accessibilityLabel(k == "del" ? "امسح" : k == "bio" ? "بصمة الوجه" : k)
    }
}

/// القفل والغطاء في نافذة فوق كل شي: الشيتات والمشغّلات تنفتح فوق [LockGate]، فكانت تبقى ظاهرة وهو مقفل وفي مبدّل التطبيقات.
@MainActor final class LockWindow {
    static let shared = LockWindow()
    private var window: UIWindow?
    private weak var model: AppModel?

    func start(_ m: AppModel) { guard model == nil else { return }; model = m; follow() }
    /// ما نعتمد على رسم الجذر: ممكن يكون وراه مشغّل مغطيه كامل.
    private func follow() {
        guard let m = model else { return }
        let pv = m.privacy
        let on = withObservationTracking { (pv.locked && pv.hasPin) || pv.showCover } onChange: { Task { @MainActor in LockWindow.shared.follow() } }
        show(on, m)
    }
    private func show(_ on: Bool, _ m: AppModel) {
        guard on else { window?.isHidden = true; window = nil; return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard window == nil, let scene = scenes.first(where: { $0.activationState != .unattached }) else { return }
        let face = LockGate(inWindow: true) { Color.clear }
            .environment(m).environment(\.layoutDirection, .rightToLeft).environment(\.locale, Locale(identifier: "ar"))
            .font(Theme.font(16)).tint(Theme.gold).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        let c = UIHostingController(rootView: face), w = UIWindow(windowScene: scene)
        c.view.backgroundColor = .clear
        w.overrideUserInterfaceStyle = .dark
        w.rootViewController = c
        w.windowLevel = .alert + 2   // فوق «تعتيم»
        w.isHidden = false
        window = w
    }
}

struct Shake: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.offset(x: on ? 8 : 0).animation(on ? .default.repeatCount(3, autoreverses: true).speed(4) : .default, value: on) }
}

/// المهام الخلفية (iOS يقرر التوقيت، بلا ضمان). iOS يقبل طلب تحديث سريع واحد معلّق للتطبيق كله،
/// فالأعمال والتنبيهات والتلفزيون ومقاطع الحسابات تمشي كلها من هنا بالترتيب لين يخلص الوقت.
enum Background {
    static let refreshId = "com.favlib.favoritesnative.refresh"
    static func register() {
        SocialAuto.register()
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshId, using: nil) { task in
            schedule()
            let work = Task { @MainActor in
                _ = await checkNewWorks()
                await refreshStudios()
                if !Task.isCancelled, let store = AppModel.shared?.store ?? (try? openStore()) { await AlertCenter.shared.check(store, live: AppModel.shared) }
                if !Task.isCancelled { await TVSync.shared.backgroundRound() }   // أخبار التلفزيون إن كان شغّال على نفس الشبكة
                await TVActivityCenter.shared.endStale()
                if !Task.isCancelled { await SocialAuto.quick() }
                if !Task.isCancelled { await DataReviewJob.backgroundPass() }   // مراجعة البيانات (6 في المرة)
                if !Task.isCancelled { await SitePrep.shared.background(seconds: 8) }
                if !Task.isCancelled, let m = AppModel.shared { await AlertCenter.shared.fromSites(m) }
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }
    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: refreshId); r.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3600)
        try? BGTaskScheduler.shared.submit(r)
        SocialAuto.schedule()
        if ClipFiles.ready(PhotoSearch.modelDir) { PhotoSearch.schedule() }
    }
    static func notify(_ title: String, _ body: String) async {
        guard let store = AppModel.shared?.store ?? (try? openStore()) else { return }
        await AlertCenter.shared.simple(title, body, kind: title == "المشاهدة" ? .watch : nil, store)
    }
    static func openStore() throws -> Store {
        try Store(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Favorites", isDirectory: true))
    }
    /// أحدث أعمال الاستوديوهات اللي تتابعها (2 بالتناوب كل مرة)، لنفس مخزن «استوديوهاتي».
    @MainActor static func refreshStudios(_ count: Int = 2) async {
        guard let store = AppModel.shared?.store ?? (try? openStore()) else { return }
        let l = (store.kv("my_studios")?.array ?? []).compactMap(\.string)
        guard !l.isEmpty, !Task.isCancelled, !Net.shared.keys(.stash).isEmpty else { return }
        let start = (store.kv("studio_cursor")?.int ?? 0) % l.count
        for i in 0..<min(count, l.count) where !Task.isCancelled {
            let name = l[(start + i) % l.count]
            guard let r = try? await StashDB.studioLatest(name, limit: 20) else { continue }
            var feed = store.kv("studio_feed")?.object ?? [:]
            feed[name] = .array(r.works.map { .object($0) })
            try? store.setKV("studio_feed", .object(feed))
        }
        try? store.setKV("studio_cursor", .int(Int64(start + count)))
    }
    /// أول صفحة من أعمال كل مفضلة مرتبطة (حتى 12) — تُدمج بلا تكرار ولا حذف.
    static func checkNewWorks() async -> Int {
        guard let store = try? openStore() else { return 0 }
        Net.shared.keys = { Keychain.get($0.rawValue) }
        var added = 0
        var results: [(Performer, [JSONObject])] = []
        var log = (store.kv("news_log")?.array ?? []).compactMap { $0.object }
        let follow = store.loadAll().filter { $0.fav && !$0.isMinor && (!$0.stashIds.isEmpty || !$0.pdbIds.isEmpty) }
        // تناوب: كل مرة 12 مختلفة (مهلة iOS للخلفية قصيرة)
        let start = (store.kv("bg_cursor")?.int ?? 0) % max(1, follow.count)
        let batch = (0..<min(12, follow.count)).map { follow[(start + $0) % follow.count] }
        try? store.setKV("bg_cursor", .int(Int64(start + batch.count)))
        for p in batch {
            if Task.isCancelled { break }
            let r = await AppModel.latestWorks(p, pages: 1)
            let m = mergeWorks(p.works, r.works)
            if m.added > 0 {
                added += m.added
                if !p.works.isEmpty, let ms = worksMilestone(before: p.works.count, after: m.list.count) {
                    log.append(newsLogEntry(performerId: p.id, kind: .milestone, text: "وصلت إلى \(ms) عمل في مسيرتها"))
                }
                results.append((p, r.works))
            }
        }
        if !results.isEmpty {
            await saveNewWorks(results, store)
            try? store.setKV("news_log", .array(trimNewsLog(log).map { .object($0) }))
        }
        return added
    }
    /// يدمج الأعمال الجديدة في السجل الحالي (لا في لقطة بداية الفحص) حتى ما يضيع تعديل صار أثناءه،
    /// وعبر النموذج الحي إن وُجد حتى تظهر بلا إعادة فتح ولا يكتب فوقها سجل قديم من الذاكرة.
    @MainActor static func saveNewWorks(_ results: [(Performer, [JSONObject])], _ store: Store) {
        let live = AppModel.shared
        let out = results.compactMap { p, works -> Performer? in
            guard let cur = live == nil ? p : live?.performer(p.id) else { return nil }
            let m = mergeWorks(cur.works, works)
            return m.added > 0 ? cur.with(["works": .array(m.list.map { .object($0) })]) : nil
        }
        guard !out.isEmpty else { return }
        if let live { live.save(out, by: .source); return }
        let old = Dictionary(store.loadAll().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if let ok = try? store.save(out) { try? store.logChanges(ok.flatMap { History.diff(old[$0.id], $0, by: .source) }) }
    }
}

/// بيانات الويدجت في حاوية مجموعة التطبيق (إن توفرت): «نجمة اليوم» وأقرب إصدار. الوضع الخاص بلا صورة ولا اسم.
enum WidgetBridge {
    @MainActor static func publish(_ m: AppModel) {
        guard let dir = SharedFolder.url else { return }
        let priv = m.privacy.widgetPrivate || m.privacy.hasPin
        let ig = m.ignored
        let ps = m.performers.filter { !ig.hides($0) }, ws = m.works.filter { !ig.hides($0) }, store = m.store
        // المرور على كل الأعمال وفك الصورة خارج خيط الواجهة؛ المهلة تكمله لو انتقل التطبيق للخلفية
        let bg = UIApplication.shared.beginBackgroundTask(withName: "widget")
        Task.detached(priority: .utility) {
            write(ps, ws, store, priv: priv, dir: dir)
            await MainActor.run { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) } }
        }
    }
    private static func write(_ ps: [Performer], _ ws: [FavCore.WorkGroup], _ store: Store, priv: Bool, dir: URL) {
        let star = HomeView.starOfDay(ps)
        let next = ws.filter { !$0.d.isEmpty && $0.who.contains(where: \.fav) && $0.isUpcoming() }.min { $0.d < $1.d }
        var o: JSONObject = ["private": .bool(priv), "at": .double(Date().timeIntervalSince1970)]
        let pic = dir.appendingPathComponent("star.jpg")
        if priv { try? FileManager.default.removeItem(at: pic) }   // الوضع الخاص: لا تبقى صورة قديمة في المجلد المشترك
        if !priv, let s = star {
            o["star"] = .string(s.name)
            if let ref = s.photos.first(where: { $0.hasPrefix("file:") }), let u = store.photoURL(ref), let img = UIImage(contentsOfFile: u.path),
               let small = img.preparingThumbnail(of: CGSize(width: 400, height: 400))?.jpegData(compressionQuality: 0.8) {
                try? small.write(to: pic)
            } else { try? FileManager.default.removeItem(at: pic) }   // نجمة بلا صورة محلية: لا تظهر صورة نجمة أمس باسمها
        }
        if let n = next { o["next"] = .string(priv ? "إصدار قادم" : n.t); o["nextDate"] = .string(n.d) }
        try? JSONValue.object(o).encoded().write(to: dir.appendingPathComponent("widget.json"))
        WidgetCenter.shared.reloadAllTimelines()
    }
}
