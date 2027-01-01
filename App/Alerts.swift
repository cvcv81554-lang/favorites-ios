import SwiftUI
import UserNotifications
import FavCore

// التنبيهات على الجوال: تجميع الجديد (المكتبة، الاستوديوهات، التلفزيون، نسخ التطبيقين)، والإرسال، وفتح الشاشة الصح.
// القواعد (بلا تكرار، تنبيه لكل نوع، الهدوء، النص الخاص، بوابة +18) في FavCore/Alerts.swift.
// كلها إشعارات محلية: التطبيق غير موقّع لإشعارات السيرفر. kv: alerts_cfg (في النسخ)، alerts_state (على الجهاز).

@MainActor @Observable final class AlertCenter: NSObject {
    static let shared = AlertCenter()
    /// آخر نسخة عرفناها لكل تطبيق («app»، «tv»).
    private(set) var latest: [String: String] = [:]
    private(set) var log: [AlertItem] = []
    private(set) var permission: UNAuthorizationStatus = .notDetermined
    @ObservationIgnored private var running = false
    @ObservationIgnored private var remindGen = 0
    private nonisolated static let releases = "https://api.github.com/repos/cvcv81554-lang/favorites-ios/releases/tags/"

    static func cfg(_ s: Store) -> AlertSettings {
        if let v = s.kv("alerts_cfg") { return AlertSettings(json: v) }
        var c = AlertSettings()
        if s.kv("pref_notify_new")?.bool == false { c.off.insert(.work) }   // إعداده القديم «فحص الأعمال الجديدة»
        return c
    }
    static func remindsBeforeRelease(_ s: Store) -> Bool { s.kv("pref_notify_release")?.bool ?? true }

