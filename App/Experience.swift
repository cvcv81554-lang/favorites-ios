import SwiftUI
import UIKit
import FavCore

// تجربة الاستخدام: زر يضغط بإحساس، تراجع بعد أي تعديل سريع، قوائم سريعة للممثلات والأعمال،
// تخصيص الشريط السفلي، أقسام مثبّتة وأخيرة، اختصارات أيقونة التطبيق، وأماكن تحميل تشبه المحتوى.

// MARK: - إحساس الضغط

/// زر يصغر قليلًا لحظة الضغط (بدل الوميض الافتراضي).
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension Haptic {
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func warn() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: - تعديل سريع مع «تراجع»

@MainActor enum QuickEdit {
    /// يعدّل عملًا (في كل سجلات ممثلاته) ويعرض «تراجع» يرجع الحقول اللي تغيّرت بس
    /// (مو السجل كامل — عشان ما يمسح تحديث صار بنفس اللحظة).
    static func work(_ m: AppModel, _ g: FavCore.WorkGroup, _ msg: String, _ fn: (inout JSONObject) -> Void) {
        let cur = m.work(g.key) ?? g
        if cur.fromSite { let undo = m.editSite(cur, fn); Haptic.tap(); m.flash(msg, undo: undo); return }
        let lib = Dictionary(m.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var olds: [String: [Int: (id: String, vals: [String: JSONValue?])]] = [:]   // ممثلة → رقم العمل → (هويته، القيم القديمة)
        for r in cur.refs {
            guard let p = lib[r.performerId], r.index < p.works.count else { continue }
            let old = p.works[r.index]
            var probe = old; fn(&probe)
            let keys = Set(old.keys).union(probe.keys).filter { old[$0] != probe[$0] }
            olds[r.performerId, default: [:]][r.index] = (wKeyOf(old), Dictionary(uniqueKeysWithValues: keys.map { ($0, old[$0]) }))
        }
        m.save(applyToGroup(cur, in: lib, fn))
        Haptic.tap()
        m.flash(msg) {
            var out: [Performer] = []
            for (pid, byIdx) in olds {
                guard let p = m.performer(pid) else { continue }
                var ws = p.works
                for (i0, x) in byIdx {
                    // لو ترتيب الأعمال تغيّر خلال ثواني التراجع، نلقى العمل بهويته
                    let i = (i0 < ws.count && wKeyOf(ws[i0]) == x.id) ? i0 : (ws.firstIndex { wKeyOf($0) == x.id } ?? -1)
                    guard i >= 0 else { continue }
                    for (k, v) in x.vals { ws[i][k] = v }
                }
                out.append(p.with(["works": .array(ws.map { .object($0) })]))
            }
            m.save(out, by: .undo)
        }
    }

    /// يعدّل ممثلة (حقول مباشرة) مع «تراجع» للحقول نفسها.
    static func performer(_ m: AppModel, _ p: Performer, _ msg: String, _ changes: JSONObject) {
        let before = m.performer(p.id) ?? p
        let old: JSONObject = Dictionary(uniqueKeysWithValues: changes.keys.map { ($0, before.raw[$0] ?? .null) })
        m.save(before.with(changes))
        Haptic.tap()
        m.flash(msg) { if let now = m.performer(p.id) { m.save(now.with(old), by: .undo) } }
    }

    static func toggleSeen(_ m: AppModel, _ g: FavCore.WorkGroup) {
        if g.seen { work(m, g, "شلت علامة «شفته»") { OldWatch.clear(&$0) }; if let p = m.siteLinked[g.key] { SiteStore.shared.unseen(p) } }
        else { setSeen(m, g, .today) }
    }
    /// «علّمه شفته»: اليوم، من زمان، أو بسنة. وعمل له يوم يتغيّر يومه.
    static func setSeen(_ m: AppModel, _ g: FavCore.WorkGroup, _ when: SeenWhen) {
        let old = when != .today
        // قبل ما يتغيّر: مكانه في «أعمالها بالترتيب»
        let run: () -> Void = old ? SeriesRunStore.shared.passed([g.key], m) : {}
        work(m, g, old ? OldWatch.label(when.wo) : "علّمته شفته") { OldWatch.write(&$0, when, today: todayStr()) }
        guard old else { return }
        let hist = WatchHistory.shared.close(g, m)
        if let undo = m.undoAction { m.undoAction = { undo(); hist(); run() } }
    }
    static func toggleQueue(_ m: AppModel, _ g: FavCore.WorkGroup) {
        work(m, g, g.q ? "شلته من «للمشاهدة»" : "أضفته للمشاهدة") { $0["q"] = g.q ? nil : .int(1) }
    }
    static func rateWork(_ m: AppModel, _ g: FavCore.WorkGroup, _ v: Double?) {
        work(m, g, v.map { "التقييم \($0.formatted()) ★" } ?? "أُزيل التقييم") { $0["r"] = v.flatMap(workRatingJSON) }
    }
    static func toggleFav(_ m: AppModel, _ p: Performer) {
        performer(m, p, p.fav ? "أُزيلت \(p.name) من المفضلة" : "أُضيفت \(p.name) للمفضلة", ["fav": .bool(!p.fav)])
    }
    static func rate(_ m: AppModel, _ p: Performer, _ v: Double) {
        guard m.applyRating(p, RatingChange(rating: v), source: .quick) != nil else { return }
        Haptic.tap()
        m.flash(v > 0 ? "\(p.name): \(v.formatted()) ★" : "أُزيل تقييم \(p.name)") { m.undoLastRating(p.id) }
    }
}

extension AppModel {
    /// رسالة قصيرة أسفل الشاشة، ومعها «تراجع» إذا أُعطي.
    @MainActor func flash(_ t: String, undo: (() -> Void)? = nil) {
        undoAction = undo
        // نفس النص مرتين ورا بعض: نخليه مميز عشان كل رسالة لها مؤقتها و«تراجع» حقها
        let text = toast == t ? t + "\u{200B}" : t
        undoFor = undo == nil ? nil : text
        toast = text
    }
}

/// الشريط اللي يظهر تحت (رسالة + تراجع).
struct ToastBar: View {
    @Environment(AppModel.self) private var model
    let text: String
    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(Theme.font(14)).lineLimit(2)
            if let u = model.undoAction, model.undoFor == text {
                Button {
                    Haptic.soft(); u(); model.undoAction = nil; model.toast = nil
                } label: { Text("تراجع").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.muted) }
                .buttonStyle(PressScale())
            }
        }
        .padding(.horizontal, Space.page).padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .task(id: text) {
            try? await Task.sleep(nanoseconds: model.undoFor == text ? 4_500_000_000 : 2_600_000_000)
            if model.toast == text { withAnimation(.easeOut(duration: 0.2)) { model.toast = nil; model.undoAction = nil } }
        }
    }
}

