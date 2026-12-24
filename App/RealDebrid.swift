import SwiftUI
import FavCore

// «مجهّز الديبريد»: التطبيق يكلم الريل ديبريد مباشرة من جوالك (بنفس مفتاحك الموجود في روابط إضافاتك)،
// بنفس طريقة Nuvio: يضيف التورنت ← يختار ملف الفيديو ← إذا حالته «downloaded» فهو جاهز ويُشغَّل فورًا،
// وإلا ينزّل على الديبريد ونعرض النسبة ونشغّل لحاله لمن يخلص. ومعه وكيل تجهيز مسبق ومنظّف.

enum RDResult: Equatable {
    case ready(url: String, filename: String, size: Int64)
    case downloading(id: String, progress: Double, speed: Int64, status: String)
    case blocked          // الريل ديبريد رفض الملف (فلتر الأسماء / 451)
    case failed(String)
}

struct RDJob: Codable, Hashable, Identifiable {
    var id: String            // معرف التورنت في الريل ديبريد
    var hash: String
    var itemKey: String
    var title: String
    var added: Double
    var auto: Bool             // أضافه وكيل التجهيز المسبق
    var played = false
    var done = false
    var progress = 0.0
    var item: WatchItem?
}

@MainActor @Observable final class RealDebrid {
    static let shared = RealDebrid()
    private static let base = "https://api.real-debrid.com/rest/1.0"
    private(set) var jobs: [String: RDJob] = [:]       // بالهاش
    private(set) var keyState = 0                       // 0 غير معروف، 1 شغال، 2 غير صالح
    /// المفتاح في الذاكرة (كان يُقرأ من Keychain مئات المرات في كل رسم للشاشة).
    @ObservationIgnored private var cachedKey = ""
    @ObservationIgnored private var keyLoaded = false
    private(set) var keyRev = 0
    /// يُقرأ من Keychain مرة وحدة (ويعاد فقط لو الجوال كان مقفول وقت القراءة).
    var key: String {
        _ = keyRev
        if !keyLoaded {
            cachedKey = Keychain.get("rd_key")
            if !cachedKey.isEmpty || UIApplication.shared.isProtectedDataAvailable { keyLoaded = true }
        }
        return cachedKey
    }
    private func storeKey(_ k: String) { Keychain.set("rd_key", k); cachedKey = k; keyLoaded = true; keyRev &+= 1 }
    var enabled: Bool { !key.isEmpty }

    init() { jobs = WatchFiles.read("rd_jobs.json", [String: RDJob].self) ?? [:] }
    private func save() { WatchFiles.write("rd_jobs.json", jobs) }

    /// يطلع المفتاح من روابط إضافاتك (أول مرة)، ويتأكد إنه شغال.
    func discoverKey(_ store: AddonStore) async {
        if !key.isEmpty { if keyState == 0 { keyState = await validate(key) ? 1 : 2 }; return }
        var cands: [String] = []
        for e in store.entries { for k in rdKeyCandidates(fromAddonURL: e.url) where !cands.contains(k) { cands.append(k) } }
        for k in cands.prefix(4) where await validate(k) {
            storeKey(k); keyState = 1
            DiagLog.shared.info("RD: key discovered from add-ons")
            return
        }
    }
    func setKey(_ k: String) async -> Bool {
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        guard await validate(t) else { return false }
        storeKey(t); keyState = 1; return true
    }
    func clearKey() { storeKey(""); keyState = 0 }

    private func validate(_ k: String) async -> Bool {
        (try? await call("GET", "/user", key: k).1) == 200
    }

