import Foundation

/// لقطة صغيرة من مكان في الفيديو، مثل اللي يعرضها شريط الموقع. ‎w = 0‎: الصورة كاملة، وإلا مربع من ورقة لقطات.
public struct StoryFrame: Hashable, Sendable {
    public let from: Double, url: String, x: Int, y: Int, w: Int, h: Int
    public init(_ from: Double, _ url: String, x: Int = 0, y: Int = 0, w: Int = 0, h: Int = 0) { self.from = from; self.url = url; self.x = x; self.y = y; self.w = w; self.h = h }
}

/// لقطات الفيديو من صفحته (نفس tv/.../sites/Story.kt). تنزيل ملف VTT في App/SitesNet.swift.
public enum SiteStory {
    static func value(_ html: String, _ key: String) -> String? {
        rx1(#"["']?"# + key + #"["']?\s*[:=]\s*["']?([^"',\s}]{1,400})"#, html)?.replacingOccurrences(of: "\\/", with: "/")
    }

    /// KVS: صورة كل كم ثانية، ‎«…/{time}.jpg»‎ من 1.
    static func kvs(_ html: String) -> [StoryFrame] {
        guard let url = rx1(#"timeline_screens_url["']?\s*[:=]\s*["']([^"']+)"#, html)?.replacingOccurrences(of: "\\/", with: "/"), url.contains("{time}"),
              let every = value(html, "timeline_screens_interval").flatMap(Double.init), every > 0,
              let n = value(html, "timeline_screens_count").flatMap({ Int($0) }) else { return [] }
        return (0..<min(3000, max(1, n))).map { StoryFrame(Double($0) * every, url.replacingOccurrences(of: "{time}", with: String($0 + 1))) }
    }

    /// Pornhub وأخواته: أوراق 5×5، ‎«…S{12}.jpg»‎ = 0…12.
    static func ph(_ html: String) -> [StoryFrame] {
        let ns = html as NSString
        let at = ns.range(of: "\"samplingFrequency\"").location
        guard at != NSNotFound else { return [] }
        let from = max(0, at - 300)
        let part = ns.substring(with: NSRange(location: from, length: min(at + 1500, ns.length) - from))
        guard let every = value(part, "samplingFrequency").flatMap(Double.init), every > 0,
              let url = rx1(#""urlPattern"\s*:\s*"([^"]+)""#, part)?.replacingOccurrences(of: "\\/", with: "/"),
              let m = rxFirst(#"\{(\d+)\}"#, url), let last = Int(m.groups[1]) else { return [] }
        let w = value(part, "thumbWidth").flatMap { Int($0) } ?? 160, h = value(part, "thumbHeight").flatMap { Int($0) } ?? 90
        return (0...min(400, last)).flatMap { s in
            let sheet = url.replacingOccurrences(of: m.groups[0], with: String(s))
            return (0..<25).map { c in StoryFrame(Double(s * 25 + c) * every, sheet, x: (c % 5) * w, y: (c / 5) * h, w: w, h: h) }
        }
    }

    public static func vttURL(_ html: String, page: String) -> String? {
        rxAll(#"["'=]((?:https?:)?(?:\\?/){1,2}[^"'\s<>]{3,300}\.vtt[^"'\s<>]{0,200}|/vttSprite\?[^"'\s<>]{5,500})"#, html)
            .map { $0.groups[1].replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&") }
            .first { rxHas("(?i)thumb|sprite|preview|timeline|story|scrub|seek|webvtt", $0) }
            .map { SiteExtract.absolute($0, page: page) }
    }

    static func sec(_ s: String) -> Double { s.replacingOccurrences(of: ",", with: ".").split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } }

    /// ‎«00:10.000 --> 00:20.000 \n sheet.jpg#xywh=160,0,160,90»‎
    public static func vtt(_ text: String, base: String) -> [StoryFrame] {
        rxAll(#"((?:\d+:)?\d{1,2}:\d{2}(?:[.,]\d+)?)\s*-->\s*\S+[^\n]*\n\s*(\S+)"#, text.replacingOccurrences(of: "\r", with: "")).prefix(3000).compactMap { m in
            let target = m.groups[2]
            let file = target.components(separatedBy: "#")[0]
            guard rxHas(#"(?i)\.(?:jpe?g|webp|png)"#, file) else { return nil }
            let folder = base.components(separatedBy: "?")[0].split(separator: "/", omittingEmptySubsequences: false).dropLast().joined(separator: "/")
            let url = file.hasPrefix("http") || file.hasPrefix("/") ? SiteExtract.absolute(file, page: base) : folder + "/" + file
            guard let b = rxFirst(#"xywh=(?:pixel:)?(\d+),(\d+),(\d+),(\d+)"#, target)?.groups.dropFirst().compactMap({ Int($0) }), b.count == 4 else { return StoryFrame(sec(m.groups[1]), url) }
            return StoryFrame(sec(m.groups[1]), url, x: b[0], y: b[1], w: b[2], h: b[3])
        }
    }

    /// لقطات مكتوبة في الصفحة نفسها؛ فاضي = جرّب [vttURL].
    public static func inPage(_ html: String, page: String) -> [StoryFrame] {
        let k = kvs(html), l = k.isEmpty ? ph(html) : k
        return l.count < 5 ? [] : l.map { StoryFrame($0.from, SiteExtract.absolute($0.url, page: page), x: $0.x, y: $0.y, w: $0.w, h: $0.h) }
    }

    /// لقطة هاللحظة.
    public static func at(_ l: [StoryFrame], _ t: Double) -> StoryFrame? {
        if l.isEmpty { return nil }
        var lo = 0, hi = l.count - 1
        while lo < hi { let m = (lo + hi + 1) / 2; if l[m].from <= t { lo = m } else { hi = m - 1 } }
        return l[lo]
    }
}

/// وش تعرض البطاقة من الفيديو قبل ما ينفتح: مقطع الموقع القصير الصامت، وإلا لقطات ثابتة منه.
public enum SitePeek {
    static func clip(_ card: String) -> String {
        rxAll(#"(?i)\bdata-[a-z_-]*(?:preview|mediabook|trailer|rollover|video|vid|webm|mp4|clip)[a-z_-]*\s*=\s*["']((?:https?:)?//[^"'\s]{8,500}|/[^"'\s]{8,500})["']"#, card)
            .map { $0.groups[1].replacingOccurrences(of: "&amp;", with: "&") }
            .first { rxHas(#"(?i)\.(?:mp4|webm)(?:[/?]|$)"#, $0) } ?? ""
    }

    /// صور من لحظات ثانية من نفس الفيديو: من واجهة الموقع، أو نعرفها من رابط غلافه.
    public static func stills(_ h: SiteHit) -> [String] {
        if !h.stills.isEmpty { return h.stills }
        let t = h.thumb as NSString
        func swap(_ m: RxMatch, _ with: String) -> String { t.replacingCharacters(in: m.range, with: with) }
        if let m = rxFirst(#"/(\d{2,4}x\d{2,4})/(\d{1,2})\.(jpe?g|webp)"#, h.thumb) { return (1...8).map { swap(m, "/\(m.groups[1])/\($0).\(m.groups[3])") } }
        if h.siteId == "eporner", let m = rxFirst(#"/(\d{1,2})_(\d{3})\.jpg"#, h.thumb) { return stride(from: 1, through: 15, by: 2).map { swap(m, "/\($0)_\(m.groups[2]).jpg") } }
        if h.siteId == "xvideos" || h.siteId == "xnxx", let m = rxFirst(#"_(\d{1,2})_t\.jpg"#, h.thumb) { return stride(from: 2, through: 30, by: 4).map { swap(m, "_\($0)_t.jpg") } }
        if h.siteId == "hqporner", h.thumb.contains("_main.jpg") { return stride(from: 1, through: 9, by: 2).map { h.thumb.replacingOccurrences(of: "_main.jpg", with: "_\($0).jpg") } }
        if let m = rxFirst(#"\.mp4-(\d{1,2})\.jpg"#, h.thumb) { return (1...8).map { swap(m, ".mp4-\($0).jpg") } }
        return []
    }
    public static func has(_ h: SiteHit) -> Bool { !h.clip.isEmpty || stills(h).count >= 3 }
}
