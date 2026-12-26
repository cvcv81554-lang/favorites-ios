import SwiftUI
import AVFoundation
import FavCore

// المقاطع v5: خلاصة وحدة من الحسابات والإعلانات وستاش و«لمحات» ولحظاته. القواعد كلها في FavCore/ClipRules.swift (نفسها على التلفزيون)،
// وكل مصدر يبقى مخزنه وقواعده: هنا بس نجيب منه ونخلط.

/// المصدر المختار فوق الخلاصة.
enum ClipSource: String, CaseIterable, Identifiable {
    case all, accounts, glimpse, library
    var id: String { rawValue }
    var title: String {
        switch self { case .all: return "الكل"; case .accounts: return "الحسابات"; case .glimpse: return "لمحات"; case .library: return "إعلانات وستاش" }
    }
    /// اللي فوق؛ «إعلانات وستاش» داخل الفلاتر.
    static let top: [ClipSource] = [.all, .accounts, .glimpse]
}

struct MomentReel { let clip: MomentClips.Clip, item: WatchItem }

extension Reel {
    var lane: ClipLane { g.key.hasPrefix("soc:") ? .accounts : g.key.hasPrefix("glm:") ? .glimpse : g.key.hasPrefix("mom:") ? .moment : .library }
    var card: ClipMix.Card { .init(id, lane, g.who.map(\.id)) }
    /// له صفحة عمل في المكتبة.
    var isWork: Bool { lane == .library && !["stash:", "emb:", "cand:"].contains { g.key.hasPrefix($0) } }
    func facts(_ meta: SocialClip?, hash: UInt64?) -> ClipFacts {
        let ids = g.who.map(\.id)
        if let meta { return ClipFacts(meta, who: ids, hash: hash) }
        return ClipFacts(key: g.key, text: g.t, who: ids, studio: g.s, tags: g.tg, dur: Double(len))
    }
}

@MainActor extension ReelsState {
    func facts(_ r: Reel) -> ClipFacts { r.facts(socialMeta[r.g.key], hash: hashes[r.g.key]) }

    /// ذوقه في الأعمال، ينحسب خارج خيط الواجهة مرة لكل تغيير.
    func learn(_ m: AppModel) async {
        muted = SocialCfg(m.store.kv("social_cfg")).muted
        ignored = m.ignored.active.isEmpty ? [] : Set(m.performers.filter { m.ignored.hides($0) }.map(\.id))
        let rev = m.tasteRevision
        guard tasteRev != rev else { return }
        let ws = m.allWorks
        workTaste = await Task.detached(priority: .userInitiated) { OneTaste.works(buildWorkTaste(ws)) }.value
        tasteRev = rev
    }
    func allowed(_ r: Reel, _ m: AppModel, focus: (String, String)?) -> Bool {
        ClipGate.allows(facts(r), sig: m.reelSig, words: muted, ignored: ignored, focus: focus?.0 == "pf" ? focus?.1 : nil)
    }

    // MARK: الخلط

    func blend(_ lanes: [ClipLane: [Reel]], before: [Reel]) -> [Reel] {
        var by: [String: Reel] = [:]
        for l in lanes.values { for r in l where by[r.id] == nil { by[r.id] = r } }
        return ClipMix.order(lanes.mapValues { $0.map(\.card) }, before: before.map(\.card)).compactMap { by[$0.key] }
    }
    private func place(_ id: String?) -> Int { id.flatMap { i in feed.firstIndex { $0.id == i } } ?? 0 }

