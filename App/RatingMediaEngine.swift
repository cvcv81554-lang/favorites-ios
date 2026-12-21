import SwiftUI
import Vision
import ImageIO
import Network
import FavCore

// محرك وسائط التقييم في التطبيق: يجمع من المصادر (FavCore.RatingMediaCollector)، يحلّل الصور على الجهاز (Vision)،
// يحفظ النتائج مؤقتًا، ويبني معرض كل معيار (FavCore.selectGallery). التحليل بالخلفية، صورتين بالمرة، وما يعلّق الواجهة.

/// تحليل صورة على الجهاز: وجوه وزاويتها وجودتها، عدد الأشخاص، الإطار (وجه/نص/كامل)، الحدّة والإضاءة، والبصمة.
enum MediaAnalyzer {
    static func analyze(_ img: UIImage) -> MediaAnalysis {
        var a = MediaAnalysis()
        guard let cg = img.cgImage else { a.ok = false; return a }
        let turned = [.left, .right, .leftMirrored, .rightMirrored].contains(img.imageOrientation)
        a.w = turned ? cg.height : cg.width; a.h = turned ? cg.width : cg.height
        pixelStats(cg, into: &a)
        let faceReq = VNDetectFaceRectanglesRequest()
        let humanReq = VNDetectHumanRectanglesRequest()
        humanReq.upperBodyOnly = false
        let poseReq = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation(img.imageOrientation))
        do { try handler.perform([faceReq, humanReq, poseReq]) } catch { return a }
        let faces = (faceReq.results ?? []).filter { $0.boundingBox.width * $0.boundingBox.height > 0.004 }
        a.faces = faces.count
        if let big = faces.max(by: { $0.boundingBox.height < $1.boundingBox.height }) {
            a.faceSize = Double(big.boundingBox.height)
            let yaw = abs(big.yaw?.doubleValue ?? 0)
            a.yaw = yaw < 0.26 ? "F" : (yaw < 0.79 ? "T" : "P")
            let q = VNDetectFaceCaptureQualityRequest()
            q.inputFaceObservations = [big]
            if (try? handler.perform([q])) != nil, let r = q.results?.first, let v = r.faceCaptureQuality { a.faceQ = Double(v) }
        }
        let humans = (humanReq.results ?? []).filter { $0.boundingBox.width * $0.boundingBox.height > 0.02 }.count
        // صاحبة الصورة: الوضعية اللي مفاصلها أوضح
        let names: [(String, VNHumanBodyPoseObservation.JointName)] = [
            ("nose", .nose), ("lEye", .leftEye), ("rEye", .rightEye), ("lEar", .leftEar), ("rEar", .rightEar), ("neck", .neck),
            ("lSh", .leftShoulder), ("rSh", .rightShoulder), ("root", .root), ("lHip", .leftHip), ("rHip", .rightHip),
            ("lKnee", .leftKnee), ("rKnee", .rightKnee), ("lAnkle", .leftAnkle), ("rAnkle", .rightAnkle)]
        var joints: [String: MediaPoint] = [:]
        for obs in poseReq.results ?? [] {
            guard let pts = try? obs.recognizedPoints(.all) else { continue }
            var j: [String: MediaPoint] = [:]
            for (k, n) in names { if let p = pts[n], p.confidence > 0.3 { j[k] = MediaPoint(Double(p.location.x), 1 - Double(p.location.y)) } }
            if j.count > joints.count { joints = j }
        }
        a.people = max(faces.count, humans, joints.count >= 4 ? 1 : 0)
        let box = faces.max(by: { $0.boundingBox.height < $1.boundingBox.height })
            .map { MediaBox(x: Double($0.boundingBox.minX), y: 1 - Double($0.boundingBox.maxY), w: Double($0.boundingBox.width), h: Double($0.boundingBox.height)) }
        let map = bodyMap(joints: joints, face: box, yaw: a.yaw, aspect: Double(a.w) / Double(max(1, a.h)))
        a.regions = map.regions; a.view = map.view; a.ankles = map.ankles
        if map.ankles || (joints["lKnee"] != nil && joints["rKnee"] != nil) { a.frame = "full" }
        else if joints["lHip"] != nil || joints["rHip"] != nil { a.frame = "half" }
        else if a.faces > 0 { a.frame = a.faceSize > 0.28 ? "face" : "half" }
        else { a.frame = "none" }
        return a
    }

    /// الحدّة (تباين لابلاس) والإضاءة على نسخة رمادية 128×128، والبصمة (dHash 9×8) وبصمتها معكوسة.
    static func pixelStats(_ cg: CGImage, into a: inout MediaAnalysis) {
        let W = 128, H = 128
        let g = gray(cg, W, H)
        guard g.count == W * H else { return }
        var sum = 0.0, clip = 0
        for v in g { sum += Double(v); if v < 8 || v > 247 { clip += 1 } }
        a.bright = sum / Double(W * H) / 255
        a.clipped = Double(clip) / Double(W * H)
        var ls = 0.0, ls2 = 0.0, n = 0.0
        for y in 1..<(H - 1) {
            for x in 1..<(W - 1) {
                let c = Double(g[y * W + x])
                let lap = 4 * c - Double(g[y * W + x - 1]) - Double(g[y * W + x + 1]) - Double(g[(y - 1) * W + x]) - Double(g[(y + 1) * W + x])
                ls += lap; ls2 += lap * lap; n += 1
            }
        }
        let mean = ls / n
        a.sharp = max(0, ls2 / n - mean * mean)
        let d = gray(cg, 9, 8)
        guard d.count == 72 else { return }
        var h: UInt64 = 0, hm: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                h = (h << 1) | (d[y * 9 + x] < d[y * 9 + x + 1] ? 1 : 0)
                // المعكوسة: نفس الصف من اليمين لليسار
                hm = (hm << 1) | (d[y * 9 + 8 - x] < d[y * 9 + 7 - x] ? 1 : 0)
            }
        }
        a.dh = String(h, radix: 16); a.dhm = String(hm, radix: 16)
    }

    static func gray(_ cg: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : []
    }

    static func fileSize(_ u: URL) -> (Int, Int)? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let o = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = o[kCGImagePropertyPixelWidth] as? Int, let h = o[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (o[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? (h, w) : (w, h)
    }

    static func orientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .up; case .down: return .down; case .left: return .left; case .right: return .right
        case .upMirrored: return .upMirrored; case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored; case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

/// هل الاتصال الحالي Wi‑Fi؟ (لإعداد «التحميل على Wi‑Fi بس») + تنبيه لما ترجع الشبكة أو يشتغل VPN.
final class NetPath: @unchecked Sendable {
    static let shared = NetPath()
    private let mon = NWPathMonitor()
    private(set) var wifi = true
    var onChange: (@Sendable () -> Void)?
    private var last = ""
    private init() {
        mon.pathUpdateHandler = { [weak self] p in
            guard let self else { return }
            self.wifi = p.usesInterfaceType(.wifi) || p.usesInterfaceType(.wiredEthernet) || !p.isExpensive
            let sig = "\(p.status)|" + p.availableInterfaces.map(\.name).sorted().joined(separator: ",")
            let first = self.last.isEmpty
            guard sig != self.last else { return }
            self.last = sig
            if !first, p.status == .satisfied { self.onChange?() }
        }
        mon.start(queue: DispatchQueue(label: "netpath"))
    }
}

@MainActor @Observable
final class RatingMediaEngine {
    static let shared = RatingMediaEngine()

    /// نتائج المصادر لكل ممثلة (مكتبتك تنقرا من سجلها كل مرة).
    private(set) var sources: [String: [String: MediaSourceState]] = [:]
    private(set) var collecting: Set<String> = []
    private(set) var analyses: [String: MediaAnalysis] = [:]
    private(set) var analyzingCount = 0
    /// يزيد كل ما تغيّر شي (المعارض تعيد الاختيار).
    private(set) var revision = 0
    /// يزيد لما ترجع الشبكة أو تتغيّر (المعارض المفتوحة تعيد المحاولة).
    private(set) var netEpoch = 0
    /// خلص فحص صورها (الباقي ما قدرنا نحمّله).
    private(set) var settled: Set<String> = []
    private var diskTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var netTask: Task<Void, Never>?
    private var prepTasks: [String: Task<Void, Never>] = [:]

    private init() {
        NetPath.shared.onChange = { Task { @MainActor in RatingMediaEngine.shared.netChanged() } }
    }

    private func netChanged() {
        netTask?.cancel()
        netTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)   // الشبكة تتغيّر كم مرة ورا بعض
            if Task.isCancelled { return }
            downUntil = [:]; hostFails = [:]; photoFailed = [:]
            for pid in Array(sources.keys) { for k in Array((sources[pid] ?? [:]).keys) { sources[pid]?[k]?.retryNow() } }
            netEpoch += 1; revision += 1
        }
    }

    nonisolated static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("RatingMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func settings(_ m: AppModel) -> RatingSettings { RatingSettings(m.store.kv("rt_settings")) }

    // MARK: الذاكرة على القرص

    private func loadDisk() async {
        if let t = diskTask { await t.value; return }
        let t = Task {
            let url = Self.dir.appendingPathComponent("analysis.json")
            let got: [String: MediaAnalysis] = await Task.detached(priority: .utility) {
                guard let d = try? Data(contentsOf: url) else { return [:] }
                return (try? JSONDecoder().decode([String: MediaAnalysis].self, from: d)) ?? [:]
            }.value
            for (k, v) in got where v.v == MediaAnalysis.version && analyses[k] == nil { analyses[k] = v }
        }
        diskTask = t
        await t.value
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snap = analyses
        let url = Self.dir.appendingPathComponent("analysis.json")
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            var s = snap
            if s.count > 6000 { s = Dictionary(uniqueKeysWithValues: s.prefix(6000).map { ($0.key, $0.value) }) }
            if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
        }
    }

    private nonisolated static func sourcesFile(_ pid: String) -> URL { dir.appendingPathComponent("src-\(stableKey(pid)).json") }

    private func saveSources(_ pid: String, limitMB: Int) {
        guard let s = sources[pid] else { return }
        Task.detached(priority: .utility) {
            if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.sourcesFile(pid), options: .atomic) }
            // الحد الأقصى من الإعدادات: ينمسح الأقدم (نتائج المصادر بس، وتنجمع من جديد لو احتجناها)
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
            var files = ((try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: keys)) ?? []).compactMap { u -> (URL, Int, Date)? in
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return nil }
                return (u, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
            }
            var total = files.reduce(0) { $0 + $1.1 }
            files.sort { $0.2 < $1.2 }
            for f in files where total > limitMB << 20 && f.0.lastPathComponent != "analysis.json" { try? FileManager.default.removeItem(at: f.0); total -= f.1 }
        }
    }

    /// المحفوظ من آخر مرة. الملف القديم (قبل فصل المصادر) تبقى نتائجه وتنعاد الطلبات.
    private nonisolated static func readSources(_ pid: String) -> [String: MediaSourceState] {
        if let d = try? Data(contentsOf: sourcesFile(pid)), let s = try? JSONDecoder().decode([String: MediaSourceState].self, from: d) { return s }
        let old = dir.appendingPathComponent("items-\(stableKey(pid)).json")
        guard let d = try? Data(contentsOf: old), let l = try? JSONDecoder().decode([MediaItem].self, from: d) else { return [:] }
        try? FileManager.default.removeItem(at: old)
        return Dictionary(grouping: l) { $0.source == "trailer" ? "work" : $0.source }.mapValues { var s = MediaSourceState(); s.items = $0; return s }
    }

    // MARK: الجمع

    /// يجهّز وسائط الممثلة: كل مصدر لحاله (نجح ⇒ ٧ أيام، فشل ⇒ نعيد بعد دقايق أو لما ترجع الشبكة، تغيّر الربط أو الإعداد ⇒ الحين).
    /// [force] = «حدّث المعرض».
    func prepare(_ p: Performer, model: AppModel, force: Bool = false) async {
        let pid = p.id
        // طلبين لنفس الممثلة ما يجمعون مرتين: الثاني يستنى نتيجة الأول
        while let t = prepTasks[pid] { await t.value; if !force { return } }
        let t = Task { await collect(p, model: model, force: force); prepTasks[pid] = nil }
        prepTasks[pid] = t
        await t.value
    }

    private func collect(_ p0: Performer, model: AppModel, force: Bool) async {
        await loadDisk()
        let pid = p0.id, p = model.performer(pid) ?? p0
        if sources[pid] == nil {
            let got = await Task.detached(priority: .utility) { Self.readSources(pid) }.value
            sources[pid] = got; revision += 1
        }
        if force { downUntil = [:]; photoFailed = [:] }
        let st = settings(model), now = nowMs()
        let noStash = Net.shared.keys(.stash).isEmpty, noTpdb = Net.shared.keys(.tpdb).isEmpty
        let plans = mediaSourcePlans(p, settings: st)
        var dropped = false
        for q in plans { if sources[pid]?[q.name]?.retain(q.recs) == true { dropped = true }; if !q.enabled { sources[pid]?[q.name]?.clearFailure() } }
        if dropped { revision += 1; saveSources(pid, limitMB: st.cacheMB) }
        // بدون مفتاح ما نطلب (وأول ما ينضاف المفتاح ينطلب على طول)
        let due = plans.filter { q in
            q.enabled && !(noStash && (q.name == "stash" || q.name == "work")) && !(noTpdb && q.name == "tpdb")
                && (sources[pid]?[q.name] ?? MediaSourceState()).due(sig: q.sig, now: now, force: force)
        }
        guard !due.isEmpty, !(st.wifiOnly && !NetPath.shared.wifi) else { return }
        collecting.insert(pid); defer { collecting.remove(pid) }
        let ytKey = Keychain.get("vkte_yt"), works = p.works
        await withTaskGroup(of: (MediaSourcePlan, MediaFetch).self) { g in
            for q in due {
                g.addTask {
                    switch q.name {
                    case "stash": return (q, await RatingMediaCollector.stash(q.recs))
                    case "tpdb": return (q, await RatingMediaCollector.tpdb(q.recs))
                    case "work": return (q, await RatingMediaCollector.soloWorks(stashId: q.recs.first ?? "", works: works))
                    default: return (q, await RatingMediaCollector.youtube(names: q.recs, apiKey: ytKey))
                    }
                }
            }
            // كل مصدر يظهر أول ما يوصل
            while let (q, r) = await g.next() {
                var s = sources[pid]?[q.name] ?? MediaSourceState()
                s.apply(r, sig: q.sig, now: nowMs())
                sources[pid, default: [:]][q.name] = s
                settled.remove(pid); revision += 1
            }
        }
        saveSources(pid, limitMB: st.cacheMB)
    }

    @ObservationIgnored private var merged: [String: (p: Performer, rev: Int, list: [MediaItem])] = [:]
    /// كل وسائطها: مكتبتك من سجلها الحالي + آخر نتائج المصادر.
    func items(_ p: Performer) -> [MediaItem] {
        let src = sources[p.id] ?? [:], rev = revision
        if let m = merged[p.id], m.rev == rev, m.p == p { return m.list }
        let remote = ["stash", "tpdb", "work", "youtube"].flatMap { src[$0]?.items ?? [] }
        let l = mergeMedia(library: RatingMediaCollector.library(p), remote: remote)
        if merged.count > 12 { merged = [:] }
        merged[p.id] = (p, rev, l)
        return l
    }

    // MARK: المعرض

    func subject(_ p: Performer) -> MediaSubject { MediaSubject(p) }

    private struct Plan { var p: Performer; var rev: Int; var st: RatingSettings; var out: [String: Gallery] }
    @ObservationIgnored private var plans: [String: Plan] = [:]
    @ObservationIgnored private var shown: [String: [String: [String]]] = [:]
    @ObservationIgnored private var avoid: [String: [String: Set<String>]] = [:]
    @ObservationIgnored private var seenAtStart: [String: [String: Int64]] = [:]

    /// صفحة تقييم جديدة: توزيع جديد، و«اللي انعرض قريب» ينحسب من هنا (ما يتغيّر التوزيع وأنت تقيّم).
    func beginSession(_ pid: String, model: AppModel) {
        shown[pid] = nil; avoid[pid] = nil; seenAtStart[pid] = seen(pid, model); flagsStale.insert(pid)
        plans = plans.filter { !$0.key.hasPrefix(pid + "|") }
    }
    /// اللي معروض الحين في المعيار يبقى مكانه لما يكمّل الفحص.
    func hold(_ pid: String, criterion: String, _ ids: [String]) { if !ids.isEmpty { shown[pid, default: [:]][criterion] = ids } }

    /// معرض معيار من توزيع صورها على [among] (كل معايير الصفحة). ينحسب مرة وحدة لكل تغيير.
    func gallery(_ p: Performer, criterion: String, among: [String], model: AppModel) -> Gallery {
        let rev = revision, st = settings(model), key = p.id + "|" + among.joined(separator: ",")
        if let c = plans[key], c.rev == rev, c.st == st, c.p == p { return c.out[criterion] ?? Gallery() }
        let blk = model.store.kv("rt_block"), bad = flagged[p.id] ?? [], all = items(p)
        var rq = GalleryRequest()
        rq.criteria = among
        if let s = seenAtStart[p.id] { rq.seen = s } else { let s = seen(p.id, model); seenAtStart[p.id] = s; rq.seen = s }
        rq.locked = shown[p.id] ?? [:]; rq.avoid = avoid[p.id] ?? [:]
        rq.blocked = Set((blk?["ids"]?.array ?? []).compactMap { $0.string })
        rq.blockedHashes = (blk?["h"]?.array ?? []).compactMap { $0.string.flatMap { UInt64($0, radix: 16) } }
        // صور ما قدرنا نحمّلها (المصدر محجوب) ما تنعدّ «باقي تنفحص»
        let done = settled.contains(p.id)
        rq.unreachable = Set(all.filter { $0.kind == .photo && analyses[$0.id] == nil && (done || !loadable($0, st)) }.map(\.id))
        var out = allocateGalleries(items: bad.isEmpty ? all : all.filter { !bad.contains($0.url) }, analyses: analyses, subject: subject(p), feedback: p.mediaFeedback, settings: st, request: rq)
        let nBad = bad.isEmpty ? 0 : all.filter { bad.contains($0.url) }.count
        if nBad > 0 { for k in among { out[k]?.rejected[.flagged] = nBad } }
        if plans.count > 8 { plans = [:] }
        plans[key] = Plan(p: p, rev: rev, st: st, out: out)
        return out[criterion] ?? Gallery()
    }

    /// «غيّر الصور»: صور ثانية لهذا المعيار (المعايير اللي شفتها ما تتغير). false = ما فيه غيرها.
    func reshuffle(_ p: Performer, criterion: String, among: [String], model: AppModel) -> Bool {
        let g = gallery(p, criterion: criterion, among: among, model: model)
        let cur = Set(g.photos.filter { !$0.pinned }.map(\.id)), vids = g.videos.map(\.id)
        shown[p.id, default: [:]][criterion] = vids
        avoid[p.id, default: [:]][criterion, default: []].formUnion(cur)
        revision += 1
        func fresh() -> Bool { gallery(p, criterion: criterion, among: among, model: model).photos.contains { !$0.pinned && !cur.contains($0.id) } }
        if fresh() { return true }
        // شفت كل اللي يناسبه: نبدأ الدورة من جديد
        avoid[p.id]?[criterion] = cur; revision += 1
        return fresh()
    }

    /// مضيف فشل تحميل صوره (غالبًا محجوب بدون VPN) ⇒ نوقف نحاول فيه 10 دقايق.
    @ObservationIgnored private var hostFails: [String: Int] = [:]
    private(set) var downUntil: [String: Date] = [:]
    /// صورة وحدة ما تحمّلت (انحذفت مثلًا): ما نعيدها قبل 10 دقايق.
    @ObservationIgnored private var photoFailed: [String: Date] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    /// صور «مراجعة البيانات» قالت إنها مو لها أو عند ممثلة ثانية (لكل ممثلة).
    private(set) var flagged: [String: Set<String>] = [:]
    @ObservationIgnored private var flagsStale: Set<String> = []
    func needsFlags(_ pid: String) -> Bool { flagged[pid] == nil || flagsStale.contains(pid) }

    static func host(_ u: String) -> String { u.hasPrefix("file:") ? "local" : (URL(string: u)?.host ?? "") }
    func hostDown(_ u: String) -> Bool { let h = Self.host(u); return h != "local" && (downUntil[h].map { $0 > Date() } ?? false) }
    private func loadable(_ m: MediaItem, _ st: RatingSettings) -> Bool {
        if m.url.hasPrefix("file:") { return photoFailed[m.id] == nil }
        return !hostDown(m.url) && !(photoFailed[m.id].map { $0 > Date() } ?? false) && !(st.wifiOnly && !NetPath.shared.wifi)
    }
    /// فيه مصدر ما نقدر نوصله الحين؟
    func sourcesUnreachable(_ p: Performer) -> Bool {
        let s = sources[p.id] ?? [:]
        return s["stash"]?.failing == true || s["tpdb"]?.failing == true || (!downUntil.isEmpty && items(p).contains { hostDown($0.url) })
    }
    /// شي فشل ونقدر نعيده بعد شوي؟
    func needsRetry(_ p: Performer) -> Bool { sourcesUnreachable(p) || (sources[p.id] ?? [:]).values.contains(where: \.failing) }

    // MARK: التحليل — عامل واحد لكل ممثلة (صورتين بالمرة)، والمعيار المفتوح أول

    @ObservationIgnored private var pumping: Set<String> = []
    @ObservationIgnored private var watchers: [String: Int] = [:]
    @ObservationIgnored private var focusOn: [String: String] = [:]
    @ObservationIgnored private var budget: [String: Int] = [:]

    /// يحلّل صورها اللي ما تحللت (التحليل لكل صورة، مو لكل معيار)، ويوقف لو قفلت الصفحة.
    /// فشل التحميل (نت/حجب) ما ينحفظ كنتيجة: نرجع نحاول بعدين.
    func analyze(_ p: Performer, criterion: String, model: AppModel, limit: Int = 150) async {
        await loadDisk()
        let pid = p.id
        focusOn[pid] = criterion
        budget[pid] = max(budget[pid] ?? 0, limit)
        watchers[pid, default: 0] += 1
        defer { watchers[pid, default: 1] -= 1 }
        if pumping.insert(pid).inserted { Task { await pump(p, model: model) } }
        while pumping.contains(pid), !Task.isCancelled { try? await Task.sleep(nanoseconds: 200_000_000) }
    }

    private func pending(_ p: Performer, model: AppModel) -> [MediaItem] {
        let st = settings(model), prof = CriterionProfile.of(focusOn[p.id] ?? ""), fb = p.mediaFeedback, subj = subject(p), bad = flagged[p.id] ?? []
        let l = items(p).filter { $0.kind == .photo && analyses[$0.id] == nil && !bad.contains($0.url) && loadable($0, st) && hardReject($0, subj, fb, criterion: "", settings: st) == nil }
        func rank(_ m: MediaItem) -> Int { (m.url.hasPrefix("file:") ? 4 : 0) + (prof.types.isDisjoint(with: m.types) ? 0 : 2) + (m.source == "library" ? 1 : 0) }
        return l.enumerated().sorted { a, b in let x = rank(a.element), y = rank(b.element); return x != y ? x > y : a.offset < b.offset }.map(\.element)
    }

    private func pump(_ p0: Performer, model: AppModel) async {
        let pid = p0.id, store = model.store
        var queue: [MediaItem] = [], key = "", lastBump = Date.distantPast
        await withTaskGroup(of: (MediaItem, MediaAnalysis?).self) { g in
            var running = 0
            while true {
                while running < 2, watchers[pid, default: 0] > 0, budget[pid, default: 0] > 0 {
                    let p = model.performer(pid) ?? p0
                    let k = "\(focusOn[pid] ?? "")|\(items(p).count)|\(netEpoch)"
                    if k != key { queue = pending(p, model: model).reversed(); key = k }
                    guard let m = queue.popLast() else { break }
                    if analyses[m.id] != nil || inFlight.contains(m.id) || hostDown(m.url) { continue }
                    inFlight.insert(m.id); running += 1; analyzingCount += 1; budget[pid, default: 1] -= 1
                    g.addTask {
                        guard let img = await ImageLoader.load(m.url, px: 768, store: store, priority: .low) else { return (m, nil) }
                        return (m, await Task.detached(priority: .utility) {
                            var a = MediaAnalyzer.analyze(img)
                            // الحجم الأصلي لصورة الجهاز (التحليل على نسخة مصغّرة)
                            if m.url.hasPrefix("file:"), let u = store.photoURL(m.url), let s = MediaAnalyzer.fileSize(u) { a.w = s.0; a.h = s.1 }
                            return a
                        }.value)
                    }
                }
                guard running > 0, let (m, a) = await g.next() else { break }
                running -= 1; analyzingCount -= 1; inFlight.remove(m.id)
                let h = Self.host(m.url)
                if let a { analyses[m.id] = a; hostFails[h] = 0 }
                else {
                    photoFailed[m.id] = Date().addingTimeInterval(600)
                    if h != "local" {
                        hostFails[h, default: 0] += 1
                        if hostFails[h, default: 0] >= 3 { downUntil[h] = Date().addingTimeInterval(600); hostFails[h] = 0 }
                    }
                }
                // المعارض ما تنحسب مع كل صورة: مرة كل ثانية تقريبًا
                if Date().timeIntervalSince(lastBump) > 0.9 { lastBump = Date(); revision += 1 }
            }
        }
        if watchers[pid, default: 0] > 0 { settled.insert(pid) }
        budget[pid] = nil
        pumping.remove(pid)
        revision += 1
        scheduleSave()
    }

    /// يحسب صور «مراجعة البيانات» الغلط لها (بالخلفية).
    func refreshFlags(_ p: Performer, model: AppModel) async {
        let lib = model.performers, odd = loadFaceOdd(model), pid = p.id
        let bad: Set<String> = await Task.detached(priority: .utility) {
            var s = Set<String>()
            for i in reviewIssues(lib, faceOdd: odd) where i.performerId == pid && !i.photo.isEmpty {
                if i.kind == .foreignPhoto || i.kind == .sharedPhoto || i.kind == .faceMismatch { s.insert(i.photo) }
            }
            // صورة من المصدر موجودة عند ممثلة ثانية بمكتبتك ومو عندها ⇒ غالبًا مو لها
            let mine = Set(lib.first { $0.id == pid }?.photos ?? [])
            for o in lib where o.id != pid { for u in o.photos where u.hasPrefix("https://") && !mine.contains(u) { s.insert(u) } }
            return s
        }.value
        flagged[pid] = bad; flagsStale.remove(pid)
        revision += 1
    }

    // MARK: اللي انعرض (محلي: kv rt_seen)

    func seen(_ pid: String, _ m: AppModel) -> [String: Int64] {
        ((m.store.kv("rt_seen")?[pid]?.object) ?? [:]).compactMapValues { $0.number.map { Int64($0) } }
    }
    func markSeen(_ ids: [String], pid: String, model: AppModel) {
        guard !ids.isEmpty else { return }
        var all = model.store.kv("rt_seen")?.object ?? [:]
        var mine = all[pid]?.object ?? [:]
        let now = nowMs()
        for id in ids { mine[id] = .int(now) }
        if mine.count > 300 { mine = Dictionary(uniqueKeysWithValues: mine.sorted { ($0.value.number ?? 0) > ($1.value.number ?? 0) }.prefix(300).map { ($0.key, $0.value) }) }
        all[pid] = .object(mine)
        if all.count > 400 { all = Dictionary(uniqueKeysWithValues: all.filter { $0.key != pid }.prefix(399).map { ($0.key, $0.value) } + [(pid, .object(mine))]) }
        try? model.store.setKV("rt_seen", .object(all))
    }

    // MARK: اختياراتك على المعرض

    func pin(_ item: MediaItem, criterion: String, _ p: Performer, model: AppModel) {
        guard var cur = model.performer(p.id) else { return }
        var f = cur.mediaFeedback; f.pin(item.id, criterion); cur = cur.with(mediaFeedback: f)
        model.save(cur); revision += 1
    }
    func unpin(_ item: MediaItem, criterion: String, _ p: Performer, model: AppModel) {
        guard var cur = model.performer(p.id) else { return }
        var f = cur.mediaFeedback; f.unpin(item.id, criterion); cur = cur.with(mediaFeedback: f)
        model.save(cur); revision += 1
    }
    /// استبعاد بنوعه. «مكرر» يستبعد معه كل النسخ المتطابقة، و«ما أبغى أشوفه» يحظره من كل المعارض.
    /// يرجع كل اللي انستبعد (عشان «تراجع» يرجّعها كلها).
    @discardableResult
    func exclude(_ item: MediaItem, _ kind: MediaFeedbackKind, criterion: String, _ p: Performer, model: AppModel) -> [String] {
        guard var cur = model.performer(p.id) else { return [] }
        var ids = [item.id]
        var f = cur.mediaFeedback
        let a = analyses[item.id]
        f.exclude(item.id, kind, criterion: criterion, hash: a?.dh ?? "")
        if kind == .duplicate, let a {
            for o in items(cur) where o.id != item.id { if let b = analyses[o.id], sameImage(a, b) { f.exclude(o.id, .duplicate, criterion: criterion); ids.append(o.id) } }
        }
        if kind == .never {
            var blk = model.store.kv("rt_block")?.object ?? [:]
            var blocked = (blk["ids"]?.array ?? []).compactMap { $0.string }; if !blocked.contains(item.id) { blocked.append(item.id) }
            var hs = (blk["h"]?.array ?? []).compactMap { $0.string }; if let h = a?.dh, !h.isEmpty, !hs.contains(h) { hs.append(h) }
            blk["ids"] = .array(blocked.suffix(2000).map { .string($0) }); blk["h"] = .array(hs.suffix(2000).map { .string($0) })
            try? model.store.setKV("rt_block", .object(blk))
        }
        cur = cur.with(mediaFeedback: f)
        model.save(cur); revision += 1
        return ids
    }
    func restore(_ ids: [String], _ p: Performer, model: AppModel) {
        guard var cur = model.performer(p.id) else { return }
        var f = cur.mediaFeedback
        let unverified = Set(items(cur).filter { !$0.verified }.map(\.id))
        for id in ids {
            let why = f.excluded[id] ?? ""
            f.restore(id, hash: analyses[id]?.dh ?? "")
            // بصمتها مو معروفة (التحليل انمسح): نعلّمها مؤكدة عشان ما ترجع تنرفض بالبصمة
            if analyses[id] == nil, !unverified.contains(id), why == MediaFeedbackKind.notHer.rawValue || why == MediaFeedbackKind.never.rawValue { f.confirm(id) }
        }
        cur = cur.with(mediaFeedback: f)
        model.save(cur)
        if var blk = model.store.kv("rt_block")?.object {
            let hs = Set(ids.compactMap { analyses[$0]?.dh })
            blk["ids"] = .array((blk["ids"]?.array ?? []).filter { !ids.contains($0.string ?? "") })
            blk["h"] = .array((blk["h"]?.array ?? []).filter { !hs.contains($0.string ?? "") })
            try? model.store.setKV("rt_block", .object(blk))
        }
        revision += 1
    }
    func confirm(_ id: String, _ p: Performer, model: AppModel) {
        guard var cur = model.performer(p.id) else { return }
        var f = cur.mediaFeedback; f.confirm(id); cur = cur.with(mediaFeedback: f)
        model.save(cur); revision += 1
    }

    func item(_ p: Performer, _ id: String) -> MediaItem? { items(p).first { $0.id == id } }

    // MARK: التخزين

    func cacheSize() -> Int {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    /// يمسح الذاكرة المؤقتة بس (التقييمات والملاحظات والتثبيتات والاستبعادات تبقى في سجلاتها).
    func clearCache() {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) }
        saveTask?.cancel()
        analyses = [:]; sources = [:]; settled = []; revision += 1
    }
}
