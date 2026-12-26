import SwiftUI
import AVKit
import WebKit
import FavCore

/// إعدادات «مقاطع» (kv: reels_cfg) — نفس مفاتيح التطبيق السابق.
struct ReelsCfg {
    var sound = true
    var hqOnly = true
    var server = true
    var auto = false
    var favTab = false
    var socialTab = false
    var prefetch = true
    var night = true
    var count = 100
    var gb = 3
    var emb: [String] = ["ph", "rt", "ep"]
    /// المصدر فوق (v5)؛ nil = اللي قبل v5: من `stab`.
    var source: ClipSource?
    init(_ j: JSONValue?) {
        sound = j?["snd"]?.bool ?? true; hqOnly = j?["hq"]?.bool ?? true; server = j?["srv"]?.bool ?? true; auto = j?["auto"]?.bool ?? false
        favTab = j?["ft"]?.bool ?? false; socialTab = j?["stab"]?.bool ?? false; prefetch = j?["pf"]?.bool ?? true; night = j?["night"]?.bool ?? true
        source = j?["src"]?.string.flatMap(ClipSource.init)
        count = j?["n"]?.int ?? 100; gb = j?["gb"]?.int ?? 3; emb = (j?["emb"]?.array ?? [.string("ph"), .string("rt"), .string("ep")]).compactMap { $0.string }
    }
    var json: JSONValue {
        var o: JSONObject = ["snd": .bool(sound), "hq": .bool(hqOnly), "srv": .bool(server), "auto": .bool(auto), "ft": .bool(favTab), "stab": .bool(socialTab), "pf": .bool(prefetch), "night": .bool(night),
                             "n": .int(Int64(count)), "gb": .int(Int64(gb)), "emb": .array(emb.map { .string($0) })]
        if let source { o["src"] = .string(source.rawValue) }
        return .object(o)
    }
}

/// مقطع للتشغيل: RedGIFs يتحقق من «User-Agent» ⇒ نفس هوية الطلب الذي جلب الرابط.
/// [headers]: اللي يطلبها الموقع نفسه (لحظة من فيديو موقع).
func mediaAsset(_ u: URL, headers: [String: String]? = nil) -> AVURLAsset {
    if u.isFileURL { return AVURLAsset(url: u) }
    if let headers, !headers.isEmpty { return AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]) }
    if u.host?.lowercased().contains("redgifs.com") == true {
        return AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": SocialUA.value]])
    }
    // كثير من مواقع الإعلانات ترفض الطلب بلا متصفح وصفحة مُحيلة (حماية الربط المباشر): نرسل ما يرسله Safari
    let origin = "\(u.scheme ?? "https")://\(u.host ?? "")/"
    return AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": SocialUA.value, "Referer": origin]])
}
/// صيغ يشغّلها AVPlayer مباشرة. غير ذلك (webm، صفحة موقع…) يُفتح بمشغّل الويب.
func avPlayable(_ url: String) -> Bool {
    let path = (URL(string: url)?.path ?? url).lowercased()
    if path.hasSuffix(".webm") || path.hasSuffix(".mkv") || path.hasSuffix(".flv") || path.hasSuffix(".html") || path.hasSuffix(".php") { return false }
    if [".mp4", ".m4v", ".mov", ".m3u8", ".mp3"].contains(where: { path.hasSuffix($0) }) { return true }
    // بلا امتداد: غالبًا ملف من خدمة بث (نجرّب AVPlayer ثم نرجع للويب إن فشل)
    return !path.contains(".")
}
/// بث HLS (Bluesky): لا يُحفظ كملف ولا يُفحص بأبعاده (المسارات تظهر بعد التشغيل).
func isHLS(_ url: String) -> Bool { url.lowercased().contains(".m3u8") }

/// ذاكرة المقاطع على الجهاز (Caches/clips) بحد كلي (افتراضي 3 GB) — الأقدم يُزال أولًا.
enum ClipCache {
    static var dir: URL { let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("clips"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d }
    static func file(_ url: String) -> URL { dir.appendingPathComponent(StudioState.key(url) + ".mp4") }
    static func cached(_ url: String) -> URL? { !isHLS(url) && FileManager.default.fileExists(atPath: file(url).path) ? file(url) : nil }
    static func download(_ url: String) async -> URL? {
        if isHLS(url) { return nil }
        if let c = cached(url) { return c }
        return await ClipDownloads.shared.get(url)
    }
    fileprivate static func fetch(_ url: String) async -> URL? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u)
        if u.host?.lowercased().contains("redgifs.com") == true { req.setValue(SocialUA.value, forHTTPHeaderField: "User-Agent") }
        guard let res = try? await URLSession.shared.download(for: req), ((res.1 as? HTTPURLResponse)?.statusCode ?? 0) < 400 else { return nil }
        // صفحة حجب أو خطأ برمز 200 ليست مقطعًا: لا تُحفظ باسمه
        if let t = res.1.mimeType?.lowercased(), t.hasPrefix("text/") || t.contains("json") || t.contains("xml") { return nil }
        try? FileManager.default.moveItem(at: res.0, to: file(url))
        return cached(url)
    }
    /// أسماء الملفات المحفوظة — فحص آلاف الروابط مرة وحدة بدل سؤال القرص لكل رابط.
    static func names() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []) }
    static func name(_ url: String) -> String { StudioState.key(url) + ".mp4" }
    static func stats() -> (Int, Int64) {
        let fs = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return (fs.count, fs.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) })
    }
    static func prune(limitGB: Int) {
        let fs = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? [])
            .map { ($0, (try? $0.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])) ) }
            .sorted { ($0.1?.contentModificationDate ?? .distantPast) < ($1.1?.contentModificationDate ?? .distantPast) }
        var total = fs.reduce(Int64(0)) { $0 + Int64($1.1?.fileSize ?? 0) }
        let limit = Int64(limitGB) << 30
        for (u, v) in fs where total > limit { try? FileManager.default.removeItem(at: u); total -= Int64(v?.fileSize ?? 0) }
    }
}

/// تنزيل واحد لكل رابط: السحب السريع والتحميل المسبق كانا ينزّلان نفس المقطع أكثر من مرة.
actor ClipDownloads {
    static let shared = ClipDownloads()
    private var running: [String: Task<URL?, Never>] = [:]
    func get(_ url: String) async -> URL? {
        if let t = running[url] { return await t.value }
        let t = Task { await ClipCache.fetch(url) }
        running[url] = t
        let r = await t.value
        running[url] = nil
        return r
    }
}

private func clipFocus(_ g: FavCore.WorkGroup, _ focus: (String, String)?) -> Bool {
    guard let f = focus else { return true }
    return ClipSession.fits(ClipFacts(key: g.key, who: g.who.map(\.id), studio: g.s, tags: g.tg), kind: f.0, value: f.1)
}

@Observable
final class ReelsState {
    var feed: [Reel] = []
    var cfg = ReelsCfg(nil)
    var hosts: [String: JSONValue] = [:]
    var quality: [String: [String: Double]] = [:]
    var extras: [String: StashExtra] = [:]
    var msg = ""
    var loading = false
    /// مقاطع فشل فحصها (لا تعمل أو جودتها ضعيفة) — تُخفى قبل الوصول إليها.
    var bad = Set<String>()
    /// مقاطع نجح فحصها، ورابط الجودة الأعلى إن وُجد.
    var good = Set<String>()
    var alt: [String: String] = [:]
    @ObservationIgnored private var probing = Set<String>()
    /// رقم البناء: بناء قديم تأخر (بدّلت التبويب أثناءه) ما يكتب فوق الجديد.
    @ObservationIgnored var gen = 0
    @ObservationIgnored private var prefetching: Task<Void, Never>?
    @ObservationIgnored private var qualitySave: Task<Void, Never>?

    /// تحميل مسبق (Wi‑Fi، أو بيانات الجوال إن أطفأت «توفير البيانات»). البناء الجديد أو ترك الشاشة يوقفه.
    @MainActor func prefetch(_ m: AppModel, _ urls: [String]) {
        prefetching?.cancel()
        guard cfg.prefetch, !DataSaver.active(m) else { prefetching = nil; return }
        let gb = cfg.gb
        prefetching = Task.detached(priority: .utility) {
            for u in urls { if Task.isCancelled { return }; _ = await ClipCache.download(u) }
            ClipCache.prune(limitGB: gb)
        }
    }
    func stopPrefetch() { prefetching?.cancel(); prefetching = nil }
    /// مرشحات الاكتشاف الظاهرة في المقاطع (معرّف الممثلة المؤقت ⇒ المرشحة).
    var candById: [String: RecCand] = [:]
    /// تفاصيل مقاطع «الحسابات» (المنصة، صاحب الحساب، الشعبية، الوقت) — للواجهة.
    var socialMeta: [String: SocialClip] = [:]
    /// صاحب المقطع ممثلة من مكتبتك؟
    var socialInLib = Set<String>()
    /// مقاطع تعرّف التطبيق على صاحبتها بالوجه (نسبة التطابق).
    var faceTagged: [String: Int] = [:]
    // v5 (App/ReelsFeed.swift)
    var source = ClipSource.all
    /// نفس الفيديو من حسابات ثانية («نسخ»).
    var copies: [String: [SocialClip]] = [:]
    var glimpses: [String: GlimpseRules.Item] = [:]
    var moments: [String: MomentReel] = [:]
    var digest: [Reel] = []
    /// ترويسات المواقع لروابط اللحظات.
    @ObservationIgnored var headers: [String: [String: String]] = [:]
    @ObservationIgnored var hashes: [String: UInt64] = [:]
    @ObservationIgnored var workTaste: [String: Double] = [:]
    @ObservationIgnored var tasteRev = -1
    /// المقطع اللي قدامه: الجديد ينحط بعده بمسافة.
    @ObservationIgnored var at: String?
    /// فلتر الشاشة على اللي يوصل بعد البناء.
    @ObservationIgnored var accepts: @MainActor (Reel) -> Bool = { _ in true }
    /// كلماته المخفية، واللي قال لا تقترحهن (وقت البناء).
    @ObservationIgnored var muted: [String] = []
    @ObservationIgnored var ignored = Set<String>()
    @ObservationIgnored var fillGen = -1
    @ObservationIgnored var filledAt = Date.distantPast
    /// ثانية المقطع الظاهر، واللي انرسل للتلفزيون من القائمة (يوقف هنا).
    @ObservationIgnored var second = 0.0
    var sent: String?
    @ObservationIgnored var momentGen = -1
    @ObservationIgnored var triedMoments = Set<String>()
    /// صف «الجديد»: حسابات لها مقاطع لم تشاهدها.
    var stories: [SocialStory] = []
    var storyWho: [String: Performer] = [:]

    /// إعلانات مرشحات الاكتشاف (تطابق 70٪+) من ThePornDB — ذاكرة 3 أيام. بوابة +18 قبل أي طلب.
    @MainActor func candidateReels(_ m: AppModel) async -> [Reel] {
        let st = m.discover
        if st.pool.isEmpty { st.load(m.store) }
        m.derived.refresh(m)
        let scored = m.derived.scored.filter { $0.c.adult && $0.match >= minTasteMatch }.prefix(12)
        var cache = m.store.kv("cand_reels")?.object ?? [:]
        let now = Date().timeIntervalSince1970
        var out: [Reel] = []
        for s in scored {
            var works: [JSONObject] = []
            if let e = cache[s.id]?.object, now - (e["t"]?.number ?? 0) < 3 * 86400 {
                works = (e["w"]?.array ?? []).compactMap { $0.object }
            } else {
                var tid: String? = s.id.hasPrefix("tp:") ? String(s.id.dropFirst(3)) : nil
                if tid == nil, let l = try? await TPDB.search(s.c.name) {
                    tid = l.first { norm($0.name) == norm(s.c.name) && (s.c.birth.isEmpty || $0.birth.isEmpty || $0.birth == s.c.birth) }?.id
                }
                if let t = tid, let w = try? await TPDB.scenes(t, maxPages: 1) { works = Array(w.filter { !($0["tr"]?.text ?? "").isEmpty }.prefix(6)) }
                cache[s.id] = ["t": .double(now), "w": .array(works.map { .object($0) })]
            }
            let photos: [JSONValue] = s.c.image.isEmpty ? [] : [.string(s.c.image)]
            let p = Performer(["id": .string("cand:\(s.id)"), "name": .string(s.c.name), "birth": .string(s.c.birth), "photos": .array(photos)])
            if p.isMinor { continue }
            candById[p.id] = s.c
            for w in works.prefix(2) {
                var g = FavCore.WorkGroup(key: "cand:\(s.id):\(wKeyOf(w))")
                g.t = w["t"]?.text ?? ""; g.s = w["s"]?.text ?? ""; g.p = w["p"]?.text ?? ""; g.tr = w["tr"]?.text ?? ""; g.d = w["d"]?.text ?? ""; g.du = w["du"]?.int ?? 0
                g.who = [p]
                if !hostUsable(hosts, g.tr) { continue }
                out.append(Reel(g: g, url: g.tr, why: "مقترحة لك · تطابق \(Int((s.match * 100).rounded()))٪", explore: true, src: "اكتشاف"))
            }
        }
        try? m.store.setKV("cand_reels", .object(cache))
        return out.shuffled()
    }

