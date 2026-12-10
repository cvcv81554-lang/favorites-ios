import Foundation
import Network
import FavCore

// «بصمة الملف» (OSHASH ← StashDB) + المطابقة بالمدة + وسيط محلي للروابط اللي تحتاج بيانات خاصة.

// MARK: البصمة

struct SceneMatch: Codable {
    var sceneId: String
    var title: String
    var date: String
    var studio: String
    var image: String
    var duration: Int
    var performers: [String]          // معرفات مكتبتك
    var unknown: [String]             // أسماء مو في مكتبتك
    var work: JSONObject
}

@MainActor enum Fingerprint {
    private static var cache: [String: SceneMatch] = WatchFiles.read("fingerprints.json", [String: SceneMatch].self) ?? [:]
    private static var tried: Set<String> = []
    static func match(_ itemKey: String) -> SceneMatch? { cache[itemKey] }

    /// يحسب بصمة الملف من الرابط بطلبين صغار (أول وآخر 64KB) بدون تنزيل العمل.
    nonisolated static func compute(_ url: String, headers: [String: String]) async -> String? {
        guard let u = URL(string: url) else { return nil }
        func get(_ range: String) async -> (Data, HTTPURLResponse)? {
            var r = URLRequest(url: u, timeoutInterval: 15)
            r.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            guard let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse, h.statusCode == 206 else { return nil }
            return (d, h)
        }
        guard let first = await get("0-65535") else { return nil }
        guard let cr = first.1.value(forHTTPHeaderField: "Content-Range"), let total = cr.split(separator: "/").last.flatMap({ UInt64($0) }), total > 131072 else { return nil }
        guard let last = await get("\(total - 65536)-\(total - 1)") else { return nil }
        return oshash(size: total, head: first.0, tail: last.0)
    }

    /// يسأل StashDB عن صاحب البصمة، ويربط النتيجة بمكتبتك.
    static func identify(_ item: WatchItem, url: String, headers: [String: String], _ m: AppModel) async -> SceneMatch? {
        if let c = cache[item.key] { return c }
        guard !tried.contains(item.key), !Net.shared.keys(.stash).isEmpty else { return nil }
        tried.insert(item.key)
        guard let h = await compute(url, headers: headers) else { return nil }
        let fields = "id title release_date duration studio{name} images{url width height} performers{performer{id name gender}}"
        let fieldsOld = "id title date duration studio{name} images{url width height} performers{performer{id name gender}}"
        var scene: JSONObject?
        let queries = [
            "query($h:String!){findSceneByFingerprint(fingerprint:{hash:$h,algorithm:OSHASH}){\(fields)}}",
            "query($h:String!){findSceneByFingerprint(fingerprint:{hash:$h,algorithm:OSHASH}){\(fieldsOld)}}",
            "query($h:String!){findScenesByFullFingerprints(fingerprints:[{hash:$h,algorithm:OSHASH}]){\(fields)}}",
        ]
        for q in queries {
            guard let d = try? await StashDB.q(q, ["h": .string(h)]) else { continue }
            scene = (d["findSceneByFingerprint"] ?? d["findScenesByFullFingerprints"])?.array?.first?.object
            break
        }
        guard let s = scene, let sid = s["id"]?.text else { return nil }
        var mine: [String] = [], unknown: [String] = []
        for pv in s["performers"]?.array ?? [] {
            guard let p = pv["performer"], let pid = p["id"]?.text else { continue }
            if p["gender"]?.string == "MALE" { continue }
            if let lp = m.performers.first(where: { $0.stashIds.contains(pid) }) { mine.append(lp.id) } else { unknown.append(p["name"]?.text ?? "") }
        }
        let date = (s["release_date"] ?? s["date"])?.text ?? ""
        let img = bestImage(s["images"], wide: true)
        var w: JSONObject = ["t": .string((s["title"]?.text ?? "").trimmingCharacters(in: .whitespaces)), "s": .string(s["studio"]?["name"]?.text ?? ""),
                             "u": .string("https://stashdb.org/scenes/\(sid)"), "is": .string(sid), "src": .string("watch")]
        for (k, v) in ydOf(date) { w[k] = .string(v) }
        var du = 0
        if let x = s["duration"]?.number { du = Int((x > 180 ? x / 60 : x).rounded()); w["du"] = .int(Int64(du)) }
        if !img.isEmpty { w["p"] = .string(img) }
        let res = SceneMatch(sceneId: sid, title: w["t"]?.text ?? "", date: date, studio: w["s"]?.text ?? "", image: img, duration: du,
                             performers: mine, unknown: unknown.filter { !$0.isEmpty }, work: w)
        cache[item.key] = res
        WatchFiles.write("fingerprints.json", cache)
        DiagLog.shared.info("Fingerprint: matched scene (\(mine.count) mine, \(unknown.count) new)")
        return res
    }

    /// عمل مكتبتك اللي له نفس معرّف StashDB.
    static func libraryWork(sceneId: String, _ m: AppModel) -> FavCore.WorkGroup? {
        for g in m.works {
            for r in g.refs {
                guard let p = m.performers.first(where: { $0.id == r.performerId }), r.index < p.works.count else { continue }
                if p.works[r.index]["is"]?.text == sceneId { return g }
            }
        }
        return nil
    }

