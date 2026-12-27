import SwiftUI
import UniformTypeIdentifiers
import FavCore

/// «المزيد»: البحث، المثبّتة، آخر ما فتحت، وثمان صفوف كل صف صفحة (`SectionHub`). أقسام المكتبة والأعمال واكتشف في زر «أقسام» داخلها.
struct MoreView: View {
    @Environment(AppModel.self) private var model
    @State private var q = ""
    @AppStorage(SectionMemory.pinsKey) private var pinsRaw = ""
    @AppStorage(SectionMemory.recentKey) private var recentRaw = ""
    @AppStorage(TabsConfig.key) private var tabsRaw = ""
    var body: some View {
        let all = AppSection.catalog(model)
        let nq = norm(q)
        ThemedList {
            if !nq.isEmpty {
                let hits = all.filter { $0.matches(nq) }
                PageSection(hits.isEmpty ? "ما فيه قسم بهالاسم" : "الأقسام (\(hits.count))") { ForEach(hits) { $0.link.accessibilityIdentifier("more.hit.\($0.id)") } }
                Section { NavigationLink(value: Route.find) { SectionRowFace(title: "ابحث عن «\(q)» في مكتبتك", icon: "magnifyingglass", note: "الممثلات والأعمال والمقاطع") } }
            } else {
                let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let pinIds = pinsRaw.split(separator: "|").map(String.init)
                let pins = pinIds.compactMap { byId[$0] }
                let recent = recentRaw.split(separator: "|").map(String.init).filter { !pinIds.contains($0) }.compactMap { byId[$0] }.prefix(4)
                backupReminder
                if !pins.isEmpty { PageSection("المثبّتة") { ForEach(pins) { $0.link.accessibilityIdentifier("more.\($0.id)") } } }
                if !recent.isEmpty { PageSection("آخر ما فتحت") { recentChips(Array(recent)) } }
                Section {
                    ForEach(SectionHub.allCases) { h in
                        NavigationLink(value: Route.hub(h)) { SectionRowFace(title: h.title, icon: Self.icon(h), note: Self.note(h)) }.accessibilityIdentifier("more.hub.\(h.rawValue)")
                    }
                } footer: { if awayHomes.isEmpty { footer(pins.isEmpty) } }
                // تبويب شاله من شريطه: أقسامه ما لها مدخل ثاني
                if !awayHomes.isEmpty {
                    Section {
                        ForEach(awayHomes) { h in
                            NavigationLink(value: Route.shelves(h)) { SectionRowFace(title: "أقسام \(h.title)", icon: Self.icon(h)) }.accessibilityIdentifier("more.sections.\(h.rawValue)")
                        }
                    } footer: { footer(pins.isEmpty) }
                }
            }
        }
        .themedScreen()
        .navigationTitle("المزيد")
        .searchable(text: $q, prompt: "ابحث عن قسم أو إعداد")
    }