    func readPermission() async { permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    var allowed: Bool { permission == .authorized || permission == .provisional || permission == .ephemeral }
    @discardableResult func ask(_ s: Store) async -> Bool {
        try? s.setKV("alerts_asked", .bool(true))
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await readPermission()
        return allowed
    }
    func load(_ s: Store) {
        log = AlertState(json: s.kv("alerts_state")).log
        latest = (s.kv("alerts_latest")?.object ?? [:]).compactMapValues(\.string)
    }

    // MARK: الفحص

    /// يفحص اللي عندنا وينبّه عن الجديد. رخيص (بلا شبكة إلا نسخ التطبيقين كل 6 ساعات)، فينادى بعد كل تحديث وعند الفتح.
    func check(_ store: Store, live: AppModel?) async {
        guard !DemoData.enabled, !running else { return }
        running = true; defer { running = false }
        await readPermission()
        guard allowed else { return }   // بلا إذن ما نحسب شي «وصل»، فلو سمح بعدين يوصله
        await fetchVersions(store)
        let cfg = Self.cfg(store)
        let studios = Set((store.kv("my_studios")?.array ?? []).compactMap { $0.string.map(norm) })
        let ignored = Ignored(json: store.kv("ignored"))
        let ps = live?.performers, ws = live?.works
        let found = await Task.detached(priority: .utility) { () -> (items: [AlertItem], works: [FavCore.WorkGroup], people: [Performer]) in
            let people = ps ?? store.loadAll().filter { !$0.isMinor }
            let works = ws ?? groupWorks(people)
            let feed = (store.kv("studio_feed")?.object ?? [:]).mapValues { ($0.array ?? []).compactMap(\.object) }
            return (workAlerts(works, studios: studios, ignored: ignored) + studioAlerts(feed, studios: studios) + returnAlerts(people.filter { !ignored.hides($0) }), works, people)
        }.value
        await deliver(found.items + versionItems(), scanned: [.work, .back], store, cfg)
        await schedule(works: found.works, people: found.people, ignored: ignored, store, cfg)
        if let live { await fromSites(live) }
    }

    /// فيديوهات جديدة لمفضلاته لقاها الجوال نفسه في المواقع (SitePrep).
    func fromSites(_ m: AppModel) async {
        await SiteStore.shared.load(); await SiteNewsStore.shared.load()
        await fromTV(SiteNewsStore.shared.news.alerts(marks: SiteStore.shared.marks, titles: { m.work($0)?.t }), m)
    }

    /// أخبار جات مع مزامنة التلفزيون. بلا إذن تبقى عند التلفزيون وتجي الجولة الجاية.
    func fromTV(_ l: [TVAlert], _ m: AppModel) async {
        guard !l.isEmpty, !DemoData.enabled else { return }
        await readPermission()
        guard allowed else { return }
        await deliver(tvAlertItems(l, performer: { m.performer($0) }, work: { m.work($0) }, ignored: m.ignored), scanned: [], m.store, Self.cfg(m.store))
    }

    /// تنبيه عام من بقية التطبيق (المشاهدة، الحسابات، ملخص الأسبوع): نفس الخصوصية ووقت الهدوء.
    func simple(_ title: String, _ body: String, kind: AlertKind? = nil, _ store: Store) async {
        let cfg = Self.cfg(store)
        guard cfg.on, kind.map({ cfg.wants($0) }) ?? true, !DemoData.enabled else { return }
        let to = kind == .watch ? "sec:watch" : title.contains("مقاطع") || title.contains("المقاطع") ? "sec:social" : "sec:notify"
        await post(AlertDigest(id: "alert.simple.\(title.hashValue)", title: cfg.details ? title : "المفضلة", body: cfg.details ? body : "عندك جديد في التطبيق", target: to, deliverAt: cfg.quietEnd(Date()), count: 1))
    }

    private func deliver(_ items: [AlertItem], scanned: Set<AlertKind>, _ store: Store, _ cfg: AlertSettings) async {
        let old = AlertState(json: store.kv("alerts_state"))
        let r = planAlerts(items, scanned: scanned, state: old, cfg: cfg)
        if r.state != old {
            // الحفظ قبل الإرسال: لو انقطعنا بينهم يضيع تنبيه، أحسن من ما يتكرر
            guard (try? store.setKV("alerts_state", r.state.json)) != nil else { return }
            log = r.state.log
        }
        for d in r.digests { await post(d) }
    }

    /// «ذكّرني»: طلبها بنفسه، فتوصل حتى لو أنواع التنبيهات مطفية. النص خاص مثل غيره، والأقرب [Reminders.scheduled] تنحجز عند iOS.
    func remind(_ book: Reminders, _ m: AppModel) async {
        remindGen += 1
        let gen = remindGen, cfg = Self.cfg(m.store), now = nowMs(), center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("rem.") }
        guard gen == remindGen else { return }   // تغيّرت القائمة وهو يقرا: اللي بعده يكمّل
        let next = book.coming(now: now).filter { ReminderCenter.allowed($0.target, title: $0.title, m) }.prefix(Reminders.scheduled)
        center.removePendingNotificationRequests(withIdentifiers: old)
        for r in next {
            guard gen == remindGen else { return }   // حذف تذكير وحنا نحجز: ما نرجّعه بعد ما شالته الجولة اللي بعدنا
            await post(AlertDigest(id: "rem." + r.id, title: cfg.details ? "تذكير" : "المفضلة", body: cfg.details && !r.title.isEmpty ? r.title : "عندك تذكير", target: r.target, deliverAt: r.fires(cfg), count: 1))
        }
    }

