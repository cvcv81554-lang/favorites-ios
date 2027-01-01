import SwiftUI
import Security
import FavCore

@main
struct FavoritesApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    @State private var wasInBackground = false

    init() {
        Theme.registerFonts()
        // عناوين الصفحات بنفس خط العناوين (الخلفية والزجاج يبقون من النظام)
        if let f = UIFont(name: "Alexandria-SemiBold", size: 31) { UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: f)] }
        if let f = UIFont(name: "Alexandria-SemiBold", size: 16) { UINavigationBar.appearance().titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: f)] }
        // شريط الاختيار الضيق (النماذج): هادي وبخط التطبيق
        let seg = UISegmentedControl.appearance()
        seg.selectedSegmentTintColor = UIColor(white: 1, alpha: 0.16); seg.backgroundColor = UIColor(white: 1, alpha: 0.05)
        if let f = UIFont(name: "IBMPlexSansArabic-Medium", size: 14) {
            seg.setTitleTextAttributes([.font: f, .foregroundColor: UIColor(Theme.muted)], for: .normal)
            seg.setTitleTextAttributes([.font: f, .foregroundColor: UIColor(Theme.text)], for: .selected)
        }
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
        Background.register()
    }

    var body: some Scene {
        WindowGroup {
            LockGate { RootView().modifier(CaptionHost(root: true)) }
                .id(LookStamp.shared.n)
                .environment(model)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar"))
                .font(Theme.font(16))
                .preferredColorScheme(.dark)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)   // يكبر مع إعدادات الخط لحد يبقى فيه التصميم سليم
                .tint(Theme.text)   // لون التمييز للمختار والنجوم والتقدّم فقط
                .toggleStyle(AccentToggleStyle())
                .task { DiagLog.markLaunch(); TVSync.shared.startAuto(); CaptionPrep.shared.startAuto(); await model.startup() }
        }
        .onChange(of: phase) { _, p in
            model.privacy.onPhase(p)
            if p == .background { wasInBackground = true; TVSync.shared.stopAuto(); model.flushReelSig(); Background.schedule(); WidgetBridge.publish(model); WatchFiles.flushAll() }
            if p == .active {
                // مهمة الخلفية قد تكتب في القاعدة بنسختها — مركز التحكم والإشعارات ما تحتاج إعادة قراءة كل شي
                if wasInBackground { wasInBackground = false; model.store.clearCache() }
                Task { await TVActivityCenter.shared.endStale() }
                LinkInbox.shared.checkShared()
                Task { await ReminderCenter.shared.reschedule() }
                Task { await model.autoUpdate() }; TVSync.shared.startAuto()
            }
        }
    }
}

/// مخزن مفاتيح API الآمن (Keychain) — لا تدخل النسخ الاحتياطية ولا المستودع.
enum Keychain {
    static let service = "com.favlib.favoritesnative.keys"
    static func get(_ k: String) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: k, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    /// مثل get، بس يفرّق: "" = المفتاح فعلًا مو موجود، nil = تعذّرت القراءة (الجهاز مقفل مثلًا) — لا تعتبره محذوف.
    static func lookup(_ k: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: k, kSecReturnData as String: true]
        var out: AnyObject?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { return "" }
        guard st == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    static func set(_ k: String, _ v: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: k]
        SecItemDelete(q as CFDictionary)
        if v.isEmpty { return }
        var a = q; a[kSecValueData as String] = Data(v.utf8); a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(a as CFDictionary, nil)
    }
}