    // MARK: HTTP

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 25
        return URLSession(configuration: c)
    }()

    @discardableResult
    private func call(_ method: String, _ path: String, form: [String: String] = [:], key: String? = nil) async throws -> (JSONValue?, Int) {
        guard let u = URL(string: Self.base + path) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.setValue("Bearer \(key ?? self.key)", forHTTPHeaderField: "Authorization")
        if !form.isEmpty {
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var cs = CharacterSet.alphanumerics; cs.insert(charactersIn: "-._~")
            r.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: cs) ?? "")" }.joined(separator: "&").data(using: .utf8)
        }
        let (d, resp) = try await Self.session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (d.isEmpty ? nil : try? JSONValue.parse(String(decoding: d, as: UTF8.self)), code)
    }

    // MARK: الحل

    /// يجهز رابط تشغيل مباشر لتورنت. [keepIfDownloading]: لو مو جاهز، يخليه ينزل (وإلا يحذفه).
    /// [fileIdx]: رقم الملف من الإضافة (حزمة فيها أكثر من عمل) — كل ملف مهمة لحاله (المفتاح rdJobKey).
    func resolve(hash: String, fileIdx: Int? = nil, filenameHint: String = "", item: WatchItem? = nil, keepIfDownloading: Bool = true, auto: Bool = false) async -> RDResult {
        guard enabled else { return .failed("بدون مفتاح") }
        let jk = rdJobKey(hash, fileIdx: fileIdx)
        do {
            var id = jobs[jk]?.id ?? ""
            if !id.isEmpty, let st = try? await info(id), st.code == 404 { id = "" }
            if id.isEmpty {
                let (j, code) = try await call("POST", "/torrents/addMagnet", form: ["magnet": "magnet:?xt=urn:btih:\(hash)"])
                if code == 451 { return .blocked }
                if code == 401 || code == 403 { keyState = 2; return .failed("مفتاح الريل ديبريد غير صالح") }
                guard let newId = j?["id"]?.text, !newId.isEmpty else { return .failed("ما قبل التورنت (\(code))") }
                id = newId
                jobs[jk] = RDJob(id: id, hash: jk, itemKey: item?.key ?? "", title: item?.title ?? "", added: Date().timeIntervalSince1970, auto: auto, item: item)
                save()
            }
            var st = try await info(id)
            if st.status == "waiting_files_selection" || st.status == "magnet_conversion" {
                // أحيانًا يحتاج لحظة عشان يطلع قائمة الملفات
                for _ in 0..<6 where st.files.isEmpty && st.status == "magnet_conversion" {
                    try? await Task.sleep(nanoseconds: 700_000_000); st = try await info(id)
                }
                if let f = pickVideoFile(st.files, hint: filenameHint, fileIdx: fileIdx) {
                    let (_, sc) = try await call("POST", "/torrents/selectFiles/\(id)", form: ["files": "\(f.id)"])
                    if sc == 451 { await delete(jk); return .blocked }
                    st = try await info(id)
                }
            }
            switch st.status {
            case "downloaded":
                guard let link = st.links.first else { return .failed("بدون رابط") }
                let (u, uc) = try await call("POST", "/unrestrict/link", form: ["link": link])
                if uc == 451 { await delete(jk); return .blocked }
                guard let dl = u?["download"]?.text, !dl.isEmpty else { return .failed("فك الرابط فشل (\(uc))") }
                if var jb = jobs[jk] { jb.done = true; jb.progress = 1; jobs[jk] = jb; save() }
                return .ready(url: dl, filename: u?["filename"]?.text ?? "", size: Int64(u?["filesize"]?.number ?? 0))
            case "magnet_error", "error", "virus", "dead":
                await delete(jk); return .failed("التورنت ميت")
            default:
                if !keepIfDownloading { await delete(jk); return .downloading(id: id, progress: st.progress, speed: st.speed, status: st.status) }
                if var jb = jobs[jk] { jb.progress = st.progress / 100; jobs[jk] = jb; save() }
                return .downloading(id: id, progress: st.progress, speed: st.speed, status: st.status)
            }
        } catch {
            return .failed("الريل ديبريد ما رد")
        }
    }

    struct Info { var status = ""; var progress = 0.0; var speed: Int64 = 0; var links: [String] = []; var files: [DebridFile] = []; var code = 0 }
    private func info(_ id: String) async throws -> Info {
        let (j, code) = try await call("GET", "/torrents/info/\(id)")
        var i = Info(code: code)
        guard let o = j?.object else { return i }
        i.status = o["status"]?.text ?? ""
        i.progress = o["progress"]?.number ?? 0
        i.speed = Int64(o["speed"]?.number ?? 0)
        i.links = (o["links"]?.array ?? []).compactMap(\.string)
        i.files = (o["files"]?.array ?? []).compactMap { f in
            guard let id = f["id"]?.int else { return nil }
            return DebridFile(id: Int(id), path: f["path"]?.text ?? "", bytes: Int64(f["bytes"]?.number ?? 0))
        }
        return i
    }

    /// [hash]: مفتاح المهمة (rdJobKey) — للتورنت بملف وحيد هو الهاش نفسه.
    func delete(_ hash: String) async {
        guard let j = jobs[hash] else { return }
        _ = try? await call("DELETE", "/torrents/delete/\(j.id)")
        jobs[hash] = nil; save()
    }
    func markPlayed(_ hash: String) { if var j = jobs[hash] { j.played = true; jobs[hash] = j; save() } }

    // MARK: وكيل التجهيز المسبق + المنظّف

    /// يرسل أعمال «قائمة الليلة» وجديد ممثلاتك للديبريد عشان تكون جاهزة. (حد 6 كل مرة)
    func precache(_ items: [WatchItem]) async {
        guard enabled else { return }
        var sent = 0
        for it in items where sent < 6 {
            if jobs.values.contains(where: { $0.itemKey == it.key }) { continue }
            if WatchHistory.shared.entry(it.key)?.done == true || WatchIndex.shared.work(it.workKey)?.seen == true { continue }
            let streams = await WatchFeed.shared.streams(it, AddonStore.shared)
            guard let s = streams.first(where: { torrentHash(infoHash: $0.infoHash, url: $0.url) != nil }),
                  let h = torrentHash(infoHash: s.infoHash, url: s.url) else { continue }
            let r = await resolve(hash: h, fileIdx: s.fileIdx, filenameHint: s.filename, item: it, keepIfDownloading: true, auto: true)
            if case .blocked = r { continue }
            sent += 1
        }
        if sent > 0 { DiagLog.shared.info("RD: precached \(sent)") }
    }

    /// يحذف من حسابك اللي أضافه التطبيق وما شفته بعد 3 أيام (أو اللي شفته من أسبوع).
    func cleanup() async {
        guard enabled else { return }
        let now = Date().timeIntervalSince1970
        for j in jobs.values {
            let age = now - j.added
            if (!j.played && age > 3 * 86400) || (j.played && age > 7 * 86400) {
                await delete(j.hash)
            }
        }
    }

    /// يتابع التنزيلات الجارية؛ لمن يجهز عمل من قائمتك ينبهك.
    func monitor() async {
        guard enabled else { return }
        for j in jobs.values where !j.done {
            guard let st = try? await info(j.id) else { continue }
            if st.code == 404 { jobs[j.hash] = nil; continue }
            guard var x = jobs[j.hash] else { continue }   // ممكن تغيّر (شفته) أثناء الانتظار
            x.progress = st.progress / 100
            if st.status == "downloaded" { x.done = true; if !x.played { await Background.notify("المشاهدة", "«\(j.title.prefix(40))» صار جاهز على الديبريد") } }
            jobs[j.hash] = x
        }
        save()
    }

    /// مرة كل ساعة تقريبًا والتطبيق مفتوح.
    static func runIfDue(_ m: AppModel) async {
        let now = Date().timeIntervalSince1970
        guard now - (m.store.kv("rd_agent_at")?.number ?? 0) > 3000 else { return }
        try? m.store.setKV("rd_agent_at", .double(now))
        await shared.discoverKey(AddonStore.shared)
        guard shared.enabled, !DataSaver.expensive else { return }
        await shared.monitor()
        await shared.cleanup()
        await WatchIndex.shared.refresh(m)
        await shared.precache(WatchQueue.shared.items + WatchScan.shared.fresh.prefix(4))
    }
}

