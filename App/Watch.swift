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

// MARK: الشاشة الرئيسية

struct WatchHomeView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    @State private var q = ""
    @State private var results: [(String, [AddonMeta])] = []
    @State private var searching = false
    @State private var manage = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if store.entries.isEmpty {
                    EmptyStateView(icon: "play.tv", title: "أضف إضافاتك", message: "استورد ملف إضافات Nuvio (VKTE-addons.json) أو الصق رابط إضافة Stremio — بعدها تتصفح وتشاهد هنا.")
                        .frame(height: 260)
                    Button { manage = true } label: { Label("إدارة الإضافات والاستيراد", systemImage: "puzzlepiece.extension") }.buttonStyle(.borderedProminent).tint(Theme.gold).frame(maxWidth: .infinity)
                } else if !q.isEmpty || !results.isEmpty {
                    if searching { ProgressView().frame(maxWidth: .infinity) }
                    if !searching && results.allSatisfy({ $0.1.isEmpty }) { Text("لا نتائج لـ«\(q)»").foregroundStyle(Theme.muted).padding(.horizontal, 16) }
                    ForEach(results.filter { !$0.1.isEmpty }, id: \.0) { r in MetaRow(title: r.0, metas: r.1) }
                } else {
                    let rows = catalogRows()
                    if store.loading && rows.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                    ForEach(rows, id: \.id) { r in CatalogRow(row: r) }
                }
            }.padding(.vertical, 12)
        }
        .background(Theme.bg)
        .navigationTitle("المشاهدة")
        .searchable(text: $q, prompt: "ابحث في إضافاتك (اسم ممثلة أو عمل)")
        .onSubmit(of: .search) { Task { await search(q) } }
        .onChange(of: q) { _, v in if v.isEmpty { results = [] } }
        .toolbar { Button { manage = true } label: { Image(systemName: "puzzlepiece.extension") } }
        .sheet(isPresented: $manage) { NavigationStack { AddonsManagerView().themedScreen() } }
        .task { await store.refresh() }
    }

    struct CatRow: Identifiable { let id: String; let entry: AddonEntry; let catalog: AddonCatalog; let title: String }
    /// صفوف التصفح: أول كتالوجات كل إضافة (غير المشروطة بالبحث)، بحد 18 صفًا.
    func catalogRows() -> [CatRow] {
        var out: [CatRow] = []
        for e in store.enabled {
            guard let m = store.manifests[e.id] else { continue }
            for c in m.catalogs.filter({ !$0.searchRequired }).prefix(2) {
                out.append(CatRow(id: e.id + c.key, entry: e, catalog: c, title: c.name == m.name ? c.name : "\(c.name) · \(m.name)"))
            }
        }
        return Array(out.prefix(18))
    }

    func search(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        searching = true; results = []
        await store.refresh()
        var jobs: [(String, String)] = []
        for e in store.enabled { guard let m = store.manifests[e.id] else { continue }
            for c in m.catalogs where c.searchable { jobs.append(("\(c.name) · \(m.name)", addonCatalogURL(e.base, c, search: t))) }
        }
        await withTaskGroup(of: (String, [AddonMeta]).self) { g in
            for j in jobs.prefix(30) { g.addTask { (j.0, await AddonClient.metas(j.1)) } }
            for await r in g { results.append(r); results.sort { $0.1.count > $1.1.count } }
        }
        searching = false
    }
}

struct CatalogRow: View {
    let row: WatchHomeView.CatRow
    @State private var metas: [AddonMeta]?
    var body: some View {
        Group {
            if let metas, !metas.isEmpty { MetaRow(title: row.title, metas: metas) }
            else if metas == nil { VStack(alignment: .leading) { Text(row.title).font(Theme.font(17, .bold)).padding(.horizontal, 16); ProgressView().padding(.horizontal, 16) } }
        }
        .task { if metas == nil { metas = await AddonClient.metas(addonCatalogURL(row.entry.base, row.catalog)) } }
    }
}