    private func post(_ d: AlertDigest) async {
        let c = UNMutableNotificationContent()
        c.title = d.title; c.body = d.body; c.sound = .default
        c.threadIdentifier = "favorites"; c.userInfo = ["to": d.target]
        var trigger: UNNotificationTrigger?
        if let at = d.deliverAt { trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false) }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: d.id, content: c, trigger: trigger))
    }

    // MARK: نسخ التطبيقين

    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private func fetchVersions(_ store: Store, force: Bool = false) async {
        let now = Date().timeIntervalSince1970
        guard force || now - (store.kv("alerts_ver_at")?.number ?? 0) > 6 * 3600 else { return }
        async let a = Self.release("latest"), t = Self.release("tv-latest")
        var l = (store.kv("alerts_latest")?.object ?? [:]).compactMapValues(\.string), got = false
        if let v = await a { l["app"] = v; got = true }
        if let v = await t { l["tv"] = v; got = true }
        guard got else { return }
        latest = l
        try? store.setKV("alerts_latest", .object(l.mapValues { .string($0) })); try? store.setKV("alerts_ver_at", .double(now))
    }
    func recheckVersions(_ store: Store) async { await fetchVersions(store, force: true) }
    private nonisolated static func release(_ tag: String) async -> String? {
        guard let u = URL(string: releases + tag) else { return nil }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, let j = try? JSONValue.parse(d) else { return nil }
        return releaseVersion(j)?.version
    }
    /// نسخة التلفزيون المربوط (الأقدم لو أكثر من واحد)، أو nil.
    var tvVersion: String? { TVSync.shared.pairs.compactMap { TVSync.knownVersion($0.id) }.min { isNewer($1, than: $0) } }
    var appUpdate: String? { latest["app"].flatMap { isNewer($0, than: Self.appVersion) ? $0 : nil } }
    var tvUpdate: String? { latest["tv"].flatMap { v in tvVersion.flatMap { isNewer(v, than: $0) ? v : nil } } }
    private func versionItems() -> [AlertItem] {
        let now = nowMs()
        var out: [AlertItem] = []
        if let v = appUpdate { out.append(AlertItem(id: "app|" + v, kind: .app, text: "النسخة \(v) — حدّثها من AltStore", target: "sec:notify", at: now)) }
        if let v = tvUpdate { out.append(AlertItem(id: "tvapp|" + v, kind: .tv, text: "النسخة \(v) — حدّثها من إعدادات التلفزيون", target: "sec:notify", at: now)) }
        return out
    }

    // MARK: المجدولة (مواعيدها معروفة، فما تحتاج فحص في الخلفية)

    /// إصدارات المفضلات (مساء اليوم السابق) وأعياد الميلاد (10 الصبح). تنمسح وتنجدول من جديد كل مرة.
    func schedule(works: [FavCore.WorkGroup], people: [Performer], ignored: Ignored, _ store: Store, _ cfg: AlertSettings) async {
        let center = UNUserNotificationCenter.current(), cal = Calendar.current
        center.removePendingNotificationRequests(withIdentifiers: (0..<40).map { "rel\($0)" } + (0..<15).map { "bday\($0)" })
        guard cfg.on else { return }
        let reminders = Reminders(json: store.kv("reminders")).coming(now: nowMs()).count
        func add(_ id: String, _ title: String, _ body: String, _ to: String, _ when: DateComponents) async {
            guard let d = cal.date(from: when), d > Date() else { return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.sound = .default; c.threadIdentifier = "favorites"; c.userInfo = ["to": to]
            let at = cfg.quietEnd(d) ?? d
            try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)))
        }
        if Self.remindsBeforeRelease(store) {
            let soon = works.filter { g in g.isUpcoming() && g.d.count == 10 && g.who.contains(where: \.fav) && !g.who.contains(where: \.isMinor) && !ignored.hides(g) }.sorted { $0.d < $1.d }.prefix(40 - min(28, reminders))   // حد iOS 64 موعد للتطبيق كله
            for (i, g) in soon.enumerated() {
                guard let y = Int(g.d.prefix(4)), let m = Int(g.d.dropFirst(5).prefix(2)), let d = Int(g.d.suffix(2)) else { continue }
                await add("rel\(i)", "إصدار بكرة", cfg.details ? [g.who.first(where: \.fav)?.name ?? "", g.t].facts() : "عمل جديد لإحدى مفضلاتك ينزل بكرة", "w:" + g.key, DateComponents(year: y, month: m, day: d - 1, hour: 20))
            }
        }
        if cfg.wants(.birthday) {
            let l = upcomingBirthdays(people.filter { isFollowed($0) && !ignored.hides($0) }, days: 30).prefix(15)
            for (i, b) in l.enumerated() {
                guard let day = cal.date(byAdding: .day, value: b.1, to: Date()) else { continue }
                var c = cal.dateComponents([.year, .month, .day], from: day); c.hour = 10
                await add("bday\(i)", cfg.details ? "عيد ميلاد \(b.0.name)" : "المفضلة", cfg.details ? "تكمل اليوم \(b.2)" : "عندك مناسبة اليوم في التطبيق", "p:" + b.0.id, c)
            }
        }
    }
}