// MARK: - قوائم سريعة (ضغطة مطوّلة، App/CardMenu.swift)

extension View {
    func performerMenu(_ p: Performer) -> some View { contextMenu { PerformerQuickMenu(p: p) } }
    func workMenu(_ g: FavCore.WorkGroup) -> some View { contextMenu { WorkQuickMenu(g: g) } }
    /// سحب على صف عمل في قائمة: يمين «شاهدته»، يسار «للمشاهدة».
    func workSwipes(_ g: FavCore.WorkGroup, _ m: AppModel) -> some View {
        self
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { if g.seen { QuickEdit.toggleSeen(m, g) } else { WorkRater.when(g, m) } } label: { Label(g.seen ? "ما شفته" : "شفته", systemImage: g.seen ? "eye.slash" : "checkmark") }.tint(Theme.ok)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !g.seen { Button { QuickEdit.toggleQueue(m, g) } label: { Label(g.q ? "شيله" : "للمشاهدة", systemImage: "bookmark") }.tint(Theme.gold) }
            }
    }
}

// MARK: - الشريط السفلي المخصّص

/// تبويب ممكن في الشريط السفلي.
struct TabChoice: Identifiable, Hashable {
    let id: String          // home / library / works / discover / sec:<id>
    let title: String
    let icon: String
}