struct MetaRow: View {
    let title: String
    let metas: [AddonMeta]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.font(17, .bold)).lineLimit(1).padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(metas.prefix(30)) { m in
                        NavigationLink { WatchMetaView(meta: m).themedScreen() } label: { MetaTile(m: m) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 16)
            }
        }
    }
}

struct MetaTile: View {
    let m: AddonMeta
    var body: some View {
        let wide = m.posterShape == "landscape"
        VStack(alignment: .leading, spacing: 4) {
            PhotoView(ref: m.poster.isEmpty ? m.background : m.poster, whole: wide)
                .frame(width: wide ? 200 : 118, height: wide ? 112 : 172).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(m.name).font(Theme.font(12, .semibold)).lineLimit(2).frame(width: wide ? 200 : 118, alignment: .leading)
            if !m.releaseInfo.isEmpty { Text(m.releaseInfo).font(Theme.font(10.5)).foregroundStyle(Theme.muted) }
        }
    }
}

// MARK: صفحة العنصر + الروابط

struct WatchMetaView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    let meta: AddonMeta
    @State private var detail: AddonMeta?
    @State private var streams: [AddonStream]?
    @State private var playing: PlayItem?
    @State private var addonNames: [String: String] = [:]
    var body: some View {
        let m = detail ?? meta
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    PhotoView(ref: m.poster.isEmpty ? m.background : m.poster).frame(width: 110, height: 160).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(m.name).font(Theme.font(17, .bold))
                        if !m.releaseInfo.isEmpty || !m.runtime.isEmpty { Text([m.releaseInfo, m.runtime].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(12)).foregroundStyle(Theme.muted) }
                        if !m.cast.isEmpty {
                            let inLib = m.cast.compactMap { n in model.performers.first { norm($0.name) == norm(n) } }
                            Text(m.cast.prefix(4).joined(separator: "، ")).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(2)
                            ForEach(inLib.prefix(3)) { p in NavigationLink(value: Route.performer(p.id)) { Label(p.name, systemImage: "person.crop.circle").font(Theme.font(12.5)) } }
                        }
                    }
                }.listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                if !m.description.isEmpty { Text(m.description).font(Theme.font(13)).lineLimit(6) }
            }
            Section {
                if let streams {
                    if streams.isEmpty { Text("لا روابط تشغيل من إضافاتك لهذا العنصر").foregroundStyle(Theme.muted) }
                    else if let best = streams.first(where: \.playable) {
                        Button { play(best) } label: { Label("شغّل الأفضل (\(label(best)))", systemImage: "play.fill").font(Theme.font(15, .bold)) }.tint(Theme.gold)
                    }
                    ForEach(streams) { s in StreamRow(s: s, addon: addonNames[s.addon] ?? "") { play(s) } vlc: { play(s, forceVLC: true) } }
                } else { HStack { ProgressView(); Text("أجمع الروابط من إضافاتك…").font(Theme.font(13)).foregroundStyle(Theme.muted) } }
            } header: { Text("روابط التشغيل" + (streams.map { " (\($0.count))" } ?? "")) }
        }
        .navigationTitle(m.name).navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $playing) { p in
            if p.vlc { VLCPlayerView(item: p) } else { FullVideoView(url: p.url, title: p.title) }
        }
        .task { await load() }
    }
    func label(_ s: AddonStream) -> String { [s.resolution > 0 ? "\(s.resolution)p" : "", s.bytes > 0 ? ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file) : ""].filter { !$0.isEmpty }.joined(separator: " · ") }
    func load() async {
        await store.refresh()
        for e in store.enabled { addonNames[e.id] = store.name(e) }
        // التفاصيل من أول إضافة تدعم «meta» لهذا المعرّف
        if let e = store.enabled.first(where: { store.manifests[$0.id]?.supports("meta", type: meta.type, id: meta.id) == true }),
           let d = try? await AddonClient.json(addonMetaURL(e.base, type: meta.type, id: meta.id)), let mm = d["meta"].flatMap(AddonMeta.init) { detail = mm }
        var all: [AddonStream] = []
        await withTaskGroup(of: [AddonStream].self) { g in
            for e in store.enabled where store.manifests[e.id]?.supports("stream", type: meta.type, id: meta.id) ?? false {
                g.addTask { ((try? await AddonClient.json(addonStreamURL(e.base, type: meta.type, id: meta.id)))?["streams"]?.array ?? []).compactMap { AddonStream($0, addon: e.id) } }
            }
            for await l in g { all += l; streams = rankStreams(all) }
        }
        streams = rankStreams(all)
    }
    func play(_ s: AddonStream, forceVLC: Bool = false) {
        if !s.playable, let u = URL(string: s.externalUrl) { UIApplication.shared.open(u); return }
        let vlc = forceVLC || !s.nativePlayable || !s.headers.isEmpty
        playing = PlayItem(url: s.url, title: meta.name, headers: s.headers, vlc: vlc, resumeKey: meta.id)
    }
}

