import SwiftUI
import CryptoKit
import FavCore

// «المفضلة TV» — المزامنة الحيّة (tv/SYNC.md «v2»): المقاطع، علامات المقاطع (إعجاب/حفظ/مشاهدة)،
// طوابع الإعدادات والإضافات، وما يشتغل على التلفزيون. الروابط والمفاتيح ما تنكتب في أي سجل.

extension Notification.Name {
    /// تغيّر محلي يهم التلفزيون (سجل المشاهدة، القائمة، التصحيحات) — TVSync يزامن بعد ~1.5 ث.
    /// ما ينرسل للتغييرات اللي جت من التلفزيون نفسه.
    static let tvLocalChange = Notification.Name("favorites.tv.localChange")
}

// MARK: - أشكال الرسائل (تطابق Models.kt / Wire.kt)

/// اللي يشتغل على التلفزيون الحين (من /v1/state).
struct TVNowPlaying: Decodable, Equatable, Sendable {
    var item: WatchItem
    var pos: Double = 0
    var len: Double = 0
    var playing = false
    /// ملي ثانية (ساعة التلفزيون).
    var updated: Int64 = 0
    // v3
    var blackout = false
    /// nil = تلفزيون قديم ما قال.
    var canSeek: Bool?

    private enum K: String, CodingKey { case item, pos, len, playing, updated, blackout, canSeek }
    init(item: WatchItem, pos: Double = 0, len: Double = 0, playing: Bool = false, updated: Int64 = 0) {
        self.item = item; self.pos = pos; self.len = len; self.playing = playing; self.updated = updated
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        item = try c.decode(WatchItem.self, forKey: .item)
        pos = (try? c.decodeIfPresent(Double.self, forKey: .pos)) ?? 0
        len = (try? c.decodeIfPresent(Double.self, forKey: .len)) ?? 0
        playing = (try? c.decodeIfPresent(Bool.self, forKey: .playing)) ?? false
        updated = TVNum.int64(c, .updated)
        blackout = (try? c.decodeIfPresent(Bool.self, forKey: .blackout)) ?? false
        canSeek = try? c.decodeIfPresent(Bool.self, forKey: .canSeek)
    }
}

/// مقطع للتلفزيون (`Clip` في Models.kt).
struct TVClip: Codable, Hashable, Sendable {
    var id: String
    var url: String
    var thumb = ""
    var title = ""
    var src = ""
    var who: [String] = []
    var workKey: String?
    var w = 0
    var h = 0
    var dur: Double = 0
    var date = ""
    var headers: [String: String] = [:]
    var handle = ""
}

/// إعجاب/حفظ/مشاهدة لكل مقطع — الأحدث (`updated` ملي ثانية) يفوز.
struct TVClipMark: Codable, Hashable, Sendable {
    var like = false
    var save = false
    /// ملي ثانية لآخر مشاهدة، 0 = ما انشاف.
    var seen: Int64 = 0
    var updated: Int64 = 0
}

extension TVClipMark {
    private enum K: String, CodingKey { case like, save, seen, updated }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        like = (try? c.decodeIfPresent(Bool.self, forKey: .like)) ?? false
        save = (try? c.decodeIfPresent(Bool.self, forKey: .save)) ?? false
        seen = TVNum.int64(c, .seen)
        updated = TVNum.int64(c, .updated)
    }
}

enum TVNum {
    /// Int64 من رقم صحيح أو عشري (أو 0).
    static func int64<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ k: K) -> Int64 {
        if let i = try? c.decodeIfPresent(Int64.self, forKey: k) { return i }
        if let d = try? c.decodeIfPresent(Double.self, forKey: k), d.isFinite, abs(d) < 9e18 { return Int64(d) }
        return 0
    }
}

struct TVPlayOut: Encodable {
    var kind: String
    var item: WatchItem?
    var workKey: String?
    var clip: TVClip?
    var startAt: Double = -1
    // v4: فيديو موقع (kind "site"). nil ⇒ ما ينرسل.
    var page: String?
    var title: String?
    var thumb: String?
    var site: String?
    var who: [String]?
    // v6: المقاطع اللي بعد [clip]
    var line: [TVClip]?
}