    /// ما يُعرض: كل المقاطع ما عدا التي فشل فحصها.
    var visible: [Reel] { feed.filter { !bad.contains($0.id) } }
    func playURL(_ r: Reel) -> String { alt[r.id] ?? r.url }

    /// فحص مقطع قبل عرضه: هل يعمل فعلًا؟ دقته؟ فيه صوت؟ (6 ثوانٍ كحد) — يجرب الجودة الأعلى أولًا.
    static func probe(_ url: String, headers: [String: String]? = nil) async -> (ok: Bool, h: Double, audio: Bool, err: String) {
        guard let u = ClipCache.cached(url) ?? URL(string: url) else { return (false, 0, false, "bad url") }
        return await withTaskGroup(of: (Bool, Double, Bool, String).self) { g in
            g.addTask {
                let a = mediaAsset(u, headers: headers)
                do {
                    let (playable, tracks) = try await a.load(.isPlayable, .tracks)
                    guard playable else { return (false, 0, false, "not playable") }
                    var h = 0.0
                    if let v = tracks.first(where: { $0.mediaType == .video }) {
                        let s = try await v.load(.naturalSize); h = Double(min(abs(s.width), abs(s.height)))
                    }
                    return (h > 0, h, tracks.contains { $0.mediaType == .audio }, "")
                } catch { return (false, 0, false, error.localizedDescription) }
            }
            g.addTask { try? await Task.sleep(nanoseconds: 6_000_000_000); return (false, 0, false, "timeout") }
            let r = await g.next()!; g.cancelAll(); return r
        }
    }

    /// يفحص المقاطع التالية (حتى [n]) بالتوازي ويُخفي ما لا يعمل أو ضعيف الجودة.
    @MainActor func probeAhead(_ m: AppModel, from id: String?, n: Int = 6) async {
        let list = visible
        let start = id.flatMap { i in list.firstIndex { $0.id == i } } ?? 0
        let todo = list[start..<min(list.count, start + n)].filter { r in
            !good.contains(r.id) && !bad.contains(r.id) && !probing.contains(r.id) && !r.g.key.hasPrefix("stash:") && !r.g.key.hasPrefix("emb:") && r.lane != .glimpse && r.lane != .moment && !isHLS(r.url) && !(alt[r.id]?.hasPrefix("file:") ?? false)
        }
        if todo.isEmpty { return }
        for r in todo { probing.insert(r.id) }
        let hq = cfg.hqOnly
        await withTaskGroup(of: (Reel, String?, Double, Bool, String).self) { g in
            for r in todo {
                g.addTask {
                    // جودة أعلى إن وُجدت (نفس المصدر بدقة أكبر)
                    if let up = higherQuality(r.url) {
                        let x = await ReelsState.probe(up)
                        if x.ok && (!hq || (x.h >= 480 && x.audio)) { return (r, up, x.h, x.audio, "") }
                    }
                    let x = await ReelsState.probe(r.url)
                    return (r, nil, x.ok ? x.h : -1, x.audio, x.err)
                }
            }
            for await (r, up, h, audio, err) in g {
                probing.remove(r.id)
                if h < 0 {
                    bad.insert(r.id)
                    if looksBlocked(err) { markBlocked(m, r.url, err) }
                    continue
                }
                recordQuality(m, up ?? r.url, h: h, audio: audio)
                if hq && (h < 480 || !audio) { bad.insert(r.id); continue }
                if let up { alt[r.id] = up }
                good.insert(r.id)
            }
        }
    }

    /// يرجع false لو بدأ بناء أحدث أثناءه (نتيجته ما تُستخدم).
    @discardableResult @MainActor func build(_ m: AppModel, source: ClipSource, favs: Bool, focus: (String, String)? = nil, seed: UInt64, suggest: Bool = true) async -> Bool {
        self.source = source
        gen += 1
        let g0 = gen
        loading = true; defer { if gen == g0 { loading = false } }
        cfg = ReelsCfg(m.store.kv("reels_cfg"))
        hosts = m.store.kv("reel_hosts")?.object ?? [:]
        quality = (m.store.kv("reel_quality")?.object ?? [:]).mapValues { ($0.object ?? [:]).compactMapValues { $0.number } }
        if DemoData.enabled { await DemoClips.make() }
        triedMoments.subtract(moments.keys)
        await learn(m)
        guard gen == g0 else { return false }
        if source == .glimpse {
            bad = []; good = []; alt = [:]
            feed = glimpseReels(m, focus: focus)
            startGlimpses(m, focus: focus)
            await waitGlimpses(g0)
            guard gen == g0 else { return false }
            msg = visible.isEmpty ? "شفت كل لمحات مفضلاتك. تطلع لك غيرها أول ما ينزل شي." : ""
            return true
        }
        if source == .accounts {
            bad = []; good = []; alt = [:]
            feed = socialReels(m, focus: focus, seed: seed)
            if !feed.isEmpty { msg = "فحص المقاطع…"; await probeAhead(m, from: nil, n: 8) }
            guard gen == g0 else { return false }
            makeDigest(m, from: feed)
            msg = visible.isEmpty ? (SocialCfg(m.store.kv("social_cfg")).on
                ? "لا مقاطع بعد — سجّل الدخول من ⋯ ← «إعدادات المقاطع» (وراجع إعدادات العرض هناك)، ثم اسحب للأسفل للتحديث."
                : "مقاطع X وانستقرام متوقفة — شغّلها من ⋯ ← «إعدادات المقاطع».") : ""
            prefetch(m, feed.prefix(15).map(\.url))
            return true
        }
        @Sendable func inFocus(_ g: FavCore.WorkGroup) -> Bool { clipFocus(g, focus) }
        let fav = favs && focus == nil
        // الذوق والترتيب على كل الأعمال خارج خيط الواجهة (كان فتح «مقاطع» يعلّق، ويسأل القرص لكل عمل)
        let ws = m.works, sig = m.reelSig, lean = TakeStore.shared.lean, hosts0 = hosts, quality0 = quality, hq0 = cfg.hqOnly
        let (taste, trailers) = await Task.detached(priority: .userInitiated) { () -> (WorkTaste, [Reel]) in
            let taste = buildWorkTaste(ws, extra: lean.extra), have = ClipCache.names()
            // جودة المضيف تُحسب مرة لكل مضيف (كانت تمر على كل السجل لكل عمل)
            var stat: [String: (n: Int, bad: Int)] = [:]
            if hq0 { for (u, q) in quality0 { let h = hostOf(u); stat[h, default: (0, 0)].n += 1; if isPreviewClip(q) { stat[h]!.bad += 1 } } }
            let weak = Set(stat.filter { $0.value.n >= 3 && Double($0.value.bad) / Double($0.value.n) >= 0.7 }.keys)
            let list = rankReels(ws.filter(inFocus), taste, sig, favsOnly: fav, seed: seed, n: 200,
                                 playable: { u in hostUsable(hosts0, u) && (!hq0 || (!isPreviewClip(quality0[u]) && !weak.contains(hostOf(u)))) },
                                 isCached: { have.contains(ClipCache.name($0)) })
            return (taste, list)
        }.value
        guard gen == g0 else { return false }
        var early = false
        if source == .all {
            // الحسابات والإعلانات على الجهاز: تنعرض فورًا، وستاش والمضمّنة تنضاف بعدها
            let mine = SocialCfg(m.store.kv("social_cfg")).on ? socialReels(m, focus: focus, seed: seed) : []
            if !mine.isEmpty || !trailers.isEmpty {
                early = true
                bad = []; good = []; alt = alt.filter { $0.value.hasPrefix("file:") }
                feed = blend([.accounts: mine, .library: trailers.filter { allowed($0, m, focus: focus) }], before: [])
                msg = "فحص المقاطع…"
                await probeAhead(m, from: nil, n: 8)
                guard gen == g0 else { return false }
                msg = ""
                makeDigest(m, from: mine)
            }
        }
        if early { Task { await self.buildRest(m, trailers: trailers, taste: taste, favs: fav, focus: focus, seed: seed, suggest: suggest, gen: g0, early: true) } }
        else { await buildRest(m, trailers: trailers, taste: taste, favs: fav, focus: focus, seed: seed, suggest: suggest, gen: g0, early: false) }
        guard gen == g0 else { return false }
        prefetch(m, feed.prefix(min(cfg.count, 20)).filter { !$0.g.key.hasPrefix("stash:") && !$0.g.key.hasPrefix("emb:") && $0.lane != .glimpse && $0.lane != .moment }.map(\.url))
        return true
    }

    /// خادمك والمضمّنة والمقترحة. [early]: الخلاصة معروضة، فتنضاف بعد اللي قدامه.
    @MainActor private func buildRest(_ m: AppModel, trailers: [Reel], taste: WorkTaste, favs fav: Bool, focus: (String, String)?, seed: UInt64, suggest: Bool, gen g0: Int, early: Bool) async {
        @Sendable func inFocus(_ g: FavCore.WorkGroup) -> Bool { clipFocus(g, focus) }
        var server: [Reel] = []
        if cfg.server && StashServer.configured {
            if !early { msg = "الاتصال بخادم Stash…" }
            let map = await m.stashLinks(Array(m.performers.prefix(400))).map
            guard gen == g0 else { return }
            let byLocal = Dictionary(m.performers.compactMap { p in map[p.id].flatMap { $0.isEmpty ? nil : ($0, p) } }, uniquingKeysWith: { a, _ in a })
            if let sc = try? await StashServer.scenes(byLocal: byLocal), gen == g0 {
                for (g, ex) in sc { extras[g.key] = ex }
                var k = 0
                for r in rankReels(sc.map(\.0).filter(inFocus), taste, m.reelSig, favsOnly: fav, seed: seed, n: 200) {
                    let ex = extras[r.g.key]
                    let marks = markerSegments(ex?.markers ?? [], durationSec: r.g.du * 60)
                    if !marks.isEmpty { for mk in marks { server.append(r.variant(start: mk.start, len: mk.len, src: "Stash · لقطة" + (mk.label.isEmpty ? "" : ": \(mk.label)"))) } }
                    else { let s = shortSegment(key: r.g.key, durationSec: r.g.du * 60); server.append(s.len > 0 ? r.variant(start: s.start, len: s.len, src: "Stash · مقطع قصير") : r.variant(full: true, src: "Stash · فيديو كامل")) }
                    k += 1; if k % 4 == 0 { server.append(r.variant(full: true, src: "Stash · فيديو كامل")) }
                }
            }
        }
        var embeds: [Reel] = []
        if !cfg.emb.isEmpty {
            let cache = m.store.kv("embed_cache")?.object ?? [:]
            var groups: [FavCore.WorkGroup] = []
            for p in m.performers where !p.isMinor { for v in cache["\(p.id)"]?.array ?? [] {
                var g = FavCore.WorkGroup(key: v["k"]?.text ?? ""); g.t = v["t"]?.text ?? ""; g.p = v["p"]?.text ?? ""; g.tr = v["tr"]?.text ?? ""; g.du = v["du"]?.int ?? 0; g.who = [p]
                if cfg.emb.contains(where: { g.key.hasPrefix("emb:\($0):") }) { groups.append(g) }
            } }
            embeds = rankReels(groups.filter(inFocus), taste, m.reelSig, favsOnly: fav, seed: seed, n: 120).map { r in
                let src = embedSources.first { r.g.key.hasPrefix("emb:\($0.id):") }?.name ?? ""
                return r.variant(full: true, src: "\(src) · فيديو كامل")
            }
        }
        guard gen == g0 else { return }
        if early {
            add(weave(server, embeds, bPerA: 1), m, focus: focus)
        } else {
            let mine = weave(weave(trailers, server), embeds, bPerA: 1).filter { allowed($0, m, focus: focus) }
            feed = source == .all ? blend([.library: mine], before: []) : mine
            bad = []; good = []; alt = [:]
            msg = "فحص المقاطع…"
            await probeAhead(m, from: nil, n: 8)
            guard gen == g0 else { return }
            let now = Date().timeIntervalSince1970 * 1000
            let blocked = hosts.filter { $0.value["ok"]?.bool == false && !hostStale($0.value.object, now: now) }.map(\.key).sorted()
            let blockedNote = blocked.isEmpty ? "" : "\n\(blocked.count) مصدر محجوب على شبكتك الحالية (\(blocked.prefix(3).joined(separator: "، "))) — يُعاد فحصها تلقائيًا عند تغيّر الشبكة أو بعد 6 ساعات."
            msg = visible.isEmpty ? "لا مقاطع بعد — حدّث أعمال مفضلاتك من المصدرين، أو اضبط خادم Stash، أو سجّل الدخول من ⋯ ← «إعدادات المقاطع»." + blockedNote : ""
        }
        if source == .all, visible.isEmpty { startGlimpses(m, focus: focus); await waitGlimpses(g0); if !visible.isEmpty { msg = "" } }
        Task { await self.more(m, focus: focus, gen: g0, suggest: suggest && !fav && focus == nil) }
    }

