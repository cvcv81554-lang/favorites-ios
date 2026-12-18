import SwiftUI
import Vision
import Network
import FavCore

// محرك وسائط التقييم في التطبيق: يجمع من المصادر (FavCore.RatingMediaCollector)، يحلّل الصور على الجهاز (Vision)،
// يحفظ النتائج مؤقتًا، ويبني معرض كل معيار (FavCore.selectGallery). التحليل بالخلفية، صورتين بالمرة، وما يعلّق الواجهة.

/// تحليل صورة على الجهاز: وجوه وزاويتها وجودتها، عدد الأشخاص، الإطار (وجه/نص/كامل)، الحدّة والإضاءة، والبصمة.
enum MediaAnalyzer {
    static func analyze(_ img: UIImage) -> MediaAnalysis {
        var a = MediaAnalysis()
        guard let cg = img.cgImage else { a.ok = false; return a }
        a.w = cg.width; a.h = cg.height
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
        a.people = max(faces.count, humans)
        var full = false, half = false
        for obs in poseReq.results ?? [] {
            guard let pts = try? obs.recognizedPoints(.all) else { continue }
            func seen(_ j: VNHumanBodyPoseObservation.JointName) -> Bool { (pts[j]?.confidence ?? 0) > 0.3 }
            if seen(.leftAnkle) || seen(.rightAnkle) || (seen(.leftKnee) && seen(.rightKnee)) { full = true }
            if seen(.leftHip) || seen(.rightHip) { half = true }
        }
        if full { a.frame = "full" }
        else if half { a.frame = "half" }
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

    static func orientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .up; case .down: return .down; case .left: return .left; case .right: return .right
        case .upMirrored: return .upMirrored; case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored; case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

/// هل الاتصال الحالي Wi‑Fi؟ (لإعداد «التحميل على Wi‑Fi بس»)
final class NetPath: @unchecked Sendable {
    static let shared = NetPath()
    private let mon = NWPathMonitor()
    private(set) var wifi = true
    private init() {
        mon.pathUpdateHandler = { [weak self] p in self?.wifi = p.usesInterfaceType(.wifi) || p.usesInterfaceType(.wiredEthernet) || !p.isExpensive }
        mon.start(queue: DispatchQueue(label: "netpath"))
    }
}

@MainActor @Observable
final class RatingMediaEngine {
    static let shared = RatingMediaEngine()

    private(set) var items: [String: [MediaItem]] = [:]
    private(set) var collecting: Set<String> = []
    private(set) var analyses: [String: MediaAnalysis] = [:]
    private(set) var analyzingCount = 0
    /// يزيد كل ما تغيّر شي (المعارض تعيد الاختيار).
    private(set) var revision = 0
    private var loadedDisk = false
    private var saveTask: Task<Void, Never>?
    private var collectedAt: [String: Date] = [:]

    nonisolated static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("RatingMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func settings(_ m: AppModel) -> RatingSettings { RatingSettings(m.store.kv("rt_settings")) }

    // MARK: الذاكرة على القرص

    private func loadDisk() async {
        guard !loadedDisk else { return }
        loadedDisk = true
        let url = Self.dir.appendingPathComponent("analysis.json")
        let got: [String: MediaAnalysis] = await Task.detached(priority: .utility) {
            guard let d = try? Data(contentsOf: url) else { return [:] }
            return (try? JSONDecoder().decode([String: MediaAnalysis].self, from: d)) ?? [:]
        }.value
        for (k, v) in got where v.v == MediaAnalysis.version && analyses[k] == nil { analyses[k] = v }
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

    private func itemsFile(_ pid: String) -> URL { Self.dir.appendingPathComponent("items-\(stableKey(pid)).json") }

    // MARK: الجمع

    /// يجهّز وسائط الممثلة (من الذاكرة لو عمرها أقل من 7 أيام، وإلا من المصادر). [force] = «حدّث المعرض».
    func prepare(_ p: Performer, model: AppModel, force: Bool = false) async {
        await loadDisk()
        let pid = p.id
        guard !collecting.contains(pid) else { return }
        collecting.insert(pid); defer { collecting.remove(pid) }   // من أول سطر: طلبين لنفس الممثلة ما يجمعون مرتين
        if !force, items[pid] != nil, let t = collectedAt[pid], Date().timeIntervalSince(t) < 7 * 86400 { return }
        if !force, items[pid] == nil {
            let f = itemsFile(pid)
            let cached: (Date, [MediaItem])? = await Task.detached(priority: .utility) {
                guard let d = try? Data(contentsOf: f), let l = try? JSONDecoder().decode([MediaItem].self, from: d),
                      let at = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
                return (at, l)
            }.value
            if let c = cached {
                let at = c.0
                items[pid] = merge(library: RatingMediaCollector.library(p), cached: c.1)
                collectedAt[pid] = at; revision += 1
                if Date().timeIntervalSince(at) < 7 * 86400 { return }
            }
        }
        let st = settings(model)
        items[pid] = merge(library: RatingMediaCollector.library(p), cached: items[pid] ?? [])
        revision += 1
        // صور مكتبتك تنفحص فورًا (ما تستنى المصادر — بدون VPN ممكن تاخذ وقت لين تفشل)
        Task { await self.refreshFlags(p, model: model); await self.analyzeAll(p, model: model) }
        if st.wifiOnly && !NetPath.shared.wifi { return }
        let names = ([p.name] + p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;"))).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.split(separator: " ").count >= 2 }
        let wrong = wrongRecordTags(p)
        let sIds = p.stashIds.filter { !wrong.contains("s:" + $0) }, tIds = p.pdbIds.filter { !wrong.contains("t:" + $0) }, works = p.works
        let ytKey = Keychain.get("vkte_yt")
        async let s = RatingMediaCollector.stash(sIds)
        async let t = RatingMediaCollector.tpdb(tIds)
        // المطفي من الإعدادات يرجع فاضي (بدون أي طلب)
        let wStash = st.workMedia ? (sIds.first ?? "") : "", yNames = st.youtube ? names : []
        async let w = RatingMediaCollector.soloWorks(stashId: wStash, works: works)
        async let y = RatingMediaCollector.youtube(names: yNames, apiKey: ytKey)
        let remote = await s + t + w + y
        // المصدر ما رجّع شي (انقطاع): نخلي آخر نتائج سليمة
        let keep = remote.isEmpty ? (items[pid] ?? []).filter { $0.source != "library" } : remote
        let all = merge(library: RatingMediaCollector.library(p), cached: keep)
        items[pid] = all
        collectedAt[pid] = Date()
        revision += 1
        let f = itemsFile(pid), save = all.filter { $0.source != "library" }
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(save) { try? d.write(to: f, options: .atomic) } }
    }

    private func merge(library: [MediaItem], cached: [MediaItem]) -> [MediaItem] {
        var seen = Set<String>(), seenURL = Set<String>()
        return (library + cached.filter { $0.source != "library" }).filter { seen.insert($0.id).inserted && seenURL.insert($0.url).inserted }
    }

    // MARK: المعرض

    func subject(_ p: Performer) -> MediaSubject { MediaSubject(p) }

    func gallery(_ p: Performer, criterion: String, model: AppModel, used: Set<String> = []) -> Gallery {
        let blk = model.store.kv("rt_block")
        let blockedIds = Set((blk?["ids"]?.array ?? []).compactMap { $0.string })
        let blockedH = (blk?["h"]?.array ?? []).compactMap { $0.string.flatMap { UInt64($0, radix: 16) } }
        let bad = flagged[p.id] ?? []
        var g = selectGallery(items: (items[p.id] ?? []).filter { !bad.contains($0.url) }, analyses: analyses, subject: subject(p), feedback: p.mediaFeedback,
                             criterion: criterion, settings: settings(model), seen: seen(p.id, model), used: used,
                             blocked: blockedIds, blockedHashes: blockedH)
        let nBad = (items[p.id] ?? []).filter { bad.contains($0.url) }.count
        if nBad > 0 { g.rejected[.flagged] = nBad }
        // صور ما قدرنا نحمّلها (المصدر محجوب) ما تنعدّ «باقي تنفحص»
        let down = (items[p.id] ?? []).filter { $0.kind == .photo && analyses[$0.id] == nil && hostDown($0.url) }.count
        g.pendingAnalysis = max(0, g.pendingAnalysis - down)
        return g
    }

    /// مضيف فشل تحميل صوره (غالبًا محجوب بدون VPN) ⇒ نوقف نحاول فيه 10 دقايق.
    private var hostFails: [String: Int] = [:]
    private(set) var downUntil: [String: Date] = [:]
    private var inFlight: Set<String> = []
    /// صور «مراجعة البيانات» قالت إنها مو لها أو عند ممثلة ثانية (لكل ممثلة).
    private(set) var flagged: [String: Set<String>] = [:]

    static func host(_ u: String) -> String { u.hasPrefix("file:") ? "local" : (URL(string: u)?.host ?? "") }
    func hostDown(_ u: String) -> Bool { let h = Self.host(u); return h != "local" && (downUntil[h].map { $0 > Date() } ?? false) }
    /// فيه مصدر ما نقدر نوصله الحين؟
    func sourcesUnreachable(_ pid: String) -> Bool {
        (items[pid] ?? []).contains { $0.source != "library" && hostDown($0.url) }
            || (items[pid] ?? []).contains { $0.source == "library" && $0.url.hasPrefix("https://") && hostDown($0.url) }
    }

    /// يحلّل الصور اللي ما تحللت (الأقرب للمعيار أول، وصور الجهاز قبل اللي تحتاج نت). صورتين بالمرة.
    /// فشل التحميل (نت/حجب) ما ينحفظ كنتيجة: نرجع نحاول بعدين.
    func analyze(_ p: Performer, criterion: String, model: AppModel, limit: Int = 24) async {
        let st = settings(model)
        let prof = CriterionProfile.of(criterion)
        let fb = p.mediaFeedback, subj = subject(p)
        let todo = (items[p.id] ?? []).filter { $0.kind == .photo && analyses[$0.id] == nil && !inFlight.contains($0.id) && !hostDown($0.url)
                && hardReject($0, subj, fb, criterion: criterion, settings: st) == nil }
            .sorted { a, b in
                let la = a.url.hasPrefix("file:") ? 1 : 0, lb = b.url.hasPrefix("file:") ? 1 : 0
                if la != lb { return la > lb }
                let ra = prof.types.isDisjoint(with: a.types) ? 0 : 1, rb = prof.types.isDisjoint(with: b.types) ? 0 : 1
                return ra != rb ? ra > rb : (a.source == "library" && b.source != "library")
            }
            .prefix(limit)
        guard !todo.isEmpty else { return }
        let store = model.store
        let list = Array(todo)
        for m in list { inFlight.insert(m.id) }
        defer { for m in list { inFlight.remove(m.id) } }
        var it = list.makeIterator()
        await withTaskGroup(of: (String, String, MediaAnalysis?).self) { g in
            // بدون لمس خصائص المحرك هنا (الدالة الداخلية مو على الـ MainActor)
            func add() -> Bool {
                guard let m = it.next() else { return false }
                let url = m.url, id = m.id
                g.addTask {
                    guard let img = await ImageLoader.load(url, px: 768, store: store, priority: .low) else { return (id, url, nil) }
                    let a = await Task.detached(priority: .utility) { MediaAnalyzer.analyze(img) }.value
                    return (id, url, a)
                }
                return true
            }
            if add() { analyzingCount += 1 }
            if add() { analyzingCount += 1 }
            while let r = await g.next() {
                analyzingCount = max(0, analyzingCount - 1)
                let h = Self.host(r.1)
                if let a = r.2 {
                    analyses[r.0] = a
                    hostFails[h] = 0
                    revision += 1
                } else if h != "local" {
                    hostFails[h, default: 0] += 1
                    if hostFails[h, default: 0] >= 3 { downUntil[h] = Date().addingTimeInterval(600); hostFails[h] = 0; revision += 1 }
                }
                if Task.isCancelled { break }
                // المضيف صار محجوب: نتخطى صوره الباقية
                var added = false
                while !added, let peek = nextPending(&it) { if !hostDown(peek.url) { added = true; let url = peek.url, id = peek.id
                    g.addTask {
                        guard let img = await ImageLoader.load(url, px: 768, store: store, priority: .low) else { return (id, url, nil) }
                        let a = await Task.detached(priority: .utility) { MediaAnalyzer.analyze(img) }.value
                        return (id, url, a)
                    }
                    analyzingCount += 1 } }
            }
        }
        analyzingCount = 0
        scheduleSave()
    }

    private func nextPending(_ it: inout IndexingIterator<[MediaItem]>) -> MediaItem? { it.next() }

    /// يحلّل كل صورها مرة وحدة (التحليل لكل صورة، مو لكل معيار) — عشان كل معيار يلقى صوره.
    func analyzeAll(_ p: Performer, model: AppModel) async {
        await analyze(p, criterion: "", model: model, limit: 150)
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
        flagged[pid] = bad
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
        if all.count > 400 { all = Dictionary(uniqueKeysWithValues: all.prefix(400).map { ($0.key, $0.value) }) }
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
    func exclude(_ item: MediaItem, _ kind: MediaFeedbackKind, criterion: String, _ p: Performer, model: AppModel) {
        guard var cur = model.performer(p.id) else { return }
        var f = cur.mediaFeedback
        let a = analyses[item.id]
        f.exclude(item.id, kind, criterion: criterion, hash: a?.dh ?? "")
        if kind == .duplicate, let a {
            for o in items[p.id] ?? [] where o.id != item.id { if let b = analyses[o.id], sameImage(a, b) { f.exclude(o.id, .duplicate, criterion: criterion) } }
        }
        if kind == .never {
            var blk = model.store.kv("rt_block")?.object ?? [:]
            var ids = (blk["ids"]?.array ?? []).compactMap { $0.string }; if !ids.contains(item.id) { ids.append(item.id) }
            var hs = (blk["h"]?.array ?? []).compactMap { $0.string }; if let h = a?.dh, !h.isEmpty, !hs.contains(h) { hs.append(h) }
            blk["ids"] = .array(ids.suffix(2000).map { .string($0) }); blk["h"] = .array(hs.suffix(2000).map { .string($0) })
            try? model.store.setKV("rt_block", .object(blk))
        }
        cur = cur.with(mediaFeedback: f)
        model.save(cur); revision += 1
    }
    func restore(_ id: String, _ p: Performer, model: AppModel) {
        guard var cur = model.performer(p.id) else { return }
        var f = cur.mediaFeedback; f.restore(id, hash: analyses[id]?.dh ?? ""); cur = cur.with(mediaFeedback: f)
        model.save(cur)
        if var blk = model.store.kv("rt_block")?.object {
            blk["ids"] = .array((blk["ids"]?.array ?? []).filter { $0.string != id })
            if let h = analyses[id]?.dh { blk["h"] = .array((blk["h"]?.array ?? []).filter { $0.string != h }) }
            try? model.store.setKV("rt_block", .object(blk))
        }
        revision += 1
    }
    func confirm(_ id: String, _ p: Performer, model: AppModel) {
        guard var cur = model.performer(p.id) else { return }
        var f = cur.mediaFeedback; f.confirm(id); cur = cur.with(mediaFeedback: f)
        model.save(cur); revision += 1
    }

    func item(_ pid: String, _ id: String) -> MediaItem? { items[pid]?.first { $0.id == id } }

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
        analyses = [:]; items = [:]; collectedAt = [:]; revision += 1
    }
}
