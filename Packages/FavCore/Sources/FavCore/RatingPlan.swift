import Foundation

// توزيع صور ومقاطع الممثلة على كل المعايير مرة وحدة (بدل ما يختار كل معيار لحاله نفس الصور).
// النتيجة ثابتة لنفس المدخلات، والمعيار اللي انفتح تبقى صوره مكانها لما يكمّل الفحص (locked).

public struct GalleryRequest: Sendable {
    /// المعايير المعروضة في هذي الصفحة (التوزيع بينها).
    public var criteria: [String] = ratingCriteriaOrder
    /// آخر مرة انعرض فيها كل وسيط (ms) — لقطة من بداية الجلسة.
    public var seen: [String: Int64] = [:]
    /// اللي معروض الحين في كل معيار انفتح: يبقى مكانه.
    public var locked: [String: [String]] = [:]
    /// «غيّر الصور»: ما ترجع لهذا المعيار إلا لو ما فيه غيرها.
    public var avoid: [String: Set<String>] = [:]
    public var blocked: Set<String> = []
    public var blockedHashes: [UInt64] = []
    /// صور ما نقدر نحمّلها الحين: ما تنعدّ «باقي تنفحص».
    public var unreachable: Set<String> = []
    public var now: Int64 = nowMs()
    public init() {}
}

/// أقل عدد نعرضه قبل ما نسمح بتكرار صورة من معيار ثاني.
public let galleryMinShown = 4

private struct PlanPhoto { var item: MediaItem; var a: MediaAnalysis; var hash: UInt64?; var mirror: UInt64? }