    /// تبويب «الحسابات» وحده: مقاطع X وانستقرام (حسابات ممثلاتك + من تتابعهم + المقترح) — بلا إعلانات ولا مصادر أخرى.
    /// الترتيب بـ rankSocial (توقّع تفاعلك + إرهاق المكرر + تنويع الحسابات + توازن المتابَع/المقترح + استكشاف).
    /// صاحب الحساب إن كان من مكتبتك تظهر ممثلتك (والقاصر يُستبعد)، وإلا يظهر الحساب نفسه.
    @MainActor func socialReels(_ m: AppModel, focus: (String, String)?, seed: UInt64) -> [Reel] {
        let now = Date().timeIntervalSince1970
        let cache = m.store.kv("social_cache")?.object ?? [:]
        var owner: [String: Performer] = [:], byHandle: [String: Performer] = [:], clips: [SocialClip] = [], seen = Set<String>()
        for p in m.performers {
            for (pl, h) in socialHandles(p) { byHandle["\(pl.rawValue):\(h.lowercased())"] = p }
            for v in cache[p.id]?.array ?? [] { if let c = SocialClip(v), seen.insert(c.key).inserted { clips.append(c); owner[c.key] = p } }
        }
        for v in m.store.kv("social_feed")?.array ?? [] { if let c = SocialClip(v), seen.insert(c.key).inserted { clips.append(c) } }
        // المحفوظة على جهازك: تبقى حتى لو انتهى رابطها
        let saved = SocialSaved.all(m.store)
        for (c, _) in saved where seen.insert(c.key).inserted { clips.append(c) }
        let savedFiles = Dictionary(saved.map { ($0.0.key, $0.1) }, uniquingKeysWith: { a, _ in a })
        let sc = SocialCfg(m.store.kv("social_cfg"))
        // التعرّف بالوجه: مقطع من حساب غريب لممثلة من مكتبتك
        let faces = (m.store.kv("social_faces")?.object ?? [:]).compactMapValues { $0.object }
        hashes = (m.store.kv("social_hash")?.object ?? [:]).compactMapValues { $0.string.flatMap { UInt64($0, radix: 16) } }
        let only = focus?.0 == "pf" ? focus?.1 : nil
        let show = source == .accounts ? sc.shown : Set(SocialPlatform.allCases.filter { sc.enabled($0) })
        var cands: [SocialCandidate] = [], who: [String: Performer] = [:]
        faceTagged = [:]
        for c in socialVisible(clips.filter { clipAlive($0, now: now) || savedFiles[$0.key] != nil }, show: show, followingOnly: sc.followingSet) {
            if socialMuted(c, words: sc.muted) { continue }
            var p = owner[c.key] ?? byHandle["\(c.platform.rawValue):\(c.handle.lowercased())"]
            if p == nil, let f = faces[c.key], let pid = f["p"]?.string, let hit = m.performer(pid) {
                p = hit; faceTagged[c.key] = Int(((f["s"]?.number ?? 0) * 100).rounded())
            }
            guard let w = p, !w.isMinor, ClipGate.allows(ClipFacts(c, who: [w.id]), sig: m.reelSig, words: [], ignored: ignored, focus: only) else { continue }
            if savedFiles[c.key] == nil && (!hostUsable(hosts, c.video) || !qualityOk(quality, c.video, hqOnly: cfg.hqOnly)) { continue }
            who[c.key] = w
            cands.append(SocialCandidate(clip: c, whoId: w.id, inLibrary: p != nil, fav: p?.fav ?? false, taste: workTaste[w.id] ?? 0))
        }
        cands = dedupeSocial(cands, hashes: hashes)
        if focus == nil { stories = socialStories(cands, sig: m.reelSig); storyWho = Dictionary(cands.map { ($0.whoId, who[$0.clip.key]!) }, uniquingKeysWith: { a, _ in a }) }
        var ranked = rankSocial(cands, sig: m.reelSig, now: now, seed: seed)
        // حساب واحد (من صف الجديد أو صفحته): الذي لم تره أولًا ثم الأحدث — مثل فتح حسابه
        if focus?.0 == "pf" {
            ranked.sort { a, b in a.seen != b.seen ? !a.seen : a.cand.clip.ts > b.cand.clip.ts }
        }
        var out: [Reel] = []
        for r in ranked {
            let c = r.cand.clip
            socialMeta[c.key] = c; copies[c.key] = r.cand.copies.isEmpty ? nil : r.cand.copies
            if r.cand.inLibrary { socialInLib.insert(c.key) }
            var g = FavCore.WorkGroup(key: c.key)
            g.t = c.text.isEmpty ? (c.name.isEmpty ? "@\(c.handle)" : c.name) : String(c.text.prefix(160))
            g.p = c.poster; g.tr = c.video; g.u = c.link; g.d = c.day; g.y = String(c.day.prefix(4))
            g.du = max(1, Int((c.dur / 60).rounded(.up))); g.who = [who[c.key]!]
            if let f = focus, !ClipSession.fits(ClipFacts(c, who: g.who.map(\.id)), kind: f.0, value: f.1, names: g.who.map(\.name)) { continue }
            if let f = savedFiles[c.key] { alt[c.key] = f.absoluteString }
            let why = faceTagged[c.key].map { "تعرّفت عليها بالوجه، \($0)٪" } ?? r.why
            out.append(Reel(g: g, url: c.video, why: why, explore: r.why == "مقترح لك", src: "\(c.platform.name) · @\(c.handle)"))
        }
        return out
    }

    /// يضيف لنهاية الخلاصة ما جدّ (بدون إعادة ترتيب ما أمامك) — مثل التمرير اللانهائي.
    /// بعد التحليل (الوجوه والمكرر): يحدّث صف «الجديد» والوسوم دون أن يغيّر ما أمامك.
    @MainActor func applyAnalysis(_ m: AppModel, focus: (String, String)?, seed: UInt64) { _ = socialReels(m, focus: focus, seed: seed) }

    @discardableResult @MainActor func appendSocial(_ m: AppModel, focus: (String, String)?, seed: UInt64) -> Int {
        let have = Set(feed.map(\.id))
        let new = socialReels(m, focus: focus, seed: seed).filter { !have.contains($0.id) && m.reelSig.clips[$0.g.key]?["n"] == nil }
        add(new, m, focus: focus)
        return new.count
    }

    func markBlocked(_ m: AppModel, _ url: String, _ why: String) {
        hosts[hostOf(url)] = ["ok": false, "t": .double(Date().timeIntervalSince1970 * 1000), "why": .string(why)]
        try? m.store.setKV("reel_hosts", .object(hosts))
    }
    func recordQuality(_ m: AppModel, _ url: String, h: Double, audio: Bool?) {
        var q: [String: Double] = ["h": h]; if let a = audio { q["a"] = a ? 1 : 0 }
        quality[url] = q
        // حفظ واحد بعد دفعة الفحوص، خارج خيط الواجهة، وبحد أعلى (روابط الحسابات تنتهي وكان السجل يكبر بلا توقف)
        qualitySave?.cancel()
        let store = m.store
        qualitySave = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
            guard let self else { return }
            if self.quality.count > 4000 {
                let live = Set(m.works.map(\.tr)).union(self.feed.map(\.url))
                self.quality = self.quality.filter { live.contains($0.key) }
            }
            let snap = self.quality
            await Task.detached(priority: .utility) { try? store.setKV("reel_quality", .object(snap.mapValues { .object($0.mapValues { .double($0) }) })) }.value
        }
    }
}

