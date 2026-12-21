import Foundation

// نظام التقييم 2.0 — المرحلة الثانية: محرك وسائط التقييم.
// يجمع الصور والمقاطع من مصادرها، يرفض اللي ما نقدر نتأكد إنها لها أو إن عمرها كان 18+ وقت التصوير،
// ويختار لكل معيار من الـ16 أفضل مراجع متنوعة (بدون تكرار وبدون صور شافها المستخدم قبل قريب).
// الذكاء الاصطناعي (على الجوال) يرتّب ويفحص الجودة بس — ما يعطي أي درجة جمال، وما يتعرّف على الهوية من الوجه.

public enum MediaKind: String, Sendable, Codable { case photo, video, youtube }

/// وسيط مرجعي.
public struct MediaItem: Sendable, Hashable, Identifiable, Codable {
    public var id: String
    public var url: String
    public var thumb: String = ""
    public var kind: MediaKind = .photo
    /// library | stash | tpdb | work | trailer | youtube
    public var source: String
    /// تاريخ التصوير/الإنتاج/النشر (قد يكون ناقص «2019» أو فاضي).
    public var date: String = ""
    /// تصنيفات المصدر (StashDB): portrait candid face headshot bust full_body front side back non_nude underwear …
    public var types: [String] = []
    public var width = 0, height = 0
    public var title = ""
    /// مدة المقطع بالثواني.
    public var duration = 0
    /// مرتبط بسجلها نفسه (معرّف المصدر أو مكتبتك) — مو بمطابقة الاسم.
    public var verified = true
    /// التاريخ تاريخ نشر/عرض (مو تصوير): التصوير ممكن يكون قبله، فحماية العمر تحسبه أقدم بسنة.
    public var releaseDate = false
    /// السجل اللي جت منه في المصدر (عشان لو تعلّم «مو لها» تنشال صوره). nil للمكتبة والمحفوظ قديمًا.
    public var rec: String?
    /// نص يوضّح من وين (للعرض في «معلومات المصدر»).
    public var origin = ""

    public init(id: String, url: String, source: String) { self.id = id; self.url = url; self.source = source }

    public var sourceLabel: String {
        switch source {
        case "library": return "مكتبتك"
        case "stash": return "StashDB"
        case "tpdb": return "ThePornDB"
        case "work": return "صورة عمل"
        case "trailer": return "معاينة عمل"
        case "youtube": return "يوتيوب"
        default: return source
        }
    }
    /// صريح حسب تصنيف المصدر.
    public var explicitByType: Bool { types.contains { ["nude", "topless", "bottomless", "explicit"].contains($0) } }
}

/// نتيجة تحليل الصورة على الجهاز (Vision + حسابات بسيطة). تنحفظ مؤقتًا حسب معرّف الوسيط.
public struct MediaAnalysis: Sendable, Codable, Equatable {
    public var v = MediaAnalysis.version
    public var ok = true
    public var faces = 0
    public var people = 0
    /// زاوية أكبر وجه: F أمامي، T ثلاثة أرباع، P جانبي، - ما فيه وجه.
    public var yaw = "-"
    /// ارتفاع أكبر وجه ÷ ارتفاع الصورة.
    public var faceSize = 0.0
    /// جودة التقاط الوجه 0…1 (Apple) — للمقارنة بين صور نفس الشخص، مو جمال.
    public var faceQ = 0.0
    /// face | half | full | none
    public var frame = "none"
    /// حدّة الصورة (تباين لابلاس على نسخة صغيرة). أعلى = أوضح.
    public var sharp = 0.0
    /// متوسط الإضاءة 0…1 ونسبة البكسلات المحروقة/المعتمة.
    public var bright = 0.5
    public var clipped = 0.0
    /// بصمة الصورة (dHash 64 بت hex) وبصمتها معكوسة.
    public var dh = ""
    public var dhm = ""
    public var w = 0, h = 0
    /// مناطق المعايير الظاهرة (face hair chest waist hips legs figure) بنسب من الصورة.
    public var regions: [String: MediaBox] = [:]
    /// اتجاه الجسم: front | side | back | -
    public var view = "-"
    public var ankles = false
    public static let version = 3   // 3: مناطق الجسم واتجاهه. 2: النسخة الأولى كانت تحفظ فشل التحميل (بدون VPN) كنتيجة — تنعاد
    public init() {}

    public var hash: UInt64? { UInt64(dh, radix: 16) }
    public var hashMirror: UInt64? { UInt64(dhm, radix: 16) }
    public var dark: Bool { bright < 0.18 }
    public var blownOut: Bool { clipped > 0.3 }
    public var blurry: Bool { sharp < 60 }
    /// جودة عامة 0…1 (تقنية فقط).
    public var quality: Double {
        guard ok else { return 0 }
        let s = min(1, sharp / 600)
        let e = (dark || blownOut) ? 0.35 : 1.0
        let res = min(1, Double(max(w, h)) / 900)
        let fq = faces > 0 ? 0.6 + 0.4 * faceQ : 0.8
        return s * 0.45 + e * 0.25 + res * 0.15 + fq * 0.15
    }
}