// MARK: الإعدادات

struct RealDebridSettings: View {
    @State private var rd = RealDebrid.shared
    @State private var manual = ""
    @State private var msg = ""
    var body: some View {
        Section {
            HStack {
                Circle().fill(rd.enabled ? (rd.keyState == 2 ? Theme.rose : Theme.ok) : Theme.muted).frame(width: 8, height: 8)
                Text(rd.enabled ? (rd.keyState == 2 ? "المفتاح ما يشتغل" : "متصل بالريل ديبريد") : "غير متصل").font(Theme.font(TextSize.body, .semibold))
                Spacer()
                if rd.enabled { Button("افصل", role: .destructive) { rd.clearKey() }.font(Theme.font(TextSize.note)) }
            }
            if !rd.enabled {
                Button { Task { await rd.discoverKey(AddonStore.shared); msg = rd.enabled ? "لقيت المفتاح في إضافاتك ✓" : "ما لقيت مفتاح في الإضافات — الصقه تحت" } } label: { Label("دوّر على المفتاح في إضافاتي", systemImage: "key.viewfinder") }
                SecureField("أو الصق مفتاح API من real-debrid.com/apitoken", text: $manual)
                Button("حفظ") { Task { msg = await rd.setKey(manual) ? "تم ✓" : "المفتاح غير صالح"; manual = "" } }.disabled(manual.count < 20)
            }
            if !msg.isEmpty { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            if !rd.jobs.isEmpty {
                ForEach(rd.jobs.values.sorted { $0.added > $1.added }.prefix(12)) { j in
                    HStack {
                        Image(systemName: j.done ? "checkmark.circle.fill" : "arrow.down.circle").foregroundStyle(j.done ? Theme.ok : Theme.gold)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(j.title.isEmpty ? j.hash.prefix(10) + "…" : j.title).font(Theme.font(TextSize.note)).lineLimit(1)
                            if !j.done { ProgressView(value: j.progress).tint(Theme.gold).environment(\.layoutDirection, .leftToRight) }
                        }
                        if j.auto { Text("تلقائي").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                    }
                    .swipeActions { Button("احذف", role: .destructive) { Task { await rd.delete(j.hash) } } }
                }
            }
        } header: { ListHeader("الريل ديبريد (مجهّز الروابط)") } footer: {
            Text("التطبيق يكلم الريل ديبريد مباشرة من جوالك: يشغّل الجاهز فورًا، واللي مو جاهز يخليه ينزل ويوريك النسبة. ويجهّز «قائمة الليلة» مسبقًا، ويحذف اللي أضافه وما شفته بعد 3 أيام. المفتاح يبقى في Keychain جوالك بس.").font(Theme.font(TextSize.note))
        }
    }
}