struct ReelsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// ينفتح على مصدر بعينه («لمحات» من المشاهدة)، وما يتغيّر اللي اختاره هنا.
    var start: ClipSource? = nil
    @State private var st = ReelsState()
    @State private var source = ClipSource.all
    /// «جلسة»: تمشي لحالها. الوقف والرجوع يرجّع الخلاصة.
    @State private var session = false
    @State private var digesting = false
    @State private var sessionSheet = false
    @State private var whole: Reel?
    @State private var nextUp: FullTarget?
    @State private var cover: FullTarget?
    @State private var similar: BrowseEntry?
    var social: Bool { source == .accounts }
    @State private var lastMore = Date.distantPast
    @State private var socialShow = "all"
    @State private var socialStatus: [SocialPlatform: Bool] = [:]
    @State private var pill: String?
    @State private var grid: SocialGridTarget?
    @State private var savedSheet = false
    @State private var focus: (String, String, String)?
    @State private var cur: String?
    @State private var muted = false
    @State private var speed: Float = 1
    @State private var clean = false
    @State private var menuFor: Reel?
    @State private var full: Reel?
    @State private var seed = UInt64(Date().timeIntervalSince1970)
    @State private var library = false
    @State private var mix = ReelMix.all
    @State private var plus = ReelsPlus(nil)
    @State private var newCount = 0
    @State private var newDone = false
    @State private var sleepAt: Date?
    @State private var showFilters = false
    @State private var resumed = false
    @State private var started = false
    /// إعدادات المقاطع والحسابات وقت ترك الشاشة — لو تغيّرت من صفحاتها نعيد البناء عند الرجوع.
    @State private var leftWith: [JSONValue?] = []
    var settingsNow: [JSONValue?] { [model.store.kv("reels_cfg"), model.store.kv("social_cfg")] }

    var body: some View { sheets(screenBody) }

    private var screenBody: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if st.visible.isEmpty && social && !st.loading {
                SocialEmptyState(msg: st.msg, status: socialStatus, loading: st.loading) {
                    Task { st.loading = true; st.msg = "جلب الجديد…"; _ = await model.refreshSocialFeed(force: true); await rebuild() }
                }.padding(.top, 60)
            } else if st.visible.isEmpty && source == .glimpse && !st.loading {
                EmptyStateView(icon: "rectangle.stack", title: "خلصت اللمحات", message: st.msg, actionTitle: "دوّر مرة ثانية") { GlimpseFeed.shared.again(); Task { await rebuild() } }.frame(maxHeight: .infinity)
            } else if st.visible.isEmpty {
                VStack(spacing: 12) {
                    if st.loading { ProgressView() }
                    Text(st.msg.isEmpty ? "تجهيز المقاطع…" : st.msg).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding()
                    if social && !st.loading {
                        Button("جلب الآن") { Task { st.loading = true; st.msg = "جلب الجديد من X وانستقرام…"; _ = await model.refreshSocialFeed(force: true); await rebuild() } }
                            .buttonStyle(.primary)
                    }
                }.frame(maxHeight: .infinity)
            } else {
                pages
            }
            if !clean { topBar } else { HStack { Spacer(); Button { clean = false } label: { Image(systemName: "eye").padding(10) } }.padding(.top, 50) }
        }
        .onDisappear { keepPlace(); st.stopPrefetch(); leftWith = settingsNow; UIApplication.shared.isIdleTimerDisabled = false }
        .toolbar(.hidden, for: .navigationBar).toolbar(.hidden, for: .tabBar)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .playerScreen()
        .onChange(of: session) { _, s in UIApplication.shared.isIdleTimerDisabled = s }
        .task {
            guard !started else {   // رجعت من ملف ممثلة أو عمل: الخلاصة ومكانك فيها باقيين
                if leftWith != settingsNow || st.visible.isEmpty { muted = !ReelsCfg(model.store.kv("reels_cfg")).sound; await Task { await rebuild(); await refreshSocialIfStale() }.value }
                return
            }
            started = true
            let c = ReelsCfg(model.store.kv("reels_cfg"))
            source = start ?? c.source ?? (c.socialTab ? .accounts : .all)
            if start == nil, c.favTab, source != .accounts { mix = .favs }   // تبويب «مفضلاتي» القديم = فلتر «مفضلاتي فقط»
            muted = !c.sound
            plus = ReelsPlus.load(model)
            var saveNow = plus; if start == nil { saveNow.lastVisit = Date().timeIntervalSince1970 }; saveNow.save(model)   // الجلسة تقارن بآخر زيارة قبلها
            _ = DataSaver.monitor
            await Task { await rebuild(); await refreshSocialIfStale() }.value   // ما ينقطع البناء لو فتحت صفحة قبل ما يخلص
        }
    }

    private func sheets<V: View>(_ v: V) -> some View {
        v
        .sheet(item: $grid) { t in
            SocialAccountGrid(target: t, st: st) { id in
                focus = ("pf", t.id, t.title)
                Task { if await rebuild() { cur = id } }
            }.presentationDetents([.large])
        }
        .sheet(isPresented: $savedSheet) { SocialSavedView() }
        .sheet(isPresented: $sessionSheet) { ClipSessionSheet(st: st) { k, v, l in startSession(k, v, l) } }
        .sheet(item: $whole, onDismiss: { if let n = nextUp { nextUp = nil; cover = n } }) { r in
            FullWorkSheet(reel: r, st: st) { t in nextUp = t; whole = nil }.presentationDetents([.medium, .large])
        }
        .fullScreenCover(item: $cover) { t in FullTargetView(target: t) }
        .sheet(item: $similar) { e in NavigationStack { SiteSimilarView(entry: e) } }
        .task(id: sleepAt) {
            guard let at = sleepAt else { return }
            try? await Task.sleep(nanoseconds: UInt64(max(0, at.timeIntervalSinceNow) * 1_000_000_000))
            if !Task.isCancelled, sleepAt == at { dismiss() }
        }
        .sheet(item: $menuFor) { r in ReelMenu(reel: r, speed: $speed, clean: $clean, st: st, onWhole: { after { whole = r } }, onSession: { k, v, l in startSession(k, v, l) }, onCopy: { c in after { full = copy(c, of: r) } }) { remove(r) }.presentationDetents([.medium, .large]) }
        .fullScreenCover(item: $full) { r in FullVideoView(url: st.playURL(r), title: r.g.t, start: r.start, stash: st.extras[r.g.key]) }
        .sheet(isPresented: $library) { NavigationStack { ReelsLibraryView(groups: Dictionary(st.visible.filter { $0.lane == .accounts || $0.lane == .library }.map { ($0.g.key, $0.g) }, uniquingKeysWith: { a, _ in a })) } }
    }

    private var pages: some View {
        let warmNext = warmId
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(st.visible) { r in
                    page(r, warmNext)
                        .frame(width: screen.width, height: screen.height).clipped().id(r.id)
                }
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging).scrollIndicators(.hidden).ignoresSafeArea()
        .scrollPosition(id: $cur)
        .refreshable {
            if social { st.msg = "جلب الجديد من X وانستقرام…"; _ = await model.refreshSocialFeed(force: true) }
            seed &+= 1; _ = await Task { await rebuild() }.value
        }
        .onChange(of: cur) { _, c in arrived(c) }
    }
    /// وصل لمقطع: يفحص ويجهّز اللي بعده.
    private func arrived(_ c: String?) {
        Task { await st.probeAhead(model, from: c) }
        st.moved(model, to: c, focus: focusPair)
        // تشغيل بلا انتظار: المقاطع الثلاثة التالية تُحمَّل الآن (MP4 فقط)
        if source != .all, let c, newCount > 0, !newDone, let i = st.visible.firstIndex(where: { $0.id == c }), i >= newCount {
            newDone = true
            withAnimation(.spring) { pill = "شفت كل الجديد ✓" }
            Task { try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation { pill = nil } }
        }
        if source == .accounts || source == .all, let c, let i = st.visible.firstIndex(where: { $0.id == c }), !DataSaver.active(model) {
            let next = st.visible.dropFirst(i + 1).prefix(3).filter { $0.lane == .accounts }.map { st.playURL($0) }.filter { !$0.hasPrefix("file:") }
            Task.detached(priority: .utility) { for u in next { _ = await ClipCache.download(u) } }
        }
        // قرب النهاية في «الحسابات»: يُجلب الجديد ويُضاف للنهاية (مرة كل دقيقتين على الأكثر)
        if source == .accounts || source == .all, !session, let c, let i = st.visible.firstIndex(where: { $0.id == c }), i >= st.visible.count - 4,
           Date().timeIntervalSince(lastMore) > 120 {
            lastMore = Date()
            Task { _ = await model.refreshSocialFeed(force: true); seed &+= 1; showPill(st.appendSocial(model, focus: focusPair, seed: seed)) }
        }
    }

    var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                glassIcon("xmark") { dismiss() }.accessibilityLabel("إغلاق")
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    ForEach(ClipSource.top) { s in tab(s.title, source == s && focus == nil && !digesting) { choose(s) }.accessibilityIdentifier("reels.source.\(s.rawValue)") }
                }
                .padding(3).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark)
                Spacer(minLength: 0)
                Button { withAnimation(.snappy) { showFilters.toggle() } } label: {
                    glassLabel(showFilters ? "xmark" : "line.3.horizontal.decrease")
                        .overlay(alignment: .topTrailing) { if mix != .all || (social && socialShow != "all") { Circle().fill(Theme.gold).frame(width: 9, height: 9) } }
                }.accessibilityLabel("الفلاتر")
                Menu {
                    Section {
                        Button { muted.toggle(); var c = ReelsCfg(model.store.kv("reels_cfg")); c.sound = !muted; try? model.store.setKV("reels_cfg", c.json) } label: { Label(muted ? "تشغيل الصوت" : "كتم الصوت", systemImage: muted ? "speaker.wave.2" : "speaker.slash") }
                        Button { st.cfg.auto.toggle(); try? model.store.setKV("reels_cfg", st.cfg.json) } label: { Label(st.cfg.auto ? "وقّف العرض المتواصل" : "عرض متواصل", systemImage: "play.square.stack") }
                        Button { sessionSheet = true } label: { Label("جلسة", systemImage: "infinity") }.accessibilityIdentifier("reels.session")
                        Button { clean = true } label: { Label("الوضع النظيف", systemImage: "eye.slash") }
                        Menu {
                            ForEach([15, 30, 60], id: \.self) { m in Button("بعد \(m) دقيقة") { sleepAt = Date().addingTimeInterval(Double(m) * 60); showMsg("يتوقف بعد \(m) دقيقة") } }
                            if sleepAt != nil { Button("إلغاء المؤقت", role: .destructive) { sleepAt = nil } }
                        } label: { Label(sleepAt == nil ? "مؤقت إيقاف" : "مؤقت: \(Int(max(0, sleepAt!.timeIntervalSinceNow) / 60)) د", systemImage: "moon.zzz") }
                        Button { plus.saver.toggle(); var x = ReelsPlus.load(model); x.saver = plus.saver; x.save(model) } label: { Label(plus.saver ? "توفير البيانات شغّال" : "توفير البيانات", systemImage: "antenna.radiowaves.left.and.right") }
                    }
                    Section {
                        Button { library = true } label: { Label("سجلّي وإعجاباتي", systemImage: "clock.arrow.circlepath") }
                        Button { savedSheet = true } label: { Label("المقاطع المحفوظة", systemImage: "arrow.down.circle") }.accessibilityIdentifier("reels.saved")
                        NavigationLink(value: Route.stash) { Label("مكتبة ستاش", systemImage: "server.rack") }
                        NavigationLink(value: Route.social) { Label("إعدادات المقاطع", systemImage: "gearshape") }   // الحسابات، الشبكة، وحالة المصادر
                    }
                } label: { glassLabel("ellipsis") }.accessibilityLabel("خيارات").accessibilityIdentifier("reels.menu")
            }
            // الفلاتر مطوية: زر واحد يفتحها، وما اخترته يظهر ككبسولة صغيرة — حتى لا تغطي المقطع
            if focus == nil && (mix != .all || (social && socialShow != "all")) && !showFilters {
                Button { withAnimation(.snappy) { showFilters = true } } label: {
                    Label([mix != .all ? mix.rawValue : "", social && socialShow != "all" ? (SocialPlatform(rawValue: socialShow)?.name ?? "") : ""].facts(), systemImage: "line.3.horizontal.decrease")
                        .font(Theme.font(12.5, .semibold)).padding(.horizontal, 11).padding(.vertical, 5).background(.ultraThinMaterial, in: Capsule())
                }.buttonStyle(.plain).environment(\.colorScheme, .dark)
            }
            if showFilters && focus == nil {
                VStack(alignment: .leading, spacing: 8) {
                    chipsRow {
                        ForEach(ReelMix.allCases) { m in
                            chip(m == .newOnly && newCount > 0 ? "\(m.rawValue) \(newCount)" : m.rawValue, m.icon, mix == m) { mix = m; saveTab(); Task { await rebuild() } }
                        }
                    }
                    if source == .all || source == .library {
                        chipsRow {
                            chip("كل المصادر", "square.stack", source == .all) { choose(.all) }
                            chip(ClipSource.library.title, "film", source == .library) { choose(.library) }
                        }
                    }
                    if social {
                        chipsRow {
                            chip("كل المنصات", "square.grid.2x2", socialShow == "all") { pickPlatform("all") }
                            ForEach(SocialPlatform.allCases) { p in chip(p.name, "circle.fill", socialShow == p.rawValue) { pickPlatform(p.rawValue) } }
                        }
                    }
                }
                .padding(.vertical, 8).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16)).environment(\.colorScheme, .dark)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            // القصص فقط على أول مقطع (بعدها تختفي فلا تغطي المحتوى)
            if social && focus == nil && !showFilters && !st.stories.isEmpty && (cur == nil || cur == st.visible.first?.id) {
                SocialStoriesRow(stories: st.stories, who: st.storyWho) { s in
                    focus = ("pf", s.whoId, s.title); Task { await rebuild() }
                }.fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
            if !st.digest.isEmpty && (source == .all || social) && !digesting && !session && focus == nil && !showFilters && mix == .all && (cur == nil || cur == st.visible.first?.id) {
                DigestCard(count: st.digest.count, seconds: st.digestSeconds, play: startDigest) { ClipDigestStore.finish(model); withAnimation { st.digest = [] } }
            }
            if let p = pill {
                Text(p).font(Theme.font(13, .semibold)).foregroundStyle(Theme.onPrimary)
                    .padding(.horizontal, 14).padding(.vertical, 7).background(Theme.primary, in: Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if focus != nil || digesting { Button { endFocus() } label: { Label(focusTitle, systemImage: "xmark.circle.fill").font(Theme.font(13)).padding(.horizontal, 12).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule()) }.environment(\.colorScheme, .dark) }
            if !st.msg.isEmpty && !st.visible.isEmpty { Text(st.msg).font(Theme.font(12)).foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.5), in: Capsule()) }
        }.padding(.top, 48).padding(.horizontal, 10)
        .fixedSize(horizontal: false, vertical: true)
    }
    func glassIcon(_ name: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { glassLabel(name) } }
    func chipsRow<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { c() }.padding(.horizontal, 10) }
            .fixedSize(horizontal: false, vertical: true)
    }
    func chip(_ t: String, _ icon: String, _ on: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Label(t, systemImage: icon).font(Theme.font(12.5, on ? .bold : .medium)).labelStyle(.titleOnly)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: Capsule())
                .foregroundStyle(on ? .black : .white)
        }.buttonStyle(.plain)
    }
    func pickPlatform(_ v: String) {
        socialShow = v
        var c = SocialCfg(model.store.kv("social_cfg")); c.show = v; try? model.store.setKV("social_cfg", c.json)
        Task { await rebuild() }
    }
    func glassLabel(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 38, height: 38).background(.ultraThinMaterial, in: Circle()).environment(\.colorScheme, .dark)
    }
    func showMsg(_ t: String) { withAnimation(.spring) { pill = t }; Task { try? await Task.sleep(nanoseconds: 2_200_000_000); withAnimation { pill = nil } } }
    func tab(_ t: String, _ on: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Text(t).font(Theme.font(14.5, on ? .bold : .medium)).foregroundStyle(on ? .black : .white.opacity(0.8))
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: Capsule())
        }.buttonStyle(.plain)
    }
    func saveTab() {
        guard start == nil else { return }
        var c = ReelsCfg(model.store.kv("reels_cfg")); c.favTab = mix == .favs; c.socialTab = social; c.source = source
        try? model.store.setKV("reels_cfg", c.json)
    }
    func choose(_ s: ClipSource) {
        source = s; focus = nil; session = false; digesting = false
        saveTab()
        Task { await rebuild(); await refreshSocialIfStale() }
    }
    var focusPair: (String, String)? { focus.map { ($0.0, $0.1) } }
    var focusTitle: String {
        let name = digesting ? "خلاصة الأسبوع" : focus?.2 ?? ""
        guard session else { return name }
        let l = st.visible, left = l.count - 1 - (l.firstIndex { $0.id == cur } ?? 0)
        return [digesting ? name : "جلسة: \(name)", left > 0 ? "باقي \(left)" : "آخر واحد"].facts()
    }
    var covered: Bool { full != nil || menuFor != nil || whole != nil || cover != nil || similar != nil || sessionSheet || grid != nil || savedSheet || library }

    @ViewBuilder func page(_ r: Reel, _ warmNext: String?) -> some View {
        let on = cur == r.id && !covered, warm = warmNext == r.id && !covered
        if let i = st.glimpses[r.g.key] {
            GlimpsePage(item: i, active: on, warm: warm, clean: clean, session: session, onEnd: { ended(r) }, onMenu: { menuFor = r }, onWhole: { playGlimpse(i) },
                        onSimilar: { similar = BrowseEntry.site(i.hit, who: i.who, marks: SiteStore.shared.marks) }, onNope: { dropGlimpse(r, i) })
        } else {
            ReelPage(reel: r, active: on, muted: muted, speed: speed, clean: clean, st: st,
                     onEnd: { ended(r) }, onMenu: { menuFor = r }, onFull: { full = r },
                     onFocus: { k, v, l in focus = (k, v, l); Task { await rebuild() } },
                     onFail: { skipFailed(r) }, onAccount: { id, t in grid = SocialGridTarget(id: id, title: t) },
                     onNope: { remove(r) }, session: session, onOpen: { cover = $0 }, onWhole: { whole = r }, warm: warm)
        }
    }

    // MARK: لمحات داخل الخلاصة
    func playGlimpse(_ i: GlimpseRules.Item) {
        let line = st.visible.compactMap { st.glimpses[$0.g.key] }
        SitePlayQueue.note(line.map(\.hit))
        for x in line { SitePlayQueue.setWho(x.hit.page, x.who) }
        SitePlayQueue.setLine(Array(line.drop { $0.id != i.id }.map(\.hit)))
        cover = .site(SitePlayItem(page: i.hit.page, title: HitRules.display(i.hit.title), thumb: i.hit.thumb), at: nil)
    }
    func dropGlimpse(_ r: Reel, _ i: GlimpseRules.Item) {
        SiteStore.shared.hide(i.hit)
        remove(r)
        GlimpseFeed.shared.drop(i)
        model.flash("تمام، أقلل اللي مثله") { SiteStore.shared.bringBack(i.hit, pid: nil) }
    }

    // MARK: «جلسة» و«خلاصة الأسبوع»
    func startSession(_ kind: String, _ value: String, _ title: String) {
        if source == .library || source == .accounts { source = .all }   // الجلسة من كل المصادر
        showFilters = false; digesting = false
        focus = (kind, value, title); session = true
        Task { if await rebuild(), st.visible.isEmpty { showMsg("ما فيه مقاطع تكفي جلسة"); endFocus() } }
    }
    func startDigest() {
        let l = st.digest
        ClipDigestStore.finish(model)
        st.loading = false; st.gen += 1   // بناء باقي في الخلفية ما يضيف عليها
        st.feed = l; st.digest = []; digesting = true; session = true
        cur = l.first?.id
        Task { await st.probeAhead(model, from: nil, n: 8) }
    }
    func endFocus() {
        let whole = digesting || session
        focus = nil; session = false; digesting = false
        if whole, let s = ReelsCfg(model.store.kv("reels_cfg")).source, start == nil { source = s }
        Task { await rebuild() }
    }
    /// خلص المقطع: الجلسة والعرض المتواصل ينتقلون.
    func ended(_ r: Reel) {
        guard session || st.cfg.auto, cur == r.id else { return }
        if session, st.visible.last?.id == r.id { session = false; showMsg(digesting ? "خلصت خلاصة الأسبوع" : "خلصت الجلسة"); return }
        next(after: r)
    }
    /// شاشة بعد ما يقفل شيت القائمة.
    func after(_ f: @escaping @MainActor () -> Void) { Task { try? await Task.sleep(nanoseconds: 450_000_000); f() } }
    /// نفس المقطع من حساب ثاني، في المشغّل الكامل.
    func copy(_ c: SocialClip, of r: Reel) -> Reel {
        var g = r.g
        g = FavCore.WorkGroup(key: c.key); g.t = r.g.t; g.who = r.g.who
        return Reel(g: g, url: c.video, why: "", src: "@\(c.handle)")
    }
    /// تبويب «الحسابات»: إن مرّ 30 دقيقة على آخر جلب يُجلب الجديد ثم تُعاد الخلاصة.
    func refreshSocialIfStale() async {
        guard source == .accounts || source == .all, focus == nil, !digesting else { return }
        socialShow = SocialCfg(model.store.kv("social_cfg")).show
        for p in SocialPlatform.allCases { socialStatus[p] = await SocialSession.signedIn(p) }
        let r = await model.refreshSocialFeed()
        Task { await model.analyzeSocial(); if source == .accounts { st.applyAnalysis(model, focus: focusPair, seed: seed) } }
        guard source == .accounts || source == .all, focus == nil, !digesting, !r.isEmpty else { return }
        if st.visible.isEmpty { await rebuild() } else { showPill(st.appendSocial(model, focus: focusPair, seed: seed)) }
    }
    func showPill(_ n: Int) {
        guard n > 0 else { return }
        withAnimation(.spring) { pill = "وصل \(n) مقطع جديد" }
        Task { try? await Task.sleep(nanoseconds: 2_800_000_000); withAnimation { pill = nil } }
    }
    /// مقاس الشاشة الكامل (ثابت) — يمنع تكبير الفيديو أو قفزه حين تختفي الأشرطة.
    var screen: CGSize { (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.size ?? CGSize(width: 390, height: 844) }
    @discardableResult func rebuild() async -> Bool {
        let lv = plus.lastVisit, filter = focus == nil ? mix : .all, solo = session, app = model
        // نفس الفلتر على اللي يوصل بعد البناء. في الجلسة: ما ينتقل لحاله (صفحات مضمّنة) ولا فيديو كامل
        let state = st
        state.accepts = { [weak state] r in
            if solo, r.full || r.g.key.hasPrefix("emb:") { return false }
            return filter == .all || filter.accepts(r, app, meta: state?.socialMeta[r.g.key], lastVisit: lv)
        }
        guard await st.build(model, source: source, favs: mix == .favs, focus: focusPair, seed: seed, suggest: mix == .all && !session) else { return false }
        if solo { st.feed = st.feed.filter { st.accepts($0) } }
        if mix != .all && focus == nil {
            st.feed = st.feed.filter { mix.accepts($0, model, meta: st.socialMeta[$0.g.key], lastVisit: lv) }
            if st.feed.isEmpty { st.msg = mix == .newOnly ? "لا جديد منذ آخر زيارة — شفت كل شي" : "لا مقاطع في «\(mix.rawValue)» الآن" }
        }
        // الجديد منذ آخر زيارة أولًا (بترتيبه)، ثم الباقي
        let fresh = st.feed.filter { ReelNew.isNew($0, meta: st.socialMeta[$0.g.key], since: lv) }
        newCount = fresh.count; newDone = false
        if !fresh.isEmpty && focus == nil {
            let ids = Set(fresh.map(\.id)), sorted = fresh + st.feed.filter { !ids.contains($0.id) }
            st.feed = source == .all ? st.blend(Dictionary(grouping: sorted, by: \.lane), before: []) : sorted   // «الكل»: الجديد أول كل مصدر، والخلط يبقى
            if mix != .newOnly { showMsg("\(fresh.count) جديد منذ آخر زيارة") }
        }
        applyResume()
        let at = source == .glimpse && focus == nil ? GlimpseFeed.shared.at.map { "glm:" + $0 } : nil   // «لمحات» تكمل من مكانها
        cur = st.visible.first { $0.id == at }?.id ?? st.visible.first?.id
        st.at = cur
        return true
    }
    /// المقطع التالي: يُجهَّز مشغله صامتًا متوقفًا (بلا صوت) حتى يبدأ فورًا عند السحب.
    var warmId: String? {
        guard let c = cur else { return nil }
        let l = st.visible
        guard let i = l.firstIndex(where: { $0.id == c }), i + 1 < l.count else { return nil }
        return l[i + 1].id
    }
    var tabKey: String { source == .all ? (mix == .favs ? "f" : "a") : source == .accounts ? "s" : source.rawValue }
    /// مكانك في المقاطع (kv: reels_resume) — ترجع له إذا فتحت خلال 30 دقيقة.
    func keepPlace() {
        guard let c = cur, focus == nil, !digesting, start == nil else { return }
        try? model.store.setKV("reels_resume", ["id": .string(c), "t": .double(Date().timeIntervalSince1970), "tab": .string(tabKey)])
    }
    /// أول بناء فقط: المقطع اللي وقفت عنده يرجع أول الخلاصة.
    func applyResume() {
        guard !resumed else { return }
        resumed = true
        guard focus == nil, mix == .all || mix == .favs, let r = model.store.kv("reels_resume"), let id = r["id"]?.string, r["tab"]?.string == tabKey,
              Date().timeIntervalSince1970 - (r["t"]?.number ?? 0) < 1800,
              let i = st.feed.firstIndex(where: { $0.id == id }), i > 0, !st.bad.contains(id) else { return }
        let x = st.feed.remove(at: i)
        st.feed.insert(x, at: 0)
    }
    func next(after r: Reel) { let l = st.visible; if let i = l.firstIndex(where: { $0.id == r.id }), i + 1 < l.count { withAnimation { cur = l[i + 1].id } } }
    func remove(_ r: Reel) { next(after: r); st.feed.removeAll { $0.id == r.id }; st.at = cur; st.sweep(model, focus: focusPair) }
    /// مقطع فشل أثناء التشغيل ⇒ يُتخطى تلقائيًا للتالي بلا رسالة خطأ.
    func skipFailed(_ r: Reel) { if cur == r.id { next(after: r) }; st.bad.insert(r.id) }
}