/// شو يحتاج كل معيار من المراجع.
public struct CriterionProfile: Sendable {
    public var key: String
    /// الإطارات المفضلة بالترتيب.
    public var frames: [String]
    public var needFace = false
    public var minFace = 0.0
    /// يبغى زوايا وجه متنوعة.
    public var yawVariety = false
    /// يبغى الجسم من أكثر من جهة.
    public var viewVariety = false
    /// تصنيفات المصدر المفضلة.
    public var types: Set<String> = []
    /// المنطقة اللي ينقصّ عليها العرض (nil = الصورة كاملة).
    public var region: String?
    /// لازم تكون المنطقة ظاهرة لو الصورة مو جسم كامل.
    public var needRegion = false
    /// اتجاهات الجسم المفضلة بالترتيب (فاضي = ما تفرق)، والمرفوضة.
    public var views: [String] = []
    public var badViews: Set<String> = []
    /// يقبل مقاطع (ونوعها)، ونوع مقاطع يوتيوب المفضل: talk | scene.
    public var videos: Set<String> = []
    public var clips = ""
    /// يفضّل صور الأعمال.
    public var works = false
    /// يحتاج إضاءة ودقة عالية (البشرة).
    public var fine = false

    init(_ key: String, _ frames: [String]) { self.key = key; self.frames = frames }

    public static func of(_ key: String) -> CriterionProfile {
        var p = CriterionProfile(key, ["face", "half", "full"])
        switch key {
        case "beauty":
            p.frames = ["face", "half"]; p.needFace = true; p.minFace = 0.08; p.yawVariety = true
            p.types = ["portrait", "headshot", "candid"]; p.videos = ["youtube"]; p.clips = "talk"
        case "charisma":
            p.frames = ["half", "face", "full"]; p.needFace = true; p.minFace = 0.05
            p.types = ["candid", "portrait"]; p.videos = ["youtube", "video"]; p.clips = "talk"
        case "perf": p.frames = ["half", "full", "face"]; p.videos = ["trailer", "youtube"]; p.clips = "scene"; p.works = true
        case "seduce": p.frames = ["half", "full"]; p.types = ["portrait", "bust", "three_quarter"]; p.views = ["front", "side"]; p.videos = ["trailer"]; p.works = true
        case "body": p.frames = ["full", "half"]; p.types = ["full_body", "three_quarter"]; p.viewVariety = true; p.region = "figure"; p.videos = ["trailer"]
        case "screen":
            p.frames = ["half", "face"]; p.needFace = true; p.minFace = 0.05
            p.types = ["candid"]; p.videos = ["youtube", "trailer", "video"]; p.clips = "scene"; p.works = true
        case "bold": p.frames = ["half", "full", "face"]; p.types = ["portrait", "candid"]; p.videos = ["youtube", "trailer"]; p.clips = "scene"; p.works = true
        case "heat": p.frames = ["full", "half"]; p.types = ["three_quarter"]; p.views = ["side", "back"]; p.videos = ["trailer"]; p.works = true
        case "face":
            p.frames = ["face", "half"]; p.needFace = true; p.minFace = 0.14; p.yawVariety = true
            p.types = ["face", "headshot", "portrait"]; p.region = "face"; p.videos = ["youtube"]; p.clips = "talk"
        case "hair": p.frames = ["face", "half"]; p.needFace = true; p.minFace = 0.08; p.types = ["headshot", "portrait", "bust"]; p.region = "hair"
        case "skin": p.frames = ["face", "half"]; p.needFace = true; p.minFace = 0.12; p.types = ["headshot", "face"]; p.region = "face"; p.fine = true
        case "chest": p.frames = ["half", "full"]; p.types = ["bust", "three_quarter"]; p.region = "chest"; p.views = ["front", "side"]; p.badViews = ["back"]
        case "figure": p.frames = ["full"]; p.types = ["full_body"]; p.region = "figure"; p.viewVariety = true
        case "waist": p.frames = ["full", "half"]; p.types = ["three_quarter", "full_body"]; p.region = "waist"; p.needRegion = true; p.views = ["front", "side"]
        case "hips": p.frames = ["full", "half"]; p.types = ["full_body", "three_quarter"]; p.region = "hips"; p.needRegion = true; p.views = ["back", "side"]
        case "legs": p.frames = ["full"]; p.types = ["full_body"]; p.region = "legs"
        default: break
        }
        return p
    }
}

/// اتجاه الجسم: تصنيف المصدر أول (StashDB)، وبعده مفاصل الجسم.
public func bodyView(_ m: MediaItem, _ a: MediaAnalysis?) -> String {
    for v in ["back", "side", "front"] where m.types.contains(v) { return v }
    return a?.view ?? "-"
}