struct TVPlayIn: Decodable {
    var ok = false
    var reason = ""
    private enum K: String, CodingKey { case ok, reason }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        reason = (try? c.decodeIfPresent(String.self, forKey: .reason)) ?? ""
    }
}

struct TVWaitOut: Encodable { var since: Int64 }

struct TVWaitIn: Decodable {
    var change: Int64 = 0
    var pending = false
    private enum K: String, CodingKey { case change, pending }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        change = TVNum.int64(c, .change)
        pending = (try? c.decodeIfPresent(Bool.self, forKey: .pending)) ?? false
    }
}

struct TVClipsOut: Encodable { var rev: String; var clips: [TVClip] }

/// إضافة من التلفزيون (قراءة متسامحة).
struct TVAddonIn: Decodable {
    var url = ""
    var on = true
    private enum K: String, CodingKey { case url, on }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        on = (try? c.decodeIfPresent(Bool.self, forKey: .on)) ?? true
    }
}

struct TVPrefsIn: Decodable {
    var maxres = 0, maxgb = 0
    var cached = true, autonext = true
    private enum K: String, CodingKey { case maxres, maxgb, cached, autonext }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        maxres = (try? c.decodeIfPresent(Int.self, forKey: .maxres)) ?? 0
        maxgb = (try? c.decodeIfPresent(Int.self, forKey: .maxgb)) ?? 0
        cached = (try? c.decodeIfPresent(Bool.self, forKey: .cached)) ?? true
        autonext = (try? c.decodeIfPresent(Bool.self, forKey: .autonext)) ?? true
    }
}

/// مقاطع الجوال الجاهزة للإرسال.
struct TVClipsBuilt {
    var clips: [TVClip]
    var rev: String
    /// مقاطع الحسابات بمفتاحها (لتطبيق «حفظ» القادم من التلفزيون).
    var social: [String: SocialClip]
}

// MARK: - المنطق

@MainActor enum TVLive {
    static let maxClips = 400

    /// نفس ترويسات مشغّل الجوال (mediaAsset): RedGIFs يتحقق من User-Agent، والباقي ياخذ Referer من نفس الموقع.
    static func mediaHeaders(_ url: String) -> [String: String] {
        guard let u = URL(string: url), let host = u.host?.lowercased() else { return [:] }
        if host.contains("redgifs.com") { return ["User-Agent": SocialUA.value] }
        return ["User-Agent": SocialUA.value, "Referer": "\(u.scheme ?? "https")://\(host)/"]
    }

    static func srcName(_ p: SocialPlatform) -> String {
        switch p {
        case .x: return "x"
        case .ig: return "instagram"
        case .rg: return "redgifs"
        case .bsky: return "bluesky"
        }
    }

    static func https(_ s: String) -> String { s.hasPrefix("https://") ? s : "" }

    // MARK: المقاطع

    private static var stashCache: (at: Date, clips: [(TVClip, Double)])?
    private static var stashLoading = false