extension AlertCenter: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list]) }
    /// بصيغة الإغلاق لا async: iOS يوقف التطبيق لو رجعنا له من خيط ثاني.
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let to = r.notification.request.content.userInfo["to"] as? String
        DispatchQueue.main.async {
            if let to { MainActor.assumeIsolated { QuickLaunch.shared.pending = "to:" + to } }
            done()
        }
    }
    /// وجهة التنبيه ⇒ شاشة. اللي ما عاد موجود (انحذف) يفتح قائمة التنبيهات.
    func route(_ target: String, _ m: AppModel) -> Route {
        guard let i = target.firstIndex(of: ":") else { return .section("notify") }
        let v = String(target[target.index(after: i)...])
        switch target[..<i] {
        case "p": return m.performer(v) != nil ? .performer(v) : .section("notify")
        case "w": return m.work(v) != nil ? .work(v) : .section("notify")
        case "st": return .studio(v)
        case "site": return .watchItem(WatchItem(key: "site:" + v, title: log.first { $0.target == target }?.text ?? ReminderCenter.shared.book.all.first { $0.target == target }?.title ?? "", date: "", poster: "", performerIds: [], metas: []))
        case "sec": return AppSection.byId[v]?.route ?? .section("notify")
        default: return .section("notify")
        }
    }
}

// MARK: - الشاشات

/// سؤال مرة وحدة في الرئيسية، بعد ما يصير عنده مفضلات (وقتها التنبيه له معنى).
struct AlertsPrompt: View {
    @Environment(AppModel.self) private var model
    @State private var show = false
    var body: some View {
        Group {
            if show {
                Card {
                    Label("ننبهك لما ينزل جديد؟", systemImage: "bell.badge").font(Theme.font(TextSize.body, .semibold))
                    Text("عمل جديد لمفضلاتك، أو نسخة جديدة من التطبيق. النص ما يكشف شي إلا إذا اخترت.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    HStack(spacing: Space.s) {
                        Button { Task { await AlertCenter.shared.ask(model.store); show = false; await AlertCenter.shared.check(model.store, live: model) } } label: { PrimaryLabel(text: "نبّهني", icon: "bell") }.buttonStyle(PressScale())
                        Button("مو الحين") { try? model.store.setKV("alerts_asked", .bool(true)); withAnimation { show = false } }.font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 44)
                    }
                }.padding(.horizontal, Space.page)
            }
        }
        .task(id: model.performers.isEmpty) {
            guard !DemoData.enabled, model.store.kv("alerts_asked") == nil, model.performers.contains(where: isFollowed) else { return }
            await AlertCenter.shared.readPermission()
            show = AlertCenter.shared.permission == .notDetermined
        }
    }
}

struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    private var center: AlertCenter { .shared }
    @State private var cfg = AlertSettings()
    @State private var release = true
    @State private var loaded = false
    @State private var checking = false

    var body: some View {
        FormList {
            permission
            Section {
                Toggle("التنبيهات", isOn: $cfg.on)
            } footer: { if !cfg.on { Text("مقفّلة كلها، وتذكيراتك تبقى توصلك.").font(Theme.font(TextSize.small)) } }
            if cfg.on {
                Section("جديدهن") {
                    ForEach([AlertKind.work, .site, .back, .birthday], id: \.self) { kind($0) }
                    Toggle("تذكير قبل الإصدار بيوم", isOn: $release)
                }
                Section("المشاهدة والتطبيق") { ForEach([AlertKind.watch, .found, .app, .tv], id: \.self) { kind($0) } }
                Section {
                    Toggle("بدون تنبيهات بالليل", isOn: $cfg.quiet)
                    if cfg.quiet { hour("من", $cfg.quietFrom); hour("إلى", $cfg.quietTo) }
                    Toggle("الأسماء والعناوين في التنبيه", isOn: $cfg.details)
                } header: { Text("متى وكيف") } footer: { Text(cfg.details ? "الاسم وعنوان العمل يطلعون على شاشة القفل." : "يطلع «عندك جديد في التطبيق» بس.").font(Theme.font(TextSize.small)) }
            }
            if !center.log.isEmpty {
                Section {
                    ForEach(center.log.prefix(12)) { i in
                        NavigationLink(value: center.route(i.target, model)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(i.who.isEmpty ? i.kind.title : i.who).font(Theme.font(TextSize.body, .semibold)).lineLimit(1)
                                Text([i.kind.title, i.text].facts()).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(2)
                            }
                        }
                    }
                } header: { Text("آخر التنبيهات") }
            }
            Section {
                Button { Task { checking = true; await center.recheckVersions(model.store); let m = await model.refreshAllWorks(); await center.check(model.store, live: model); model.toast = m; checking = false } } label: {
                    HStack { Label("افحص الحين", systemImage: "arrow.triangle.2.circlepath"); if checking { Spacer(); ProgressView() } }
                }.disabled(checking || model.worksUpdating)
            } footer: {
                Text("iOS هو اللي يقرر متى يفحص التطبيق في الخلفية، وكل ما فتحته أكثر فحص أكثر.").font(Theme.font(TextSize.small))
            }
            versions
        }
        .pageTitle("التنبيهات")
        .task { cfg = AlertCenter.cfg(model.store); release = AlertCenter.remindsBeforeRelease(model.store); center.load(model.store); await center.readPermission(); loaded = true }
        .onChange(of: cfg) { _, c in if loaded { try? model.store.setKV("alerts_cfg", c.json); reschedule() } }
        .onChange(of: release) { _, v in if loaded { model.setPref("notify_release", .bool(v)); reschedule() } }
    }

    private func kind(_ k: AlertKind) -> some View {
        Toggle(k.title, isOn: Binding(get: { !cfg.off.contains(k) }, set: { if $0 { cfg.off.remove(k) } else { cfg.off.insert(k) } }))
    }

    private func reschedule() {
        Task { await center.schedule(works: model.works, people: model.performers, ignored: model.ignored, model.store, cfg); await ReminderCenter.shared.reschedule() }
    }

    @ViewBuilder private var permission: some View {
        switch center.permission {
        case .notDetermined:
            Section { Button { Task { await center.ask(model.store); await center.check(model.store, live: model) } } label: { Label("اسمح بالتنبيهات", systemImage: "bell.badge") } }
        case .denied:
            Section {
                Label("التنبيهات مقفلة من إعدادات الآيفون", systemImage: "bell.slash").foregroundStyle(Theme.rose)
                Button("افتح الإعدادات") { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) } }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private var versions: some View {
        Section("نسخ التطبيق") {
            version("الجوال", AlertCenter.appVersion, center.appUpdate)
            if center.appUpdate != nil {
                Button { if let u = URL(string: "altstore://") { openURL(u) } } label: { Label("افتح AltStore وحدّث", systemImage: "arrow.down.app") }
            }
            if let t = center.tvVersion { version("التلفزيون", t, center.tvUpdate) }
        }
    }
    private func version(_ name: String, _ mine: String, _ new: String?) -> some View {
        HStack { Text(name); Spacer(); Text(new.map { "\(mine)، فيه \($0)" } ?? "\(mine)، آخر نسخة").foregroundStyle(new == nil ? Theme.muted : Theme.gold) }.font(Theme.font(TextSize.note))
    }
    private func hour(_ t: String, _ v: Binding<Int>) -> some View {
        Picker(t, selection: v) { ForEach(0..<24, id: \.self) { h in Text(Calendar.current.date(from: DateComponents(hour: h))?.formatted(date: .omitted, time: .shortened) ?? "\(h)").tag(h) } }
    }
}