/// دقة المنطقة بالبكسل (جذر المساحة) من حجم الصورة الأصلي.
public func regionPixels(_ m: MediaItem, _ a: MediaAnalysis, _ b: MediaBox) -> Double {
    (Double(max(m.width, a.w)) * b.w * Double(max(m.height, a.h)) * b.h).squareRoot()
}

/// الـ16 بالترتيب: الأساسية، وتفاصيل الجسم بعد «الجسم».
public let ratingCriteriaOrder: [String] = ["beauty", "charisma", "perf", "seduce", "body", "face", "hair", "skin", "figure", "chest", "waist", "hips", "legs", "screen", "bold", "heat"]
public func isBodyDetail(_ k: String) -> Bool { Performer.bodyDetails.contains { $0.0 == k } }

// MARK: اختيارات المستخدم على المعرض

public enum MediaFeedbackKind: String, Sendable, CaseIterable {
    case notHer, notForCriterion, lowQuality, duplicate, never
    public var label: String {
        switch self {
        case .notHer: return "مو لها"
        case .notForCriterion: return "مو مناسب للمعيار"
        case .lowQuality: return "الجودة سيئة"
        case .duplicate: return "مكرر"
        case .never: return "ما أبغى أشوفه مرة ثانية"
        }
    }
}

/// التثبيتات والاستبعادات لممثلة (داخل سجلها: `rmedia`، فتنحفظ في النسخ الاحتياطي).
public struct MediaFeedback: Sendable, Equatable {
    /// مثبت لكل معيار.
    public var pins: [String: [String]] = [:]
    /// مستبعد من كل معارضها، مع السبب.
    public var excluded: [String: String] = [:]
    /// مستبعد من معيار وحده.
    public var excludedFrom: [String: [String]] = [:]
    /// بصمات المستبعد «مو لها» عشان ما يرجع من مصدر ثاني.
    public var hashes: [String] = []
    /// أكّدت إنها لها (من «مراجع تحتاج مراجعة»).
    public var confirmed: [String] = []

    public init() {}
    public init(raw: JSONValue?) {
        guard let o = raw?.object else { return }
        pins = (o["pin"]?.object ?? [:]).mapValues { ($0.array ?? []).compactMap { $0.string } }.filter { !$0.value.isEmpty }
        excluded = (o["ex"]?.object ?? [:]).compactMapValues { $0.string }
        excludedFrom = (o["exC"]?.object ?? [:]).mapValues { ($0.array ?? []).compactMap { $0.string } }.filter { !$0.value.isEmpty }
        hashes = (o["exH"]?.array ?? []).compactMap { $0.string }
        confirmed = (o["ok"]?.array ?? []).compactMap { $0.string }
    }
    public var json: JSONValue {
        var o: JSONObject = [:]
        if !pins.isEmpty { o["pin"] = .object(pins.mapValues { .array($0.map { .string($0) }) }) }
        if !excluded.isEmpty { o["ex"] = .object(excluded.mapValues { .string($0) }) }
        if !excludedFrom.isEmpty { o["exC"] = .object(excludedFrom.mapValues { .array($0.map { .string($0) }) }) }
        if !hashes.isEmpty { o["exH"] = .array(hashes.map { .string($0) }) }
        if !confirmed.isEmpty { o["ok"] = .array(confirmed.map { .string($0) }) }
        return o.isEmpty ? .null : .object(o)
    }
    public var isEmpty: Bool { pins.isEmpty && excluded.isEmpty && excludedFrom.isEmpty && hashes.isEmpty && confirmed.isEmpty }

    public mutating func pin(_ id: String, _ criterion: String) {
        var l = pins[criterion] ?? []; if !l.contains(id) { l.append(id) }; pins[criterion] = l
        excluded[id] = nil; excludedFrom[criterion]?.removeAll { $0 == id }
    }
    public mutating func unpin(_ id: String, _ criterion: String) {
        pins[criterion]?.removeAll { $0 == id }; if pins[criterion]?.isEmpty == true { pins[criterion] = nil }
    }
    public mutating func exclude(_ id: String, _ kind: MediaFeedbackKind, criterion: String, hash: String = "") {
        for k in Array(pins.keys) { if kind != .notForCriterion || k == criterion { pins[k]?.removeAll { $0 == id }; if pins[k]?.isEmpty == true { pins[k] = nil } } }
        switch kind {
        case .notForCriterion:
            var l = excludedFrom[criterion] ?? []; if !l.contains(id) { l.append(id) }; excludedFrom[criterion] = l
        default:
            excluded[id] = kind.rawValue
            if kind == .notHer || kind == .never, !hash.isEmpty, !hashes.contains(hash) { hashes.append(hash) }
        }
    }
    /// تراجع عن استبعاد.
    public mutating func restore(_ id: String, hash: String = "") {
        excluded[id] = nil
        for k in Array(excludedFrom.keys) { excludedFrom[k]?.removeAll { $0 == id }; if excludedFrom[k]?.isEmpty == true { excludedFrom[k] = nil } }
        if !hash.isEmpty { hashes.removeAll { $0 == hash } }
    }
    public mutating func confirm(_ id: String) { if !confirmed.contains(id) { confirmed.append(id) }; excluded[id] = nil }