struct StreamRow: View {
    let s: AddonStream
    let addon: String
    let play: () -> Void
    let vlc: () -> Void
    var body: some View {
        Button(action: play) {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 4) {
                    Text(s.resolution >= 2160 ? "4K" : s.resolution > 0 ? "\(s.resolution)p" : "—").font(Theme.font(12, .bold))
                        .padding(.horizontal, 7).padding(.vertical, 3).background((s.resolution >= 1080 ? Theme.gold : Theme.muted).opacity(0.2), in: Capsule())
                    if s.cached { Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundStyle(Theme.ok) }
                }.frame(width: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name.replacingOccurrences(of: "\n", with: " ")).font(Theme.font(13, .semibold)).lineLimit(2)
                    if !s.title.isEmpty { Text(s.title).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(3) }
                    Text([addon, s.bytes > 0 ? ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file) : "", s.nativePlayable ? "" : "VLC"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Theme.font(10.5)).foregroundStyle(Theme.muted.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: s.playable ? "play.circle.fill" : "arrow.up.forward.app").font(.system(size: 24)).foregroundStyle(Theme.gold)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { vlc() } label: { Label("شغّل بمشغّل VLC", systemImage: "play.rectangle") }
            if s.playable { Button { UIPasteboard.general.string = s.url } label: { Label("انسخ الرابط", systemImage: "doc.on.doc") } }
        }
    }
}

struct PlayItem: Identifiable { let url: String; let title: String; var headers: [String: String] = [:]; var vlc = false; var resumeKey = ""; var id: String { url } }

// MARK: البحث من عمل/ممثلة في مكتبتك

struct WatchSearchView: View {
    @State private var store = AddonStore.shared
    let query: String
    @State private var results: [(String, [AddonMeta])]?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if store.entries.isEmpty { EmptyStateView(icon: "puzzlepiece.extension", title: "لا إضافات", message: "أضف إضافاتك من «المشاهدة» أولًا.") }
                else if let results {
                    if results.allSatisfy({ $0.1.isEmpty }) { Text("لا نتائج لـ«\(query)» في إضافاتك").foregroundStyle(Theme.muted).padding(16) }
                    ForEach(results.filter { !$0.1.isEmpty }, id: \.0) { r in MetaRow(title: r.0, metas: r.1) }
                } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
            }.padding(.vertical, 12)
        }
        .background(Theme.bg)
        .navigationTitle("شاهد: \(query)").navigationBarTitleDisplayMode(.inline)
        .task {
            await store.refresh()
            var jobs: [(String, String)] = []
            for e in store.enabled { guard let m = store.manifests[e.id] else { continue }
                for c in m.catalogs where c.searchable { jobs.append(("\(c.name) · \(m.name)", addonCatalogURL(e.base, c, search: query))) }
            }
            var out: [(String, [AddonMeta])] = []
            await withTaskGroup(of: (String, [AddonMeta]).self) { g in
                for j in jobs.prefix(30) { g.addTask { (j.0, await AddonClient.metas(j.1)) } }
                for await r in g { out.append(r) }
            }
            results = out.sorted { $0.1.count > $1.1.count }
        }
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

