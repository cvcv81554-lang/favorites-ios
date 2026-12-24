import SwiftUI
import UserNotifications
import FavCore

// «ذكّرني»: من عمل أو فيديو موقع أو ممثلة. المواعيد في kv `reminders` (تدخل النسخ الاحتياطية)، والإشعار من AlertCenter بنفس النص الخاص.

@MainActor @Observable final class ReminderCenter {
    static let shared = ReminderCenter()
    struct Draft: Identifiable, Hashable { let target, title, thumb: String; var id: String { target } }
    private(set) var book = Reminders(json: nil)
    /// «وقت ثاني…»: الشيت في جذر التطبيق (RootView)، لأن القوائم المطوّلة ما تفتح شيت.
    var picking: Draft?
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var watcher: NSObjectProtocol?

    private init() {
        read()
        watcher = NotificationCenter.default.addObserver(forName: Store.didRestore, object: nil, queue: .main) { _ in
            Task { @MainActor in let c = ReminderCenter.shared; c.ready = false; c.read(); await c.reschedule() }
        }
    }
    private func read() {
        guard !ready, let s = AppModel.shared?.store else { return }
        book = Reminders(json: s.kv("reminders")); ready = true
    }
    private func edit(_ f: (inout Reminders) -> Bool) -> Bool {
        read()
        guard ready, let s = AppModel.shared?.store else { return false }
        var b = book
        b.purge(now: nowMs())
        guard f(&b), (try? s.setKV("reminders", b.json)) != nil else { return false }
        book = b
        return true
    }

    /// يرجّع كلام للمستخدم.
    func add(_ d: Draft, at date: Date, exact: Bool, _ m: AppModel) async -> String {
        guard Self.allowed(d.target, title: d.title, m) else { return "ما أقدر أذكّرك بهذا" }
        guard date > Date() else { return "هالوقت راح، اختر وقت قدّام" }
        let r = Reminder(target: d.target, title: d.title, thumb: d.thumb, at: Int64(date.timeIntervalSince1970 * 1000), exact: exact)
        guard edit({ $0.add(r) }) else { return "عندك \(Reminders.max) تذكير، احذف شي أول" }
        await AlertCenter.shared.readPermission()
        if AlertCenter.shared.permission == .notDetermined, !DemoData.enabled { await AlertCenter.shared.ask(m.store) }
        await reschedule()
        let when = r.fires(AlertCenter.cfg(m.store)).formatted(.dateTime.weekday(.wide).hour().minute())
        return AlertCenter.shared.allowed || DemoData.enabled ? "أذكّرك \(when)" : "انحفظ، بس التنبيهات مقفلة من إعدادات الآيفون"
    }
    func remove(_ id: String) { if edit({ $0.remove(id); return true }) { Task { await reschedule() } } }
    func reschedule() async {
        guard !DemoData.enabled, let m = AppModel.shared else { return }
        read()
        await AlertCenter.shared.remind(book, m)
    }
    /// ممثلة أو عمل ما تعدّي بوابة +18 ما ينكتب عنه تذكير.
    static func allowed(_ target: String, title: String, _ m: AppModel) -> Bool {
        if target.hasPrefix("p:") { return m.performer(String(target.dropFirst(2)))?.isMinor == false }
        if target.hasPrefix("w:") { return m.work(String(target.dropFirst(2))).map { !$0.who.contains(where: \.isMinor) } ?? false }
        return target.hasPrefix("site:https://") && SiteGate.allows(title)
    }
}

/// «ذكّرني» في القوائم.
struct RemindMenu: View {
    @Environment(AppModel.self) private var model
    let target: String, title: String
    var thumb = ""
    init(work g: FavCore.WorkGroup) { target = "w:" + g.key; title = g.t; thumb = g.p }
    init(performer p: Performer) { target = "p:" + p.id; title = p.name; thumb = p.cover }
    init(page: String, title: String, thumb: String) { target = "site:" + page; self.title = title; self.thumb = thumb }