@MainActor enum TabsConfig {
    static let key = "tabs_custom"
    static let defaults = ["home", "library", "works", "discover"]
    static let builtIns: [TabChoice] = [
        .init(id: "home", title: "الرئيسية", icon: "house.fill"),
        .init(id: "library", title: "المكتبة", icon: "person.2.fill"),
        .init(id: "works", title: "الأعمال", icon: "film.stack"),
        .init(id: "discover", title: "اكتشف", icon: "binoculars.fill"),
    ]
    /// أقسام لا تصلح كتبويب (شاشة كاملة أو تحتاج معطى).
    static let excluded: Set<String> = ["reels", "compare", "missing", "find", "rollback", "import", "export",
                                        "evening", "lists", "tabbar", "tvremote", "homelayout", "addons", "sitesettings"]

    static func ids(_ raw: String) -> [String] {
        let l = raw.split(separator: "|").map(String.init).filter { !$0.isEmpty }
        return l.isEmpty ? defaults : Array(l.prefix(4))
    }
    static func choices(_ m: AppModel) -> [TabChoice] {
        builtIns + AppSection.catalog(m).filter { !excluded.contains($0.id) }.map { .init(id: "sec:" + $0.id, title: short($0.title), icon: $0.icon) }
    }
    static func short(_ t: String) -> String { t.count > 14 ? String(t.prefix(14)) : t }
}

/// محتوى تبويب حسب اختيارك.
struct TabContent: View {
    @Environment(AppModel.self) private var model
    let id: String
    @Binding var path: NavigationPath
    var body: some View {
        ZoomRoot {
            NavigationStack(path: $path) {
                Group {
                    switch id {
                    case "home": HomeView()
                    case "library": LibraryView()
                    case "works": WorksView()
                    case "discover": DiscoverView()
                    default:
                        if let s = AppSection.catalog(model).first(where: { "sec:" + $0.id == id }) {
                            RouteView(r: s.route).themedScreen()
                        } else { HomeView() }
                    }
                }.routes()
            }
            .environment(\.openRoute) { path.append($0) }
        }
    }
}

/// محرر الشريط السفلي: اختر حتى 4 أقسام ورتبها (و«المزيد» دائمًا آخر واحد).
struct TabsEditorView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TabsConfig.key) private var raw = ""
    @State private var picked: [String] = []
    var body: some View {
        let all = TabsConfig.choices(model)
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        FormList {
            Section {
                ForEach(picked, id: \.self) { id in
                    if let c = byId[id] { Label(c.title, systemImage: c.icon) }
                }
                .onMove { picked.move(fromOffsets: $0, toOffset: $1); save() }
                .onDelete { if picked.count > 1 { picked.remove(atOffsets: $0); save() } }
                Label("المزيد", systemImage: "ellipsis.circle").foregroundStyle(Theme.muted)
            } header: { Text("في الشريط (\(picked.count) من 4)") } footer: { Text("اسحب لترتيبها، واسحب لليسار للإزالة. «المزيد» يبقى دائمًا.") }
            choices("التبويبات", TabsConfig.builtIns.map(\.id), byId)
            ForEach([SectionHome.library, .works, .discover]) { h in choices("من «\(h.title)»", SectionMap.shelves(h).flatMap(\.ids).map { "sec:" + $0 }, byId) }
            ForEach(SectionHub.allCases) { h in choices(h.title, SectionMap.shelves(h).flatMap(\.ids).map { "sec:" + $0 }, byId) }
            Section { Button("رجّع الافتراضي") { picked = TabsConfig.defaults; save() } }
        }
        .environment(\.editMode, .constant(.active))
        .pageTitle("الشريط السفلي")
        .onAppear { picked = TabsConfig.ids(raw) }
    }
    @ViewBuilder private func choices(_ title: String, _ ids: [String], _ byId: [String: TabChoice]) -> some View {
        let l = ids.filter { !picked.contains($0) }.compactMap { byId[$0] }
        if !l.isEmpty {
            Section(title) {
                ForEach(l) { c in
                    Button { guard picked.count < 4 else { Haptic.warn(); model.flash("الحد 4، شيل واحد أول"); return }; Haptic.select(); picked.append(c.id); save() } label: {
                        HStack { Label(c.title, systemImage: c.icon); Spacer(); Image(systemName: "plus.circle.fill").foregroundStyle(picked.count < 4 ? Theme.gold : Theme.muted) }
                    }.foregroundStyle(.primary)
                }
            }
        }
    }
    func save() { raw = picked.joined(separator: "|") }
}