    public func isExcluded(_ id: String, criterion: String) -> Bool { excluded[id] != nil || (excludedFrom[criterion] ?? []).contains(id) }
}

public extension Performer {
    var mediaFeedback: MediaFeedback { MediaFeedback(raw: raw["rmedia"]) }
    func with(mediaFeedback f: MediaFeedback) -> Performer { with(["rmedia": f.json], touch: false) }
}

public func hamming(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }
/// نفس الصورة (حتى لو تغيّر حجمها أو انعكست).
public func sameImage(_ a: MediaAnalysis, _ b: MediaAnalysis, limit: Int = 6) -> Bool {
    guard let x = a.hash, let y = b.hash else { return false }
    if hamming(x, y) <= limit { return true }
    if let ym = b.hashMirror, hamming(x, ym) <= limit { return true }
    return false
}

// MARK: إعدادات التقييم (kv: rt_settings)

public struct RatingSettings: Sendable, Equatable {
    public var photos = 10              // 8…12
    public var videos = 4               // 3…5
    public var slideSeconds = 6.0       // 0 = بدون تغيير تلقائي
    public var autoplay = false
    public var muted = true
    /// صور ومعاينات الأعمال (فيها مشاهد صريحة) — مطفية من البداية بطلب المالك.
    public var workMedia = false
    public var youtube = true
    public var wifiOnly = false
    public var hidePrevious = true
    public var autoNext = true
    public var bodyDetails = true
    public var showConfidence = true
    public var showReview = true
    public var showSource = true
    public var detailed = true          // التقييم التفصيلي افتراضيًا (وإلا السريع)
    public var prefetch = true
    public var cacheMB = 300

    public init() {}
    public init(_ v: JSONValue?) {
        guard let o = v?.object else { return }
        photos = max(4, min(20, o["ph"]?.int ?? photos)); videos = max(0, min(8, o["vd"]?.int ?? videos))
        slideSeconds = max(0, min(10, o["ss"]?.number ?? slideSeconds))
        // الإصدار الأول كان يحفظ 3 ثواني كافتراضي بمجرد فتح الإعدادات: نعتبره الافتراضي الجديد
        if (o["v"]?.int ?? 1) < 2 && slideSeconds == 3 { slideSeconds = 6 }
        autoplay = o["ap"]?.bool ?? autoplay; muted = o["mu"]?.bool ?? muted
        workMedia = o["wm"]?.bool ?? workMedia; youtube = o["yt"]?.bool ?? youtube; wifiOnly = o["wf"]?.bool ?? wifiOnly
        hidePrevious = o["hp"]?.bool ?? hidePrevious; autoNext = o["an"]?.bool ?? autoNext; bodyDetails = o["bd"]?.bool ?? bodyDetails
        showConfidence = o["sc"]?.bool ?? showConfidence; showReview = o["sr"]?.bool ?? showReview; showSource = o["so"]?.bool ?? showSource
        detailed = o["dt"]?.bool ?? detailed; prefetch = o["pf"]?.bool ?? prefetch; cacheMB = max(50, min(2000, o["cm"]?.int ?? cacheMB))
    }
    public var json: JSONValue {
        .object(["v": .int(2), "ph": .int(Int64(photos)), "vd": .int(Int64(videos)), "ss": .double(slideSeconds), "ap": .bool(autoplay), "mu": .bool(muted),
                 "wm": .bool(workMedia), "yt": .bool(youtube), "wf": .bool(wifiOnly), "hp": .bool(hidePrevious), "an": .bool(autoNext),
                 "bd": .bool(bodyDetails), "sc": .bool(showConfidence), "sr": .bool(showReview), "so": .bool(showSource),
                 "dt": .bool(detailed), "pf": .bool(prefetch), "cm": .int(Int64(cacheMB))])
    }
}

// MARK: الاختيار

/// سبب رفض وسيط (للإحصاء والشرح).
public enum MediaReject: String, Sendable { case age, identity, explicit, excluded, group, noFace, quality, duplicate, setting, frame, flagged }

public struct GalleryPick: Sendable, Identifiable, Equatable {
    public var item: MediaItem
    public var analysis: MediaAnalysis?
    public var pinned = false
    /// منطقة المعيار: العرض يبدأ مقرّب عليها (nil = الصورة كاملة).
    public var focus: MediaBox?
    public var id: String { item.id }
}

