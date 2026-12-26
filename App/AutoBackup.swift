import SwiftUI
import UniformTypeIdentifiers
import FavCore

/// النسخ الاحتياطي التلقائي: كل [days] يوم (أسبوعي افتراضيًا) يكتب نسخة كاملة بنفس صيغة «التصدير»،
/// يتحقق منها بقراءتها من جديد، يحتفظ بآخر [keep] نسخ داخل التطبيق، ويضع نسخة في مجلد تختاره (الملفات / iCloud Drive).
/// المفاتيح والرمز السري لا تُكتب أبدًا (نفس قواعد التصدير). (kv: autobk_cfg, autobk_last, last_backup)
enum AutoBackup {
    struct Cfg {
        var on = true, days = 7, keep = 4, photos = true, encrypt = false
        init(_ v: JSONValue?) {
            guard let o = v?.object else { return }
            on = o["on"]?.bool ?? true; days = o["d"]?.int ?? 7; keep = o["k"]?.int ?? 4
            photos = o["ph"]?.bool ?? true; encrypt = o["en"]?.bool ?? false
        }
        var json: JSONValue { .object(["on": .bool(on), "d": .int(Int64(days)), "k": .int(Int64(keep)), "ph": .bool(photos), "en": .bool(encrypt)]) }
    }
    static let prefix = "favorites-auto-"
    static let pwKey = "autobk_pw"
    static let bookmarkKey = "autobk_folder"
    @MainActor static var running = false

    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// النسخ داخل التطبيق، الأحدث أولًا.
    struct FileInfo: Identifiable { let url: URL; let date: Date; let size: Int; var id: URL { url } }
    static func list() -> [FileInfo] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(prefix) }.map { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return FileInfo(url: u, date: v?.contentModificationDate ?? .distantPast, size: v?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }

    // MARK: المجلد الخارجي (إشارة دائمة لمجلد اخترته من «الملفات»)
    static var folderURL: URL? {
        guard let d = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let u = try? URL(resolvingBookmarkData: d, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, u.startAccessingSecurityScopedResource() {
            defer { u.stopAccessingSecurityScopedResource() }
            if let nd = try? u.bookmarkData() { UserDefaults.standard.set(nd, forKey: bookmarkKey) }
        }
        return u
    }
    static var folderName: String? { folderURL?.lastPathComponent }
    @discardableResult static func setFolder(_ u: URL) -> Bool {
        let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? u.bookmarkData() else { return false }
        UserDefaults.standard.set(d, forKey: bookmarkKey); return true
    }
    static func clearFolder() { UserDefaults.standard.removeObject(forKey: bookmarkKey) }

    // MARK: التشغيل
    @MainActor static func due(_ store: Store) -> Bool {
        let c = Cfg(store.kv("autobk_cfg")); guard c.on else { return false }
        let last = max(store.kv("last_backup")?.number ?? 0, store.kv("autobk_last")?["t"]?.number ?? 0)
        return Date().timeIntervalSince1970 - last >= Double(c.days) * 86400 - 3600
    }

    /// نسخة وحدة قبل أول تشغيل لنظام التقييم الجديد (حتى لو النسخ التلقائي مطفي)، عشان تقدر ترجع لو صار شي.
    @MainActor static func runBeforeRating2(_ m: AppModel) async {
        guard m.store.kv("rating2_backup") == nil, !m.performers.isEmpty else { return }
        // اسم خاص (ما يغطي نسخة اليوم التلقائية)
        _ = await run(m, tag: "-before-rating2")
        if list().contains(where: { $0.url.lastPathComponent.contains("-before-rating2") }) { try? m.store.setKV("rating2_backup", .int(nowMs())) }
    }

    /// نسخة وحدة قبل ما تنكتب أيام وتقييمات فيديوهات المواقع القديمة على أعمال المكتبة. ما نجحت؟ ما ينكتب شي ونجرب بعدين.
    @MainActor static func runBeforeSiteWorks(_ m: AppModel) async -> Bool {
        if DemoData.enabled || m.store.kv("siteworks_backup") != nil { return true }
        while running { try? await Task.sleep(nanoseconds: 1_000_000_000); if Task.isCancelled { return false } }
        if m.store.kv("siteworks_backup") != nil { return true }
        _ = await run(m, tag: "-before-siteworks")
        guard list().contains(where: { $0.url.lastPathComponent.contains("-before-siteworks") }) else { return false }
        try? m.store.setKV("siteworks_backup", .int(nowMs()))
        return true
    }

    @MainActor static func runIfDue(_ m: AppModel) async {
        guard due(m.store), !m.performers.isEmpty else { return }
        _ = await run(m)
    }

    /// نسخة الآن. يعيد رسالة للمستخدم.
    @MainActor static func run(_ m: AppModel, tag: String = "") async -> String {
        guard !running else { return "النسخ يعمل الآن…" }
        running = true; defer { running = false }
        let store = m.store, lists = m.lists, wlists = m.wlists, visible = m.performers.count
        let prefs = (store.kv("prefs")?.object ?? [:]).compactMapValues { $0.string }, kvs = store.backupKV()
        let c = Cfg(store.kv("autobk_cfg")), pw = Keychain.get(pwKey)
        let encrypt = c.encrypt && pw.count >= 8
        let folder = folderURL
        let result: (ok: Bool, msg: String, size: Int, copied: Bool?) = await Task.detached(priority: .utility) {
            do {
                let items = store.loadAll()
                // القراءة ناقصة؟ ما نعتمد نسخة ناقصة ولا نحذف القديمة عشانها
                guard !items.isEmpty, items.count >= visible else { return (false, "قراءة المكتبة ما اكتملت (\(items.count) من \(visible))", 0, nil) }
                let photos = c.photos
                var text = try Backup.export(items, lists: lists, wlists: wlists, prefs: prefs, kv: kvs) { photos || $0.hasPrefix("http") ? store.photoDataURI($0) : nil }   // بلا صور: الروابط تبقى، ملفات الصور بس اللي ما تنكتب
                if encrypt { text = try Backup.encrypt(text, password: pw) }
                // تحقق: النسخة تُقرأ من جديد بنفس عدد السجلات قبل أن نعتمدها
                let check = try Backup.parse(encrypt ? Backup.decrypt(text, password: pw) : text)
                let total = check.items.count + check.minorsSkipped + check.invalid
                guard total == items.count else { return (false, "التحقق فشل: قُرئ \(total) من \(items.count) سجل", 0, nil) }
                let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withDashSeparatorInDate])
                let name = prefix + stamp + tag + (encrypt ? ".vkte" : ".json")
                let data = Data(text.utf8)
                let url = dir.appendingPathComponent(name)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                // الاحتفاظ بآخر keep فقط
                for old in list().dropFirst(max(1, c.keep)) { try? FileManager.default.removeItem(at: old.url) }
                var copied: Bool?
                if let folder {
                    let acc = folder.startAccessingSecurityScopedResource(); defer { if acc { folder.stopAccessingSecurityScopedResource() } }
                    var err: NSError?
                    var ok = false
                    NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(name), options: .forReplacing, error: &err) { dst in
                        ok = (try? data.write(to: dst, options: .atomic)) != nil
                    }
                    if ok {
                        let fm = FileManager.default
                        let mine = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                            .filter { $0.lastPathComponent.hasPrefix(prefix) }
                            .sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
                        for old in mine.dropFirst(max(1, c.keep)) { try? fm.removeItem(at: old) }
                    }
                    copied = ok
                }
                return (true, "\(check.items.count) سجل", data.count, copied)
            } catch { return (false, error.localizedDescription, 0, nil) }
        }.value
        let now = Date().timeIntervalSince1970
        var last: [String: JSONValue] = ["t": .double(now), "ok": .bool(result.ok), "m": .string(result.msg), "sz": .int(Int64(result.size))]
        if let cp = result.copied { last["cp"] = .bool(cp) }
        if result.ok { try? store.setKV("last_backup", .double(now)) }
        else { last["t"] = .double(store.kv("autobk_last")?["t"]?.number ?? 0); last["fail"] = .double(now) }
        try? store.setKV("autobk_last", .object(last))
        DiagLog.shared.info(result.ok ? "نسخة تلقائية: \(result.msg)" : "فشل النسخ التلقائي: \(result.msg)")
        if !result.ok { return "تعذّر النسخ: \(result.msg)" }
        if result.copied == false { return "✓ نُسخت داخل التطبيق، لكن تعذّرت الكتابة في المجلد المختار — اختره من جديد." }
        return "✓ نسخة كاملة (\(result.msg)، \(ByteCountFormatter.string(fromByteCount: Int64(result.size), countStyle: .file)))" + (result.copied == true ? " وفي مجلدك" : "")
    }
}