/// صفحة مقطع: مشغّل Apple (AVPlayer)، نقرة = إيقاف، نقرتان = ♥ مكان الإصبع، سحب لليسار = ملفها، ضغط مطوّل = القائمة.
struct ReelPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let reel: Reel; let active: Bool; let muted: Bool; let speed: Float; let clean: Bool; let st: ReelsState
    let onEnd: () -> Void; let onMenu: () -> Void; let onFull: () -> Void; let onFocus: (String, String, String) -> Void
    var onFail: () -> Void = {}
    /// صفحة الحساب (شبكة مقاطعه) — لمقاطع «الحسابات».
    var onAccount: (String, String) -> Void = { _, _ in }
    /// «مو مهتم»: إشارة سلبية فورية + إزالة المقطع.
    var onNope: () -> Void = {}
    /// «جلسة»: ينتقل لحاله بعد ``ClipSession/stay(_:)``.
    var session = false
    var onOpen: (FullTarget) -> Void = { _ in }
    var onWhole: () -> Void = {}
    /// المقطع التالي: يُحضَّر مشغله متوقفًا (لا يُسمع ولا يُشغَّل) ليبدأ فورًا.
    var warm = false
    @Environment(\.scenePhase) private var phase
    /// نسخة حيّة من [active] تقرأها المهام والإشعارات (قيمة let داخل الإغلاق تبقى قديمة فيشتغل صوت مقطع تركته).
    @State private var live = false
    @State private var translate = false
    @State private var player: AVPlayer?
    @State private var paused = false
    @State private var hearts: [Heart] = []
    @State private var watch = Date.distantPast
    @State private var watched: Double = 0
    @State private var loops = 0
    @State private var observer: Any?
    @State private var tokens: [NSObjectProtocol] = []
    @State private var preparing: Task<Void, Never>?
    @State private var failed = ""
    /// في كائن مستقل: تحديثه مرتين كل ثانية يرسم الشريط فقط، لا الصفحة كلها.
    @State private var progress = ReelProgress()
    @State private var expanded = false
    @State private var passed = false
    /// نسبة عرض/ارتفاع الفيديو الفعلية (تُقرأ عند الجاهزية).
    @State private var ratio: Double = 0

    var g: FavCore.WorkGroup { reel.g }
    var liked: Bool { model.reelSig.clips[g.key]?["l"] == 1 }
    var saved: Bool { model.reelSig.clips[g.key]?["s"] == 1 }

    var body: some View {
        ZStack {
            Color.black
            if !g.p.isEmpty && !(player != nil && ratio > 0 && fillScreen) { PhotoView(ref: g.p).blur(radius: 30).opacity(0.45) }   // فيديو يملأ الشاشة يغطيها: بلا تمويه يُحسب مع كل إطار
            if g.key.hasPrefix("emb:") { if active { EmbedWeb(url: reel.url).padding(.vertical, 90) } }
            else if let player { PlayerLayerView(player: player, fill: fillScreen).allowsHitTesting(false) }
            else if failed.isEmpty {
                ZStack {
                    if g.key.hasPrefix("soc:") && !g.p.isEmpty { PhotoView(ref: g.p, fit: true).allowsHitTesting(false) }   // الصورة فورًا بدل الانتظار
                    ProgressView().tint(.white)
                }
            }
            if !failed.isEmpty { Text("تعذّر تشغيل هذا المقطع — ننتقل للتالي").font(Theme.font(13)).foregroundStyle(.white.opacity(0.7)).padding().multilineTextAlignment(.center) }
            if paused { Image(systemName: "play.fill").font(.system(size: 60)).foregroundStyle(.white.opacity(0.7)) }
            ForEach(hearts) { h in Image(systemName: "heart.fill").font(.system(size: 96)).foregroundStyle(Theme.rose).position(h.at).transition(.scale.combined(with: .opacity)).allowsHitTesting(false) }
            // طبقة اللمس للمقطع نفسه (نقرة/نقرتين/ضغط مطوّل/سحب) — تحت الأزرار مو فوقها.
            // كانت على الصفحة كلها، فتسرق اللمسات من أزرار الجنب (خصوصًا في iOS 18+).
            if !g.key.hasPrefix("emb:") {
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture(count: 2).onEnded { v in like(at: v.location) }.exclusively(before: TapGesture().onEnded { togglePause() }))
                    .onLongPressGesture { onMenu() }
                    .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in if v.translation.width < -80 && abs(v.translation.height) < 60 { openProfile() } })
            }
            if !clean { if let c = st.socialMeta[g.key] { socialOverlay(c) } else if let mo = st.moments[g.key] { momentOverlay(mo) } else { overlay } }
            if player != nil && !g.key.hasPrefix("emb:") {   // شريط التقدم
                ReelProgressBar(progress: progress)
            }
        }
        .onChange(of: active) { _, a in
            live = a
            if a { prepare(); activate() } else { deactivate(); if warm { rewind() } else { teardown() } }
        }
        .onChange(of: warm) { _, w in if !active { if w { prepareWarm() } else { teardown() } } }
        .onAppear { live = active; if active { prepare(); activate() } else if warm { prepareWarm() } }
        .onDisappear { live = false; deactivate(); teardown() }
        .onChange(of: phase) { _, ph in
            // الخلفية / مركز التحكم: يوقف؛ الرجوع يكمل المقطع الظاهر فقط
            guard let p = player else { return }
            if ph != .active { p.pause() } else if live && !paused { play(p) }
        }
        .onChange(of: muted) { _, m in player?.isMuted = m }
        .onChange(of: st.sent) { _, s in if s == reel.id { hold(); st.sent = nil } }
        .onChange(of: speed) { _, s in if active && !paused { player?.rate = s } }
    }

    var overlay: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack { ForEach(g.who.prefix(3)) { p in Button("@\(p.name)") { onFocus("pf", p.id, p.name) }.font(Theme.display(19)) } }
                    Text(g.t).font(Theme.font(13.5)).lineLimit(2)
                    if !g.tg.isEmpty { HStack { ForEach(g.tg.prefix(4), id: \.self) { t in Button("#\(t)") { onFocus("tg", t, "#\(t)") }.font(Theme.font(12.5, .semibold)) } } }
                    Text(reel.why).font(Theme.font(12)).foregroundStyle(.white.opacity(0.8))
                    Button { if !g.s.isEmpty { onFocus("st", g.s, g.s) } } label: { Label([g.s, g.y, reel.src].facts(), systemImage: "building.2").font(Theme.font(12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                }.foregroundStyle(.white)
                Spacer()
                VStack(spacing: 12) {
                    if let p = g.who.first { avatar(p) }
                    side(liked ? "heart.fill" : "heart", liked ? Theme.rose : .white, "إعجاب") { toggleLike() }
                    side(saved ? "bookmark.fill" : "bookmark", saved ? Theme.gold : .white, "حفظ") { model.reelSig = toggleSave(model.reelSig, g); model.saveReelSig() }
                    if reel.len > 0 || reel.full { side("play.rectangle.fill", .white, "كاملًا") { model.reelSig = recordAction(model.reelSig, g, "full"); model.saveReelSig(); player?.pause(); onFull() } }
                    else if g.key.hasPrefix("soc:"), let u = URL(string: g.u) { side("arrow.up.forward.app", .white, "المنشور") { player?.pause(); openURL(u) } }
                    else if !g.key.hasPrefix("stash:") && !g.key.hasPrefix("emb:") && !g.key.hasPrefix("cand:") { NavigationLink(value: Route.work(g.key)) { sideLabel("note.text", .white, "العمل") } }
                    extraSide
                }
            }
            .padding(.horizontal, Space.page).padding(.bottom, 54)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
        }
    }

    func avatar(_ p: Performer) -> some View {
        ZStack(alignment: .bottom) {
            Button { openProfile() } label: { Avatar(p: p, size: 48) }
            if st.candById[p.id] != nil || !(model.performer(p.id)?.fav ?? true) {
                Button { follow(p) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(Theme.rose, in: Circle()) }.offset(y: 10)
            }
        }
    }
    func side(_ icon: String, _ c: Color, _ t: String, _ f: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); f() } label: { sideLabel(icon, c, t) }.buttonStyle(PressScale())
    }
    func sideLabel(_ icon: String, _ c: Color, _ t: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 21, weight: .semibold)).foregroundStyle(c)
                .frame(width: 46, height: 46).background(.ultraThinMaterial, in: Circle()).environment(\.colorScheme, .dark)
            if !t.isEmpty { Text(t).font(Theme.font(10.5, .medium)).foregroundStyle(.white).lineLimit(1) }
        }.frame(minWidth: 56).contentShape(Rectangle()).shadow(color: .black.opacity(0.35), radius: 4)
    }
    /// أزرار مشتركة: «للمشاهدة» للأعمال، «مو مهتم»، و«نافذة صغيرة».
    @ViewBuilder var extraSide: some View {
        if !g.key.hasPrefix("soc:") && !g.key.hasPrefix("stash:") && !g.key.hasPrefix("emb:") && !g.key.hasPrefix("cand:"), let work = model.work(g.key) {
            let queued = work.q
            side(queued ? "bookmark.circle.fill" : "text.badge.plus", queued ? Theme.gold : .white, queued ? "في قائمتك" : "للمشاهدة") { toggleQueue() }
        }
        if !g.key.hasPrefix("emb:") {   // يظهر بس لمن فيه تلفزيون موصول؛ ينجح ⇒ يوقف المقطع هنا
            // ضغطة، أو سحبة من الزر لفوق: يكمل هناك من نفس المكان وبعده اللي بعده هنا
            TVPlayButton(style: .side, send: { await toTV() }, onSent: { player?.pause(); paused = true })
                .highPriorityGesture(DragGesture(minimumDistance: 24).onEnded { v in
                    guard v.translation.height < -50 else { return }
                    Task { let ok = await toTV(); if ok { player?.pause(); paused = true }; TVPlay.report(ok, model) }
                })
        }
        side("hand.thumbsdown", .white, "مو مهتم") { nope() }
        if player != nil || g.key.hasPrefix("emb:") {
            side("moon.fill", .white, "تعتيم") { dark() }
        }
        if AVPictureInPictureController.isPictureInPictureSupported(), !g.key.hasPrefix("emb:"), player != nil {
            side("pip.enter", .white, "نافذة") { startPiP() }
        }
    }
    // الإعلان المقصوص يبدأ من نصه: المكان من المشغّل نفسه
    private func toTV() async -> Bool { await st.toTV(reel, at: player?.currentTime().seconds ?? 0) }
    func nope() { model.reelSig = recordAction(model.reelSig, g, "nope"); model.saveReelSig(); Haptic.tap(); onNope() }
    func dark() { Blackout.shared.show(pause: { player?.pause() }, resume: { if let p = player, live, !paused { play(p) } }) }
    func hold() { player?.pause(); paused = true }
    func toggleQueue() {
        guard let cur = model.work(g.key) else { return }
        let on = !cur.q
        model.save(applyToGroup(cur, in: Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) { $0["q"] = on ? .int(1) : nil })
        Haptic.tap(); model.toast = on ? "أُضيف إلى «للمشاهدة»" : "أُزيل من «للمشاهدة»"
    }
    func startPiP() {
        guard let p = player, let item = p.currentItem, let asset = item.asset as? AVURLAsset else { return }
        let t = p.currentTime().seconds
        p.pause(); paused = true
        if !PiPManager.shared.start(url: asset.url, at: t.isFinite ? t : 0, muted: false) { model.toast = "النافذة الصغيرة غير متاحة هنا" }
    }

    // MARK: التشغيل
    func prepare() {
        guard player == nil, preparing == nil, !g.key.hasPrefix("emb:") else { return }
        preparing = Task { @MainActor in
            defer { if !Task.isCancelled { preparing = nil } }
            let src = st.playURL(reel)
            var url = URL(string: src)
            if let c = ClipCache.cached(src) { url = c }
            if let ex = st.extras[g.key], !ex.direct, let h = await StashServer.hls(ex.id) { url = URL(string: h) }
            if Task.isCancelled { return }
            guard let u = url else { failed = "رابط غير صالح"; return }
            let item = AVPlayerItem(asset: mediaAsset(u, headers: st.headers[g.key]))
            if DataSaver.active(model) { item.preferredForwardBufferDuration = 2; item.preferredPeakBitRate = 1_500_000 }   // بيانات الجوال: أخف
            else { item.preferredForwardBufferDuration = 0; item.preferredPeakBitRate = 0 }   // واي فاي: النظام يختار المخزن (أقل تقطيع)
            // من الشبكة: ينتظر مخزنًا كافيًا بدل البدء الفوري ثم التقطيع؛ الملف المحفوظ يبدأ فورًا
            let p = AVPlayer(playerItem: item); p.isMuted = muted; p.automaticallyWaitsToMinimizeStalling = !u.isFileURL
            if reel.start > 0 { await p.seek(to: CMTime(seconds: Double(reel.start), preferredTimescale: 600)) }
            if Task.isCancelled { p.replaceCurrentItem(with: nil); return }   // الصفحة اختفت قبل الجاهزية
            observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { t in tick(t, p) }
            let t1 = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in guard player === p, live, !paused else { return }; loops += 1; ended(p); p.seek(to: CMTime(seconds: Double(reel.start), preferredTimescale: 600)); if live && !paused { play(p) } }
            let t2 = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { n in guard player === p else { return }; fail((n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? "") }
            tokens = [t1, t2]
            player = p
            Task { await measure(item) }
            if live { activate() }
        }
    }
    /// تحضير المقطع التالي (متوقف وصامت حتى يصير هو الظاهر) — لا يُحضَّر على بيانات الجوال مع «توفير البيانات».
    func prepareWarm() {
        guard !live, !DataSaver.active(model) else { return }
        prepare()
    }
    /// صفحة صارت «التالي» بعد ما رجعت فوقها: يبقى مشغلها جاهزًا من البداية.
    func rewind() {
        guard let p = player else { return }
        p.pause(); loops = 0; progress.value = 0
        p.seek(to: CMTime(seconds: Double(reel.start), preferredTimescale: 600))
    }
    /// الفيديو الطولي (9:16 تقريبًا) يملأ الشاشة مثل تيك توك (قص بسيط من الجانبين)؛ الأفقي والمربع يظهران كاملين فوق الخلفية الضبابية.
    var fillScreen: Bool {
        var r = ratio
        if r == 0, let c = st.socialMeta[g.key], c.w > 0, c.h > 0 { r = Double(c.w) / Double(c.h) }
        return r >= 0.5 && r <= 0.6
    }
    /// تشغيل بلا تقطيع: من الشبكة ينتظر المخزن، والملف المحفوظ فورًا.
    func play(_ p: AVPlayer) {
        if p.automaticallyWaitsToMinimizeStalling { p.rate = speed } else { p.playImmediately(atRate: speed) }
    }
    func tick(_ t: CMTime, _ p: AVPlayer) {
        guard player === p else { return }
        if live { st.second = t.seconds }
        if ratio == 0, let sz = p.currentItem?.presentationSize, sz.width > 0, sz.height > 0 { ratio = sz.width / sz.height }
        if p.currentItem?.status == .failed { fail(p.currentItem?.error?.localizedDescription ?? "") }
        let total = reel.len > 0 ? Double(reel.len) : (p.currentItem?.duration.seconds ?? 0)
        if total.isFinite && total > 0 { progress.value = (t.seconds - Double(reel.start)) / total }
        if session, live, !paused, !passed, loops == 0, t.seconds - Double(reel.start) >= 90 { passed = true; onEnd() }
        if live && reel.len > 0 && t.seconds >= Double(reel.start + reel.len) { loops += 1; ended(p); p.seek(to: CMTime(seconds: Double(reel.start), preferredTimescale: 600)) }
    }
    /// خلص مرة. في الجلسة القصير يعيد شوي قبل ما ينتقل.
    func ended(_ p: AVPlayer) {
        guard session else { onEnd(); return }
        let one = reel.len > 0 ? Double(reel.len) : p.currentItem?.duration.seconds ?? 0
        guard !passed, !one.isFinite || Double(loops) * one >= ClipSession.stay(one) - 0.5 else { return }
        passed = true; onEnd()
    }
    func fail(_ why: String) {
        guard failed.isEmpty else { return }
        failed = looksBlocked(why) ? "الخادم محجوب على شبكتك" : "الخادم لا يستجيب"
        if !g.key.hasPrefix("stash:") && reel.lane != .moment && looksBlocked(why) { st.markBlocked(model, reel.url, why) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { onFail() }
    }
    /// الجودة الحقيقية: الدقة ووجود صوت — المعاينات الصامتة أو الأقل من 480p تُتخطى (إن فُعّل «إعلانات حقيقية فقط»).
    func measure(_ item: AVPlayerItem) async {
        guard let tracks = try? await item.asset.load(.tracks) else { return }
        let video = tracks.first { $0.mediaType == .video }
        let size = (try? await video?.load(.naturalSize)) ?? .zero
        let audio = tracks.contains { $0.mediaType == .audio }
        if size.height > 0 && !g.key.hasPrefix("stash:") && reel.lane != .moment { st.recordQuality(model, reel.url, h: Double(size.height), audio: audio) }
    }
    func activate() {
        guard let p = player, live else { return }
        progress.value = 0; failed = ""; passed = false
        // صوت واحد فقط: النافذة الصغيرة تتوقف لما يبدأ مقطع جديد
        if PiPManager.shared.active { PiPManager.shared.stop() }
        ReelAudio.ensure()
        paused = false; watch = Date(); p.isMuted = muted; play(p)
    }
    func deactivate() {
        player?.pause()
        if watch > .distantPast {
            let secs = Date().timeIntervalSince(watch); watch = .distantPast; watched += secs
            let dur = reel.len > 0 ? Double(reel.len) : max(1, player?.currentItem?.duration.seconds.isFinite == true ? player!.currentItem!.duration.seconds : Double(g.du * 60))
            model.reelSig = recordView(model.reelSig, g, frac: Double(loops) + min(1, watched / dur), secs: watched)
            model.saveReelSig()
        }
    }
    /// تنظيف كامل: المراقبات (كانت تتراكم مع كل مقطع ولا تُزال) والمشغل والتحضير الجاري.
    func teardown() {
        preparing?.cancel(); preparing = nil
        if let o = observer { player?.removeTimeObserver(o) }; observer = nil
        for t in tokens { NotificationCenter.default.removeObserver(t) }; tokens = []
        player?.pause(); player?.replaceCurrentItem(with: nil); player = nil
    }
    func togglePause() { guard let p = player else { return }; paused.toggle(); if paused { p.pause() } else { play(p) } }
    func like(at pt: CGPoint) {
        let id = Int(Date().timeIntervalSince1970 * 1000)
        withAnimation(.spring) { hearts.append(Heart(id: id, at: pt)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { withAnimation { hearts.removeAll { $0.id == id } } }
        if !liked { model.reelSig = recordView(model.reelSig, g, frac: 1, like: true); model.saveReelSig() }
    }
    func toggleLike() {
        if liked { model.reelSig.clips[g.key]?["l"] = nil } else { model.reelSig = recordView(model.reelSig, g, frac: 1, like: true) }
        model.saveReelSig()
    }
    func openProfile() {
        guard let p = g.who.first, model.performer(p.id) != nil else { return }
        model.reelSig = recordAction(model.reelSig, g, "profile"); model.saveReelSig()
        onFocus("pf", p.id, p.name)
    }
    func follow(_ p: Performer) {
        if let c = st.candById[p.id] {
            Haptic.success()
            model.reelSig = recordAction(model.reelSig, g, "follow"); model.saveReelSig()
            Task { model.toast = await model.addCandidate(c, feats: model.discover.candFeats[c.id] ?? [:]); st.candById[p.id] = nil }
            return
        }
        guard let cur = model.performer(p.id) else { return }
        if model.save(cur.with(["fav": true])) { model.reelSig = recordAction(model.reelSig, g, "follow"); model.saveReelSig(); model.toast = "أُضيفت \(p.name) لمفضلاتك" }
    }
}

// MARK: واجهة مقاطع «الحسابات» — على نمط الريلز: صاحب الحساب والمنصة، الوصف القابل للتوسيع، الشعبية، وأزرار جانبية.
extension ReelPage {
    @ViewBuilder func socialOverlay(_ c: SocialClip) -> some View {
        let who = g.who.first
        let inLib = st.socialInLib.contains(g.key)
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    // صاحب الحساب
                    HStack(spacing: 10) {
                        ZStack(alignment: .bottomTrailing) {
                            Button { player?.pause(); if let who { onAccount(who.id, inLib ? who.name : (c.name.isEmpty ? "@\(c.handle)" : c.name)) } } label: {
                                Group { if let who, !who.cover.isEmpty { Avatar(p: who, size: 42) } else { PlatformBadge(p: c.platform, size: 42) } }
                            }.buttonStyle(.plain)
                            PlatformBadge(p: c.platform, size: 17).offset(x: 3, y: 3)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(inLib ? (who?.name ?? c.handle) : (c.name.isEmpty ? "@\(c.handle)" : c.name)).font(Theme.display(17)).lineLimit(1)
                                if inLib { Image(systemName: st.faceTagged[g.key] != nil ? "faceid" : "checkmark.seal.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)) }
                                if c.following == true { Text("تتابعه").font(Theme.font(10.5, .semibold)).padding(.horizontal, 6).padding(.vertical, 1.5).background(.white.opacity(0.18), in: Capsule()) }
                            }
                            Text(["@\(c.handle)", agoText(c.ts)].filter { $0 != "@" && !$0.isEmpty }.joined(separator: "، "))
                                .font(Theme.font(12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        .onTapGesture { player?.pause(); if let who { onAccount(who.id, inLib ? who.name : (c.name.isEmpty ? "@\(c.handle)" : c.name)) } }
                    }
                    // الوصف
                    if !c.text.isEmpty {
                        Text(c.text).font(Theme.font(13.5)).lineLimit(expanded ? 8 : 2)
                            .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() } }
                            .modifier(TranslateCaption(show: $translate, text: c.text))
                        if needsTranslation(c.text) {
                            Button { player?.pause(); translate = true } label: { Label("ترجم", systemImage: "character.bubble").font(Theme.font(11.5, .semibold)) }
                                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    if let n = st.copies[g.key]?.count { Text("نفسه في \(n + 1) حسابات").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.7)) }
                    if st.canFindWhole(reel) {
                        Button { player?.pause(); onWhole() } label: {
                            Label("العمل كامل", systemImage: "play.rectangle").font(Theme.font(13, .semibold)).padding(.horizontal, 12).frame(minHeight: 34).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark)
                        }.buttonStyle(PressScale()).accessibilityIdentifier("reel.whole")
                    }
                    // السبب والشعبية
                    HStack(spacing: 6) {
                        Text(reel.why).font(Theme.font(11.5, .semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                            .background((reel.explore ? Theme.rose : c.platform.tint).opacity(0.22), in: Capsule())
                            .foregroundStyle(reel.explore ? Theme.rose : .white)
                        if c.views > 0 { Label(compactNum(c.views), systemImage: "play.fill").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.75)) }
                    }
                }
                .foregroundStyle(.white)
                Spacer(minLength: 8)
                VStack(spacing: 12) {
                    if who != nil && (st.candById[who!.id] != nil || (model.performer(who!.id).map { !$0.fav } ?? false)) {
                        side("plus.circle.fill", Theme.rose, "مفضلة") { follow(who!) }
                    }
                    side(liked ? "heart.fill" : "heart", liked ? Theme.rose : .white, c.likes > 0 ? compactNum(c.likes + (liked ? 1 : 0)) : "إعجاب") { toggleLike() }
                    side(saved ? "bookmark.fill" : "bookmark", saved ? Theme.gold : .white, saved ? "محفوظ" : "حفظ") {
                        let was = saved
                        model.reelSig = toggleSave(model.reelSig, g); model.saveReelSig()
                        if was == SocialSaved.isSaved(model.store, c.key) { Task { model.toast = await SocialSaved.toggle(c, model) } }
                    }
                    if let u = URL(string: c.link) {
                        ShareLink(item: u) { sideLabel("paperplane", .white, "مشاركة") }
                        side("arrow.up.forward.app", .white, c.platform.name) { player?.pause(); openURL(u) }
                    }
                    if let who, model.performer(who.id) != nil { NavigationLink(value: Route.performer(who.id)) { sideLabel("person.crop.rectangle", .white, "أعمالها") } }
                    extraSide
                    side("ellipsis", .white, "") { onMenu() }
                }
            }
            .padding(.horizontal, Space.page).padding(.bottom, 50)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
        }
    }
}