public func allocateGalleries(items: [MediaItem], analyses: [String: MediaAnalysis], subject: MediaSubject, feedback fb: MediaFeedback,
                              settings: RatingSettings, request rq: GalleryRequest = GalleryRequest()) -> [String: Gallery] {
    let crits = rq.criteria, nC = crits.count
    guard nC > 0 else { return [:] }
    let profs = crits.map(CriterionProfile.of)
    var common = Gallery(); common.candidates = items.count; common.criteria = nC
    let exHashes = fb.hashes.compactMap { UInt64($0, radix: 16) } + rq.blockedHashes

    // 1) القبول العام (العمر والهوية والصريح والإعدادات والاستبعاد) — مرة وحدة لكل وسيط
    var photos: [PlanPhoto] = [], waiting: [MediaItem] = [], videos: [MediaItem] = []
    for m in items {
        if let r = hardReject(m, subject, fb, criterion: "", settings: settings, blocked: rq.blocked) {
            if r == .identity { common.review.append(m) }
            common.rejected[r, default: 0] += 1; continue
        }
        guard m.kind == .photo else { videos.append(m); continue }
        guard let a = analyses[m.id] else { waiting.append(m); continue }
        let h = a.hash
        // «رجّعها» تأكيد منك: ما نرفضها بالبصمة مرة ثانية
        if let h, !fb.confirmed.contains(m.id), exHashes.contains(where: { hamming($0, h) <= 6 }) { common.rejected[.excluded, default: 0] += 1; continue }
        photos.append(PlanPhoto(item: m, a: a, hash: h, mirror: a.hashMirror))
    }
    photos.sort { x, y in x.a.quality != y.a.quality ? x.a.quality > y.a.quality : x.item.id < y.item.id }

    // 2) النسخ المتطابقة مجموعة وحدة (الأوضح أول)
    var groups: [[Int]] = [], heads: [Int] = [], groupOf: [String: Int] = [:]
    for (i, p) in photos.enumerated() {
        var g = -1
        if let h = p.hash {
            for (gi, k) in heads.enumerated() {
                let o = photos[k]
                if let x = o.hash, hamming(x, h) <= 6 { g = gi; break }
                if let x = o.hash, let hm = p.mirror, hamming(x, hm) <= 6 { g = gi; break }
                if let xm = o.mirror, hamming(xm, h) <= 6 { g = gi; break }
            }
        }
        if g < 0 { g = groups.count; groups.append([]); heads.append(i) }
        groups[g].append(i); groupOf[p.item.id] = g
    }
    let nG = groups.count
    let photoAt = Dictionary(photos.enumerated().map { ($0.element.item.id, $0.offset) }, uniquingKeysWith: { a, _ in a })

    // 3) درجة كل مجموعة لكل معيار
    let none = -Double.infinity
    var score = [[Double]](repeating: [Double](repeating: none, count: nG), count: nC)
    var soft = [[Bool]](repeating: [Bool](repeating: false, count: nG), count: nC)
    var chosen = [[Int]](repeating: [Int](repeating: -1, count: nG), count: nC)
    var out = [Gallery](repeating: common, count: nC)
    for c in 0..<nC {
        let exC = Set(fb.excludedFrom[crits[c]] ?? [])
        for g in 0..<nG {
            if !exC.isEmpty, groups[g].contains(where: { exC.contains(photos[$0].item.id) }) { out[c].rejected[.excluded, default: 0] += groups[g].count; continue }
            for i in groups[g] {
                let p = photos[i]
                let rej = analysisReject(p.a, profs[c], p.item)
                if let rej, !(rej == .quality && p.a.ok) { out[c].rejected[rej, default: 0] += 1; continue }
                if rej != nil { out[c].rejected[.quality, default: 0] += 1 }
                if chosen[c][g] >= 0 {
                    if !soft[c][g] || rej != nil { if rej == nil { out[c].rejected[.duplicate, default: 0] += 1 }; continue }
                }
                var s = relevance(p.item, p.a, profs[c]) + p.a.quality * 0.6
                if let t = rq.seen[p.item.id] { s -= rq.now - t < 3 * 86_400_000 ? 0.45 : (rq.now - t < 14 * 86_400_000 ? 0.15 : 0) } else { s += 0.1 }
                if p.item.source == "library" { s += 0.05 }
                score[c][g] = s; soft[c][g] = rej != nil; chosen[c][g] = i
            }
        }
    }
    // أفضل درجتين لكل مجموعة: عشان ما ياخذ معيار صورة يحتاجها غيره أكثر
    var top1 = [Double](repeating: 0, count: nG), top2 = top1, topC = [Int](repeating: -1, count: nG)
    for g in 0..<nG {
        for c in 0..<nC where score[c][g] > none && !soft[c][g] {
            let s = score[c][g]
            if s > top1[g] { top2[g] = top1[g]; top1[g] = s; topC[g] = c } else if s > top2[g] { top2[g] = s }
        }
    }

    // 4) الاختيار
    let target = max(0, settings.photos), floorN = min(galleryMinShown, target)
    var used = [Int](repeating: 0, count: nG)
    var shownAs = [[String: Int]](repeating: [:], count: nG)
    var mine = [[Bool]](repeating: [Bool](repeating: false, count: nG), count: nC)
    var maxSim = [[Double]](repeating: [Double](repeating: 0, count: nG), count: nC)
    var picks = [[GalleryPick]](repeating: [], count: nC)
    var pickGroup = [[Int]](repeating: [], count: nC)
    func regionKey(_ c: Int, _ a: MediaAnalysis) -> String { profs[c].region.flatMap { a.regions[$0] == nil ? nil : $0 } ?? "whole" }
    func add(_ c: Int, _ g: Int, _ i: Int, pinned: Bool = false) {
        let p = photos[i]
        var x = GalleryPick(item: p.item, analysis: p.a, pinned: pinned)
        x.focus = profs[c].region.flatMap { p.a.regions[$0] }
        picks[c].append(x); pickGroup[c].append(g)
        mine[c][g] = true; used[g] += 1; shownAs[g][regionKey(c, p.a), default: 0] += 1
        for o in 0..<nG where score[c][o] > none && !mine[c][o] {
            maxSim[c][o] = max(maxSim[c][o], similarity(photos[chosen[c][o]], p, profs[c]))
        }
    }
    for c in 0..<nC {
        var pinnedWaiting = 0
        for id in fb.pins[crits[c]] ?? [] {
            if let i = photoAt[id], let g = groupOf[id] { if !mine[c][g] { add(c, g, i, pinned: true) } }
            else if let m = waiting.first(where: { $0.id == id }) { picks[c].append(GalleryPick(item: m, pinned: true)); pickGroup[c].append(-1); pinnedWaiting += rq.unreachable.contains(id) ? 0 : 1 }
        }
        out[c].pendingAnalysis = waiting.reduce(0) { $0 + (rq.unreachable.contains($1.id) ? 0 : 1) } - pinnedWaiting
    }
    for c in 0..<nC {
        for id in rq.locked[crits[c]] ?? [] where picks[c].count < target {
            if let i = photoAt[id], let g = groupOf[id], score[c][g] > none, !mine[c][g] { add(c, g, i) }
        }
    }
    func avoided(_ c: Int, _ g: Int) -> Bool {
        guard let a = rq.avoid[crits[c]], !a.isEmpty else { return false }
        return groups[g].contains { a.contains(photos[$0].item.id) }
    }
    // المعيار اللي صوره أقل يختار أول
    let supply = (0..<nC).map { c in (0..<nG).filter { score[c][$0] > none && !soft[c][$0] }.count }
    let order = (0..<nC).sorted { supply[$0] != supply[$1] ? supply[$0] < supply[$1] : $0 < $1 }
    let avoidMap = (0..<nC).map { c in (0..<nG).map { avoided(c, $0) } }
    // جولات: كل معيار صورة ما انعرضت في غيره
    for round in 0..<target {
        var any = false
        for c in order where picks[c].count <= round {
            var best = -1, bs = none
            for g in 0..<nG where used[g] == 0 && score[c][g] > none && !soft[c][g] && !avoidMap[c][g] {
                let other = max(0, topC[g] == c ? top2[g] : top1[g])
                let v = 0.7 * score[c][g] - 0.25 * other - 0.3 * maxSim[c][g]
                if v > bs { bs = v; best = g }
            }
            if best >= 0 { add(c, best, chosen[c][best]); any = true }
        }
        if !any && round >= (picks.map(\.count).max() ?? 0) { break }
    }
    // الصور ما كفّت: نكمّل لين 4 من أنسب صور المعايير الثانية (الأقل تكرارًا، ويفضّل منطقة ما انعرضت منها)
    for round in 0..<max(floorN, 1) {
        for c in order where picks[c].count <= round && picks[c].count < target {
            var best = -1, bs = none
            for allowWeak in [false, true] where best < 0 && (!allowWeak || picks[c].isEmpty) {
                for g in 0..<nG where !mine[c][g] && score[c][g] > none && soft[c][g] == allowWeak {
                    let k = regionKey(c, photos[chosen[c][g]].a)
                    let v = 0.7 * score[c][g] - 0.3 * maxSim[c][g] - 0.5 * Double(used[g]) - 0.35 * Double(shownAs[g][k] ?? 0) - (avoidMap[c][g] ? 1 : 0)
                    if v > bs { bs = v; best = g }
                }
            }
            if best >= 0 { add(c, best, chosen[c][best]) }
        }
    }
    for c in 0..<nC {
        out[c].photos = picks[c]
        out[c].reused = pickGroup[c].filter { $0 >= 0 && used[$0] > 1 }.count
    }

    // 5) المقاطع: كل مقطع لمعيار واحد، ويتكرر بس لو معيار بقى بدون ولا مقطع
    let clips = allocateClips(videos, crits: crits, profs: profs, feedback: fb, settings: settings, request: rq)
    for c in 0..<nC { out[c].videos = clips[c] }
    return Dictionary(uniqueKeysWithValues: zip(crits, out).map { ($0, $1) })
}

