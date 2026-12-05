import Foundation

// «مقاطع الحسابات»: فيديوهات من حسابات مفضلاتك في X وانستقرام.
// التطبيق يفتح صفحة الحساب نفسها بجلستك (في متصفح مخفي داخله) ويلتقط ما تحمّله الصفحة —
// هنا فقط تحليل تلك الردود وتخزين المقاطع، بلا أي اتصال.

public enum SocialPlatform: String, Sendable, CaseIterable, Identifiable {
    case x, ig, rg, bsky
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .x: return "X"
        case .ig: return "Instagram"
        case .rg: return "RedGIFs"
        case .bsky: return "Bluesky"
        }
    }
    /// X وانستقرام: صفحات الموقع بجلستك (متصفح مخفي). RedGIFs وBluesky: واجهتهم البرمجية الرسمية.
    public var viaWeb: Bool { self == .x || self == .ig }
    /// صفحة الحساب التي تُفتح لجلب فيديوهاته (X وانستقرام).
    public func mediaPage(_ handle: String) -> URL {
        URL(string: self == .x ? "https://x.com/\(handle)/media" : "https://www.instagram.com/\(handle)/reels/")!
    }
}

/// مقطع واحد من حساب.
public struct SocialClip: Sendable, Equatable {
    public var key: String, platform: SocialPlatform, handle: String
    public var video: String, poster: String, text: String, link: String
    public var ts: Double, dur: Double, w: Int, h: Int
    /// صورة صاحب الحساب واسمه الظاهر (للحسابات خارج مكتبتك).
    public var avatar = "", name = ""
    /// هل تتابع صاحب الحساب؟ nil = غير معروف من الرد.
    public var following: Bool?
    /// شعبيته وقت الجلب (إعجابات ومشاهدات) — إشارة للترتيب.
    public var likes = 0, views = 0

    public init(key: String, platform: SocialPlatform, handle: String, video: String, poster: String = "", text: String = "", link: String = "",
                ts: Double = 0, dur: Double = 0, w: Int = 0, h: Int = 0, avatar: String = "", name: String = "") {
        self.key = key; self.platform = platform; self.handle = handle; self.video = video; self.poster = poster
        self.text = text; self.link = link; self.ts = ts; self.dur = dur; self.w = w; self.h = h; self.avatar = avatar; self.name = name
    }

    /// يوم النشر (UTC) بصيغة yyyy-MM-dd.
    public var day: String {
        guard ts > 0 else { return "" }
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: Date(timeIntervalSince1970: ts))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public var json: JSONValue {
        ["k": .string(key), "pl": .string(platform.rawValue), "h": .string(handle), "u": .string(video), "p": .string(poster),
         "t": .string(text), "l": .string(link), "ts": .double(ts), "du": .double(dur), "w": .int(Int64(w)), "ht": .int(Int64(h)),
         "av": .string(avatar), "an": .string(name), "fo": following.map { .bool($0) } ?? .null, "lk": .int(Int64(likes)), "vw": .int(Int64(views))]
    }
    public init?(_ j: JSONValue) {
        guard let k = j["k"]?.string, let pl = SocialPlatform(rawValue: j["pl"]?.string ?? ""), let u = j["u"]?.string, !u.isEmpty else { return nil }
        self.init(key: k, platform: pl, handle: j["h"]?.text ?? "", video: u, poster: j["p"]?.text ?? "", text: j["t"]?.text ?? "", link: j["l"]?.text ?? "",
                  ts: j["ts"]?.number ?? 0, dur: j["du"]?.number ?? 0, w: j["w"]?.int ?? 0, h: j["ht"]?.int ?? 0,
                  avatar: j["av"]?.text ?? "", name: j["an"]?.text ?? "")
        following = j["fo"]?.bool; likes = j["lk"]?.int ?? 0; views = j["vw"]?.int ?? 0
    }
}

// MARK: حسابات الممثلة

private let xReserved: Set<String> = ["i", "home", "intent", "share", "search", "explore", "hashtag", "settings", "login", "messages", "notifications", "compose", "tos", "privacy"]
private let igReserved: Set<String> = ["p", "reel", "reels", "explore", "accounts", "stories", "tv", "direct", "about", "legal"]