/// مشغّل التضمين الرسمي (WKWebView) — يبقى داخل مضيف التضمين ولا يفتح روابط خارجه.
/// مشغّل موقع مضمَّن: بعرض الجوال، بلا تكبير بالقرص أو النقرتين، وبلا تمرير داخل الصفحة —
/// قبل هذا كانت الصفحة تُفتح بعرض كمبيوتر فتتكبر الشاشة وتكبر أزرار المشغّل معها.
struct EmbedWeb: UIViewRepresentable {
    let url: String
    static let fitScript = """
    (function(){
      var m=document.querySelector('meta[name=viewport]');
      if(!m){m=document.createElement('meta');m.name='viewport';(document.head||document.documentElement).appendChild(m);}
      m.content='width=device-width,initial-scale=1,maximum-scale=1,minimum-scale=1,user-scalable=no,viewport-fit=cover';
      var s=document.createElement('style');
      s.textContent='html,body{margin:0;padding:0;background:#000;overflow:hidden;width:100%;height:100%;-webkit-text-size-adjust:100%;touch-action:manipulation}video,iframe{max-width:100%!important;max-height:100%!important;object-fit:contain}';
      (document.head||document.documentElement).appendChild(s);
    })();
    """
    func makeCoordinator() -> Coord { Coord(host: URL(string: url)?.host ?? "") }
    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration(); c.allowsInlineMediaPlayback = true; c.mediaTypesRequiringUserActionForPlayback = []
        c.ignoresViewportScaleLimits = false
        c.userContentController.addUserScript(WKUserScript(source: Self.fitScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let w = WKWebView(frame: .zero, configuration: c); w.isOpaque = false; w.backgroundColor = .black; w.navigationDelegate = context.coordinator
        let sv = w.scrollView
        sv.delegate = context.coordinator
        sv.minimumZoomScale = 1; sv.maximumZoomScale = 1; sv.bouncesZoom = false
        sv.isScrollEnabled = false; sv.bounces = false
        sv.contentInsetAdjustmentBehavior = .never
        sv.pinchGestureRecognizer?.isEnabled = false
        if let u = URL(string: url) { w.load(URLRequest(url: u)) }
        Blackout.shared.cover(w)
        return w
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
    static func dismantleUIView(_ v: WKWebView, coordinator: Coord) { v.scrollView.delegate = nil; v.stopLoading(); v.loadHTMLString("", baseURL: nil) }
    final class Coord: NSObject, WKNavigationDelegate, UIScrollViewDelegate {
        let host: String; init(host: String) { self.host = host }
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(a.request.url?.host == host || a.request.url?.scheme == "about" ? .allow : .cancel)
        }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { nil }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { if scrollView.zoomScale != 1 { scrollView.setZoomScale(1, animated: false) } }
    }
}

/// قائمة الضغط المطوّل: السرعة، غير مهتم، أقل منها/من الاستوديو، حفظ، إخفاء، الوضع النظيف.
struct ReelMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let reel: Reel; @Binding var speed: Float; @Binding var clean: Bool; let st: ReelsState
    var onWhole: () -> Void = {}
    var onSession: (String, String, String) -> Void = { _, _, _ in }
    var onCopy: (SocialClip) -> Void = { _ in }
    let onRemove: () -> Void
    var body: some View {
        FormList {
            // الترتيب في docs/MENUS.md
            Section {
                if st.canFindWhole(reel) { Button { dismiss(); onWhole() } label: { Label("العمل كامل", systemImage: "play.rectangle") }.accessibilityIdentifier("reel.menu.whole") }
                if TVSync.shared.canPlayOnTV, reel.lane == .accounts || reel.lane == .library, !reel.g.key.hasPrefix("emb:") {
                    Button {
                        let t = st.second
                        dismiss()
                        Task { let ok = await st.toTV(reel, at: t); if ok { st.sent = reel.id }; TVPlay.report(ok, model) }
                    } label: { Label("أرسله للتلفزيون", systemImage: "tv") }
                }
                sessionMenu
                copiesMenu
            }
            Section {
                Picker("السرعة", selection: $speed) { Text("0.5").tag(Float(0.5)); Text("1").tag(Float(1)); Text("1.5").tag(Float(1.5)); Text("2").tag(Float(2)) }.pickerStyle(.segmented)
                Toggle("الوضع النظيف", isOn: $clean)
            }
            if let c = st.socialMeta[reel.g.key], let w = reel.g.who.first {
                Section("@\(c.handle)") {
                    Button { Task { model.toast = await SocialSaved.toggle(c, model) } } label: {
                        Label(SocialSaved.isSaved(model.store, c.key) ? "إزالة من جهازي" : "حفظ على جهازي", systemImage: "arrow.down.circle")
                    }
                    Button { nudge(w.id, +1); dismiss() } label: { Label("أكثر من هذا الحساب", systemImage: "hand.thumbsup") }
                    Button { nudge(w.id, -1); onRemove(); dismiss() } label: { Label("أقل من هذا الحساب", systemImage: "hand.thumbsdown") }
                }
                Section("إخفاء كلمة") {
                    HStack {
                        TextField("كلمة أو وسم (مثل #tag)", text: $word).textInputAutocapitalization(.never)
                        Button("إخفاء") { muteWord(c) }.disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text("أي مقطع فيه هالكلمة ما يطلع. تديرها من «إعدادات المقاطع».").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                }
            }
            Section("أقل مثل هذا") {
                if st.socialMeta[reel.g.key] == nil { ForEach(reel.g.who) { p in Button { model.reelSig = dislikeReel(model.reelSig, performerId: p.id); model.saveReelSig(); onRemove(); dismiss() } label: { Label("أقل من \(p.name)", systemImage: "hand.thumbsdown") } } }
                if !reel.g.s.isEmpty { Button { model.reelSig = dislikeReel(model.reelSig, studio: reel.g.s); model.saveReelSig(); onRemove(); dismiss() } label: { Label("أقل من \(reel.g.s)", systemImage: "building.2") } }
                Button { model.reelSig = recordAction(model.reelSig, reel.g, "nope"); model.saveReelSig(); onRemove(); dismiss() } label: { Label("مو ذوقي", systemImage: "heart.slash") }
            }
            Section {
                Button(role: .destructive) { model.reelSig = dislikeReel(model.reelSig, hideKey: reel.g.key); model.saveReelSig(); onRemove(); dismiss() } label: { Label("أخف هذا المقطع", systemImage: "eye.slash") }
                if st.socialMeta[reel.g.key] != nil, let w = reel.g.who.first {
                    Button(role: .destructive) { model.reelSig = dislikeReel(model.reelSig, performerId: w.id); model.saveReelSig(); onRemove(); dismiss() } label: { Label("أخف هذا الحساب", systemImage: "person.fill.xmark") }
                }
            }
        }
    }
    @State private var word = ""
    @ViewBuilder private var sessionMenu: some View {
        let who = reel.g.who.filter { model.performer($0.id) != nil }, tags = ClipText.known(st.facts(reel), names: reel.g.who.map(\.name)).prefix(6)
        if !who.isEmpty || !tags.isEmpty {
            Menu {
                ForEach(who) { p in Button(p.name) { dismiss(); onSession("pf", p.id, p.name) } }
                ForEach(Array(tags), id: \.self) { t in Button(SiteTags.title(t)) { dismiss(); onSession("tg", t, SiteTags.title(t)) } }
            } label: { Label("جلسة من مثل هذا", systemImage: "play.square.stack") }
        }
    }
    /// نفس المقطع من حسابات ثانية.
    @ViewBuilder private var copiesMenu: some View {
        if let l = st.copies[reel.g.key] {
            Menu {
                ForEach(l, id: \.key) { c in Button("@\(c.handle)، \(c.platform.name)" + (min(c.w, c.h) > 0 ? "، \(min(c.w, c.h))p" : "")) { dismiss(); onCopy(c) } }
            } label: { Label("نسخ (\(l.count))", systemImage: "square.on.square") }
        }
    }
    /// ميل يدوي لحساب: +1 / −1 (لا يصل للإخفاء −2).
    func nudge(_ id: String, _ d: Double) {
        let k = "pf:\(id)"; model.reelSig.aff[k] = min(2, max(-1.5, (model.reelSig.aff[k] ?? 0) + d)); model.saveReelSig()
    }
    func muteWord(_ c: SocialClip) {
        let w = word.trimmingCharacters(in: .whitespaces); guard !w.isEmpty else { return }
        var cfg = SocialCfg(model.store.kv("social_cfg")); if !cfg.muted.contains(where: { $0.lowercased() == w.lowercased() }) { cfg.muted.append(w) }
        try? model.store.setKV("social_cfg", cfg.json)
        model.toast = "لن تظهر مقاطع فيها «\(w)»"
        if socialMuted(c, words: [w]) { onRemove() }
        dismiss()
    }
}

/// سجلّي / المحفوظة / أعجبتني.
struct ReelsLibraryView: View {
    @Environment(AppModel.self) private var model
    let groups: [String: FavCore.WorkGroup]
    @State private var tab = 0
    var body: some View {
        let keys = tab == 0 ? reelHistory(model.reelSig) : tab == 1 ? reelSaved(model.reelSig) : reelLiked(model.reelSig)
        ThemedList {
            WordTabs(selection: $tab, items: [(0, "سجلّي"), (1, "المحفوظة"), (2, "أعجبتني")])
            ForEach(keys.compactMap { model.work($0) ?? groups[$0] }) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } }
            if keys.isEmpty { Text("لا شيء هنا بعد").foregroundStyle(Theme.muted) }
        }.navigationTitle("مقاطعي").routes()
    }
}