/// تشابه صورتين (0…1): البصمة، نفس التاريخ (نفس الجلسة)، نفس الزاوية.
private func similarity(_ a: PlanPhoto, _ b: PlanPhoto, _ prof: CriterionProfile) -> Double {
    var s = 0.0
    if let x = a.hash, let y = b.hash { s = max(s, 1 - Double(hamming(x, y)) / 32) }
    if !a.item.date.isEmpty && a.item.date == b.item.date { s = max(s, 0.6) }
    if prof.yawVariety, a.a.yaw != "-", a.a.yaw == b.a.yaw { s = max(s, 0.35) }
    if prof.viewVariety { let v = bodyView(a.item, a.a); if v != "-", v == bodyView(b.item, b.a) { s = max(s, 0.4) } }
    if a.item.source == "work" && b.item.source == "work" && a.item.title == b.item.title && !a.item.title.isEmpty { s = max(s, 0.8) }
    return s
}

private func allocateClips(_ videos: [MediaItem], crits: [String], profs: [CriterionProfile], feedback fb: MediaFeedback,
                           settings: RatingSettings, request rq: GalleryRequest) -> [[GalleryPick]] {
    let nC = crits.count, nV = videos.count
    var picks = [[GalleryPick]](repeating: [], count: nC)
    guard nV > 0 else { return picks }
    let none = -Double.infinity
    var score = [[Double]](repeating: [Double](repeating: none, count: nV), count: nC)
    for (v, m) in videos.enumerated() {
        let kind = m.kind == .youtube ? "youtube" : (m.source == "trailer" ? "trailer" : "video")
        let family = m.kind == .youtube ? clipFamily(m.title) : ""
        for c in 0..<nC where profs[c].videos.contains(kind) && !fb.isExcluded(m.id, criterion: crits[c]) {
            var s = 0.5 + (kind == "youtube" ? 0.2 : 0) + (m.duration > 0 && m.duration < 1200 ? 0.1 : 0)
            if !family.isEmpty && family == profs[c].clips { s += 0.3 }
            if let t = rq.seen[m.id], rq.now - t < 3 * 86_400_000 { s -= 0.4 }
            score[c][v] = s
        }
    }
    var used = [Int](repeating: 0, count: nV)
    func add(_ c: Int, _ v: Int, pinned: Bool = false) { picks[c].append(GalleryPick(item: videos[v], pinned: pinned)); used[v] += 1 }
    func has(_ c: Int, _ v: Int) -> Bool { picks[c].contains { $0.id == videos[v].id } }
    let target = max(0, settings.videos)
    for c in 0..<nC {
        let pins = Set(fb.pins[crits[c]] ?? [])
        for v in 0..<nV where pins.contains(videos[v].id) && score[c][v] > none { add(c, v, pinned: true) }
    }
    for c in 0..<nC {
        for id in rq.locked[crits[c]] ?? [] where picks[c].count < target {
            if let v = videos.firstIndex(where: { $0.id == id }), score[c][v] > none, !has(c, v) { add(c, v) }
        }
    }
    let supply = (0..<nC).map { c in score[c].filter { $0 > none }.count }
    let order = (0..<nC).filter { supply[$0] > 0 }.sorted { supply[$0] != supply[$1] ? supply[$0] < supply[$1] : $0 < $1 }
    for round in 0..<target {
        for c in order where picks[c].count <= round {
            var best = -1, bs = none
            for v in 0..<nV where used[v] == 0 && score[c][v] > bs { bs = score[c][v]; best = v }
            if best >= 0 { add(c, best) }
        }
    }
    if target > 0 {
        for c in order where picks[c].isEmpty {
            var best = -1, bs = none
            for v in 0..<nV where score[c][v] > none { let s = score[c][v] - Double(used[v]); if s > bs { bs = s; best = v } }
            if best >= 0 { add(c, best) }
        }
    }
    return picks
}