/// حالة التطبيق: المخزن المحلي والسجلات ومحركات الذوق والتعلم. كل شيء على الجهاز.
@Observable
final class AppModel {
    let store: Store
    private(set) var performers: [Performer] = []
    /// أعمال ممثلاته من سجلاتهن الرسمية بس: للمصادر والمطابقة والاقتراح والمزامنة.
    private(set) var works: [FavCore.WorkGroup] = []
    /// اللي شافه أو قيّمه من المواقع (App/SiteWorks.swift)، وعمل المكتبة ← صفحات فيديوهاته.
    private(set) var siteWorks: [FavCore.WorkGroup] = []
    private(set) var siteLinked: [String: [String]] = [:]
    @ObservationIgnored private var siteLoose: [String: FavCore.WorkGroup] = [:]
    @ObservationIgnored private var siteIndex: (rev: Int, at: [String: Int]) = (-1, [:])
    @ObservationIgnored private var joined: (rev: Int, list: [FavCore.WorkGroup]) = (-1, [])
    /// كل شي عنه هو (شافه، قيّمه، الإحصائيات، اليوميات): الرسمية واللي من المواقع.
    var allWorks: [FavCore.WorkGroup] {
        let w = works, s = siteWorks, rev = revision
        if s.isEmpty { return w }
        if joined.rev != rev || joined.list.count != w.count + s.count { joined = (rev, w + s) }
        return joined.list
    }
    @MainActor func setSiteWorks(_ l: [FavCore.WorkGroup], linked: [String: [String]]) {
        siteWorks = l; siteLinked = linked
        siteLoose = siteLoose.count > 40 ? [:] : siteLoose.filter { k, _ in !l.contains { $0.key == k } }
        touch()
    }
    /// بوابة +18: اللي انحذفت أو ما عاد عمرها مؤكد تختفي فيديوهاتها على طول، ما تنتظر البناء.
    private func dropSiteWorks() {
        let ids = Set(performers.map(\.id))
        func fits(_ g: FavCore.WorkGroup) -> Bool { g.who.allSatisfy { ids.contains($0.id) } }
        if !siteWorks.allSatisfy(fits) { siteWorks.removeAll { !fits($0) } }
        siteLoose = siteLoose.filter { fits($0.value) }
    }
    /// «ما شفته» على أعمال المكتبة من أي مكان: فيديوهاتها في المواقع معها.
    @MainActor func unseenVideos(_ keys: [String]) {
        let p = keys.filter { work($0)?.seen == false }.flatMap { siteLinked[$0] ?? [] }
        if !p.isEmpty { SiteStore.shared.unseen(p) }
    }
    /// تعديل واحد يظهر قبل ما ينبني كل شي. اللي طلع من القوائم تبقى صفحته المفتوحة تعرفه.
    @MainActor func showSite(_ g: FavCore.WorkGroup) {
        let listed = g.seen || g.rx > 0, at = siteWorks.firstIndex { $0.key == g.key }
        if listed { siteLoose[g.key] = nil; if let at { siteWorks[at] = g } else { siteWorks.insert(g, at: 0) } }
        else { siteLoose[g.key] = g; if let at { siteWorks.remove(at: at) } }
        touch()
    }
    private func siteWork(_ key: String) -> FavCore.WorkGroup? {
        let l = siteWorks, rev = revision
        if siteIndex.rev != rev {
            var m: [String: Int] = [:]
            for (i, g) in l.enumerated() { for p in g.site?.pages ?? [] { m[SiteWorks.key(p)] = i } }
            siteIndex = (rev, m)
        }
        return siteIndex.at[key].flatMap { $0 < l.count ? l[$0] : nil } ?? siteLoose[key]
    }
    private(set) var lists: [JSONObject] = []
    private(set) var wlists: [JSONObject] = []
    /// خصائص الممثلات الموثّقة (من المصادر، بصيغة StashDB) — مفتاحها معرّف الممثلة في مكتبتك.
    private(set) var feats: [String: Features] = [:]
    var reelSig = ReelSignals()
    var toast: String?
    /// «تراجع» للرسالة الحالية (إن وُجد).
    var undoAction: (() -> Void)?
    var undoFor: String?
    var busy: String?
    let privacy = Privacy()
    var revision = 0
    /// يزيد فقط حين يتغير ما يؤثر في الذوق والاقتراحات والأعمال (لا عند زيارة ملف أو تغيير بسيط).
    var tasteRevision = 0
    /// نتائج مشتقة ثقيلة محسوبة في الخلفية (اقتراحات، ملف الذوق…).
    let derived = Derived()
    @ObservationIgnored private var index: [String: Int] = [:]
    @ObservationIgnored private var indexRev = -1
    @ObservationIgnored private var workIndex: [String: Int] = [:]
    @ObservationIgnored private var workIndexRev = -1
    /// حالة الاكتشاف مشتركة (تتحدث تلقائيًا وتُعرض في «اكتشف» و«18–21»).
    let discover = DiscoverState()
    var worksUpdating = false