public struct Gallery: Sendable {
    public var photos: [GalleryPick] = []
    public var videos: [GalleryPick] = []
    /// مراجع ما تأكدنا إنها لها (تظهر في «مراجع تحتاج مراجعة»، وحماية العمر تنطبق عليها).
    public var review: [MediaItem] = []
    public var rejected: [MediaReject: Int] = [:]
    /// كم صورة لسا ما تحللت (المعرض يتحسّن لما تخلص).
    public var pendingAnalysis = 0
    public var candidates = 0
    /// عدد المعايير اللي توزعت عليها الصور.
    public var criteria = 1
    /// كم صورة هنا تظهر في معيار ثاني بعد (لأن صورها قليلة).
    public var reused = 0
    public init() {}
}

/// معلومات الممثلة اللي يحتاجها الاختيار.
public struct MediaSubject: Sendable {
    public var id: String
    public var birth: String
    public var careerStart: Int?
    public init(id: String, birth: String, careerStart: Int?) { self.id = id; self.birth = birth; self.careerStart = careerStart }
    public init(_ p: Performer) {
        id = p.id; birth = p.birth
        let first = p.works.compactMap { Int(($0["d"]?.text ?? $0["y"]?.text ?? "").prefix(4)) }.filter { $0 >= 1970 }.min()
        let cs = p.raw["cs"]?.int ?? p.raw["careerStart"]?.int
        careerStart = [cs, first].compactMap { $0 }.min()
    }
}

/// يقبل الوسيط قبل التحليل؟ (العمر والهوية والإعدادات والاستبعادات). nil = مقبول.
public func hardReject(_ m: MediaItem, _ s: MediaSubject, _ fb: MediaFeedback, criterion: String, settings: RatingSettings, blocked: Set<String> = []) -> MediaReject? {
    if !adultAtCapture(birth: s.birth, date: m.releaseDate ? yearEarlier(m.date) : m.date, careerStart: s.careerStart) { return .age }
    if !m.verified && !fb.confirmed.contains(m.id) { return .identity }
    if m.explicitByType { return .explicit }
    if (m.source == "work" || m.source == "trailer") && !settings.workMedia { return .setting }
    if m.source == "youtube" && !settings.youtube { return .setting }
    if fb.isExcluded(m.id, criterion: criterion) || blocked.contains(m.id) { return .excluded }
    return nil
}

/// ملاءمة الوسيط للمعيار (0…1) من التحليل وتصنيفات المصدر.
public func relevance(_ m: MediaItem, _ a: MediaAnalysis?, _ prof: CriterionProfile) -> Double {
    var r = 0.35
    if let a {
        if let i = prof.frames.firstIndex(of: a.frame) { r = i == 0 ? 1 : 0.7 }
        else if a.frame == "none" { r = prof.needFace ? 0.05 : 0.3 }
        else { r = 0.2 }
        if prof.needFace && a.faces > 0 && a.faceSize >= prof.minFace { r += 0.15 }
        if let k = prof.region, let b = a.regions[k] { r += 0.25 + 0.3 * min(1, regionPixels(m, a, b) / 500) }
        if prof.region == "legs" && a.ankles { r += 0.15 }
        if prof.fine && !a.blurry && !a.dark && !a.blownOut && max(a.w, a.h) >= 800 { r += 0.15 }
    }
    if !prof.types.isDisjoint(with: m.types) { r += 0.25 }
    if prof.works && m.source == "work" { r += 0.1 }
    if !prof.views.isEmpty {
        let v = bodyView(m, a)
        if let i = prof.views.firstIndex(of: v) { r += i == 0 ? 0.5 : 0.2 } else if v != "-" { r -= 0.35 }
    }
    return r
}

/// التحليل يرفض الوسيط لهذا المعيار؟
public func analysisReject(_ a: MediaAnalysis, _ prof: CriterionProfile, _ m: MediaItem) -> MediaReject? {
    guard a.ok else { return .quality }
    // ما فيها شخص أصلًا (شعار، نص، منظر)
    if a.faces == 0 && a.people == 0 { return .noFace }
    // صورة فيها أكثر من شخص: ما نعرف مين صاحبتها
    if a.people > 1 || a.faces > 1 { return .group }
    // وجه صغير في صورة كبيرة يكفي (العرض يقرّب عليه)
    if prof.needFace && (a.faces == 0 || (a.faceSize < prof.minFace && a.faceSize * Double(max(a.h, m.height)) < 260)) { return .noFace }
    // الإطار لازم يناسب المعيار (وجه للوجه، جسم كامل للقوام والأرجل…) — هذا اللي يخلي كل معيار له صوره
    if !prof.frames.contains(a.frame) { return .frame }
    if prof.badViews.contains(bodyView(m, a)) { return .frame }
    if prof.needRegion, let k = prof.region, a.frame != "full", a.regions[k] == nil { return .frame }
    if a.blurry && a.sharp > 0 { return .quality }   // آخر شي: المغبّشة تنعرض بس لو ما فيه غيرها
    return nil
}