struct VLCPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let item: PlayItem
    @State private var c = VLCController()
    @State private var controls = true
    @State private var scrub: Double?
    @State private var hide: Task<Void, Never>?
    var body: some View {
        let saved = model.store.kv("watch_resume")?[item.resumeKey]?.number ?? 0
        ZStack {
            Color.black.ignoresSafeArea()
            VLCSurface(c: c, item: item, from: saved).ignoresSafeArea()
            Color.clear.contentShape(Rectangle()).onTapGesture { withAnimation { controls.toggle() }; autoHide() }
            if c.buffering && !c.failed { ProgressView().tint(.white).scaleEffect(1.4) }
            if c.failed {
                VStack(spacing: 10) {
                    Text("تعذّر تشغيل الرابط").font(Theme.font(15, .bold)).foregroundStyle(.white)
                    Text("قد يكون الرابط انتهى أو غير جاهز بعد على الديبريد — جرّب رابطًا آخر.").font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                    Button("رجوع") { dismiss() }.buttonStyle(.borderedProminent).tint(Theme.gold)
                }.padding(30)
            }
            if controls && !c.failed { overlay.transition(.opacity) }
        }
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        .onAppear { Orientation.allow(.allButUpsideDown); autoHide() }
        .onDisappear {
            if !item.resumeKey.isEmpty {
                var r = model.store.kv("watch_resume")?.object ?? [:]
                r[item.resumeKey] = c.length > 0 && c.time > c.length - 30 ? nil : (c.time > 10 ? .double(c.time) : nil)
                try? model.store.setKV("watch_resume", .object(r))
            }
            c.stop(); Orientation.allow(.portrait)
        }
    }
    var overlay: some View {
        VStack {
            HStack(spacing: 12) {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
                Text(item.title).font(Theme.font(14, .semibold)).lineLimit(1)
                Spacer()
                if !c.audio.isEmpty || !c.subs.isEmpty {
                    Menu {
                        if !c.audio.isEmpty { Section("الصوت") { ForEach(c.audio, id: \.0) { a in Button(a.1) { c.player.currentAudioTrackIndex = a.0 } } } }
                        if !c.subs.isEmpty { Section("الترجمة") { ForEach(c.subs, id: \.0) { s in Button(s.1) { c.player.currentVideoSubTitleIndex = s.0 } } } }
                    } label: { Image(systemName: "captions.bubble").font(.system(size: 16)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
                }
            }.padding(.horizontal).padding(.top, 8).foregroundStyle(.white)
            Spacer()
            HStack(spacing: 44) {
                Button { c.seek(c.time - 10); autoHide() } label: { Image(systemName: "gobackward.10").font(.system(size: 26)) }
                Button { c.toggle(); autoHide() } label: { Image(systemName: c.playing ? "pause.fill" : "play.fill").font(.system(size: 36)) }
                Button { c.seek(c.time + 10); autoHide() } label: { Image(systemName: "goforward.10").font(.system(size: 26)) }
            }.foregroundStyle(.white).environment(\.layoutDirection, .leftToRight)
            Spacer()
            VStack(spacing: 4) {
                Slider(value: Binding(get: { scrub ?? c.time }, set: { scrub = $0 }), in: 0...max(1, c.length)) { on in if !on, let s = scrub { c.seek(s); scrub = nil; autoHide() } }
                    .tint(Theme.gold)
                HStack { Text(fmt(scrub ?? c.time)); Spacer(); Text(fmt(c.length)) }.font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.8))
            }.environment(\.layoutDirection, .leftToRight).padding(.horizontal, 18).padding(.bottom, 14)
        }
        .background(LinearGradient(colors: [.black.opacity(0.6), .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }
    func fmt(_ s: Double) -> String { let t = Int(max(0, s)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }
    func autoHide() { hide?.cancel(); hide = Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if !Task.isCancelled, c.playing { withAnimation { controls = false } } } }
}