    init() {
        let demo = DemoData.enabled
        let base = demo ? DemoData.directory() : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Favorites", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var dir = base
        var v = URLResourceValues(); v.isExcludedFromBackup = true   // بياناتك تبقى على جهازك: خارج نسخ iCloud
        try? dir.setResourceValues(v)
        do { store = try Store(directory: base) } catch { fatalError("تعذّر فتح قاعدة البيانات: \(error)") }
        if demo { URLProtocol.registerClass(DemoWallProtocol.self); DemoData.seed(store) }   // اختبارات المحاكي فقط — مجلد مؤقت، لا مساس بمكتبتك
        Net.shared.keys = { demo ? "" : Keychain.get($0.rawValue) }
        reload()
        reelSig = decayReels(ReelSignals(json: store.kv("reels_sig")), today: reelDay())
        AppModel.shared = self
    }

    /// النموذج الحي — لمهام الخلفية (تحديث «الحسابات» حين يوقظ iOS التطبيق).
    nonisolated(unsafe) static weak var shared: AppModel?

    @MainActor func startup() async {
        privacy.load(store)
        if DemoData.enabled { DemoData.seedHistory(self); return }   // اختبارات المحاكي: بلا شبكة ولا ويدجت
        NetworkWatch.shared.onChange = { [weak self] in self?.networkChanged() }
        NetworkWatch.shared.start()
        WidgetBridge.publish(self)
        AlertCenter.shared.load(store)
        await AutoBackup.runBeforeRating2(self)   // نسخة قبل أي تعديل من نظام التقييم الجديد (مرة وحدة)
        await autoUpdate()
        Task { await socialLoop() }
        Task { await Enricher.shared.loop(self) }
        Task { await OriginalPages.shared.loop(self) }   // عنوان العمل ومدته من موقعه الأصلي
        Task { await FaceFocus.sweep(self) }   // وين الوجه في كل غلاف (للدوائر هنا وفي التلفزيون)
        Task { await SitePrep.shared.loop(self) }   // «من المواقع» يتجهز لحاله (App/SitesPrep.swift)
    }

