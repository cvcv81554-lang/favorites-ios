import SwiftUI
import AVKit
import CryptoKit
import UniformTypeIdentifiers
import VLCKitSPM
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
}

// MARK: إدارة الإضافات

struct AddonsManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = AddonStore.shared
    @State private var paste = ""
    @State private var importing = false
    @State private var msg = ""
    var body: some View {
        List {
            Section {
                Button { importing = true } label: { Label("استورد ملف الإضافات (VKTE-addons.json)", systemImage: "square.and.arrow.down") }
                HStack {
                    TextField("الصق رابط manifest.json", text: $paste).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("إضافة") { let n = store.add(parseAddonImport(paste).isEmpty ? [(paste, true)] : parseAddonImport(paste)); msg = n > 0 ? "أُضيفت \(n)" : "الرابط موجود أو غير صالح"; paste = ""; Task { await store.refresh() } }.disabled(paste.isEmpty)
                }
                if !msg.isEmpty { Text(msg).font(Theme.font(12)).foregroundStyle(Theme.ok) }
            } footer: { Text("الروابط تحوي مفاتيحك (Real-Debrid وغيره) وتُحفظ في سلسلة المفاتيح على جهازك فقط.").font(Theme.font(11)) }
            Section("إضافاتك (\(store.entries.count))") {
                ForEach(store.entries) { e in
                    HStack(spacing: 10) {
                        if let l = store.manifests[e.id]?.logo, !l.isEmpty { PhotoView(ref: l).frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: 7)) }
                        else { Image(systemName: "puzzlepiece.extension").frame(width: 30, height: 30) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.name(e)).font(Theme.font(14, .semibold)).lineLimit(1)
                            Text(store.errors[e.id] ?? "\(e.host) · \(store.manifests[e.id]?.catalogs.count ?? 0) كتالوج").font(Theme.font(11)).foregroundStyle(store.errors[e.id] == nil ? Theme.muted : Theme.rose).lineLimit(1)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { e.on }, set: { _ in store.toggle(e) })).labelsHidden()
                    }
                    .swipeActions { Button("حذف", role: .destructive) { store.remove(e) } }
                }.onMove { store.move($0, $1) }
            }
            Section { Button { Task { await store.refresh(force: true) } } label: { HStack { Label("حدّث الإضافات", systemImage: "arrow.clockwise"); if store.loading { Spacer(); ProgressView() } } } }
        }
        .navigationTitle("الإضافات")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("تم") { dismiss() } }; ToolbarItem(placement: .primaryAction) { EditButton() } }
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

// MARK: مشغّل VLC (MKV وكل الصيغ)

@MainActor @Observable final class VLCController: NSObject {
    let player = VLCMediaPlayer()
    var time: Double = 0
    var length: Double = 0
    var playing = false
    var buffering = true
    var failed = false
    var ended = false
    var audio: [(Int32, String)] = []
    var subs: [(Int32, String)] = []
    private var timer: Timer?
    func start(_ item: PlayItem, in view: UIView, from: Double) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let u = URL(string: item.url) else { failed = true; return }
        let media = VLCMedia(url: u)
        media.addOption(":network-caching=3000")
        if let ua = item.headers["User-Agent"] ?? item.headers["user-agent"] { media.addOption(":http-user-agent=\(ua)") }
        if let rf = item.headers["Referer"] ?? item.headers["referer"] { media.addOption(":http-referrer=\(rf)") }
        player.drawable = view
        player.media = media
        player.play()
        if from > 10 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.player.time = VLCTime(int: Int32(from * 1000)) } }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }
    func tick() {
        time = Double(player.time.intValue) / 1000
        length = Double(player.media?.length.intValue ?? 0) / 1000
        playing = player.isPlaying
        buffering = player.state == .buffering || player.state == .opening
        if player.state == .error { failed = true }
        if player.state == .ended || (player.state == .stopped && length > 60 && time > length - 8) { ended = true }
        if audio.isEmpty, let names = player.audioTrackNames as? [String], let idx = player.audioTrackIndexes as? [NSNumber], names.count > 1 {
            audio = zip(idx.map(\.int32Value), names).map { ($0, $1) }
        }
        if subs.isEmpty, let names = player.videoSubTitlesNames as? [String], let idx = player.videoSubTitlesIndexes as? [NSNumber], names.count > 1 {
            subs = zip(idx.map(\.int32Value), names).map { ($0, $1) }
        }
    }
    func toggle() { player.isPlaying ? player.pause() : player.play() }
    func seek(_ s: Double) { player.time = VLCTime(int: Int32(max(0, s) * 1000)) }
    func stop() { timer?.invalidate(); timer = nil; player.stop(); player.drawable = nil }
}

struct VLCSurface: UIViewRepresentable {
    let c: VLCController; let item: PlayItem; let from: Double
    func makeUIView(context: Context) -> UIView {
        let v = UIView(); v.backgroundColor = .black
        Task { @MainActor in c.start(item, in: v, from: from) }
        return v
    }
    func updateUIView(_ v: UIView, context: Context) {}
}
