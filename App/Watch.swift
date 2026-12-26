import SwiftUI
import AVKit
import CryptoKit
import UniformTypeIdentifiers
import FavCore

// قسم «المشاهدة»: نفس إضافات Stremio التي تستخدمها في Nuvio (ملفك VKTE)، داخل التطبيق.
// الروابط فيها مفاتيحك (Real-Debrid…) فتُحفظ في سلسلة المفاتيح على جهازك فقط — لا تدخل النسخ الاحتياطية ولا تُرسل لأي مكان غير الإضافة نفسها.

// MARK: التخزين

func addonHash(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

struct AddonEntry: Codable, Hashable, Identifiable {
    var url: String
    var on: Bool = true
    var id: String { addonHash(url) }
    var base: String { addonBase(url) }
    var host: String { URL(string: url)?.host ?? url }
}

@MainActor @Observable final class AddonStore {
    static let shared = AddonStore()
    private static let key = "addons_v1"
    var entries: [AddonEntry] = []
    var manifests: [String: AddonManifest] = [:]
    var errors: [String: String] = [:]
    var loading = false

    init() { load() }
    func load() {
        let raw = Keychain.get(Self.key)
        entries = (try? JSONDecoder().decode([AddonEntry].self, from: Data(raw.utf8))) ?? []
    }
    func save() { if let d = try? JSONEncoder().encode(entries), let s = String(data: d, encoding: .utf8) { Keychain.set(Self.key, s) } }
    var enabled: [AddonEntry] { entries.filter(\.on) }

    @discardableResult func add(_ list: [(url: String, on: Bool)]) -> Int {
        var n = 0
        for (u, on) in list {
            let url = u.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "stremio://", with: "https://")
            guard url.hasPrefix("http"), !entries.contains(where: { $0.url == url }) else { continue }
            entries.append(AddonEntry(url: url, on: on)); n += 1
        }
        save(); return n
    }
    func remove(_ e: AddonEntry) { entries.removeAll { $0.url == e.url }; manifests[e.id] = nil; save() }
    func toggle(_ e: AddonEntry) { if let i = entries.firstIndex(of: e) { entries[i].on.toggle(); save() } }
    func move(_ from: IndexSet, _ to: Int) { entries.move(fromOffsets: from, toOffset: to); save() }

    /// يجلب ملفات manifest الناقصة (أو كلها عند [force]).
    func refresh(force: Bool = false) async {
        loading = true; defer { loading = false }
        await withTaskGroup(of: (String, AddonManifest?, String?).self) { g in
            for e in entries where force || manifests[e.id] == nil {
                g.addTask {
                    do { let o = try await AddonClient.json(e.url); return (e.id, AddonManifest(o.object ?? [:]), nil) }
                    catch { return (e.id, nil, error.localizedDescription) }
                }
            }
            for await (id, m, err) in g { if let m { manifests[id] = m; errors[id] = nil } else { errors[id] = err ?? "manifest غير صالح" } }
        }
    }
    func name(_ e: AddonEntry) -> String { manifests[e.id]?.name ?? e.host }
}

enum AddonClient {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20; c.timeoutIntervalForResource = 40
        c.httpAdditionalHeaders = ["Accept": "application/json", "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Favorites"]
        DemoWallProtocol.guard(c)
        return URLSession(configuration: c)
    }()
    static func json(_ url: String) async throws -> JSONValue {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        let (d, r) = try await session.data(from: u)
        if let h = r as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(h.statusCode)"]) }
        return try JSONValue.parse(String(decoding: d, as: UTF8.self))
    }
    static func metas(_ url: String) async -> [AddonMeta] {
        ((try? await json(url))?["metas"]?.array ?? []).compactMap(AddonMeta.init)
    }
    struct Timed: Sendable { let addon: String; let ok: Bool; let ms: Double; let metas: [AddonMeta] }
    /// نفس [metas] مع قياس الوقت والنجاح (لصحة الإضافات).
    /// [type]: نوع الكتالوج — يصير نوع العنصر إذا الإضافة ما كتبته (وإلا يُطلب الرابط بنوع غلط وما يجي شي).
    static func timedMetas(_ addon: String, _ url: String, type: String = "movie") async -> Timed {
        let t0 = Date()
        do {
            let v = try await json(url)
            return Timed(addon: addon, ok: true, ms: Date().timeIntervalSince(t0) * 1000, metas: (v["metas"]?.array ?? []).compactMap { AddonMeta($0, defaultType: type) })
        } catch { return Timed(addon: addon, ok: false, ms: 0, metas: []) }
    }
}

// MARK: إدارة الإضافات