/// إعدادات النسخ التلقائي + قائمة النسخ (مشاركة / استرجاع).
struct AutoBackupView: View {
    @Environment(AppModel.self) private var model
    @State private var cfg = AutoBackup.Cfg(nil)
    @State private var pw = ""
    @State private var picking = false
    @State private var msg: String?
    @State private var busy = false
    @State private var files: [AutoBackup.FileInfo] = []
    @State private var folder: String?
    @State private var restore: URL?

    var body: some View {
        FormList {
            Section {
                Toggle("نسخ احتياطي تلقائي", isOn: $cfg.on)
                Picker("كل", selection: $cfg.days) { Text("يوم").tag(1); Text("3 أيام").tag(3); Text("أسبوع").tag(7); Text("أسبوعين").tag(14) }
                Stepper("احتفظ بآخر \(cfg.keep) نسخ", value: $cfg.keep, in: 2...10)
                Toggle("مع الصور (نسخة كاملة، حجم أكبر)", isOn: $cfg.photos)
            } footer: {
                Text("تُكتب النسخة بنفس صيغة «التصدير» ويُتحقق منها بقراءتها من جديد. تعمل عند فتح التطبيق أو في الخلفية حين يسمح iOS.").font(Theme.font(TextSize.note))
            }
            Section {
                if let folder {
                    Label(folder, systemImage: "folder.fill").foregroundStyle(Theme.ok)
                    Button("تغيير المجلد") { picking = true }
                    Button("إيقاف النسخ للمجلد", role: .destructive) { AutoBackup.clearFolder(); self.folder = nil }
                } else {
                    Button { picking = true } label: { Label("اختر مجلدًا (الملفات / iCloud Drive)", systemImage: "folder.badge.plus") }
                }
            } header: { Text("نسخة خارج التطبيق") } footer: {
                Text("النسخ داخل التطبيق تضيع لو حذفته. اختر مجلدًا في iCloud Drive أو «على الـ iPhone» لتبقى نسخة آمنة.").font(Theme.font(TextSize.note))
            }
            Section("التشفير") {
                Toggle("تشفير النسخ التلقائية", isOn: $cfg.encrypt)
                if cfg.encrypt {
                    SecureField("كلمة مرور (8 أحرف على الأقل)", text: $pw).textContentType(.newPassword)
                    Text(pw.count >= 8 ? "تُحفظ في سلسلة المفاتيح على جهازك. بدونها لا تُفتح النسخة — احفظها في مكان آمن." : "بدون كلمة مرور صالحة تُكتب النسخة بلا تشفير.")
                        .font(Theme.font(TextSize.note)).foregroundStyle(pw.count >= 8 ? Theme.muted : Theme.gold)
                }
            }
            Section {
                Button { Task { busy = true; save(); msg = await AutoBackup.run(model); busy = false; reload() } } label: {
                    HStack { Label("انسخ الآن", systemImage: "arrow.clockwise.icloud"); if busy { Spacer(); ProgressView() } }
                }.disabled(busy)
                if let msg { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(msg.hasPrefix("✓") ? Theme.ok : Theme.rose) }
                lastLine
            }
            Section("النسخ على جهازك (\(files.count))") {
                if files.isEmpty { Text("لا نسخ بعد").foregroundStyle(Theme.muted) }
                ForEach(files) { f in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.date.formatted(date: .abbreviated, time: .shortened)).font(Theme.font(TextSize.body, .semibold))
                            Text(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file) + (f.url.pathExtension == "vkte" ? "، مشفّرة" : "")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        ShareLink(item: f.url) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.borderless)
                        Button { restore = f.url } label: { Image(systemName: "arrow.uturn.backward.circle") }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .pageTitle("النسخ التلقائي")
        .onAppear { cfg = AutoBackup.Cfg(model.store.kv("autobk_cfg")); pw = Keychain.get(AutoBackup.pwKey); reload() }
        .onDisappear { save() }
        .onChange(of: cfg.on) { _, _ in save() }
        .sheet(isPresented: $picking) {
            FolderPicker { u in picking = false; if AutoBackup.setFolder(u) { folder = AutoBackup.folderName } else { msg = "تعذّر حفظ المجلد" } } onCancel: { picking = false }.ignoresSafeArea()
        }
        .navigationDestination(item: $restore) { u in ImportView(initial: u) }
    }

    @ViewBuilder var lastLine: some View {
        if let l = model.store.kv("autobk_last")?.object {
            let t = l["t"]?.number ?? 0
            if t > 0 { Text("آخر نسخة ناجحة: \(Date(timeIntervalSince1970: t).formatted(date: .abbreviated, time: .shortened))\(l["cp"]?.bool == true ? "، في مجلدك أيضًا" : "")").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            if let f = l["fail"]?.number, f > t { Text("آخر محاولة فشلت: \(l["m"]?.string ?? "")").font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose) }
        }
    }
    func save() {
        try? model.store.setKV("autobk_cfg", cfg.json)
        if cfg.encrypt && pw.count >= 8 { Keychain.set(AutoBackup.pwKey, pw) }
    }
    func reload() { files = AutoBackup.list(); folder = AutoBackup.folderName }
}

/// منتقي مجلد من «الملفات» (يعمل مع iCloud Drive بلا صلاحيات إضافية).
struct FolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void
    func makeCoordinator() -> DocumentPicker.Coord { DocumentPicker.Coord(onPick: onPick, onCancel: onCancel) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
}