/// مشغّل الفيديو الكامل: VideoPlayer مع تقديم بمصغرات Stash (VTT)، ±10، ومزامنة مكان التوقف وعدد المشاهدات مع Stash.
/// المشغل الكامل: طبقة تشغيل صافية بأزرار ثابتة الحجم (لا تكبير بالنقرتين كما في مشغل النظام)،
/// دوران أفقي مسموح هنا فقط، إخفاء الأزرار بنقرة، ملء/ملاءمة باختيارك، ومعاينة المشاهد (Stash) أثناء السحب.
struct FullVideoView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let url: String; let title: String; var start: Int = 0; var stash: StashExtra? = nil
    @State private var player: AVPlayer?
    @State private var observer: Any?
    @State private var cues: [VttCue] = []
    @State private var sprites: [String: UIImage] = [:]
    @State private var pos: Double = 0
    @State private var dur: Double = 0
    @State private var scrub: Double?
    @State private var began = Date()
    @State private var paused = false
    @State private var controls = true
    @State private var fill = false
    @State private var hideTask: Task<Void, Never>?
    /// المقطع لا يعمل في AVPlayer (صيغة webm أو صفحة أو رفض الخادم) ⇒ مشغّل الويب.
    @State private var web = false
    @State private var closed = false
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if web {
                EmbedWeb(url: url).ignoresSafeArea(edges: .bottom).padding(.top, 56)
                VStack {
                    HStack {
                        Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
                        Text(title).font(Theme.font(14, .semibold)).lineLimit(1)
                        Spacer()
                        BlackoutButton()
                        if let u = URL(string: url) { Link(destination: u) { Image(systemName: "safari").font(.system(size: 16)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) } }
                    }.padding(.horizontal).padding(.top, 8).foregroundStyle(.white)
                    Spacer()
                }
            } else {
                if let player { PlayerLayerView(player: player, fill: fill).ignoresSafeArea().allowsHitTesting(false) } else { ProgressView().tint(.white) }
                Color.clear.contentShape(Rectangle()).onTapGesture { withAnimation(.easeOut(duration: 0.2)) { controls.toggle() }; if controls { autoHide() } }
                if controls { overlay.transition(.opacity) }
            }
        }
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        .playerScreen()
        .environment(\.dynamicTypeSize, .large)
        .task { await MainActor.run { Orientation.allow(.allButUpsideDown) }; await setup() }
        .onDisappear { finish(); Orientation.allow(.portrait) }
    }

    var overlay: some View {
        VStack {
            HStack(spacing: 12) {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
                Text(title).font(Theme.font(14, .semibold)).lineLimit(1)
                Spacer()
                BlackoutButton(pause: { player?.pause() }, resume: { if !paused { player?.play() }; autoHide() })
                Button { fill.toggle(); autoHide() } label: { Image(systemName: fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").font(.system(size: 15)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
            }.padding(.horizontal).padding(.top, 8).foregroundStyle(.white)
            Spacer()
            HStack(spacing: 40) {
                Button { seek(pos - 10) } label: { Image(systemName: "gobackward.10").font(.system(size: 26)) }
                Button { togglePlay() } label: { Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 34)) }
                Button { seek(pos + 10) } label: { Image(systemName: "goforward.10").font(.system(size: 26)) }
            }.foregroundStyle(.white).environment(\.layoutDirection, .leftToRight)
            Spacer()
            if let s = scrub, let c = cueAt(cues, s), let img = sprites[c.url]?.cgImage?.cropping(to: CGRect(x: c.x, y: c.y, width: c.w, height: c.h)) {
                Image(uiImage: UIImage(cgImage: img)).resizable().scaledToFit().frame(width: 200).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if dur > 0 {
                HStack(spacing: 10) {
                    Text(clock(scrub ?? pos)).font(.system(size: 12, design: .monospaced))
                    Slider(value: Binding(get: { scrub ?? pos }, set: { scrub = $0; hideTask?.cancel() }), in: 0...max(dur, 1)) { editing in if !editing, let s = scrub { seek(s); scrub = nil } }
                    Text(clock(dur)).font(.system(size: 12, design: .monospaced))
                }
                .foregroundStyle(.white).padding(.horizontal).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal).padding(.bottom, 8)
                .environment(\.layoutDirection, .leftToRight)
            }
        }
    }
    func clock(_ t: Double) -> String { let x = Int(max(0, t)); return x >= 3600 ? String(format: "%d:%02d:%02d", x / 3600, x / 60 % 60, x % 60) : String(format: "%d:%02d", x / 60, x % 60) }
    func autoHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in try? await Task.sleep(nanoseconds: 3_500_000_000); if !Task.isCancelled && !paused && scrub == nil { withAnimation { controls = false } } }
    }
    func togglePlay() { guard let p = player else { return }; paused.toggle(); paused ? p.pause() : p.play(); if !paused { autoHide() } }
    func setup() async {
        var u = URL(string: url)
        if let c = ClipCache.cached(url) { u = c }
        if let s = stash, !s.direct, let h = await StashServer.hls(s.id) { u = URL(string: h) }
        guard let u, !closed, !Task.isCancelled else { return }   // أُغلق أثناء التجهيز: ما نشغّل صوتًا بلا شاشة
        if !u.isFileURL && stash == nil && !avPlayable(u.absoluteString) { web = true; return }
        let item = AVPlayerItem(asset: mediaAsset(u))
        let p = AVPlayer(playerItem: item)
        // حارس: فشل التحميل أو لا تقدّم خلال 12 ثانية ⇒ مشغّل الويب بدل شاشة سوداء
        if stash == nil && !u.isFileURL {
            Task { @MainActor in
                for _ in 0..<24 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if closed { return }
                    if item.status == .failed { break }
                    if item.status == .readyToPlay && p.currentTime().seconds > 0.3 { return }
                }
                if !web {
                    DiagLog.shared.info("تشغيل فشل (\(u.host ?? "")): \(item.error?.localizedDescription ?? "لا تقدّم خلال 12 ثانية") — تحويل لمشغّل الويب")
                    p.pause(); player = nil; web = true
                }
            }
        }
        let saved = model.store.kv("resume_pos")?[url]?.number ?? 0
        let from = start > 0 ? start : Int(stash?.resume ?? saved)
        if from > 10 || start > 0 { await p.seek(to: CMTime(seconds: Double(from), preferredTimescale: 600)) }
        guard !closed, !Task.isCancelled else { p.replaceCurrentItem(with: nil); return }
        observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { t in pos = t.seconds; if let d = p.currentItem?.duration.seconds, d.isFinite { dur = d } }
        player = p; p.play(); began = Date(); autoHide()
        if let v = stash?.vtt, !v.isEmpty {
            cues = await StashServer.thumbs(v)
            for s in Set(cues.map(\.url)).prefix(4) { if let su = URL(string: s), let res = try? await URLSession.shared.data(from: su), let img = UIImage(data: res.0) { sprites[s] = img } }
        }
    }
    func seek(_ s: Double) { player?.seek(to: CMTime(seconds: max(0, s), preferredTimescale: 600)); autoHide() }
    func finish() {
        closed = true
        hideTask?.cancel()
        player?.pause()
        if let o = observer { player?.removeTimeObserver(o) }; observer = nil
        guard player != nil else { return }   // ما اشتغل: مكان التوقف المحفوظ يبقى
        if stash == nil {
            var r = model.store.kv("resume_pos")?.object ?? [:]
            r[url] = dur > 0 && pos > dur - 20 ? nil : (pos > 10 ? .double(pos) : nil)
            if r.count > 300 { r = Dictionary(uniqueKeysWithValues: r.prefix(300).map { ($0.key, $0.value) }) }
            try? model.store.setKV("resume_pos", .object(r))
        }
        guard let s = stash else { return }
        let played = Date().timeIntervalSince(began), resume = dur > 0 && pos > dur - 20 ? 0 : pos
        if played >= 5 { Task { await StashServer.saveActivity(s.id, resume: resume, played: played); if played >= 60 || (dur > 0 && played >= dur * 0.5) { await StashServer.addPlay(s.id) } } }
    }
}