    /// والتطبيق مفتوح: «الحسابات» تتحدث كل ساعة من نفسها (الخلاصات + حسابات ممثلاتك + التحليل).
    /// والتطبيق مفتوح أيضًا: النسخ الاحتياطي التلقائي إن استحق (بعد دقيقة من الفتح حتى لا يبطئ البداية).
    @MainActor func socialLoop() async {
        try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
        if UIApplication.shared.applicationState == .active { await AutoBackup.runIfDue(self) }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
            guard UIApplication.shared.applicationState == .active else { continue }
            await AutoBackup.runIfDue(self)
            await DataCompleter.runIfDue(self)
            await DataReviewJob.runIfDue(self)   // مراجعة البيانات: صور ومسيرة من المصدر (كل أسبوع لكل ممثلة)
            await PhotoSearch.shared.idle(self)
            await CoverEngine.shared.idle(self)
            await WatchScan.runIfDue(self)
            await RealDebrid.runIfDue(self)
            let now = Date().timeIntervalSince1970
            guard now - (store.kv("social_hourly")?.number ?? 0) >= 3600 else { continue }
            try? store.setKV("social_hourly", .double(now))
            _ = await refreshSocialFeed(force: true)
            _ = await refreshSocial()
            await analyzeSocial(limit: 40)
            await WeeklyClipSummary.runIfDue(self)
        }
    }

    func reload() {
        let all = store.loadAll()
        performers = all.filter { !$0.isMinor }   // بوابة +18 عند العرض أيضًا
        unverified = all.filter(\.isMinor)
        SiteGate.set(unverified)
        works = groupWorks(performers)
        dropSiteWorks()
        lists = (store.kv("lists")?.array ?? []).compactMap { $0.object }
        wlists = (store.kv("wlists")?.array ?? []).compactMap { $0.object }
        let cache = store.kv("attr_cache")?.object ?? [:]
        var f: [String: Features] = [:]
        let extra = store.kv("enrich")?.object ?? [:]   // ما كمّلناه من المواقع (App/Enrich.swift): يعبّي الناقص فقط
        for p in performers { if let d = applyOwn(Self.withExtra(cache[p.id]?["d"]?.object, extra[p.id]), p) { f[p.id] = featuresOf(d) } }
        feats = f
        ignored = Ignored(json: store.kv("ignored"))
        revision += 1
        tasteRevision += 1
    }

    // MARK: الحفظ (نقطة واحدة — ترفض القاصر دائمًا)
    /// [by]: من سوّى التغيير (سجل التغييرات)؛ nil = ما ينكتب في السجل.
    @discardableResult func save(_ ps: [Performer], by: ChangeSource? = .me) -> Bool {
        do { let ok = try store.save(ps); if let by { logHistory(ok, by) }; merge(ok); if ok.count < ps.count { toast = "رُفض سجل: العمر أقل من 18 أو التاريخ غير صالح" }; return ok.count == ps.count }
        catch { toast = error.localizedDescription; return false }
    }

    /// يدمج السجلات المحفوظة في الذاكرة (الأحدث أولًا كما في القاعدة). الأعمال تُجمَّع من جديد فقط
    /// إن تغيّر ما تعرضه (الأعمال، الاسم، الصورة، المفضلة، التقييم) — زيارة الملف وحدها لا تكلّف شيئًا.
    private func merge(_ saved: [Performer]) {
        guard !saved.isEmpty else { return }
        let old = Dictionary(performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // سجل لم يتغير «آخر تعديل» فيه (زيارة، عدّاد) يبقى في مكانه — لا يُعاد ترتيب المكتبة كلها
        var list = performers
        var pos: [String: Int] = [:]
        for (i, p) in list.enumerated() where pos[p.id] == nil { pos[p.id] = i }
        var front: [Performer] = []
        for n in saved where !n.isMinor {
            if let o = old[n.id], o.updated == n.updated, let i = pos[n.id] { list[i] = n } else { front.append(n) }
        }
        let frontIds = Set(front.map(\.id))
        performers = front + (frontIds.isEmpty ? list : list.filter { !frontIds.contains($0.id) })
        let regroup = saved.contains { n in
            guard let o = old[n.id] else { return true }
            return o.raw["works"] != n.raw["works"] || o.name != n.name || o.cover != n.cover || o.fav != n.fav || o.rating != n.rating
        }
        let tasteChange = regroup || saved.contains { n in
            guard let o = old[n.id] else { return true }
            return o.raw["stashIds"] != n.raw["stashIds"] || o.raw["pdbIds"] != n.raw["pdbIds"] || o.raw["stashId"] != n.raw["stashId"] || o.raw["pdbId"] != n.raw["pdbId"] || o.birth != n.birth || o.country != n.country
                || o.raw["criteria"] != n.raw["criteria"] || o.raw["bodyD"] != n.raw["bodyD"] || o.tier != n.tier
        }
        // تعديل سريع (مفضلة، تقييم، شاهدته…) يحدّث مجموعاته فقط؛ التجميع الكامل لما يتغير تركيب الأعمال
        if regroup { works = patchWorks(works, old: old, changed: saved.filter { !$0.isMinor }, library: performers) ?? groupWorks(performers) }
        for n in saved where old[n.id]?.raw["own"] != n.raw["own"] { refreshFeats(n.id) }
        revision += 1
        if tasteChange { tasteRevision += 1 }
    }
    private func refreshFeats(_ id: String) {
        guard let p = performer(id), let d = applyOwn(Self.withExtra(store.kv("attr_cache")?[id]?["d"]?.object, store.kv("enrich")?[id]), p) else { return }
        feats[id] = featuresOf(d)
    }
    @discardableResult func save(_ p: Performer, by: ChangeSource? = .me) -> Bool { save([p], by: by) }

    private static let historyQueue = DispatchQueue(label: "favorites.history", qos: .utility)
    /// المقارنة والكتابة خارج خيط الواجهة؛ الوقت وقت الحفظ. قبل merge: نحتاج النسخة القديمة.
    private func logHistory(_ saved: [Performer], _ by: ChangeSource) {
        let pairs = saved.map { (performer($0.id), $0) }, at = nowMs(), store = store
        Self.historyQueue.async { try? store.logChanges(pairs.flatMap { History.diff($0.0, $0.1, by: by, at: at) }) }
    }
    /// يخلّص كتابة السجل قبل قراءته في شاشته.
    func historyReady() async { await withCheckedContinuation { c in Self.historyQueue.async { c.resume() } } }

    // MARK: «لا تقترح لي هذا»
    /// نفس شكل siteData.ignored (docs/PLAN-NEXT.md)، محفوظ في kv «ignored».
    private(set) var ignored = Ignored()
    @MainActor func setIgnored(_ key: String, _ on: Bool, title: String = "") {
        var i = ignored; i.set(key, on: on, title: title)
        adoptIgnored(i)
    }
    /// محفوظة وما تنعرض: عمرها مو مؤكد فوق 18. للفحص بس (بحث المواقع يرفض اسمها ويشيل فيديوهاتها).
    @ObservationIgnored private(set) var unverified: [Performer] = []
    @MainActor func adoptIgnored(_ i: Ignored) {
        guard i != ignored else { return }
        do { try store.setKV("ignored", i.json) } catch { toast = "ما انحفظ، جرّب مرة ثانية"; return }
        if discover.loaded {
            discover.hidden.formUnion(i.suggestionIds); discover.hidden.subtract(ignored.suggestionIds.subtracting(i.suggestionIds))
            discover.persist(store)
        }
        ignored = i; touch()
        SiteStore.shared.takeIgnored(i)
    }
    // Local recovery only. Keep the original record and photo references, never sync the bin.
    var bin: [Performer] {
        (store.kv("local_bin_v1")?.array ?? []).compactMap { $0.object.map { Performer($0) } }
    }

    func writeBin(_ items: [Performer]) throws {
        try store.setKV("local_bin_v1", .array(items.map { .object($0.raw) }))
    }

    func delete(_ id: String) {
        guard let record = performer(id) else { return }
        do {
            try writeBin([record] + bin.filter { $0.id != id })
            try store.delete(id)
        } catch { toast = "ما تم الحذف، جرّب مرة ثانية"; return }
        let entry = ChangeEntry(at: nowMs(), pid: id, field: "-", old: .int(Int64(record.works.count)), new: .null, source: .me, title: record.name), store = store
        Self.historyQueue.async { try? store.logChanges([entry]) }
        performers.removeAll { $0.id == id }; works = groupWorks(performers); dropSiteWorks(); feats[id] = nil; revision += 1; tasteRevision += 1
    }

    /// بحث بالمعرّف عبر فهرس (بدل المرور على المكتبة كلها في كل استدعاء).
    func performer(_ id: String) -> Performer? {
        let ps = performers
        if indexRev != revision || index.count != ps.count {
            var m: [String: Int] = [:]; m.reserveCapacity(ps.count)
            for (i, p) in ps.enumerated() where m[p.id] == nil { m[p.id] = i }
            index = m; indexRev = revision
        }
        if let i = index[id], i < ps.count, ps[i].id == id { return ps[i] }
        return ps.first { $0.id == id }
    }
    /// عمل بمفتاحه عبر فهرس (الصفحات والقوائم تسأل عنه كثير، والمكتبة آلاف الأعمال).
    func work(_ key: String) -> FavCore.WorkGroup? {
        let ws = works
        if workIndexRev != revision || workIndex.count > ws.count {
            var m: [String: Int] = [:]; m.reserveCapacity(ws.count)
            for (i, g) in ws.enumerated() where m[g.key] == nil { m[g.key] = i }
            workIndex = m; workIndexRev = revision
        }
        if let i = workIndex[key], i < ws.count, ws[i].key == key { return ws[i] }
        return key.hasPrefix(SiteWorks.prefix) ? siteWork(key) : nil
    }
    /// تغيّر إعداد يؤثر في التحليل (kv) بلا تغيير في السجلات: تُعاد المشتقات فقط، بلا إعادة قراءة القاعدة كلها.
    func touch() { revision += 1; tasteRevision += 1 }
    func listName(_ id: String) -> String { lists.first { $0["id"]?.string == id }?["name"]?.text ?? id }
    func setLists(_ l: [JSONObject]) {
        do { try store.setKV("lists", .array(l.map { .object($0) })); lists = l; touch() } catch { toast = "ما انحفظت القوائم، جرّب مرة ثانية" }
    }
    func setWLists(_ l: [JSONObject]) {
        do { try store.setKV("wlists", .array(l.map { .object($0) })); wlists = l; touch() } catch { toast = "ما انحفظت القوائم، جرّب مرة ثانية" }
    }

    // MARK: إعدادات بسيطة (kv)
    func pref(_ k: String) -> JSONValue? { store.kv("pref_" + k) }
    func setPref(_ k: String, _ v: JSONValue) { try? store.setKV("pref_" + k, v) }

    // MARK: إشارات المقاطع
    /// الحفظ مؤجل ومدمج (كل ~1.5 ث) بدل ترميز وكتابة السجل كاملًا مع كل سحبة.
    @ObservationIgnored private var sigSave: Task<Void, Never>?
    func saveReelSig() {
        sigSave?.cancel()
        sigSave = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            self?.flushReelSig()
        }
    }
    func flushReelSig() { sigSave?.cancel(); sigSave = nil; try? store.setKV("reels_sig", reelSig.json) }

    /// تغيّرت الشبكة (أو شغّلت/أوقفت VPN): تُعاد تجربة المصادر المحجوبة.
    func networkChanged() {
        let r = clearBlocked(store.kv("reel_hosts")?.object ?? [:])
        if r.cleared > 0 {
            try? store.setKV("reel_hosts", .object(r.hosts))
            toast = "تغيّرت الشبكة — نعيد تجربة \(r.cleared) مصدر كان محجوبًا"
        }
    }

    // MARK: تحديث من المصدرين
    /// يجمع كل سجلاتها بكل أسمائها من StashDB وThePornDB: معلومات، أعمال، صور — بلا تكرار، وبوابة +18 أولًا.
    @MainActor func refreshFromSources(_ p: Performer) async -> String {
        busy = "جمع سجلاتها من المصدرين…"; defer { busy = nil }
        var sIds = p.stashIds
        var tIds = p.pdbIds
        if !p.birth.isEmpty || !sIds.isEmpty || !tIds.isEmpty {
            let c = Candidate(source: sIds.isEmpty ? "tpdb" : "stash", id: sIds.first ?? tIds.first ?? "", name: p.name, aliases: p.aliases, birth: p.birth, country: p.country)
            let all = await findAllRecords(c) { m in Task { @MainActor in self.busy = m } }
            let notHer = Set((p.raw["notHer"]?.array ?? []).compactMap { $0.string })   // مراجعة البيانات: سجلات فكّيت ربطها
            for x in all.stash where !sIds.contains(x.id) && !notHer.contains("s:" + x.id) { sIds.append(x.id) }
            for x in all.tpdb where !tIds.contains(x.id) && !notHer.contains("t:" + x.id) { tIds.append(x.id) }
        }
        if sIds.isEmpty && tIds.isEmpty { return "اربطها بمصدر أولًا (ابحث عنها من «ربط بمصدر»)" }
        busy = "جلب المعلومات والأعمال والصور…"
        let d = await fetchBoth(stashIds: sIds, pdbIds: tIds)
        if d.minor { return "رُفضت: أحد المصادر يقول إن عمرها أقل من 18 أو تاريخها غير صالح" }
        guard let cur = performer(p.id) else { return "" }
        guard let sourceBirth = d.info["birth"]?.text, !sourceBirth.isEmpty else {
            return d.errors.first ?? "ما قدرنا نتأكد من الميلاد، خلّينا بياناتك زي ما هي"
        }
        let common = min(10, min(cur.birth.count, sourceBirth.count))
        guard common >= 4, cur.birth.prefix(common) == sourceBirth.prefix(common) else {
            return "الميلاد مختلف عن مكتبتك، راجع الربط قبل تحديث الصور والأعمال"
        }
        var ch: JSONObject = [:]
        for (k, v) in d.info where (cur.raw[k]?.text ?? "").isEmpty { ch[k] = v }
        if let al = d.info["aliases"]?.text {
            var set = cur.aliases.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            for a in al.components(separatedBy: ", ") where !set.contains(where: { norm($0) == norm(a) }) && norm(a) != norm(cur.name) { set.append(a) }
            ch["aliases"] = .string(set.joined(separator: ", "))
        }
        noteWorkDiffs(workDiffs(cur, incoming: d.works))
        let merged = mergeWorks(cur.works, d.works)
        ch["works"] = .array(merged.list.map { .object($0) })
        ch["stashIds"] = .array(d.stashIds.map { .string($0) }); ch["pdbIds"] = .array(d.pdbIds.map { .string($0) })
        if cur.stashId.isEmpty, let s = d.stashIds.first { ch["stashId"] = .string(s) }
        if cur.pdbId.isEmpty, let t = d.pdbIds.first { ch["pdbId"] = .string(t) }
        var photos = cur.photos
        for u in d.images where photos.count < 30 && !photos.contains(u) { photos.append(u) }
        ch["photos"] = .array(photos.map { .string($0) })
        if cur.thumb.isEmpty, let f = photos.first { ch["thumb"] = .string(f) }
        if let src = notePhotoSources(cur.with(["photos": ch["photos"]!], touch: false), d.imageSrc) { ch["photoSrc"] = src }   // مراجعة البيانات
        ch["worksAt"] = .int(Int64(Date().timeIntervalSince1970 * 1000))
        save(cur.with(ch), by: .source)
        if !d.attrs.isEmpty { cacheAttrs(p.id, d.attrs) }
        let errs = d.errors.isEmpty ? "" : " — " + d.errors.prefix(2).joined(separator: "؛ ")
        return "تم من \(d.sources.joined(separator: " + ")): \(merged.added) عمل جديد، \(photos.count - cur.photos.count) صورة جديدة\(errs)"
    }

    /// بياناتها الموثّقة، والناقص منها من «تعبئة المعلومات».
    static func withExtra(_ d: JSONObject?, _ e: JSONValue?) -> JSONObject? {
        guard let f = e?["f"]?.object, !f.isEmpty else { return d }
        return fillFrom(d ?? [:], f)
    }
    func enrichedChanged(_ ids: Set<String>) {
        let cache = store.kv("attr_cache"), extra = store.kv("enrich")
        for id in ids { if let p = performer(id), let d = applyOwn(Self.withExtra(cache?[id]?["d"]?.object, extra?[id]), p) { feats[id] = featuresOf(d) } }
        touch()
    }
    func cacheAttrs(_ id: String, _ d: JSONObject) {
        var cache = store.kv("attr_cache")?.object ?? [:]
        cache[id] = ["t": .double(Date().timeIntervalSince1970 * 1000), "d": .object(d)]
        try? store.setKV("attr_cache", .object(cache))
        refreshFeats(id)
        touch()
    }

    /// جمع البيانات الوصفية للمفضلات المرتبطة (للتحليل) — مع ذاكرة 14 يومًا.
    @MainActor func refreshAttributes(limit: Int = 40) async -> Int {
        let cache = store.kv("attr_cache")?.object ?? [:]
        let now = Date().timeIntervalSince1970 * 1000
        var fresh: JSONObject = [:]
        for p in performers where (p.fav || p.rating > 0) && (!p.stashIds.isEmpty || !p.pdbIds.isEmpty) {
            if let t = cache[p.id]?["t"]?.number, now - t < 14 * 86_400_000 { continue }
            if fresh.count >= limit || Task.isCancelled { break }
            busy = "بيانات \(p.name)…"
            var d: JSONObject? = nil
            if let s = p.stashIds.first { d = try? await StashDB.performer(s) }
            if let t = p.pdbIds.first, let tp = try? await TPDB.performer(t) { d = d.map { fillFrom($0, tpdbAsStash(tp)) } ?? tpdbAsStash(tp) }
            if let d { fresh[p.id] = ["t": .double(now), "d": .object(d)] }
        }
        busy = nil
        guard !fresh.isEmpty else { return 0 }
        // الجلب يطول: ندمج في النسخة الحالية حتى ما نمسح بيانات انحفظت أثناءه
        try? store.setKV("attr_cache", .object((store.kv("attr_cache")?.object ?? [:]).merging(fresh) { _, n in n }))
        for id in fresh.keys { refreshFeats(id) }
        touch()
        return fresh.count
    }
}