    /// اللي وصل متأخر يدخل بعد اللي قدامه بمقطعين: اللي شافه واللي تجهّز ما يتحركون.
    func add(_ l: [Reel], _ m: AppModel, focus: (String, String)?) {
        var have = Set(feed.map(\.id))
        let fresh = l.filter { allowed($0, m, focus: focus) && accepts($0) && have.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        guard source == .all else { feed += fresh; return }
        let keep = min(feed.count, place(at) + 3), head = Array(feed.prefix(keep))
        var lanes = Dictionary(grouping: feed.dropFirst(keep), by: \.lane)
        for (lane, new) in Dictionary(grouping: fresh, by: \.lane) { lanes[lane] = weave(lanes[lane] ?? [], new, bPerA: 1) }
        feed = head + blend(lanes, before: head)
    }
    /// «أقل منها» أو كلمة أخفاها: اللي بعده يحترمها على طول، من كل المصادر.
    func sweep(_ m: AppModel, focus: (String, String)?) {
        muted = SocialCfg(m.store.kv("social_cfg")).muted
        let keep = min(feed.count, place(at) + 1), tail = feed.dropFirst(keep), left = tail.filter { allowed($0, m, focus: focus) }
        if left.count != tail.count { feed = Array(feed.prefix(keep)) + left }
    }

    /// بعد ما انعرضت الخلاصة: لمحات، لحظات، ومقترحات. كلها تنضاف بعد اللي قدامه.
    func more(_ m: AppModel, focus: (String, String)?, gen g0: Int, suggest: Bool) async {
        guard gen == g0, source == .all else { return }
        add(glimpseReels(m, focus: focus), m, focus: focus)
        startGlimpses(m, focus: focus)
        await addMoments(m, focus: focus, gen: g0)
        guard suggest, gen == g0 else { return }
        let l = await candidateReels(m)
        if gen == g0 { add(l, m, focus: focus) }
    }
    /// انتقل لمقطع: اللي ينقص قدامه يتجهز.
    func moved(_ m: AppModel, to id: String?, focus: (String, String)?) {
        at = id
        guard let id, source == .all || source == .glimpse, let i = feed.firstIndex(where: { $0.id == id }) else { return }
        if let g = glimpses[id] { GlimpseFeed.shared.at = g.hit.page }
        let ahead = feed[i...].dropFirst()
        if ahead.lazy.filter({ $0.lane == .glimpse }).count < 3 { startGlimpses(m, focus: focus) }
        if source == .all, moments[feed[i].g.key] != nil { let g0 = gen; Task { await self.addMoments(m, focus: focus, gen: g0) } }
    }

    // MARK: لمحات (GlimpseFeed: مخزنها وقواعدها هي)

    func glimpseReels(_ m: AppModel, focus: (String, String)?) -> [Reel] {
        let f = GlimpseFeed.shared
        return f.items.compactMap { i in
            if source == .all, f.isMet(i) { return nil }
            var g = FavCore.WorkGroup(key: "glm:" + i.hit.page)
            g.t = HitRules.display(i.hit.title); g.p = i.hit.thumb; g.tr = i.hit.clip; g.du = i.hit.durSec / 60; g.tg = SiteTags.of(i.hit)
            g.who = i.who.compactMap { m.performer($0) }
            let r = Reel(g: g, url: i.hit.clip, why: i.why, src: i.hit.siteName)
            guard allowed(r, m, focus: focus), fits(r, focus) else { return nil }
            glimpses[g.key] = i
            return r
        }
    }
    func fits(_ r: Reel, _ focus: (String, String)?) -> Bool {
        focus.map { ClipSession.fits(facts(r), kind: $0.0, value: $0.1, names: r.g.who.map(\.name)) } ?? true
    }
    /// يسأل المواقع عن لمحات جديدة. في «الكل» بس لمن التجهيز لحاله مسموح (واي فاي، الـVPN لو يستخدمه)، وفي «لمحات» هو اللي طلب.
    func startGlimpses(_ m: AppModel, focus: (String, String)?) {
        let g0 = gen, f = GlimpseFeed.shared
        guard fillGen != g0, !f.dry else { return }
        if source == .all, !DemoData.enabled {   // ما طلبها بنفسه: مرة في الدقيقة بالكثير مهما سحب بسرعة
            guard SitePrep.shared.allowed, !SitesPrefs.shared.enabled.isEmpty, Date().timeIntervalSince(filledAt) > 60 else { return }
            filledAt = Date()
        }
        fillGen = g0
        let rounds = source == .all ? 2 : Int.max   // ست ممثلات في المرة تكفي
        Task {
            Task { await f.fill(m, rounds: rounds) }
            var n = -1
            repeat {
                if f.items.count != n { n = f.items.count; add(glimpseReels(m, focus: focus), m, focus: focus) }
                try? await Task.sleep(nanoseconds: 300_000_000)
            } while f.busy && gen == g0
            if gen == g0 { add(glimpseReels(m, focus: focus), m, focus: focus) }
            if fillGen == g0 { fillGen = -1 }
        }
    }
    /// أول ما يوصل شي (أو تخلص).
    func waitGlimpses(_ g0: Int) async {
        while feed.isEmpty, gen == g0, fillGen == g0 { try? await Task.sleep(nanoseconds: 200_000_000) }
    }

    // MARK: لحظاته

    /// لحظتين جاهزات في المرة: الرابط يتجهز بهدوء، واللي ما يشتغل ما ينعرض.
    func addMoments(_ m: AppModel, focus: (String, String)?, gen g0: Int) async {
        guard gen == g0, momentGen != g0 else { return }
        momentGen = g0; defer { if momentGen == g0 { momentGen = -1 } }
        let store = MomentStore.shared
        let rows = Dictionary(store.rows(m).map { ($0.item.key, $0.item) }, uniquingKeysWith: { a, _ in a })
        guard !rows.isEmpty else { return }
        let shown = m.reelSig.clips.filter { $0.key.hasPrefix("mom:") }.compactMapValues { $0["v"] }
        var ready = 0
        for c in MomentClips.pick(store.data, shown: shown, now: Date().timeIntervalSince1970, allowed: { rows[$0] != nil }) where !triedMoments.contains(c.id) {
            if ready >= 2 { return }
            guard let it = rows[c.item] else { continue }
            var g = FavCore.WorkGroup(key: c.id)
            g.t = it.title; g.p = it.poster; g.s = it.studio; g.who = it.performerIds.compactMap { m.performer($0) }
            let face = Reel(g: g, url: "", why: "من لحظاتك")
            guard allowed(face, m, focus: focus), fits(face, focus) else { continue }
            triedMoments.insert(c.id)
            guard let link = await MomentLink.find(it, m), gen == g0 else { if gen != g0 { triedMoments.remove(c.id); return }; continue }
            headers[c.id] = link.headers
            moments[c.id] = MomentReel(clip: c, item: it)
            add([Reel(g: g, url: link.url.absoluteString, why: "من لحظاتك", src: it.studio, start: c.start, len: c.len)], m, focus: focus)
            ready += 1
        }
    }

    // MARK: التلفزيون

    /// يكمل هناك من [t]، وبعده اللي بعده هنا.
    func toTV(_ r: Reel, at t: Double) async -> Bool {
        let l = visible, i = l.firstIndex { $0.id == r.id }
        return await TVSync.shared.playReelOnTV(r, line: i.map { Array(l.dropFirst($0 + 1).prefix(60)) } ?? [], at: t.isFinite ? t : -1)
    }

    // MARK: خلاصة الأسبوع

    /// من مقاطع الحسابات المرتبة [ranked]. فاضية لو مو وقتها أو شافها أو سكّرها.
    func makeDigest(_ m: AppModel, from ranked: [Reel]) {
        guard let week = ClipDigestStore.week, ClipDigestStore.done(m) != week else { digest = []; return }
        let hers = Set(m.performers.filter { $0.fav || $0.rating >= 4 }.map(\.id)), sig = m.reelSig
        let seen = Set(ranked.filter { r in ([r.g.key] + (copies[r.g.key] ?? []).map(\.key)).contains { (sig.clips[$0]?["n"] ?? 0) > 0 } }.map(\.g.key))
        let l = ranked.enumerated().map { ClipDigest.Item(facts($0.element), score: -Double($0.offset)) }
        let by = Dictionary(ranked.map { ($0.g.key, $0) }, uniquingKeysWith: { a, _ in a })
        digest = ClipDigest.pick(l, hers: hers, seen: seen, now: Date().timeIntervalSince1970).compactMap { by[$0] }
    }
    var digestSeconds: Double { digest.reduce(0) { $0 + ClipDigest.length(facts($1)) } }
}

/// خلاصة الأسبوع: أي أسبوع، وهل خلص منها (kv: clips_digest).
@MainActor enum ClipDigestStore {
    static var week: String? { DemoData.enabled ? "demo" : ClipDigest.week(Date()) }
    static func done(_ m: AppModel) -> String? { m.store.kv("clips_digest")?.string }
    static func finish(_ m: AppModel) { if let week { try? m.store.setKV("clips_digest", .string(week)) } }
}

/// رابط يشتغل الحين للحظة محفوظة: المحمّل على الجهاز، أو آخر رابط شغّاله، أو صفحة الموقع. nil = نتخطاها.
@MainActor enum MomentLink {
    static func find(_ it: WatchItem, _ m: AppModel) async -> (url: URL, headers: [String: String])? {
        if DemoData.enabled { return DemoClips.moment().map { ($0, [:]) } }
        if let d = WatchDownloads.shared.entry(it.key), d.state == 1, avPlayable(d.url.absoluteString), FileManager.default.fileExists(atPath: d.url.path) { return (d.url, [:]) }
        guard !DataSaver.active(m) else { return nil }
        let link: (url: URL, headers: [String: String])
        if it.key.hasPrefix("site:") {
            let page = String(it.key.dropFirst(5)), marks = SiteStore.shared.marks
            guard SitePrep.shared.allowed, !marks.hidden.contains(page), let id = SiteCatalog.byHost(URL(string: page)?.host ?? "")?.id, SitesPrefs.shared.isOn(id),
                  let media = ((try? await withTimeout(15) { await SitesNet.resolve(page).media }) ?? nil) ?? nil else { return nil }
            link = (media.url, media.headers)
        } else {
            guard let e = WatchHistory.shared.entry(it.key), e.streamURL.hasPrefix("http"), avPlayable(e.streamURL), let u = URL(string: e.streamURL) else { return nil }
            link = (u, e.headers)
        }
        return await ReelsState.probe(link.url.absoluteString, headers: link.headers).ok ? link : nil
    }
}