@Observable final class ReelProgress { var value: Double = 0 }

/// شريط التقدم أسفل المقطع.
struct ReelProgressBar: View {
    let progress: ReelProgress
    var body: some View {
        VStack {
            Spacer()
            GeometryReader { geo in Capsule().fill(.white.opacity(0.85)).frame(width: geo.size.width * min(1, max(0, progress.value)), height: 2.5) }
                .frame(height: 2.5).background(.white.opacity(0.15)).padding(.bottom, 34)
        }.allowsHitTesting(false)
    }
}

struct Heart: Identifiable { let id: Int; let at: CGPoint }

/// جلسة الصوت للمقاطع: «تشغيل» (يُسمع حتى مع زر الصامت، ويوقف صوت التطبيقات الأخرى بدل ما يتداخل معها).
@MainActor enum ReelAudio {
    static func ensure() {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playback { try? s.setCategory(.playback, mode: .moviePlayback) }
    }
}

/// طبقة تشغيل AVPlayer صافية (بلا عناصر تحكم النظام) — لا تكبير غريب ولا اختفاء للواجهة.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var fill = false
    final class V: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var pl: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> V {
        let v = V(); v.backgroundColor = .clear
        v.pl.player = player; v.pl.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        return v
    }
    func updateUIView(_ v: V, context: Context) {
        if v.pl.player !== player { v.pl.player = player }
        v.pl.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}