    /// مقاطع الحسابات (X/انستقرام/RedGIFs/Bluesky) المخزنة في الجوال + مقاطع Stash (https فقط)، الأحدث أولًا، حتى 400.
    /// بوابة +18 مثل «مقاطع الحسابات»: ممثلة قاصر أو حساب مخفي أو مقطع مخفي أو كلمة مكتومة أو منصة متوقفة ⇒ ما ينرسل.
    static func buildClips(_ m: AppModel) async -> TVClipsBuilt {
        let now = Date().timeIntervalSince1970
        let sig = m.reelSig
        var out: [(TVClip, Double)] = []
        var social: [String: SocialClip] = [:]
        let sc = SocialCfg(m.store.kv("social_cfg"))
        let hosts = m.store.kv("reel_hosts")?.object ?? [:]
        func hidden(_ key: String, whoId: String) -> Bool {
            sig.clips[key]?["h"] == 1 || (sig.aff["pf:\(whoId)"] ?? 0) <= -1.99
        }
        if sc.on {
            let cache = m.store.kv("social_cache")?.object ?? [:]
            var owner: [String: Performer] = [:], byHandle: [String: Performer] = [:], clips: [SocialClip] = [], seen = Set<String>()
            for p in m.performers {
                for (pl, h) in socialHandles(p) { byHandle["\(pl.rawValue):\(h.lowercased())"] = p }
                for v in cache[p.id]?.array ?? [] { if let c = SocialClip(v), seen.insert(c.key).inserted { clips.append(c); owner[c.key] = p } }
            }
            for v in m.store.kv("social_feed")?.array ?? [] { if let c = SocialClip(v), seen.insert(c.key).inserted { clips.append(c) } }
            for c in SocialSaved.entries(m.store) where seen.insert(c.key).inserted { clips.append(c) }
            let faces = (m.store.kv("social_faces")?.object ?? [:]).compactMapValues { $0.object }
            let enabled = Set(SocialPlatform.allCases.filter { sc.enabled($0) })
            for c in socialVisible(clips.filter { clipAlive($0, now: now) }, show: enabled, followingOnly: sc.followingSet) {
                guard c.video.hasPrefix("https://"), !socialMuted(c, words: sc.muted) else { continue }
                var p = owner[c.key] ?? byHandle["\(c.platform.rawValue):\(c.handle.lowercased())"]
                if p == nil, let f = faces[c.key], let pid = f["p"]?.string { p = m.performer(pid) }
                guard p?.isMinor == false else { continue }
                let whoId = p?.id ?? "soc:\(c.platform.rawValue):\(c.handle.lowercased())"
                if hidden(c.key, whoId: whoId) || !hostUsable(hosts, c.video) { continue }
                var t = TVClip(id: c.key, url: c.video)
                t.thumb = https(c.poster)
                t.title = c.text.isEmpty ? (c.name.isEmpty ? "@\(c.handle)" : c.name) : String(c.text.prefix(160))
                t.src = srcName(c.platform)
                t.who = p.map { [$0.id] } ?? []
                t.w = c.w; t.h = c.h; t.dur = c.dur.isFinite ? max(0, c.dur) : 0
                t.date = c.day
                t.headers = mediaHeaders(c.video)
                t.handle = c.handle
                out.append((t, c.ts))
                social[c.key] = c
            }
        }
        for (t, ts) in await stashClips(m) where !hidden(t.id, whoId: t.who.first ?? "") { out.append((t, ts)) }
        out.sort { $0.1 == $1.1 ? $0.0.id > $1.0.id : $0.1 > $1.1 }
        var ids = Set<String>()
        let clips = out.map { $0.0 }.filter { ids.insert($0.id).inserted }.prefix(maxClips)
        let list = Array(clips)
        return TVClipsBuilt(clips: list, rev: rev(of: list), social: social)
    }

    /// مقاطع Stash: تُجلب من خادمك مرة كل 6 ساعات على الأكثر (فقط إذا رابط البث https).
    private static func stashClips(_ m: AppModel) async -> [(TVClip, Double)] {
        guard StashServer.configured, ReelsCfg(m.store.kv("reels_cfg")).server else { return [] }
        if let c = stashCache, Date().timeIntervalSince(c.at) < 6 * 3600 { return c.clips }
        if stashLoading { return stashCache?.clips ?? [] }
        stashLoading = true; defer { stashLoading = false }
        let map = (m.store.kv("stash_local_map")?.object ?? [:]).compactMapValues { $0.string }
        let byLocal = Dictionary(m.performers.compactMap { p -> (String, Performer)? in
            guard !p.isMinor, let l = map[p.id], !l.isEmpty else { return nil }
            return (l, p)
        }, uniquingKeysWith: { a, _ in a })
        guard !byLocal.isEmpty, let sc = try? await StashServer.scenes(byLocal: byLocal) else {
            stashCache = (Date(), stashCache?.clips ?? [])
            return stashCache?.clips ?? []
        }
        let fmt = ISO8601DateFormatter(); fmt.formatOptions = [.withFullDate]
        var list: [(TVClip, Double)] = []
        for (g, _) in sc {
            guard g.tr.hasPrefix("https://"), !g.who.isEmpty, !g.who.contains(where: \.isMinor) else { continue }
            var t = TVClip(id: g.key, url: g.tr)
            t.thumb = https(g.p); t.title = g.t; t.src = "stash"; t.who = g.who.map(\.id)
            t.dur = Double(max(0, g.du) * 60); t.date = g.d
            list.append((t, fmt.date(from: g.d)?.timeIntervalSince1970 ?? 0))
        }
        stashCache = (Date(), list)
        return list
    }