    /// يحدّث العنصر ببيانات المشهد الرسمية ويربطه بمكتبتك (ويحفظ الربط للمرات الجاية).
    static func enrich(_ item: WatchItem, _ s: SceneMatch, _ m: AppModel) async -> WatchItem {
        var it = item
        for p in s.performers where !it.performerIds.contains(p) { it.performerIds.append(p) }
        if !s.title.isEmpty { it.title = s.title }
        if !s.date.isEmpty { it.date = s.date }
        if !s.studio.isEmpty { it.studio = s.studio }
        if s.image.hasPrefix("https://") { it.poster = s.image }
        let g = libraryWork(sceneId: s.sceneId, m)
            ?? matchLibraryWork(title: s.title, date: s.date, performerIds: it.performerIds, works: it.performerIds.flatMap { WatchIndex.shared.snap?.worksBy[$0] ?? [] }, studio: s.studio)
        if let g { it.workKey = g.key }
        for meta in it.metas {
            await WatchIndex.shared.setFix(meta.id, m) { f in
                for p in s.performers where !f.add.contains(p) { f.add.append(p) }
                if let g { f.work = g.key }
            }
        }
        return it
    }

    /// مطابقة بالمدة: عمل واحد بنفس المدة (±1 د) لنفس الممثلة.
    static func byDuration(_ item: WatchItem, seconds: Double) -> FavCore.WorkGroup? {
        guard item.workKey == nil, seconds > 120, let snap = WatchIndex.shared.snap else { return nil }
        let mins = seconds / 60
        var cands: [FavCore.WorkGroup] = []
        for p in item.performerIds { for g in snap.worksBy[p] ?? [] where g.du > 0 && abs(Double(g.du) - mins) <= 1 && !cands.contains(where: { $0.key == g.key }) { cands.append(g) } }
        if !item.date.isEmpty { cands = cands.filter { $0.d.isEmpty || $0.d.prefix(7) == item.date.prefix(7) } }
        return cands.count == 1 ? cands[0] : nil
    }
}

// MARK: الوسيط المحلي (لروابط تحتاج بيانات خاصة ما يقدر VLC يرسلها)

final class LocalProxy: @unchecked Sendable {
    static let shared = LocalProxy()
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var routes: [String: (URL, [String: String])] = [:]
    private let q = DispatchQueue(label: "favorites.proxy")
    private let lock = NSLock()

    /// يحتاج وسيط؟ (VLC يرسل User-Agent وReferer بنفسه، غيرها لا)
    static func needed(_ headers: [String: String]) -> Bool {
        headers.keys.contains { !["user-agent", "referer"].contains($0.lowercased()) }
    }

    func url(for target: String, headers: [String: String]) -> String? {
        guard let t = URL(string: target), start() else { return nil }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        lock.lock(); routes[token] = (t, headers); lock.unlock()
        return "http://127.0.0.1:\(port)/\(token)/\(t.lastPathComponent.isEmpty ? "video" : t.lastPathComponent)"
    }

    private func start() -> Bool {
        if listener != nil, port != 0 { return true }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: params) else { return false }
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { [weak self] st in
            if case .ready = st { self?.port = l.port?.rawValue ?? 0; ready.signal() }
            if case .failed = st { ready.signal() }
        }
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.start(queue: q)
        _ = ready.wait(timeout: .now() + 2)
        listener = l
        return port != 0
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: q)
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let data, let req = String(data: data, encoding: .utf8) else { c.cancel(); return }
            let lines = req.components(separatedBy: "\r\n")
            let parts = lines.first?.split(separator: " ") ?? []
            guard parts.count >= 2 else { c.cancel(); return }
            let token = parts[1].split(separator: "/").first.map(String.init) ?? ""
            self.lock.lock(); let route = self.routes[token]; self.lock.unlock()
            guard let route else { c.send(content: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8), completion: .contentProcessed { _ in c.cancel() }); return }
            let (target, headers) = route
            var r = URLRequest(url: target)
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            for l in lines.dropFirst() where l.lowercased().hasPrefix("range:") { r.setValue(String(l.dropFirst(6)).trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "Range") }
            ProxyRelay(conn: c, request: r).start()
        }
    }
}

/// ينقل الرد من السيرفر لـVLC قطعة قطعة.
private final class ProxyRelay: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let conn: NWConnection
    let request: URLRequest
    private var session: URLSession?
    init(conn: NWConnection, request: URLRequest) { self.conn = conn; self.request = request }
    func start() {
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        session = s
        s.dataTask(with: request).resume()
        conn.stateUpdateHandler = { [weak self] st in if case .cancelled = st { self?.session?.invalidateAndCancel() }; if case .failed = st { self?.session?.invalidateAndCancel() } }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let h = response as? HTTPURLResponse
        var head = "HTTP/1.1 \(h?.statusCode ?? 200) OK\r\n"
        for k in ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges"] { if let v = h?.value(forHTTPHeaderField: k) { head += "\(k): \(v)\r\n" } }
        head += "Connection: close\r\n\r\n"
        conn.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let sem = DispatchSemaphore(value: 0)
        conn.send(content: data, completion: .contentProcessed { _ in sem.signal() })
        _ = sem.wait(timeout: .now() + 30)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        conn.send(content: nil, isComplete: true, completion: .contentProcessed { [weak self] _ in self?.conn.cancel() })
        session.finishTasksAndInvalidate()
    }
}