    private var awayHomes: [SectionHome] {
        let ids = TabsConfig.ids(tabsRaw)
        return [SectionHome.library, .works, .discover].filter { !ids.contains($0.rawValue) }
    }
    private func footer(_ hint: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if hint { Text("اسحب أي قسم لليمين، أو اضغط عليه مطوّل، عشان تثبّته فوق.") }
            Text("الإصدار \(version)")
        }.font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).padding(.top, Space.l)
    }

    static func icon(_ h: SectionHome) -> String {
        switch h {
        case .library: return "person.2"
        case .works: return "film.stack"
        case .discover: return "binoculars"
        case .more: return "ellipsis.circle"
        }
    }
    static func icon(_ h: SectionHub) -> String {
        switch h {
        case .watch: return "play.tv"
        case .stats: return "chart.bar"
        case .rate: return "star"
        case .lists: return "folder"
        case .tv: return "appletvremote.gen4"
        case .look: return "paintpalette"
        case .data: return "lock"
        case .care: return "wrench.and.screwdriver"
        }
    }
    static func note(_ h: SectionHub) -> String {
        switch h {
        case .watch: return "لحظاتك، التحميلات، الإضافات والمواقع"
        case .stats: return "يومياتك، سنتك قصة، الأرقام القياسية"
        case .rate: return "الجلسات، ترتيبك، خمّن مين"
        case .lists: return "قوائمك، ألبومك، الأغلفة"
        case .tv: return "الريموت والربط"
        case .look: return "الألوان، الرئيسية، الشريط، تذكيراتك"
        case .data: return "القفل، المفاتيح، النسخة الاحتياطية"
        case .care: return "اكتمال البيانات، المكرر، الأعطال"
        }
    }

    /// آخر ما فتحت: رقائق في سطر واحد (اختصار، وليست صفوفًا مكررة).
    func recentChips(_ items: [AppSection]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(items) { s in NavigationLink(value: s.route) { LinkChip(text: s.title, icon: s.icon) }.buttonStyle(PressScale()) }
            }
        }
        .scrollClipDisabled()
    }

    var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "\(v) (\(b))"
    }
    @ViewBuilder var backupReminder: some View {
        let last = model.store.kv("last_backup")?.number ?? 0
        let days = last == 0 ? -1 : Int((Date().timeIntervalSince1970 - last) / 86400)
        let cfg = AutoBackup.Cfg(model.store.kv("autobk_cfg"))
        if days < 0 || days >= max(14, cfg.days * 2) {
            reminder(days < 0 ? "ما عندك نسخة احتياطية، وبياناتك على هذا الجهاز بس." : "آخر نسخة احتياطية قبل \(days) يومًا.", "exclamationmark.triangle", Theme.gold)
        } else if cfg.on && AutoBackup.folderName == nil {
            reminder("النسخ التلقائي يعمل داخل التطبيق — اختر مجلدًا في iCloud Drive حتى لا تضيع لو حذفت التطبيق.", "icloud", Theme.muted)
        }
    }
    func reminder(_ text: String, _ icon: String, _ color: Color) -> some View {
        Section {
            NavigationLink(value: Route.section("autobackup")) {
                Label { Text(text).foregroundStyle(Theme.text) } icon: { Image(systemName: icon).foregroundStyle(color) }
                    .font(Theme.font(14)).padding(Space.l).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

/// مفاتيح API في سلسلة مفاتيح الجهاز (Keychain) — لا تُصدَّر ولا تُرسل إلا للمصدر نفسه.
struct KeysView: View {
    @State private var tpdb = Keychain.get(APIKeyName.tpdb.rawValue)
    @State private var stash = Keychain.get(APIKeyName.stash.rawValue)
    @State private var msg: [String: String] = [:]
    var body: some View {
        FormList {
            Section("ThePornDB") {
                SecureField("API Token", text: $tpdb).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("حفظ واختبار") { Keychain.set(APIKeyName.tpdb.rawValue, tpdb.trimmingCharacters(in: .whitespacesAndNewlines)); Task { await test("t") } }
                if let m = msg["t"] { Text(m).font(Theme.font(TextSize.note)).foregroundStyle(m.hasPrefix("✓") ? Theme.ok : Theme.rose) }
                Text("من theporndb.net ← حسابك ← API Tokens.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            Section("StashDB") {
                SecureField("API Key", text: $stash).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("حفظ واختبار") { Keychain.set(APIKeyName.stash.rawValue, stash.trimmingCharacters(in: .whitespacesAndNewlines)); Task { await test("s") } }
                if let m = msg["s"] { Text(m).font(Theme.font(TextSize.note)).foregroundStyle(m.hasPrefix("✓") ? Theme.ok : Theme.rose) }
                Text("من stashdb.org ← حسابك ← API Key.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            CaptionCloudSection()
            Section {
                Text("مفتاحين ThePornDB وStashDB يُستخدمون في «اكتشف»، ويُحفظون في سلسلة مفاتيح الجهاز فقط. لو عندك تلفزيون مربوط ينرسلون له مشفّرين مع المزامنة، وما ينحفظون في النسخ الاحتياطية.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
        }.pageTitle("المفاتيح")
    }
    @MainActor func test(_ w: String) async {
        msg[w] = "اختبار…"
        do {
            if w == "t" { try await TPDB.test(key: Keychain.get(APIKeyName.tpdb.rawValue)) } else { try await StashDB.test(key: Keychain.get(APIKeyName.stash.rawValue)) }
            msg[w] = "✓ يعمل"
        } catch { msg[w] = error.localizedDescription }
    }
}

struct PrivacySettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var newPin = ""
    @State private var setting = false
    var body: some View {
        @Bindable var pv = model.privacy
        FormList {
            Section("الرمز السري") {
                if pv.hasPin {
                    Text("الرمز مفعّل (\(pv.pinLength) أرقام)").foregroundStyle(Theme.ok)
                    Button("تغيير الرمز") { setting = true }
                    Button("إلغاء الرمز", role: .destructive) { Keychain.set("pin2", ""); pv.hasPin = false; pv.persist() }
                    Toggle("فتح بـ Face ID", isOn: $pv.bio).onChange(of: pv.bio) { _, _ in pv.persist() }
                    Picker("قفل تلقائي بعد", selection: $pv.autoLockMin) { Text("فورًا").tag(0); Text("دقيقة").tag(1); Text("5 دقائق").tag(5); Text("15 دقيقة").tag(15) }
                        .onChange(of: pv.autoLockMin) { _, _ in pv.persist() }
                } else { Button("تعيين رمز سري") { setting = true } }
            }
            Section("الإخفاء") {
                Toggle("غطاء عند مبدّل التطبيقات", isOn: $pv.cover).onChange(of: pv.cover) { _, _ in pv.persist() }
                Toggle("تمويه الصور", isOn: $pv.blur).onChange(of: pv.blur) { _, _ in pv.persist() }
                Toggle("الويدجت بلا صور ولا أسماء", isOn: $pv.widgetPrivate).onChange(of: pv.widgetPrivate) { _, _ in pv.persist(); WidgetBridge.publish(model) }
            }
        }
        .pageTitle("القفل والإخفاء")
        .alert("رمز جديد (4–8 أرقام)", isPresented: $setting) {
            SecureField("الرمز", text: $newPin).keyboardType(.numberPad)
            Button("حفظ") { let d = newPin.filter { $0.isNumber }; if (4...8).contains(d.count) { pv.setPin(d) }; newPin = "" }
            Button("إلغاء", role: .cancel) { newPin = "" }
        }
    }
}

/// الاستيراد: اختيار الملف ⇒ كلمة المرور (إن كان مشفّرًا) ⇒ معاينة بالأرقام قبل أي كتابة ⇒ نقطة استرجاع ⇒ استيراد ⇒ تقرير تحقق.
struct ImportView: View {
    @Environment(AppModel.self) private var model
    /// نسخة جاهزة للاسترجاع (من «النسخ التلقائي»).
    var initial: URL? = nil
    @State private var started = false
    @State private var picking = false
    @State private var encryptedText: String?
    @State private var password = ""
    @State private var busy: String?
    @State private var plan: Backup.Plan?
    @State private var report: MigrationReport?
    @State private var error: String?

    var body: some View {
        FormList {
            if let report { reportSection(report) }
            else if let plan { previewSection(plan) }
            else if encryptedText != nil { passwordSection }
            else {
                Section {
                    Text("يقرأ ملفات «المفضلة» و«المفضلة 2» كما هي: JSON العادي والمشفّر (.vkte). لا يُحذف شيء، ويُحدَّث السجل فقط إن كان في الملف أحدث، وتُرفض أي ممثلة تاريخها يقول أقل من 18.")
                        .font(Theme.font(13)).foregroundStyle(Theme.muted)
                    Button { picking = true } label: { Label("اختر ملف النسخة الاحتياطية", systemImage: "doc.badge.plus") }
                }
            }
            if let busy { Section { HStack { ProgressView(); Text(busy).foregroundStyle(Theme.muted) } } }
            if let error { Section { Text(error).foregroundStyle(Theme.rose) } }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .pageTitle(initial == nil ? "استيراد" : "استرجاع نسخة")
        .onAppear { if let initial, !started { started = true; load(initial) } }
        .sheet(isPresented: $picking) {
            DocumentPicker { url in picking = false; load(url) } onCancel: { picking = false }.ignoresSafeArea()
        }
    }

    var passwordSection: some View {
        Section("الملف مشفّر") {
            SecureField("كلمة المرور", text: $password).textContentType(.password)
            Button("فك التشفير") {
                guard let t = encryptedText else { return }
                let pw = password
                run("فك التشفير…") { try parse(Backup.decrypt(t, password: pw)) }
            }.disabled(password.count < 8)
        }
    }

    func previewSection(_ p: Backup.Plan) -> some View {
        Section("معاينة قبل الاستيراد") {
            line("ممثلات جديدة", p.added)
            line("تُحدَّث (الملف أحدث)", p.updated)
            line("تُكمل صورها فقط", p.photosFixed)
            line("تبقى كما هي (عندك أحدث)", p.kept)
            line("رُفضت (أقل من 18 أو تاريخ غير صالح)", p.file.minorsSkipped)
            line("سجلات غير صالحة", p.file.invalid)
            line("قوائم جديدة", p.newLists + p.newWlists)
            let lib = model.performers.count, inFile = p.file.items.count
            if lib > 20 && inFile * 2 < lib {
                Label("الملف فيه \(inFile) ممثلة ومكتبتك \(lib) — يبدو ملفًا قديمًا أو ناقصًا. الاستيراد لا يحذف شيئًا، لكن تأكد أنه الملف الصحيح.", systemImage: "exclamationmark.triangle")
                    .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            if p.file.invalid > 0 && p.file.invalid * 10 > max(1, inFile) {
                Label("نسبة كبيرة من السجلات غير صالحة (\(p.file.invalid)) — قد يكون الملف تالفًا.", systemImage: "exclamationmark.octagon").font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose)
            }
            Text("لا يُحذف أي سجل موجود. تُحفظ نقطة استرجاع قبل الاستيراد للتراجع.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            Button("استيراد الآن") { apply(p) }.font(Theme.font(16, .semibold))
            Button("إلغاء", role: .cancel) { plan = nil }
        }
    }

    func reportSection(_ r: MigrationReport) -> some View {
        Section(r.ok ? "✓ اكتمل الاستيراد وتحققنا منه" : "اكتمل الاستيراد مع ملاحظات") {
            ForEach(r.summary.indices, id: \.self) { i in HStack { Text(r.summary[i].0); Spacer(); Text(r.summary[i].1).foregroundStyle(Theme.muted) } }
            Text("تحققنا من \(r.checked) سجل: الاسم، التقييم، المعايير، القوائم، الأعمال والمشاهدة، الصور، الملاحظات — ولم يختفِ أي سجل كان موجودًا.")
                .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            ForEach(r.problems, id: \.self) { Text($0).foregroundStyle(Theme.rose) }
            NavigationLink("التراجع عن هذا الاستيراد") { RollbackView() }
        }
    }

    func line(_ k: String, _ v: Int) -> some View { HStack { Text(k); Spacer(); Text("\(v)").foregroundStyle(Theme.muted) } }

    /// القراءة خارج خيط الواجهة (ملفات النسخ مع الصور قد تكون مئات الميغابايت).
    func load(_ url: URL) {
        error = nil; busy = "قراءة الملف \(url.lastPathComponent)…"
        Task.detached {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 1_500_000_000 { await MainActor.run { self.error = "الملف كبير جدًا (\(size / 1_000_000) ميغا) — ليس نسخة من «المفضلة» على الأغلب."; busy = nil }; return }
            if size > 0 && size < 20 { await MainActor.run { self.error = "الملف فارغ تقريبًا — ليس نسخة احتياطية."; busy = nil }; return }
            let data: Data
            do { data = try Data(contentsOf: url, options: .mappedIfSafe) }
            catch { await MainActor.run { self.error = "تعذّرت قراءة الملف: \(error.localizedDescription)"; busy = nil }; return }
            guard let text = String(data: data, encoding: .utf8) else {
                await MainActor.run { self.error = "الملف ليس نسخة احتياطية من «المفضلة» (ليس نصًا UTF-8)"; busy = nil }; return
            }
            if Backup.isEncrypted(text) { await MainActor.run { encryptedText = text; busy = nil }; return }
            do { let p = try parse(text); await MainActor.run { plan = p; busy = nil } }
            catch { await MainActor.run { self.error = "تعذّرت قراءة النسخة: \(error.localizedDescription)"; busy = nil } }
        }
    }

    /// القراءة والتخطيط خارج خيط الواجهة.
    func parse(_ text: String) throws -> Backup.Plan {
        let f = try Backup.parse(text)
        let current = Dictionary(model.store.loadAll().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Backup.plan(f, current: current, lists: model.lists, wlists: model.wlists)
    }

    func run(_ label: String, _ work: @escaping () throws -> Backup.Plan) {
        busy = label; error = nil
        Task.detached {
            do { let p = try work(); await MainActor.run { plan = p; encryptedText = nil; busy = nil } }
            catch { await MainActor.run { self.error = error.localizedDescription; busy = nil } }
        }
    }

    func apply(_ p: Backup.Plan) {
        busy = "استيراد…"
        let store = model.store
        Task.detached {
            do {
                let r = try store.apply(p)
                await MainActor.run { report = r; plan = nil; busy = nil; model.reload() }
            } catch {
                await MainActor.run { self.error = "تعذّر الاستيراد: \(error.localizedDescription) — تقدر ترجع من «التراجع عن الاستيراد»."; busy = nil; model.reload() }
            }
        }
    }
}

struct RollbackView: View {
    @Environment(AppModel.self) private var model
    @State private var done = false
    @State private var confirm = false
    var body: some View {
        FormList {
            Text("يعيد مكتبتك كما كانت قبل آخر استيراد تمامًا. ما أضفته أو عدّلته بعد الاستيراد سيضيع.").foregroundStyle(Theme.muted)
            if done { Text("✓ أُعيدت المكتبة لما قبل الاستيراد").foregroundStyle(Theme.ok) }
            else { Button("التراجع عن آخر استيراد", role: .destructive) { confirm = true } }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .pageTitle("التراجع")
        .confirmationDialog("متأكد؟", isPresented: $confirm) {
            Button("نعم، تراجع", role: .destructive) { try? model.store.rollback(); model.reload(); done = true }
        }
    }
}

/// التصدير: بنفس الصيغة (يُقرأ في كل نسخ التطبيق)، عادي أو مشفّر بكلمة مرور. مفاتيح API والرمز السري لا تُصدَّر أبدًا.
struct ExportView: View {
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var file: URL?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        FormList {
            Section("نسخة عادية (JSON)") { Button("إنشاء النسخة") { make(encrypted: false) } }
            Section("نسخة مشفّرة (.vkte)") {
                SecureField("كلمة مرور (8 أحرف على الأقل)", text: $password)
                Button("إنشاء نسخة مشفّرة") { make(encrypted: true) }.disabled(password.count < 8)
                Text("احفظها في «الملفات» أو iCloud Drive. لا يمكن فتحها بدون كلمة المرور.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            if busy { ProgressView() }
            if let file { Section { ShareLink(item: file) { Label("حفظ / مشاركة \(file.lastPathComponent)", systemImage: "square.and.arrow.up") } } }
            if let error { Text(error).foregroundStyle(Theme.rose) }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .pageTitle("تصدير")
    }

    func make(encrypted: Bool) {
        busy = true; error = nil; file = nil
        let store = model.store, items = model.store.loadAll(), lists = model.lists, wlists = model.wlists, pw = password
        let prefs = (store.kv("prefs")?.object ?? [:]).compactMapValues { $0.string }, kvs = store.backupKV()
        Task.detached {
            do {
                var text = try Backup.export(items, lists: lists, wlists: wlists, prefs: prefs, kv: kvs) { store.photoDataURI($0) }
                if encrypted { text = try Backup.encrypt(text, password: pw) }
                let day = todayStr()
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(encrypted ? "favorites-backup-\(day).vkte" : "favorites-backup-\(day).json")
                try Data(text.utf8).write(to: url, options: .atomic)
                await MainActor.run { file = url; busy = false; try? store.setKV("last_backup", .double(Date().timeIntervalSince1970)) }
            } catch { await MainActor.run { self.error = error.localizedDescription; busy = false } }
        }
    }
}

/// منتقي الملفات من Apple: ينسخ الملف داخل التطبيق (asCopy) فيعمل مع «الملفات» وiCloud Drive وأي امتداد (.json / .vkte).
struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void
    func makeCoordinator() -> Coord { Coord(onPick: onPick, onCancel: onCancel) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        vc.allowsMultipleSelection = false
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coord: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void; let onCancel: () -> Void
        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) { self.onPick = onPick; self.onCancel = onCancel }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { if let u = urls.first { onPick(u) } else { onCancel() } }
        func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { onCancel() }
    }
}

struct LibraryCareView: View {
    @Environment(AppModel.self) private var model
    @State private var records: [Performer] = []
    @State private var report = "يفحص الصور المحلية…"
    @State private var purge = false
    @State private var error = ""

    var body: some View {
        FormList {
            Section("صور المكتبة") {
                Text(report)
                NavigationLink(value: Route.section("covers")) { Label("أغلفة وصور ضعيفة", systemImage: "photo.badge.checkmark") }
            }
            Section("المحذوفات على هالجهاز") {
                Text("الاسترجاع يرجّع السجل بدون ما يستبدل سجل موجود. المحذوفات ما تدخل في النسخ الجديدة.")
                    .font(Theme.font(13)).foregroundStyle(Theme.muted)
                if records.isEmpty { Text("ما فيه سجلات متاحة للاسترجاع") }
                ForEach(records) { p in
                    HStack {
                        Text(p.name)
                        Spacer()
                        Button("استرجاع") {
                            guard !model.store.loadAll().contains(where: { $0.id == p.id }) else {
                                error = "السجل موجود في المكتبة"; return
                            }
                            if model.save(p, by: .restore) { update(model.bin.filter { $0.id != p.id }) }
                        }
                    }
                }
                if !model.bin.isEmpty {
                    Button("تفريغ السلة", role: .destructive) { purge = true }
                }
                if !error.isEmpty { Text(error) }
            }
        }
        .pageTitle("صيانة المكتبة")
        .scrollContentBackground(.hidden).background(Theme.bg)
        .confirmationDialog("تحذف كل السجلات من السلة نهائيًا؟", isPresented: $purge, titleVisibility: .visible) {
            Button("تفريغ السلة", role: .destructive) { update([]) }
        }
        .task(id: model.revision) {
            records = model.bin.filter { !$0.isMinor }
            let people = model.performers
            let dir = model.store.photosDir
            let result = await Task.detached(priority: .utility) {
                var names = Set<String>()
                var missing = 0, bytes: Int64 = 0
                for p in people {
                    for ref in p.photos where ref.hasPrefix("file:") {
                        let name = String(ref.dropFirst(5))
                        guard !name.isEmpty, !name.contains("/"), !name.contains(".."), names.insert(name).inserted else { continue }
                        if let size = try? dir.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
                            bytes += Int64(size)
                        } else { missing += 1 }
                    }
                }
                return (names.count, missing, bytes)
            }.value
            if !Task.isCancelled {
                report = "عدد الصور: \(result.0)، الناقصة: \(result.1)، الحجم: \(ByteCountFormatter.string(fromByteCount: result.2, countStyle: .file))"
            }
        }
    }

    private func update(_ items: [Performer]) {
        do { try model.writeBin(items); records = items.filter { !$0.isMinor }; error = "" }
        catch { self.error = "ما قدرنا نحدّث السلة" }
    }
}