    var body: some View {
        let d = ReminderCenter.Draft(target: target, title: title, thumb: thumb), m = model
        Menu {
            ForEach(ReminderPreset.allCases, id: \.self) { p in
                Button { Task { m.flash(await ReminderCenter.shared.add(d, at: p.date(), exact: false, m)); Haptic.success() } } label: {
                    Text("\(p.title)، \(p.date().formatted(date: .omitted, time: .shortened))")
                }
            }
            Button { ReminderCenter.shared.picking = d } label: { Label("وقت ثاني…", systemImage: "calendar.badge.clock") }
        } label: { Label("ذكّرني", systemImage: "bell.badge") }
    }
}

/// اختيار اليوم والساعة.
struct ReminderPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let draft: ReminderCenter.Draft
    @State private var date = Date().addingTimeInterval(3600)
    @State private var error = ""
    var body: some View {
        NavigationStack {
            FormList {
                Section { Text(draft.title).font(Theme.font(TextSize.body, .semibold)).lineLimit(2) }
                Section {
                    DatePicker("الموعد", selection: $date, in: Date().addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute]).datePickerStyle(.graphical).tint(Theme.gold)
                } footer: { Text(error.isEmpty ? "الوقت اللي تختاره بنفسك يوصل فيه، حتى لو كان وقت الهدوء." : error).font(Theme.font(TextSize.small)) }
            }
            .themedScreen()
            .navigationTitle("ذكّرني").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ذكّرني") {
                        Task { let said = await ReminderCenter.shared.add(draft, at: date, exact: true, model); dismiss(); model.flash(said) }
                    }.disabled(date <= Date())
                }
            }
        }.presentationDetents([.large])
    }
}

/// «تذكيراتي»: الجاية، واللي راحت قبل كم يوم.
struct RemindersView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var center = ReminderCenter.shared
    @State private var alerts = AlertCenter.shared
    var body: some View {
        let now = nowMs(), coming = center.book.coming(now: now), past = center.book.past(now: now)
        Group {
            if coming.isEmpty && past.isEmpty {
                EmptyStateView(icon: "bell.badge", title: "ما عندك تذكيرات", message: "اضغط مطوّل على أي عمل أو ممثلة أو فيديو من المواقع، واختر «ذكّرني».")
            } else {
                ThemedList {
                    if alerts.permission == .denied {
                        Section {
                            Label("التنبيهات مقفلة، فما يوصلك شي", systemImage: "bell.slash").foregroundStyle(Theme.rose)
                            Button("افتح الإعدادات") { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) } }.buttonStyle(.quiet).controlSize(.small)
                        }
                    }
                    if !coming.isEmpty { PageSection("الجاية") { ForEach(coming) { row($0) } } }
                    if !past.isEmpty { PageSection("راحت") { ForEach(past) { row($0) } } }
                }
            }
        }
        .themedScreen()
        .navigationTitle("تذكيراتي").navigationBarTitleDisplayMode(.inline)
        .task { await alerts.readPermission() }
    }
    private func row(_ r: Reminder) -> some View {
        let fires = r.fires(AlertCenter.cfg(model.store)), quiet = fires != r.date
        let ok = ReminderCenter.allowed(r.target, title: r.title, model)   // نفس بوابة الإشعار: عمرها ما عاد مؤكد، أو انحذفت
        return NavigationLink(value: alerts.route(r.target, model)) {
            HStack(spacing: 14) {
                PhotoView(ref: ok ? r.thumb : "", trusted: r.target.hasPrefix("site:")).frame(width: 96, height: 62).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(!ok ? "ما عاد ينعرض" : r.title.isEmpty ? "بدون عنوان" : r.title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(fires.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()) + (quiet ? "، بعد وقت الهدوء" : "")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }
        }
        .swipeActions { Button("احذف", role: .destructive) { center.remove(r.id) } }
        .contextMenu { Button(role: .destructive) { center.remove(r.id) } label: { Label("احذف التذكير", systemImage: "trash") } }
    }
}
