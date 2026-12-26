import Foundation

// ترتيب تبويب «الحسابات» — على نمط ما نشرته المنصتان عن خوارزمياتهما، محليًا على جهازك:
// • X (الخوارزمية المفتوحة المصدر): مرشحات من داخل شبكتك (من تتابعهم) وخارجها بنسبة ~50/50،
//   ثم ترتيب بتوقّع التفاعل، ثم مرشِّحات: تنويع الكُتّاب (تخفيض متزايد لتكرار نفس الحساب) وإرهاق المحتوى المكرر.
// • انستقرام (شرح Mosseri وبطاقة Reels Chaining): أهم الإشارات: احتمال المشاهدة للنهاية، الإعجاب، الحفظ/المشاركة،
//   وتاريخ تفاعلك مع صاحب الحساب، وشعبية المقطع — والمقطع الذي تتخطاه بسرعة يُعرض أقل.
// هنا: «تفاعلك» = ما تعلمه التطبيق منك في «مقاطع» (مشاهدة، إكمال، إعادة، إعجاب، حفظ، تخطٍّ، «غير مهتم»).

/// مرشح للترتيب: المقطع + صاحبه كما يعرفه التطبيق (ممثلة في مكتبتك أو الحساب نفسه).
public struct SocialCandidate: Sendable {
    public let clip: SocialClip
    /// معرّف صاحب المقطع في الإشارات (ممثلتك أو «soc:x:اسم») — عليه يُبنى ميلك.
    public let whoId: String
    public let inLibrary: Bool, fav: Bool
    /// ميل صغير لصاحبته من تقييم أعمالها (``OneTaste/works(_:)``).
    public let taste: Double
    /// نفس الفيديو من حسابات ثانية: شافه أو أخفاه هناك = هنا بعد.
    public var copies: [SocialClip] = []
    public init(clip: SocialClip, whoId: String, inLibrary: Bool = false, fav: Bool = false, taste: Double = 0) {
        self.clip = clip; self.whoId = whoId; self.inLibrary = inLibrary; self.fav = fav; self.taste = taste
    }
    var keys: [String] { [clip.key] + copies.map(\.key) }
}

public struct RankedSocial: Sendable {
    public let cand: SocialCandidate
    public let score: Double
    public let why: String
    public let seen: Bool
}

/// توقّع التفاعل (مثل «المرتِّب الثقيل» لكن بإشارات مفهومة) + سبب الظهور.
public func socialScore(_ c: SocialCandidate, sig: ReelSignals, now: Double) -> (score: Double, why: String, seen: Bool) {
    let k = c.clip
    var m = sig.clips[k.key] ?? [:]
    for x in c.copies { if let o = sig.clips[x.key] { m.merge(o) { max($0, $1) } } }
    let ageH = k.ts > 0 ? max(0, now - k.ts) / 3600 : 72
    let fresh = exp(-ageH / 36)                                        // نصف العمر ~ يوم
    let pop = min(1, log10(1 + Double(k.likes)) / 5)                  // 100 ألف إعجاب ≈ 1
    let er = k.views > 0 ? min(1, Double(k.likes) / Double(k.views) * 10) : 0   // معدل التفاعل
    let aff = sig.aff["pf:\(c.whoId)"] ?? 0                             // ميلك لهذا الحساب
    var s = 1.2 * aff + 1.0 * fresh + 0.5 * pop + 0.4 * er
    if k.following == true { s += 0.5 }
    if c.inLibrary { s += 0.6 }
    if c.fav { s += 0.4 }
    s += c.taste
    // الإرهاق: ما رأيته يتأخر، وما أكملته بلا إعجاب أكثر، وما رأيته اليوم كثيرًا
    let n = m["n"] ?? 0, w = m["w"] ?? 0, liked = m["l"] == 1, saved = m["s"] == 1
    let seen = n > 0
    if seen {
        s -= 1.5 + 0.7 * (n - 1)
        if w >= 0.9 && !liked && !saved { s -= 1.0 }
        if let v = m["v"], now - v < 12 * 3600 { s -= 3 }
        if liked || saved { s += 0.3 }
    }
    let why: String
    if seen { why = "شفته من قبل" }
    else if aff > 0.6 { why = "لأنك تكمل مقاطع @\(k.handle)" }
    else if ageH < 6 { why = "جديد، قبل \(max(1, Int(ageH))) ساعة" }
    else if c.fav { why = "من مفضلاتك" }
    else if k.following == true { why = "من حساب تتابعه" }
    else if c.inLibrary { why = "من مكتبتك" }
    else { why = "مقترح لك" }
    return (s, why, seen)
}