/// (المنصة، اسم المستخدم) من رابط حساب، أو nil إن لم يكن حسابًا في X أو انستقرام.
public func socialHandle(fromURL s: String) -> (SocialPlatform, String)? {
    var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if !t.contains("://") { t = "https://" + t }   // «twitter.com/name» بلا بادئة (يقبل http أيضًا — نأخذ الاسم فقط)
    guard let u = URL(string: t), let host = u.host?.lowercased() else { return nil }
    let parts = u.path.split(separator: "/").map(String.init)
    guard let first = parts.first else { return nil }
    var h = host
    for pre in ["www.", "mobile.", "m."] where h.hasPrefix(pre) { h = String(h.dropFirst(pre.count)) }
    if h == "x.com" || h == "twitter.com" {
        guard !xReserved.contains(first.lowercased()), matches(first, #"^[A-Za-z0-9_]{1,15}$"#) else { return nil }
        return (.x, first)
    }
    if h == "instagram.com" || h == "instagr.am" {
        guard !igReserved.contains(first.lowercased()), matches(first, #"^[A-Za-z0-9._]{1,30}$"#) else { return nil }
        return (.ig, first)
    }
    if h == "redgifs.com" || h == "v3.redgifs.com" {   // redgifs.com/users/<name>
        guard ["users", "creators"].contains(first.lowercased()), parts.count > 1, matches(parts[1], #"^[A-Za-z0-9._\-]{1,40}$"#) else { return nil }
        return (.rg, parts[1])
    }
    if h == "bsky.app" {   // bsky.app/profile/<handle>
        guard first.lowercased() == "profile", parts.count > 1, matches(parts[1], #"^[A-Za-z0-9.\-:]{3,253}$"#) else { return nil }
        return (.bsky, parts[1])
    }
    return nil
}

/// كل حسابات X وانستقرام للممثلة: ما أضفته أنت في «الحسابات» أولًا، ثم روابطها الرسمية (StashDB / ThePornDB). بلا تكرار.
public func socialHandles(_ p: Performer) -> [(SocialPlatform, String)] {
    var out: [(SocialPlatform, String)] = [], seen = Set<String>()
    func add(_ x: (SocialPlatform, String)?) {
        guard let x, seen.insert("\(x.0.rawValue):\(x.1.lowercased())").inserted else { return }
        out.append(x)
    }
    for a in p.accounts where a.platform == "x" || a.platform == "instagram" {
        if let u = accountURL(platform: a.platform, value: a.value) { add(socialHandle(fromURL: u.absoluteString)) }
    }
    for l in p.raw["links"]?.array ?? [] { add(socialHandle(fromURL: l["u"]?.text ?? "")) }
    for x in p.raw["social"]?.array ?? [] { if let pl = SocialPlatform(rawValue: x["p"]?.text ?? ""), let h = x["h"]?.string, !h.isEmpty { add((pl, h)) } }
    return out
}

/// حسابات X وانستقرام من ردود المصدرين كما هي (كل الروابط فيها، حتى http التي لا تُحفظ كرابط).
public func socialFromSources(stash: JSONObject?, tpdb: JSONObject?) -> [(SocialPlatform, String)] {
    var out: [(SocialPlatform, String)] = [], seen = Set<String>()
    func scan(_ v: JSONValue?) {
        switch v {
        case .string(let s)?:
            if s.count < 300, ["twitter.com", "x.com", "instagram.com", "redgifs.com", "bsky.app"].contains(where: { s.lowercased().contains($0) }),
               let h = socialHandle(fromURL: s), seen.insert("\(h.0.rawValue):\(h.1.lowercased())").inserted { out.append(h) }
        case .array(let a)?: a.forEach { scan($0) }
        case .object(let o)?: o.keys.sorted().forEach { scan(o[$0]) }
        default: break
        }
    }
    scan(stash?["urls"]); scan(tpdb?["links"]); scan(tpdb?["extras"])
    return out
}

/// مطابقة ممثلة بنتائج بحث بالاسم: الاسم أو اسم فني مطابق تمامًا، وتاريخ الميلاد لا يتعارض — وإلا لا شيء (لا تخمين).
public func pickByName(_ p: Performer, _ l: [Candidate]) -> Candidate? {
    let names = Set(([p.name] + p.aliases.split(separator: ",").map(String.init)).map(norm).filter { !$0.isEmpty })
    let hits = l.filter { c in
        let cn = Set(([c.name] + c.aliases.split(separator: ",").map(String.init)).map(norm))
        return !names.isDisjoint(with: cn) && (p.birth.isEmpty || c.birth.isEmpty || p.birth == c.birth)
    }
    if hits.count == 1 { return hits[0] }
    return hits.first { norm($0.name) == norm(p.name) && !$0.birth.isEmpty && $0.birth == p.birth }
}

// MARK: تحليل ردود X

private func walk(_ v: Any, _ f: ([String: Any]) -> Void) {
    if let d = v as? [String: Any] { f(d); for x in d.values { walk(x, f) } }
    else if let a = v as? [Any] { for x in a { walk(x, f) } }
}
private func firstString(_ v: Any?, key: String, depth: Int = 0) -> String? {
    guard depth < 8 else { return nil }
    if let d = v as? [String: Any] {
        if let s = d[key] as? String { return s }
        for x in d.values { if let s = firstString(x, key: key, depth: depth + 1) { return s } }
    } else if let a = v as? [Any] { for x in a { if let s = firstString(x, key: key, depth: depth + 1) { return s } } }
    return nil
}
private func firstBool(_ v: Any?, key: String, depth: Int = 0) -> Bool? {
    guard depth < 8 else { return nil }
    if let d = v as? [String: Any] {
        if let b = d[key] as? Bool { return b }
        if let n = d[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        for x in d.values { if let b = firstBool(x, key: key, depth: depth + 1) { return b } }
    } else if let a = v as? [Any] { for x in a { if let b = firstBool(x, key: key, depth: depth + 1) { return b } } }
    return nil
}
private func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
private func str(_ v: Any?) -> String? { (v as? String) ?? (v as? NSNumber)?.stringValue }

private let xDate: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"; return f
}()

/// فيديوهات X من رد GraphQL (صفحة حساب أو الرئيسية): أعلى جودة MP4 لكل فيديو.
/// [handle]: لحساب محدد تُستبعد تغريدات غيره (إعادة النشر والاقتباس)؛ nil = كل الحسابات (الرئيسية).
/// تُستبعد دائمًا: الصور، الـ GIF، والإعلانات المموّلة.
public func parseXMedia(_ data: Data, handle: String?) -> [SocialClip] {
    guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
    var promoted = Set<String>()
    walk(root) { d in
        guard d["promotedMetadata"] != nil, let r = d["tweet_results"] else { return }
        walk(r) { t in if t["legacy"] != nil, let id = str(t["rest_id"]) { promoted.insert(id) } }
    }
    var out: [SocialClip] = [], seen = Set<String>()
    walk(root) { d in
        guard let legacy = d["legacy"] as? [String: Any], let ext = legacy["extended_entities"] as? [String: Any],
              let media = ext["media"] as? [[String: Any]] else { return }
        let author = firstString(d["core"], key: "screen_name") ?? handle ?? ""
        if let handle, !author.isEmpty, author.lowercased() != handle.lowercased() { return }
        guard let id = str(d["rest_id"]) ?? str(legacy["id_str"]), !promoted.contains(id) else { return }
        if legacy["retweeted_status_result"] != nil { return }   // إعادة نشر: الأصل يُقرأ بمفرده
        let text = ((legacy["full_text"] as? String) ?? "").replacingOccurrences(of: #"\s*https://t\.co/\S+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ts = (legacy["created_at"] as? String).flatMap { xDate.date(from: $0)?.timeIntervalSince1970 } ?? 0
        let avatar = firstString(d["core"], key: "profile_image_url_https") ?? firstString(d["core"], key: "image_url") ?? ""
        let name = firstString(d["core"], key: "name") ?? ""
        let following = firstBool(d["core"], key: "following")
        let likes = Int(num(legacy["favorite_count"]) ?? 0)
        let views = Int(num((d["views"] as? [String: Any])?["count"]) ?? 0)
        for (i, m) in media.enumerated() where (m["type"] as? String) == "video" {
            let info = m["video_info"] as? [String: Any]
            let mp4 = ((info?["variants"] as? [[String: Any]]) ?? [])
                .filter { ($0["content_type"] as? String) == "video/mp4" && (($0["url"] as? String) ?? "").hasPrefix("https://") }
                .max { (num($0["bitrate"]) ?? 0) < (num($1["bitrate"]) ?? 0) }
            guard let url = mp4?["url"] as? String else { continue }
            // المفتاح = معرّف الفيديو نفسه: نفس الفيديو في تغريدات مختلفة (اقتباس، إعادة رفع) = مقطع واحد
            let mid = str(m["id_str"]) ?? str(m["media_key"]).map { String($0.split(separator: "_").last ?? "") } ?? "\(id)-\(i)"
            let key = "soc:x:\(mid)"
            guard seen.insert(key).inserted, seen.insert(url).inserted else { continue }
            let oi = m["original_info"] as? [String: Any]
            var c = SocialClip(key: key, platform: .x, handle: author, video: url, poster: (m["media_url_https"] as? String) ?? "", text: text,
                                  link: author.isEmpty ? "https://x.com/i/status/\(id)" : "https://x.com/\(author)/status/\(id)", ts: ts,
                                  dur: (num(info?["duration_millis"]) ?? 0) / 1000, w: Int(num(oi?["width"]) ?? 0), h: Int(num(oi?["height"]) ?? 0),
                                  avatar: avatar.replacingOccurrences(of: "_normal.", with: "_400x400."), name: name)
            c.following = following; c.likes = likes; c.views = views
            out.append(c)
        }
    }
    return out
}

// MARK: تحليل ردود انستقرام

/// فيديوهات انستقرام من ردود الصفحة (ريلز، منشورات، الرئيسية): أعلى دقة لكل فيديو.
/// [handle]: لحساب محدد يُستبعد غيره؛ nil = كل الحسابات. الإعلانات المموّلة تُستبعد دائمًا.
public func parseIGMedia(_ data: Data, handle: String?) -> [SocialClip] {
    guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
    return parseIGMedia(any: root, handle: handle)
}
func parseIGMedia(any root: Any, handle: String?) -> [SocialClip] {
    var out: [SocialClip] = [], seen = Set<String>()
    func isSet(_ v: Any?) -> Bool { v != nil && !(v is NSNull) }
    walk(root) { d in
        guard let vv = d["video_versions"] as? [[String: Any]], !vv.isEmpty else { return }
        if isSet(d["ad_id"]) || (d["is_ad"] as? Bool) == true || isSet(d["injected"]) || isSet(d["ad_action"]) { return }   // إعلان
        let u = (d["user"] as? [String: Any]) ?? (d["owner"] as? [String: Any])
        let user = u?["username"] as? String
        if let handle, let user, user.lowercased() != handle.lowercased() { return }
        let code = d["code"] as? String
        guard let id = code ?? str(d["pk"]) ?? str(d["id"]) else { return }
        func area(_ x: [String: Any]) -> Double { (num(x["width"]) ?? 0) * (num(x["height"]) ?? 0) }
        guard let best = vv.filter({ (($0["url"] as? String) ?? "").hasPrefix("https://") }).max(by: { area($0) < area($1) }),
              let url = best["url"] as? String else { return }
        let key = "soc:ig:\(id)"
        guard seen.insert(key).inserted else { return }
        if let pk = str(d["pk"]), code != nil { seen.insert("soc:ig:\(pk)") }
        let author = user ?? handle ?? ""
        let cands = ((d["image_versions2"] as? [String: Any])?["candidates"] as? [[String: Any]]) ?? []
        let poster = (cands.max { area($0) < area($1) }?["url"] as? String) ?? ""
        let text = ((d["caption"] as? [String: Any])?["text"] as? String) ?? ""
        let kind = (d["product_type"] as? String) == "clips" ? "reel" : "p"
        var c = SocialClip(key: key, platform: .ig, handle: author, video: url, poster: poster, text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                              link: code.map { "https://www.instagram.com/\(kind)/\($0)/" } ?? "https://www.instagram.com/\(author)/",
                              ts: num(d["taken_at"]) ?? 0, dur: num(d["video_duration"]) ?? 0, w: Int(num(best["width"]) ?? 0), h: Int(num(best["height"]) ?? 0),
                              avatar: (u?["profile_pic_url"] as? String) ?? "", name: (u?["full_name"] as? String) ?? "")
        c.following = (u?["friendship_status"] as? [String: Any])?["following"] as? Bool
        c.likes = Int(num(d["like_count"]) ?? 0)
        c.views = Int(num(d["play_count"]) ?? num(d["ig_play_count"]) ?? num(d["view_count"]) ?? num(d["video_view_count"]) ?? 0)
        out.append(c)
    }
    return out
}

// MARK: RedGIFs (الواجهة الرسمية v2)

/// مقاطع RedGIFs من رد /v2/gifs/search أو /v2/users/<name>/search: أعلى جودة MP4، بلا صور.
public func parseRedGifs(_ data: Data, handle: String?) -> [SocialClip] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
    var avatars: [String: String] = [:]
    for u in (root["users"] as? [[String: Any]]) ?? [] {
        if let n = u["username"] as? String, let a = u["profileImageUrl"] as? String { avatars[n.lowercased()] = a }
    }
    var out: [SocialClip] = [], seen = Set<String>()
    for g in (root["gifs"] as? [[String: Any]]) ?? [] {
        guard let id = g["id"] as? String, let urls = g["urls"] as? [String: Any] else { continue }
        if let t = num(g["type"]), t == 2 { continue }   // صورة
        let video = [urls["hd"], urls["sd"]].compactMap { $0 as? String }.first { $0.hasPrefix("https://") && $0.lowercased().contains(".mp4") }
        guard let video else { continue }
        let user = (g["userName"] as? String) ?? handle ?? ""
        if let handle, !user.isEmpty, user.lowercased() != handle.lowercased() { continue }
        guard seen.insert(id).inserted else { continue }
        var c = SocialClip(key: "soc:rg:\(id.lowercased())", platform: .rg, handle: user, video: video,
                           poster: (urls["poster"] as? String) ?? (urls["thumbnail"] as? String) ?? "",
                           text: ((g["tags"] as? [String]) ?? []).prefix(5).map { "#\($0)" }.joined(separator: " "),
                           link: "https://www.redgifs.com/watch/\(id.lowercased())", ts: num(g["createDate"]) ?? 0, dur: num(g["duration"]) ?? 0,
                           w: Int(num(g["width"]) ?? 0), h: Int(num(g["height"]) ?? 0), avatar: avatars[user.lowercased()] ?? "", name: user)
        c.likes = Int(num(g["likes"]) ?? 0); c.views = Int(num(g["views"]) ?? 0)
        out.append(c)
    }
    return out
}

// MARK: Bluesky (AT Protocol)

private let isoDate: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
private let isoDate2 = ISO8601DateFormatter()

/// مقاطع Bluesky من رد getAuthorFeed / getTimeline / getFeed: فيديو المنشور (HLS)، بما فيه الفيديو مع اقتباس.
/// [following] = true لكل ما في «المتابَعون» (getTimeline).
public func parseBluesky(_ data: Data, handle: String?, following: Bool? = nil) -> [SocialClip] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
    let items = ((root["feed"] as? [[String: Any]]) ?? []).compactMap { $0["post"] as? [String: Any] } + ((root["posts"] as? [[String: Any]]) ?? [])
    var out: [SocialClip] = [], seen = Set<String>()
    for p in items {
        var e = p["embed"] as? [String: Any]
        if let m = e?["media"] as? [String: Any] { e = m }   // recordWithMedia
        guard let e, (e["$type"] as? String)?.hasPrefix("app.bsky.embed.video") == true, let playlist = e["playlist"] as? String,
              playlist.hasPrefix("https://") else { continue }
        let author = p["author"] as? [String: Any]
        let h = (author?["handle"] as? String) ?? handle ?? ""
        if let handle, !h.isEmpty, h.lowercased() != handle.lowercased() { continue }
        let uri = (p["uri"] as? String) ?? ""
        let rkey = uri.split(separator: "/").last.map(String.init) ?? ""
        let vid = (e["cid"] as? String) ?? rkey
        guard !vid.isEmpty, seen.insert(vid).inserted else { continue }
        let rec = p["record"] as? [String: Any]
        let created = (rec?["createdAt"] as? String) ?? (p["indexedAt"] as? String) ?? ""
        let ts = (isoDate.date(from: created) ?? isoDate2.date(from: created))?.timeIntervalSince1970 ?? 0
        let ar = e["aspectRatio"] as? [String: Any]
        var c = SocialClip(key: "soc:bsky:\(vid)", platform: .bsky, handle: h, video: playlist, poster: (e["thumbnail"] as? String) ?? "",
                           text: ((rec?["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                           link: "https://bsky.app/profile/\(h)/post/\(rkey)", ts: ts, dur: 0,
                           w: Int(num(ar?["width"]) ?? 0), h: Int(num(ar?["height"]) ?? 0),
                           avatar: (author?["avatar"] as? String) ?? "", name: (author?["displayName"] as? String) ?? "")
        if let viewer = author?["viewer"] as? [String: Any] { c.following = viewer["following"] != nil }
        if following == true { c.following = true }
        c.likes = Int(num(p["likeCount"]) ?? 0)
        out.append(c)
    }
    return out
}

public func parseSocial(_ data: Data, platform: SocialPlatform, handle: String?) -> [SocialClip] {
    switch platform {
    case .x: return parseXMedia(data, handle: handle)
    case .ig: return parseIGMedia(data, handle: handle)
    case .rg: return parseRedGifs(data, handle: handle)
    case .bsky: return parseBluesky(data, handle: handle)
    }
}

/// نص رد كما التقطته الصفحة ⇒ كتل JSON: يُزال «for (;;);» الذي يسبق بعض ردود انستقرام،
/// وإن لم يكن JSON واحدًا يُقسَّم سطرًا سطرًا (ردود متدفقة).
public func socialPayloads(_ text: String) -> [Data] {
    var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("for (;;);") { t = String(t.dropFirst(9)) }
    let whole = Data(t.utf8)
    if (try? JSONSerialization.jsonObject(with: whole)) != nil { return [whole] }
    return t.split(whereSeparator: \.isNewline).map { Data($0.utf8) }.filter { (try? JSONSerialization.jsonObject(with: $0)) != nil }
}

/// كل مقاطع الحساب من مجموعة ردود ملتقطة (بلا تكرار).
public func socialClips(_ texts: [String], platform: SocialPlatform, handle: String?) -> [SocialClip] {
    var out: [SocialClip] = [], seen = Set<String>()
    for t in texts { for d in socialPayloads(t) { for c in parseSocial(d, platform: platform, handle: handle) where seen.insert(c.key).inserted { out.append(c) } } }
    return out
}

// MARK: الصلاحية والتخزين

/// روابط موقّعة تنتهي: انستقرام (oe= بالست عشري) وRedGIFs (expires= بالثواني). روابط X وBluesky لا تنتهي ⇒ nil.
public func clipExpiry(_ url: String) -> Double? {
    guard let q = URLComponents(string: url)?.queryItems else { return nil }
    if let oe = q.first(where: { $0.name == "oe" })?.value, let t = UInt64(oe, radix: 16) { return Double(t) }
    if let ex = q.first(where: { $0.name == "expires" })?.value, let t = Double(ex) { return t > 1e12 ? t / 1000 : t }
    return nil
}
/// صالح للتشغيل (باقٍ ساعة على الأقل قبل انتهاء الرابط).
public func clipAlive(_ c: SocialClip, now: Double = Date().timeIntervalSince1970) -> Bool {
    clipExpiry(c.video).map { $0 - now > 3600 } ?? true
}

/// دمج الجديد مع المحفوظ: الجديد يحدّث روابط نفس المقطع، المنتهي يُحذف، الأحدث أولًا، حتى [keep].
public func mergeClips(_ old: [SocialClip], _ new: [SocialClip], keep: Int = 30, now: Double = Date().timeIntervalSince1970) -> [SocialClip] {
    var byKey: [String: SocialClip] = [:]
    for c in old { byKey[c.key] = c }
    for c in new { var n = c; if n.following == nil { n.following = byKey[c.key]?.following }; byKey[c.key] = n }
    return Array(byKey.values.filter { clipAlive($0, now: now) }.sorted { $0.ts == $1.ts ? $0.key > $1.key : $0.ts > $1.ts }.prefix(keep))
}

public struct SocialTarget: Sendable, Equatable {
    public let pid: String, platform: SocialPlatform, handle: String
    public var stateKey: String { "\(platform.rawValue):\(handle.lowercased())" }
}

/// الحسابات المستحقة للفحص: كل ممثلات مكتبتك البالغات (المفضلات أولًا)، الحساب يُفحص مرة كل [every] ثانية،
/// لم يُفحص قط أولًا ثم المفضلة ثم الأعلى تقييمًا ثم الأقدم فحصًا — حتى [limit] في الجولة (لطف بالحساب).
public func socialQueue(_ perfs: [Performer], checked: [String: Double], platforms: Set<SocialPlatform>, now: Double = Date().timeIntervalSince1970,
                        every: Double = 6 * 3600, limit: Int = 12) -> [SocialTarget] {
    var l: [(SocialTarget, Double, Bool, Double)] = []
    var seen = Set<String>()
    for p in perfs where !p.isMinor {
        for (pl, h) in socialHandles(p) where platforms.contains(pl) {
            let t = SocialTarget(pid: p.id, platform: pl, handle: h)
            guard seen.insert(t.stateKey).inserted else { continue }
            let last = checked[t.stateKey] ?? 0
            if now - last >= every { l.append((t, last, p.fav, p.rating)) }
        }
    }
    l.sort { a, b in
        if (a.1 == 0) != (b.1 == 0) { return a.1 == 0 }
        if a.2 != b.2 { return a.2 }
        if a.3 != b.3 { return a.3 > b.3 }
        return a.1 < b.1
    }
    return Array(l.prefix(limit).map(\.0))
}

/// خلاصة «الحسابات»: مقاطع الحسابات + الرئيسية والمقترح، الأحدث أولًا، ولا يتتالى مقطعان لنفس الحساب (ما أمكن).
public func socialOrder(_ clips: [SocialClip]) -> [SocialClip] {
    var rest = clips.sorted { $0.ts == $1.ts ? $0.key > $1.key : $0.ts > $1.ts }
    var out: [SocialClip] = []
    while !rest.isEmpty {
        let last = out.last?.handle.lowercased()
        let i = rest.firstIndex { $0.handle.lowercased() != last } ?? 0
        out.append(rest.remove(at: i))
    }
    return out
}

/// ما يُعرض حسب إعداداتك: [show] المنصات الظاهرة، و[followingOnly] المنصات التي تريد منها «اللي أتابعهم بس».
/// تتابع الحساب إن قال ذلك أي مقطع له (الرد لا يذكر المتابعة في كل مقطع).
public func socialVisible(_ clips: [SocialClip], show: Set<SocialPlatform>, followingOnly: Set<SocialPlatform>) -> [SocialClip] {
    func k(_ c: SocialClip) -> String { "\(c.platform.rawValue):\(c.handle.lowercased())" }
    let followed = Set(clips.filter { $0.following == true }.map(k))
    return clips.filter { show.contains($0.platform) && (!followingOnly.contains($0.platform) || followed.contains(k($0))) }
}