/// نفس التاريخ قبل سنة (للتواريخ اللي هي نشر مو تصوير).
public func yearEarlier(_ d: String) -> String {
    guard let y = Int(d.prefix(4)), d.count >= 4 else { return d }
    return String(y - 1) + d.dropFirst(4)
}

/// شرح قصير لنقص المراجع (يظهر تحت المعرض).
public func galleryNote(_ g: Gallery, settings: RatingSettings) -> String {
    var parts: [String] = []
    if g.pendingAnalysis > 0 { parts.append("أفحص \(g.pendingAnalysis) صورة بعد…") }
    if g.photos.count < settings.photos && g.pendingAnalysis == 0 && !g.photos.isEmpty {
        parts.append(g.criteria == 1 ? "لقيت \(g.photos.count) صورة تناسب هذا المعيار" : g.reused > 0 ? "صورها المناسبة لهذا المعيار قليلة، فعرضت أنسبها وبعضها بيطلع لك في معيار ثاني" : "وزّعت صورها على المعايير عشان ما تتكرر عليك")
    }
    if let n = g.rejected[.age], n > 0 { parts.append("\(n) ما انعرضت لأن تاريخها ما يثبت إن عمرها كان 18+") }
    if let n = g.rejected[.setting], n > 0, !settings.workMedia { parts.append("صور ومعاينات الأعمال مطفية من الإعدادات") }
    if let n = g.rejected[.flagged], n > 0 { parts.append("\(n) مستبعدة لأن «مراجعة البيانات» تقول مو لها أو عند ممثلة ثانية") }
    if !g.review.isEmpty { parts.append("\(g.review.count) تحتاج مراجعة") }
    return parts.joined(separator: " · ")
}

// MARK: يوتيوب (مصدر إضافي — ما نعتمد عليه)

public struct YouTubeHit: Sendable, Equatable {
    public var id: String, title: String, published: String, seconds: Int, channel: String
}