struct AddonsManagerView: View {
    /// من «المزيد»: الرجوع يكفي عن «تم».
    var pushed = false
    @Environment(\.dismiss) private var dismiss
    @State private var store = AddonStore.shared
    @State private var paste = ""
    @State private var importing = false
    @State private var msg = ""
    @AppStorage("watch_maxres") private var maxRes = 0
    @AppStorage("watch_maxgb") private var maxGB = 0
    @AppStorage("watch_cached") private var cachedFirst = true
    @AppStorage("watch_autonext") private var autoNext = true
    /// إضافاتك وتحديثها.
    @ViewBuilder private var mine: some View {
        Section("إضافاتك (\(store.entries.count))") {
            ForEach(store.entries) { e in
                HStack(spacing: 10) {
                    let hs = AddonHealth.shared.state(e.id)
                    Circle().fill(hs == 2 ? Theme.rose : hs == 1 ? Theme.copper : Theme.ok).frame(width: 8, height: 8)
                    if let l = store.manifests[e.id]?.logo, !l.isEmpty { PhotoView(ref: httpsRef(l), trusted: true).frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)) }
                    else { Image(systemName: "puzzlepiece.extension").frame(width: 30, height: 30) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.name(e)).font(Theme.font(TextSize.body, .semibold)).lineLimit(1)
                        Text(store.errors[e.id] ?? healthLine(e)).font(Theme.font(TextSize.note)).foregroundStyle(store.errors[e.id] == nil ? Theme.muted : Theme.rose).lineLimit(1)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { e.on }, set: { _ in store.toggle(e) })).labelsHidden()
                }
                .swipeActions { Button("حذف", role: .destructive) { store.remove(e) } }
            }.onMove { store.move($0, $1) }
        }
        Section { Button { Task { await store.refresh(force: true) } } label: { HStack { Label("حدّث الإضافات", systemImage: "arrow.clockwise"); if store.loading { Spacer(); ProgressView() } } } }
    }
    func healthLine(_ e: AddonEntry) -> String {
        var parts = ["\(e.host)، \(store.manifests[e.id]?.catalogs.count ?? 0) كتالوج"]
        if let h = AddonHealth.shared.h[e.id] {
            if h.ms > 0 { parts.append(String(format: "%.1f ث", h.ms / 1000)) }
            if h.playOK + h.playFail > 0 { parts.append("تشغيل \(h.playOK)/\(h.playOK + h.playFail)") }
            if h.streak >= 5 { parts.append("ما ترد") }
        }
        return parts.joined(separator: "، ")
    }
    var body: some View {
        FormList {
            if !store.entries.isEmpty { mine }
            Section {
                Button { importing = true } label: { Label("استورد ملف الإضافات (VKTE-addons.json)", systemImage: "square.and.arrow.down") }
                HStack {
                    TextField("الصق رابط manifest.json", text: $paste).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("إضافة") { let n = store.add(parseAddonImport(paste).isEmpty ? [(paste, true)] : parseAddonImport(paste)); msg = n > 0 ? "أُضيفت \(n)" : "الرابط موجود أو غير صالح"; paste = ""; Task { await store.refresh() } }.disabled(paste.isEmpty)
                }
                if !msg.isEmpty { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.ok) }
            } footer: { Text("الروابط تحوي مفاتيحك (Real-Debrid وغيره) وتُحفظ في سلسلة المفاتيح على جهازك فقط.").font(Theme.font(TextSize.note)) }
            Section {
                Picker("أعلى جودة", selection: $maxRes) { Text("تلقائي").tag(0); Text("4K").tag(2160); Text("1080p").tag(1080); Text("720p").tag(720) }
                Picker("أقصى حجم", selection: $maxGB) { Text("بلا حد").tag(0); Text("2 GB").tag(2); Text("5 GB").tag(5); Text("10 GB").tag(10); Text("20 GB").tag(20) }
                Toggle("الجاهز على الديبريد أولًا", isOn: $cachedFirst)
                Toggle("شغّل التالي تلقائيًا", isOn: $autoNext)
            } header: { Text("التشغيل") } footer: { Text("الروابط تترتب حسب هذي الاختيارات، ولو رابط ما اشتغل يجرب اللي بعده لحاله. النقطة الخضراء/البرتقالية/الحمراء جنب الإضافة = صحتها.").font(Theme.font(TextSize.note)) }
            RealDebridSettings()
        }
        .pageTitle("الإضافات")
        .toolbar { if !pushed { ToolbarItem(placement: .cancellationAction) { Button("تم") { dismiss() } } }; ToolbarItem(placement: .primaryAction) { EditButton() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .data]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url) else { msg = "تعذّرت قراءة الملف"; return }
            let n = store.add(parseAddonImport(String(decoding: d, as: UTF8.self)))
            msg = "استوردت \(n) إضافة"
            Task { await store.refresh() }
        }
    }
}