// MARK: - أقسام مثبّتة وأخيرة («المزيد»)

enum SectionMemory {
    static let pinsKey = "more_pins", recentKey = "more_recent"
    /// وجهة → قسم، لتسجيل «آخر ما فتحت» مهما كان طريق الفتح.
    @MainActor private static let routeIndex: [Route: String] = Dictionary(AppSection.all.map { ($0.route, $0.id) }, uniquingKeysWith: { a, _ in a })
    @MainActor static func sectionId(_ r: Route) -> String? { routeIndex[r] }
    static func list(_ k: String) -> [String] { (UserDefaults.standard.string(forKey: k) ?? "").split(separator: "|").map(String.init) }
    static func noteOpened(_ id: String) {
        var l = list(recentKey).filter { $0 != id }
        if id == "fx", !SectionWalker.enabled { return }   // خاص: ما يطلع في «آخر ما فتحت»
        l.insert(id, at: 0)
        UserDefaults.standard.set(l.prefix(8).joined(separator: "|"), forKey: recentKey)
    }
    static func togglePin(_ id: String) {
        var l = list(pinsKey)
        if let i = l.firstIndex(of: id) { l.remove(at: i) } else { l.append(id) }
        UserDefaults.standard.set(l.joined(separator: "|"), forKey: pinsKey)
        Haptic.select()
    }
}

// MARK: - اختصارات أيقونة التطبيق

@MainActor @Observable final class QuickLaunch {
    static let shared = QuickLaunch()
    var pending: String?
    static func install() {
        UIApplication.shared.shortcutItems = [
            UIApplicationShortcutItem(type: "route.watch", localizedTitle: "المشاهدة", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "play.tv"), userInfo: nil),
            UIApplicationShortcutItem(type: "route.find", localizedTitle: "بحث شامل", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass"), userInfo: nil),
            UIApplicationShortcutItem(type: "route.reels", localizedTitle: "المقاطع", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "play.rectangle.on.rectangle"), userInfo: nil),
            UIApplicationShortcutItem(type: "tab.discover", localizedTitle: "اكتشف", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "binoculars"), userInfo: nil),
        ]
    }
    static func route(_ type: String) -> Route? {
        switch type {
        case "route.watch": return .watch
        case "route.find": return .find
        case "route.reels": return .reels
        default: return nil
        }
    }
}

final class QuickSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        let t = shortcutItem.type
        Task { @MainActor in QuickLaunch.shared.pending = t }
        completionHandler(true)
    }
}

// MARK: - أماكن تحميل تشبه المحتوى

/// وميض هادئ فوق أشكال المحتوى أثناء التحميل.
struct Shimmer: ViewModifier {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .opacity(on ? 0.45 : 0.9)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: on)
            .onAppear { on = !reduceMotion }
    }
}
extension View { func shimmer() -> some View { modifier(Shimmer()) } }

/// قائمة صفوف باهتة (بدل الدائرة الدوّارة).
struct LoadingRows: View {
    var count = 6
    var thumb = true
    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<count, id: \.self) { _ in
                HStack(spacing: 12) {
                    if thumb { RoundedRectangle(cornerRadius: 8).fill(Theme.surface).frame(width: 96, height: 56) }
                    VStack(alignment: .leading, spacing: 7) {
                        RoundedRectangle(cornerRadius: 4).fill(Theme.surface).frame(height: 13)
                        RoundedRectangle(cornerRadius: 4).fill(Theme.surface).frame(width: 140, height: 10)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(Space.page).shimmer().accessibilityLabel("جاري التحميل")
    }
}