/// الخلاصة: ما لم تره أولًا (مرتبًا)، ثم ما رأيته (حتى لا تفرغ)، مع:
/// • تنويع الكُتّاب: كل مقطع إضافي لنفس الحساب يخسر 0.5، ولا يتتالى نفس الحساب، ويتأخر إن ظهر ضمن آخر 3.
/// • توازن داخل/خارج الشبكة ~50/50 (حين يوجد الاثنان).
/// • استكشاف ~15٪: مقطع لم تره من خارج القمة (يتغير مع [seed] عند كل تحديث).
public func rankSocial(_ cands: [SocialCandidate], sig: ReelSignals, now: Double = Date().timeIntervalSince1970, seed: UInt64 = 0, n: Int = 400,
                       explore: Double = 0.15) -> [RankedSocial] {
    var scored: [RankedSocial] = []
    for c in cands where !c.keys.contains(where: { sig.clips[$0]?["h"] == 1 }) && (sig.aff["pf:\(c.whoId)"] ?? 0) > -1.99 {
        let x = socialScore(c, sig: sig, now: now)
        scored.append(RankedSocial(cand: c, score: x.score, why: x.why, seen: x.seen))
    }
    var rng = SeededRandom(seed: seed)
    func arrange(_ pool: [RankedSocial]) -> [RankedSocial] {
        var rest = pool.sorted { $0.score == $1.score ? $0.cand.clip.key < $1.cand.clip.key : $0.score > $1.score }
        var out: [RankedSocial] = [], perAuthor: [String: Int] = [:], recent: [String] = []
        var inNet = 0, outNet = 0
        let bothNets = rest.contains { $0.cand.clip.following == true } && rest.contains { $0.cand.clip.following != true }
        while !rest.isEmpty && out.count < n {
            var pickIdx: Int?
            if out.count >= 2 && rng.unit() < explore && rest.count > 6 {          // استكشاف
                let i = 3 + Int(rng.unit() * Double(min(rest.count - 3, 40)))
                if recent.last != rest[i].cand.whoId { pickIdx = i }
            }
            if pickIdx == nil {
                let wantIn: Bool? = bothNets ? (inNet <= outNet) : nil
                var best = -Double.infinity
                for (i, r) in rest.prefix(60).enumerated() {
                    var eff = r.score - 0.5 * Double(perAuthor[r.cand.whoId] ?? 0)
                    if recent.last == r.cand.whoId { eff -= 5 } else if recent.contains(r.cand.whoId) { eff -= 1 }
                    if let w = wantIn, (r.cand.clip.following == true) != w { eff -= 0.6 }
                    if eff > best { best = eff; pickIdx = i }
                }
            }
            let r = rest.remove(at: pickIdx ?? 0)
            out.append(r)
            perAuthor[r.cand.whoId, default: 0] += 1
            recent.append(r.cand.whoId); if recent.count > 3 { recent.removeFirst() }
            if r.cand.clip.following == true { inNet += 1 } else { outNet += 1 }
        }
        return out
    }
    let unseen = arrange(scored.filter { !$0.seen })
    let seen = arrange(scored.filter(\.seen))
    return Array((unseen + seen).prefix(n))
}

// MARK: حذف المكرر بين المنصات، الكلمات المخفية، وصف «الجديد»

/// نفس الفيديو من أكثر من حساب أو منصة ⇒ واحد، والباقي تحته في `copies` (القواعد في ``ClipDupes``).
public func dedupeSocial(_ cands: [SocialCandidate], hashes: [String: UInt64]) -> [SocialCandidate] {
    let by = Dictionary(cands.map { ($0.clip.key, $0) }, uniquingKeysWith: { a, _ in a })
    var once = Set<String>()
    let l = cands.filter { once.insert($0.clip.key).inserted }
    let copies = l.map { c in
        ClipDupes.Copy(ClipFacts(c.clip, who: [c.whoId], hash: hashes[c.clip.key]), video: c.clip.video, inLibrary: c.inLibrary, following: c.clip.following == true, likes: c.clip.likes)
    }
    return ClipDupes.groups(copies).compactMap { g in
        guard var lead = by[g[0].facts.key] else { return nil }
        lead.copies = g.dropFirst().compactMap { by[$0.facts.key]?.clip }
        return lead
    }
}

/// يخفي المقاطع التي فيها كلمة من كلماتك المخفية (في الوصف أو اسم الحساب)، بلا حساسية لحالة الأحرف.
public func socialMuted(_ c: SocialClip, words: [String]) -> Bool {
    let t = (c.text + " " + c.handle + " " + c.name).lowercased()
    return words.contains { let w = $0.trimmingCharacters(in: .whitespaces).lowercased(); return !w.isEmpty && t.contains(w) }
}

/// صف «الجديد» أعلى التبويب: الحسابات التي لها مقاطع لم تشاهدها، المكتبة والمفضلة أولًا ثم ميلك ثم الأحدث.
public struct SocialStory: Sendable, Identifiable {
    public let whoId: String, title: String, platform: SocialPlatform
    public let unseen: Int, latest: Double, inLibrary: Bool
    public var id: String { whoId }
}
public func socialStories(_ cands: [SocialCandidate], sig: ReelSignals, limit: Int = 20) -> [SocialStory] {
    var by: [String: (SocialCandidate, Int, Double)] = [:]
    for c in cands where !c.keys.contains(where: { sig.clips[$0]?["n"] != nil || sig.clips[$0]?["h"] == 1 }) {
        let cur = by[c.whoId]
        by[c.whoId] = (cur?.0 ?? c, (cur?.1 ?? 0) + 1, max(cur?.2 ?? 0, c.clip.ts))
    }
    return by.values.sorted { a, b in
        let fa = a.0.fav || a.0.inLibrary, fb = b.0.fav || b.0.inLibrary
        if fa != fb { return fa }
        let aa = sig.aff["pf:\(a.0.whoId)"] ?? 0, ab = sig.aff["pf:\(b.0.whoId)"] ?? 0
        if abs(aa - ab) > 0.3 { return aa > ab }
        return a.2 > b.2
    }.prefix(limit).map { x in
        let c = x.0.clip
        return SocialStory(whoId: x.0.whoId, title: c.name.isEmpty ? c.handle : c.name, platform: c.platform, unseen: x.1, latest: x.2, inLibrary: x.0.inLibrary)
    }
}