/// نوع مقطع اليوتيوب من عنوانه: talk (مقابلة/بودكاست) أو scene (كواليس/يوميات).
public func clipFamily(_ title: String) -> String {
    let t = title.lowercased()
    if ["behind", "bts", "vlog", "day in", "backstage"].contains(where: t.contains) { return "scene" }
    return "talk"
}

/// معرض معيار واحد لحاله (جلسة «معيار واحد» والمقارنة): كل الصور له.
public func selectGallery(items: [MediaItem], analyses: [String: MediaAnalysis], subject: MediaSubject, feedback: MediaFeedback,
                          criterion: String, settings: RatingSettings, seen: [String: Int64] = [:],
                          blocked: Set<String> = [], blockedHashes: [UInt64] = [], now: Int64 = nowMs()) -> Gallery {
    var rq = GalleryRequest()
    rq.criteria = [criterion]; rq.seen = seen; rq.blocked = blocked; rq.blockedHashes = blockedHashes; rq.now = now
    return allocateGalleries(items: items, analyses: analyses, subject: subject, feedback: feedback, settings: settings, request: rq)[criterion] ?? Gallery()
}

// MARK: - حالة كل مصدر (متى نعيد الجمع، ووش نحتفظ فيه)

/// نتيجة طلب مصدر: «فشل» غير «ما فيه نتائج».
public struct MediaFetch: Sendable {
    public var items: [MediaItem] = []
    /// فشل كله أو جزء منه (شبكة، حجب، مفتاح، حد الطلبات).
    public var failed = false
    /// السجلات اللي ردّت بنجاح (نتائجها القديمة تتبدّل حتى لو فشل غيرها).
    public var done: Set<String> = []
    public init(items: [MediaItem] = [], failed: Bool = false, done: Set<String> = []) { self.items = items; self.failed = failed; self.done = done }
}