    /// بصمة ثابتة للقائمة (SHA-256 أول 16 حرف) — تُرسل لما تختلف عن `clipsRev` في التلفزيون.
    static func rev(of clips: [TVClip]) -> String {
        guard !clips.isEmpty else { return "" }
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        guard let d = try? enc.encode(clips) else { return "" }
        return SHA256.hash(data: d).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// مقطع «مقاطع» ⇒ مقطع التلفزيون. الإعلانات: id = «tr:<مفتاح العمل>».
    static func clip(from r: Reel, _ m: AppModel) -> TVClip? {
        let g = r.g
        // اللمحة واللحظة مو مقاطع عند التلفزيون: لحظة برابط فيديوها الكامل ما تنرسل هنا أبدًا (لها playItemOnTV)
        guard r.lane == .accounts || r.lane == .library, r.url.hasPrefix("https://"), !g.who.isEmpty, g.who.allSatisfy({ m.performer($0.id) != nil }), !g.who.contains(where: \.isMinor) else { return nil }
        let key = g.key
        let isSocial = key.hasPrefix("soc:"), isStash = key.hasPrefix("stash:"), isEmbed = key.hasPrefix("emb:")
        var t = TVClip(id: (isSocial || isStash || isEmbed) ? key : "tr:\(key)", url: r.url)
        t.thumb = https(g.p); t.title = g.t; t.date = g.d
        t.dur = r.len > 0 ? Double(r.len) : Double(max(0, g.du) * 60)
        if isSocial {
            let pl = key.split(separator: ":").dropFirst().first.map(String.init) ?? ""
            t.src = SocialPlatform(rawValue: pl).map { srcName($0) } ?? "social"
            t.handle = r.src.components(separatedBy: "@").last ?? ""
        } else if isStash {
            t.src = "stash"
        } else {
            t.src = isEmbed ? "embed" : "trailer"
            if m.works.contains(where: { $0.key == key }) { t.workKey = key }
        }
        t.who = g.who.filter { m.performer($0.id) != nil }.map(\.id)
        if !isStash { t.headers = mediaHeaders(r.url) }
        return t
    }

    // MARK: العلامات (إعجاب/حفظ/مشاهدة)

    private static let mirrorFile = "tvlive_marks.json"
    private static var mirrorCache: [String: TVClipMark]?
    /// ملف المرآة ما كان موجود (أول تشغيل أو بعد استرجاع نسخة احتياطية — المجلد خارج النسخ) لين يخلص أول ختم.
    private static var mirrorMissing = false
    /// الحد الأعلى للمرآة — نفس حد التلفزيون (ClipMarks.MAX) ونفس القاعدة، عشان ما يرجع كل طرف يرسل اللي قصّه الثاني.
    static let maxMarks = 1500
    /// آخر حالة معروفة لكل مقطع (على الجهاز) — منها نعرف متى تغيّرت العلامة عندنا فنعطيها وقتًا جديدًا.
    private static var mirror: [String: TVClipMark] {
        get {
            if let m = mirrorCache { return m }
            let read = WatchFiles.read(mirrorFile, [String: TVClipMark].self)
            if read == nil { mirrorMissing = true }
            let m = read ?? [:]
            mirrorCache = m
            return m
        }
        set {
            mirrorCache = newValue
            WatchFiles.write(mirrorFile, newValue)
        }
    }

    /// مفتاح إشارات المقاطع (reels_sig) ⇒ معرّف المقطع في التلفزيون، أو nil إذا التلفزيون ما يعرفه.
    private static func clipId(_ key: String, works: Set<String>) -> String? {
        if key.hasPrefix("soc:") || key.hasPrefix("stash:") { return key }
        return works.contains(key) ? "tr:\(key)" : nil
    }
    private static func sigKey(_ id: String) -> String { id.hasPrefix("tr:") ? String(id.dropFirst(3)) : id }

    /// علامات الجوال الحالية (مع وقت تغيّرها) — كلها تُرسل في /v1/state (حتى [maxMarks]).
    /// تُختم أيضًا من الفحص الدوري كل 5 ث، فوقتها وقت التغيير نفسه مو وقت الجولة.
    static func phoneMarks(_ m: AppModel) -> [String: TVClipMark] {
        let works = Set(m.works.map(\.key))
        var cur: [String: TVClipMark] = [:]
        var seenOnly: [(String, Int64)] = []
        for (k, c) in m.reelSig.clips {
            guard let id = clipId(k, works: works) else { continue }
            let l = c["l"] == 1, s = c["s"] == 1
            let v = Int64(max(0, min(9e15, (c["v"] ?? 0) * 1000)))
            if l || s { cur[id] = TVClipMark(like: l, save: s, seen: v) } else if v > 0 { seenOnly.append((id, v)) }
        }
        for (id, v) in seenOnly.sorted(by: { $0.1 > $1.1 }).prefix(600) { cur[id] = TVClipMark(seen: v) }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var mir = mirror
        // بلا مرآة (استرجاع): علامات reels_sig القديمة تاخذ 1 مو «الحين» — تغلب تلفزيون ما تعدّل،
        // وتخسر قدام أي تعديل فيه (مثل إلغاء إعجاب سويته في التلفزيون).
        let restored = mirrorMissing
        mirrorMissing = false
        var changed = false
        for id in Set(cur.keys).union(mir.keys) {
            let old = mir[id]
            let c = cur[id]
            var n = TVClipMark(like: c?.like ?? false, save: c?.save ?? false, seen: max(c?.seen ?? 0, old?.seen ?? 0))
            if let old, old.like == n.like, old.save == n.save, old.seen == n.seen { continue }
            if old == nil && !n.like && !n.save && n.seen == 0 { continue }
            n.updated = (old == nil && restored) ? 1 : max(now, (old?.updated ?? 0) + 1)
            mir[id] = n; changed = true
        }
        if mir.count > maxMarks {
            let keep = mir.filter { $0.value.like || $0.value.save }
            let rest = mir.filter { !$0.value.like && !$0.value.save }.sorted { $0.value.updated > $1.value.updated }.prefix(max(0, maxMarks - keep.count))
            mir = keep.merging(rest.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            changed = true
        }
        if changed { mirror = mir }
        return mir
    }

    /// علامات التلفزيون الأحدث ⇒ نفس ما يسويه الجوال: إعجاب (recordView مع like)، حفظ (toggleSave + المحفوظة على الجهاز)، مشاهدة.
    static func applyMarks(_ remote: [String: TVClipMark], _ m: AppModel, social: [String: SocialClip]) {
        guard !remote.isEmpty else { return }
        var mir = mirror
        var sig = m.reelSig
        var sigChanged = false, mirChanged = false
        var byKey: [String: FavCore.WorkGroup]?
        var downloads: [(SocialClip, Bool)] = []
        for (id, r) in remote where !id.isEmpty && r.updated > (mir[id]?.updated ?? 0) {
            let key = sigKey(id)
            let c = sig.clips[key] ?? [:]
            let l = c["l"] == 1, s = c["s"] == 1
            if r.like != l || r.save != s {
                if byKey == nil { byKey = Dictionary(m.works.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) }
                var g = byKey?[key] ?? FavCore.WorkGroup(key: key)
                if g.who.isEmpty, let sc = social[key], let pid = Self.ownerId(sc, m), let p = m.performer(pid) { g.who = [p] }
                if r.like && !l { sig = recordView(sig, g, frac: 1, like: true) }
                if !r.like && l { sig.clips[key]?["l"] = nil }
                if r.save != s {
                    sig = toggleSave(sig, g)
                    if let sc = social[key] { downloads.append((sc, r.save)) }
                }
                sigChanged = true
            }
            let v = sig.clips[key]?["v"] ?? 0
            if r.seen > 0, Double(r.seen) / 1000 > v + 1 {
                var e = sig.clips[key] ?? [:]
                e["v"] = (Double(r.seen) / 1000).rounded(); e["n"] = max(e["n"] ?? 0, 1)
                sig.clips[key] = e
                sigChanged = true
            }
            var n = r
            n.seen = max(r.seen, Int64(max(0, min(9e15, (sig.clips[key]?["v"] ?? 0) * 1000))))
            mir[id] = n; mirChanged = true
        }
        if sigChanged { m.reelSig = sig; m.saveReelSig() }
        if mirChanged { mirror = mir }
        // نفس زر الحفظ في «الحسابات»: المحفوظ ينزل على الجهاز، والملغى ينشال.
        for (c, on) in downloads where SocialSaved.isSaved(m.store, c.key) != on {
            Task { @MainActor in _ = await SocialSaved.toggle(c, m) }
        }
    }

    private static func ownerId(_ c: SocialClip, _ m: AppModel) -> String? {
        let h = c.handle.lowercased()
        return m.performers.first { p in socialHandles(p).contains { $0.0 == c.platform && $0.1.lowercased() == h } }?.id
    }

    /// بصمة كل العلامات مع المشاهدة — للختم في الفحص الدوري (ما تسوي جولة بنفسها).
    static func markStampSig(_ m: AppModel) -> Int {
        // مجموع بصمات كل مقطع: ما يعتمد على ترتيب القاموس
        var acc = m.reelSig.clips.count
        for (k, c) in m.reelSig.clips {
            var h = Hasher()
            h.combine(k); h.combine(c["l"] ?? 0); h.combine(c["s"] ?? 0); h.combine(c["v"] ?? 0)
            acc &+= h.finalize()
        }
        return acc
    }

    /// بصمة رخيصة للإعجابات والمحفوظات (للفحص كل 5 ث).
    static func markSig(_ m: AppModel) -> Int {
        // جمع لا يعتمد على ترتيب القاموس (كان يتغير بلا سبب فتصير جولة زايدة)
        var acc = 0
        for (k, c) in m.reelSig.clips where c["l"] == 1 || c["s"] == 1 {
            var h = Hasher()
            h.combine(k); h.combine(c["l"] == 1); h.combine(c["s"] == 1)
            acc &+= h.finalize()
        }
        return acc
    }

    // MARK: طوابع الإعدادات والإضافات (الأحدث يفوز بالجهتين)

    private static func digest(_ d: Data) -> String { SHA256.hash(data: d).prefix(8).map { String(format: "%02x", $0) }.joined() }

    /// وقت آخر تغيير (ملي ثانية) لقيمة [name] — يتغيّر إذا اختلفت بصمتها عن آخر مرة.
    /// أول مرة بلا بصمة: 1 (يغلب تلفزيون ما تعدّل، ويخسر قدام أي تعديل في التلفزيون).
    static func stamp(_ name: String, _ data: Data) -> Int64 {
        let d = UserDefaults.standard
        let sk = "tv_\(name)_sig", tk = "tv_\(name)_updated"
        let sig = digest(data)
        var t = Int64(d.double(forKey: tk))
        if let old = d.string(forKey: sk) {
            if old == sig { return t }   // ما تغيّر (يُنادى كل 5 ث) — بلا كتابة
            t = max(Int64(Date().timeIntervalSince1970 * 1000), t + 1)
        } else {
            t = max(t, 1)
        }
        d.set(sig, forKey: sk); d.set(Double(t), forKey: tk)
        return t
    }

    /// قيمة وصلت من التلفزيون: نحفظ بصمتها ووقتها عشان ما نحسبها تعديل محلي.
    static func adopt(_ name: String, _ data: Data, stamp: Int64) {
        let d = UserDefaults.standard
        d.set(digest(data), forKey: "tv_\(name)_sig")
        d.set(Double(stamp), forKey: "tv_\(name)_updated")
    }

    static func applyPrefs(_ p: TVPrefsIn) {
        let d = UserDefaults.standard
        d.set(max(0, p.maxres), forKey: "watch_maxres")
        d.set(max(0, p.maxgb), forKey: "watch_maxgb")
        d.set(p.cached, forKey: "watch_cached")
        d.set(p.autonext, forKey: "watch_autonext")
    }

    static func applyAddons(_ list: [TVAddonIn]) {
        var seen = Set<String>()
        let entries = list.compactMap { a -> AddonEntry? in
            let url = a.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard url.hasPrefix("http"), seen.insert(url).inserted else { return nil }
            return AddonEntry(url: url, on: a.on)
        }
        let store = AddonStore.shared
        guard entries != store.entries else { return }
        store.entries = entries
        store.save()
        Task { await store.refresh() }
    }
}