/// يقرأ نتائج صفحة البحث العامة في يوتيوب (ytInitialData).
public func parseYouTubeResults(_ html: String, now: Date = Date()) -> [YouTubeHit] {
    var out: [YouTubeHit] = []
    var seen = Set<String>()
    let parts = html.components(separatedBy: "\"videoRenderer\":{\"videoId\":\"").dropFirst()
    for p in parts {
        let chunk = String(p.prefix(6000))
        guard let idEnd = chunk.firstIndex(of: "\"") else { continue }
        let id = String(chunk[..<idEnd])
        guard id.count == 11, seen.insert(id).inserted else { continue }
        func grab(_ pattern: String) -> String {
            guard let r = chunk.range(of: pattern, options: .regularExpression) else { return "" }
            let s = String(chunk[r])
            guard let q = s.range(of: "\":\"", options: .backwards) else { return "" }
            return String(s[q.upperBound...].dropLast())
        }
        let title = decodeJSONText(grab(#""title":\{"runs":\[\{"text":"[^"]*""#))
        let pub = grab(#""publishedTimeText":\{"simpleText":"[^"]*""#)
        let len = grab(#""lengthText":\{"accessibility":\{"accessibilityData":\{"label":"[^"]*"\}\},"simpleText":"[^"]*""#)
        let ch = decodeJSONText(grab(#""ownerText":\{"runs":\[\{"text":"[^"]*""#))
        out.append(YouTubeHit(id: id, title: title, published: relativeToYear(pub, now: now), seconds: clockSeconds(len), channel: ch))
    }
    return out
}

func decodeJSONText(_ s: String) -> String {
    (try? JSONValue.parse("\"" + s + "\"").string) ?? s
}
/// «3 years ago» ⇒ أسوأ حالة: السنة الأقدم الممكنة («2022» لو الحين 2026). شهور/أسابيع/أيام ⇒ السنة الحالية أو اللي قبلها.
public func relativeToYear(_ s: String, now: Date = Date()) -> String {
    let y = ymd(now).0
    let l = s.lowercased()
    let n = l.split(separator: " ").compactMap { Int($0) }.first ?? 1
    if l.contains("year") { return String(y - n - 1) }
    if l.contains("month") { return String(n >= 12 ? y - 2 : y - 1) }
    if l.contains("week") || l.contains("day") || l.contains("hour") || l.contains("minute") { return String(y - (n > 300 ? 1 : 0)) }
    return ""
}
func clockSeconds(_ s: String) -> Int { s.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) } }

/// مقطع يوتيوب نقبله: عنوانه فيه اسمها كامل (أو اسم آخر لها من كلمتين وأكثر) + كلمة مقابلة/لقاء.
public func youtubeAccept(_ h: YouTubeHit, names: [String]) -> Bool {
    let t = SiteMatchLite.words(h.title)
    let named = names.contains { n in let w = SiteMatchLite.words(n); return w.count >= 2 && w.allSatisfy { t.contains($0) } }
    guard named else { return false }
    let kw = ["interview", "podcast", "talks", "talk", "q&a", "qa", "chat", "behind", "bts", "vlog", "live", "story", "speaks", "conversation", "meets", "asks", "answers"]
    let lt = h.title.lowercased()
    return kw.contains { lt.contains($0) }
}

/// تقسيم بسيط للكلمات (بدون الاعتماد على مطابقة المواقع).
enum SiteMatchLite {
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().folding(options: [.diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.isEmpty })
    }
}

public func youtubeItems(_ hits: [YouTubeHit], names: [String]) -> [MediaItem] {
    hits.filter { youtubeAccept($0, names: names) }.prefix(8).map { h in
        var m = MediaItem(id: "yt:" + h.id, url: "https://www.youtube.com/watch?v=" + h.id, source: "youtube")
        m.kind = .youtube; m.thumb = "https://i.ytimg.com/vi/\(h.id)/hqdefault.jpg"; m.title = h.title; m.date = h.published; m.releaseDate = true
        m.duration = h.seconds; m.origin = h.channel.isEmpty ? "يوتيوب" : "يوتيوب · \(h.channel)"
        return m
    }
}

// MARK: الجمع من المصادر

public enum RatingMediaCollector {
    /// صور مكتبتك (اخترتها بنفسك). الصور اللي جت من سجل فكّيت ربطه («مو لها») ما تدخل.
    public static func library(_ p: Performer) -> [MediaItem] {
        let notHer = Set((p.raw["notHer"]?.array ?? []).compactMap { $0.string })
        let src = p.photoSources
        var seen = Set<String>()
        return (p.photos + (p.thumb.isEmpty ? [] : [p.thumb])).filter { seen.insert($0).inserted }.compactMap { u in
            if let s = src[u], notHer.contains(s) { return nil }
            guard u.hasPrefix("file:") || u.hasPrefix("https://") else { return nil }
            var m = MediaItem(id: "l:" + stableKey(u), url: u, source: "library")
            m.origin = "صورة محفوظة في مكتبتك"
            return m
        }
    }

    /// صور StashDB لسجلاتها (مع تصنيف كل صورة وتاريخها لو المصدر يعطيها).
    public static func stash(_ ids: [String]) async -> MediaFetch {
        var out = MediaFetch()
        for id in ids {
            var got: [JSONObject]?
            for f in ["images{url width height types date}", "images{url width height}"] {
                do { got = (try await StashDB.q("query($id:ID!){findPerformer(id:$id){\(f)}}", ["id": .string(id)])["findPerformer"]?["images"]?.array ?? []).compactMap { $0.object }; break }
                catch let e as SourceError { if e.status != -1 { break } } catch { break }
            }
            guard let imgs = got else { out.failed = true; continue }
            out.done.insert(id)
            for o in imgs where safeHttps(o["url"]) {
                let u = o["url"]!.text
                var m = MediaItem(id: "s:" + stableKey(u), url: u, source: "stash")
                m.width = o["width"]?.int ?? 0; m.height = o["height"]?.int ?? 0
                m.types = (o["types"]?.array ?? []).compactMap { $0.string?.lowercased() }
                m.date = o["date"]?.text ?? ""
                m.rec = id; m.origin = "StashDB · سجلها"
                out.items.append(m)
            }
        }
        return out
    }

    /// صور ThePornDB لسجلاتها (البوسترات).
    public static func tpdb(_ ids: [String]) async -> MediaFetch {
        var out = MediaFetch()
        for id in ids {
            let d: JSONObject?
            do { d = try await TPDB.performer(id) }
            catch let e as SourceError where e.status == 404 { d = nil }   // السجل انحذف: ما فيه نتائج (مو فشل)
            catch { out.failed = true; continue }
            out.done.insert(id)
            for u in TPDB.images(d) {
                var m = MediaItem(id: "t:" + stableKey(u), url: u, source: "tpdb")
                m.rec = id; m.origin = "ThePornDB · سجلها"
                out.items.append(m)
            }
        }
        return out
    }

    /// صور أعمالها اللي هي الوحيدة فيها (StashDB) + معاينات نفس الأعمال — بس لو المستخدم شغّلها من الإعدادات.
    /// العمل اللي فيه غيرها ما ناخذ صورته (ما نعرف مين في الصورة، وعمر المشاركين لازم يكون مؤكد).
    public static func soloWorks(stashId: String, works: [JSONObject], maxPages: Int = 2) async -> MediaFetch {
        guard !stashId.isEmpty else { return MediaFetch() }
        var out = MediaFetch()
        var soloIds = Set<String>()
        for page in 1...maxPages {
            var got: [JSONObject]?
            for f in ["id title release_date production_date images{url width height} performers{performer{id}}", "id title release_date images{url width height} performers{performer{id}}"] {
                do {
                    got = (try await StashDB.q("query($id:ID!,$p:Int!){queryScenes(input:{performers:{value:[$id],modifier:INCLUDES},page:$p,per_page:40,sort:DATE,direction:DESC}){scenes{\(f)}}}",
                                               ["id": .string(stashId), "p": .int(Int64(page))])["queryScenes"]?["scenes"]?.array ?? []).compactMap { $0.object }
                    break
                } catch let e as SourceError { if e.status != -1 { break } } catch { break }
            }
            guard let sc = got else { out.failed = true; break }
            for s in sc {
                let perf = (s["performers"]?.array ?? []).compactMap { $0["performer"]?["id"]?.string }
                guard perf == [stashId], let sid = s["id"]?.string else { continue }
                soloIds.insert(sid)
                let img = bestImage(s["images"], wide: true)
                guard safeHttps(.string(img)) else { continue }
                var m = MediaItem(id: "w:" + stableKey(img), url: img, source: "work")
                m.title = s["title"]?.text ?? ""; m.rec = stashId
                if let pd = s["production_date"]?.text, !pd.isEmpty { m.date = pd } else { m.date = s["release_date"]?.text ?? ""; m.releaseDate = true }
                m.origin = "صورة من عملها «\(m.title)» (هي الوحيدة فيه)"
                out.items.append(m)
            }
            if sc.count < 40 { break }
        }
        for w in works where (w["is"]?.string).map(soloIds.contains) == true {
            guard let tr = w["tr"]?.string, tr.hasPrefix("https://") else { continue }
            var m = MediaItem(id: "v:" + stableKey(tr), url: tr, source: "trailer")
            m.kind = .video; m.title = w["t"]?.text ?? ""; m.date = w["d"]?.text ?? w["y"]?.text ?? ""; m.releaseDate = true; m.rec = stashId
            m.thumb = w["p"]?.text ?? ""; m.duration = (w["du"]?.int ?? 0) * 60
            m.origin = "معاينة عملها «\(m.title)»"
            out.items.append(m)
        }
        return out
    }

    /// بحث يوتيوب بطلبين بس (مقابلات، وكواليس/يوميات) لكل المعايير: بمفتاح Data API لو موجود، وإلا صفحة البحث العامة.
    public static func youtube(names: [String], apiKey: String = "", now: Date = Date()) async -> MediaFetch {
        guard let name = names.first, !name.isEmpty else { return MediaFetch() }
        var out = MediaFetch(), seen = Set<String>(), key = apiKey
        for q in ["\(name) interview", "\(name) behind the scenes vlog"] {
            var hits: [YouTubeHit]?
            if !key.isEmpty {
                hits = await youtubeAPI(q, key: key)
                if hits == nil { key = "" }   // المفتاح غلط أو الحد خلص: ما نحرق طلب ثاني عليه
            }
            if hits == nil { hits = await youtubePage(q, now: now) }
            guard let found = hits else { out.failed = true; continue }
            for var m in youtubeItems(found, names: names) where seen.insert(m.id).inserted { m.rec = name; out.items.append(m) }
        }
        return out
    }

    /// nil = فشل.
    static func youtubeAPI(_ q: String, key: String) async -> [YouTubeHit]? {
        guard var c = URLComponents(string: "https://www.googleapis.com/youtube/v3/search") else { return nil }
        // 50 نتيجة بنفس تكلفة 15
        c.queryItems = [.init(name: "part", value: "snippet"), .init(name: "type", value: "video"), .init(name: "maxResults", value: "50"),
                        .init(name: "q", value: q), .init(name: "key", value: key)]
        guard let u = c.url, let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONValue.parse(String(decoding: d, as: UTF8.self)) else { return nil }
        return (j["items"]?.array ?? []).compactMap { it in
            guard let id = it["id"]?["videoId"]?.string else { return nil }
            let sn = it["snippet"]
            return YouTubeHit(id: id, title: decodeHTML(sn?["title"]?.text ?? ""), published: String((sn?["publishedAt"]?.text ?? "").prefix(10)), seconds: 0, channel: sn?["channelTitle"]?.text ?? "")
        }
    }

    static func youtubePage(_ q: String, now: Date) async -> [YouTubeHit]? {
        guard let u = URL(string: "https://www.youtube.com/results?search_query=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.setValue("en-US,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        // متصفح كمبيوتر: نسخة الجوال من الصفحة شكل بياناتها مختلف وما نقرأها
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let html = String(decoding: d, as: UTF8.self)
        return html.contains("ytInitialData") ? parseYouTubeResults(html, now: now) : nil   // صفحة موافقة/حجب ⇒ فشل
    }

    static func decodeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
    }
}

/// مفتاح ثابت قصير لرابط (FNV-1a 64).
public func stableKey(_ s: String) -> String {
    var h: UInt64 = 1469598103934665603
    for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    return String(h, radix: 36)
}