/// وش نطلب من كل مصدر لممثلة، حسب سجلاتها المربوطة وعلامات «مو لها» والإعدادات.
public struct MediaSourcePlan: Sendable, Equatable {
    public var name: String      // stash | tpdb | work | youtube
    public var recs: [String]
    public var enabled: Bool
    public var sig: String { name + ":" + recs.joined(separator: ",") }
}

public func mediaSourcePlans(_ p: Performer, settings: RatingSettings) -> [MediaSourcePlan] {
    let wrong = wrongRecordTags(p)
    let s = Array(p.stashIds.filter { !$0.isEmpty && !wrong.contains("s:" + $0) }.prefix(4))
    let t = Array(p.pdbIds.filter { !$0.isEmpty && !wrong.contains("t:" + $0) }.prefix(3))
    let names = ([p.name] + p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;"))).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.split(separator: " ").count >= 2 }
    return [MediaSourcePlan(name: "stash", recs: s, enabled: !s.isEmpty), MediaSourcePlan(name: "tpdb", recs: t, enabled: !t.isEmpty),
            MediaSourcePlan(name: "work", recs: Array(s.prefix(1)), enabled: settings.workMedia && !s.isEmpty),
            MediaSourcePlan(name: "youtube", recs: names, enabled: settings.youtube && !names.isEmpty)]
}

public struct MediaSourceState: Sendable, Codable, Equatable {
    public var items: [MediaItem] = []
    public var sig = ""
    /// آخر نجاح وآخر فشل (ms؛ 0 = ما صار). النجاح يصفّر الفشل.
    public var okAt: Int64 = 0, failAt: Int64 = 0
    public var fails = 0
    public init() {}
    public static let freshMs: Int64 = 7 * 86_400_000

    public var failing: Bool { failAt > 0 }
    /// بعد الفشل: دقيقتين، ٨، وبعدها كل نص ساعة.
    static func backoff(_ n: Int) -> Int64 { (n == 1 ? 2 : n == 2 ? 8 : 30) * 60_000 }

    public func due(sig s: String, now: Int64, force: Bool = false) -> Bool {
        if force || s != sig { return true }
        if failing { return now < failAt || now - failAt >= Self.backoff(fails) }
        return okAt == 0 || now < okAt || now - okAt >= Self.freshMs
    }
    public mutating func apply(_ r: MediaFetch, sig s: String, now: Int64) {
        if r.failed {
            let fresh = Set(r.items.map(\.id))
            items = r.items + items.filter { m in !fresh.contains(m.id) && !(m.rec.map(r.done.contains) ?? false) }
            failAt = now; fails += 1
        } else { items = r.items; okAt = now; failAt = 0; fails = 0 }
        sig = s
    }
    /// يشيل نتائج السجلات اللي انفك ربطها أو تعلّمت «مو لها» (فورًا، حتى بدون نت). يرجع true لو تغيّر شي.
    public mutating func retain(_ recs: [String]) -> Bool {
        let n = items.count
        items.removeAll { m in m.rec.map { !recs.contains($0) } ?? false }
        return items.count != n
    }
    /// المصدر انطفى أو انفك ربطه: فشله القديم ما عاد يهم.
    public mutating func clearFailure() { failAt = 0; fails = 0 }
    /// الشبكة رجعت أو تغيّرت: الفاشل ينعاد الحين.
    public mutating func retryNow() { if failing { failAt = 1; fails = 0 } }
}

/// مكتبتك (دايم من سجلها الحالي) + نتائج المصادر. الصورة المشتركة تبقى «مكتبتك» وتاخذ تاريخ وتصنيف المصدر (أدق لحماية العمر والصريح).
public func mergeMedia(library: [MediaItem], remote: [MediaItem]) -> [MediaItem] {
    let byURL = Dictionary(remote.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
    var seen = Set<String>(), seenURL = Set<String>()
    let lib = library.map { l -> MediaItem in
        guard let r = byURL[l.url] else { return l }
        var m = l
        if m.date.isEmpty { m.date = r.date; m.releaseDate = r.releaseDate }
        if m.types.isEmpty { m.types = r.types }
        if m.width == 0 { m.width = r.width; m.height = r.height }
        return m
    }
    return (lib + remote).filter { seen.insert($0.id).inserted && seenURL.insert($0.url).inserted }
}
