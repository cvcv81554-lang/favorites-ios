import Foundation

// «ابحث في صورك بالوصف»: المنطق بلا نموذج — مجزّئ كلمات CLIP، فهرس المتجهات في ملف واحد مضغوط، والعربي إلى إنجليزي.
// النموذج نفسه (MobileCLIP-S0 من Apple) وتشغيله في App/PhotoSearch.swift.

// MARK: المجزّئ (BPE حق CLIP)

/// نفس ترقيم `CLIPTokenizer`: 256 بايت، 256 بايت بنهاية كلمة، 48894 دمج، ثم البداية والنهاية (49408 رمز).
public struct ClipTokenizer: Sendable {
    public static let context = 77
    public static let start: Int32 = 49406, end: Int32 = 49407
    private let ids: [String: Int32]
    private let ranks: [String: Int]
    private let bytes: [String]

    /// [merges]: ملف merges.txt (أول سطر تعليق). nil إذا الملف مو هو.
    public init?(merges text: String) {
        self.init(text: text)
        guard ids.count == Int(Self.start) else { return nil }
    }
    init(text: String) {
        var printable = Array(33...126) + Array(161...172) + Array(174...255)
        var chars = printable, n = 0
        for b in 0..<256 where !printable.contains(b) { printable.append(b); chars.append(256 + n); n += 1 }
        var table = [String](repeating: "", count: 256)
        var order: [String] = []
        for (b, c) in zip(printable, chars) { let s = String(UnicodeScalar(UInt32(c))!); table[b] = s; order.append(s) }
        var vocab = order + order.map { $0 + "</w>" }
        var r: [String: Int] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#version") {
            let p = line.split(separator: " ").map(String.init)
            guard p.count == 2 else { continue }
            r[p[0] + " " + p[1]] = r.count
            vocab.append(p[0] + p[1])
        }
        ids = Dictionary(vocab.enumerated().map { ($1, Int32($0)) }, uniquingKeysWith: { a, _ in a })
        ranks = r; bytes = table
    }

    private static let words = try! NSRegularExpression(pattern: #"'s|'t|'re|'ve|'m|'ll|'d|\p{L}+|\p{N}|[^\s\p{L}\p{N}]+"#, options: [.caseInsensitive])

    private func bpe(_ word: String) -> [Int32] {
        var parts = word.utf8.map { bytes[Int($0)] }
        guard !parts.isEmpty else { return [] }
        parts[parts.count - 1] += "</w>"
        while parts.count > 1 {
            var best: (rank: Int, pair: (String, String))?
            for i in 0..<(parts.count - 1) { if let k = ranks[parts[i] + " " + parts[i + 1]], k < best?.rank ?? .max { best = (k, (parts[i], parts[i + 1])) } }
            guard let b = best else { break }
            var next: [String] = [], i = 0
            while i < parts.count {
                if i + 1 < parts.count, parts[i] == b.pair.0, parts[i + 1] == b.pair.1 { next.append(parts[i] + parts[i + 1]); i += 2 } else { next.append(parts[i]); i += 1 }
            }
            parts = next
        }
        return parts.compactMap { ids[$0] }
    }

    /// 77 رقم: بداية، الكلمات، نهاية، ثم أصفار.
    public func encode(_ text: String) -> [Int32] {
        let s = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) as NSString
        var out = [Self.start]
        for m in Self.words.matches(in: s as String, range: NSRange(location: 0, length: s.length)) { out += bpe(s.substring(with: m.range)) }
        out = Array(out.prefix(Self.context - 1)) + [Self.end]
        return out + [Int32](repeating: 0, count: Self.context - out.count)
    }
}

// MARK: الفهرس

/// ملف واحد: «CLP1»، البعد، ثم لكل صورة بصمة مرجعها (8 بايت) ومتجهها بدقة بايت (512 بايت). عشرين ألف صورة ≈ 10 م.ب.
public struct PhotoIndex: Sendable, Equatable {
    public let dim: Int
    public private(set) var keys: [UInt64] = []
    private var rows: [Int8] = []
    private var at: [UInt64: Int] = [:]
    public init(dim: Int = 512) { self.dim = dim }
    public var count: Int { keys.count }

    /// بصمة ثابتة لمرجع الصورة (FNV-1a). رابط الصورة نفسه ما ينكتب في الملف.
    public static func key(_ ref: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in ref.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return h
    }
    public func has(_ ref: String) -> Bool { at[Self.key(ref)] != nil }

    /// صورة ما انقرت (ملف ناقص) تنضاف بأصفار فما نعيدها كل مرة، وما تطلع في النتايج.
    public mutating func add(_ ref: String, _ v: [Float]) {
        let k = Self.key(ref)
        guard at[k] == nil, v.isEmpty || v.count == dim else { return }
        let m = v.reduce(Float(0)) { max($0, abs($1)) }
        at[k] = keys.count; keys.append(k)
        rows += v.isEmpty || !(m > 0) || !m.isFinite ? [Int8](repeating: 0, count: dim) : v.map { Int8((($0 / m) * 127).rounded()) }
    }
    /// يشيل الصور اللي ما عادت في المكتبة.
    public mutating func keep(_ live: Set<UInt64>) {
        guard keys.contains(where: { !live.contains($0) }) else { return }
        var k: [UInt64] = [], r: [Int8] = []
        for (i, x) in keys.enumerated() where live.contains(x) { k.append(x); r += rows[(i * dim)..<((i + 1) * dim)] }
        keys = k; rows = r; at = Dictionary(k.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// الأقرب للوصف: تشابه جيب التمام، الأعلى أول.
    public func search(_ q: [Float], limit: Int = 60) -> [(key: UInt64, score: Float)] {
        guard q.count == dim else { return [] }
        let qn = q.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        guard qn > 0 else { return [] }
        var out: [(key: UInt64, score: Float)] = []
        rows.withUnsafeBufferPointer { r in
            q.withUnsafeBufferPointer { v in
                for i in 0..<keys.count {
                    var dot: Float = 0, nn: Float = 0
                    let base = i * dim
                    for j in 0..<dim { let x = Float(r[base + j]); dot += x * v[j]; nn += x * x }
                    if nn > 0 { out.append((keys[i], dot / (nn.squareRoot() * qn))) }
                }
            }
        }
        return Array(out.sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }.prefix(limit))
    }

    public var data: Data {
        var d = Data("CLP1".utf8)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        put(UInt32(dim)); put(UInt32(keys.count))
        for k in keys { put(k) }
        rows.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
    /// nil لملف تالف أو ناقص (ينبنى من جديد).
    public init?(data: Data) {
        let b = [UInt8](data)
        guard b.count >= 12, Array(b[0..<4]) == Array("CLP1".utf8) else { return nil }
        func int(_ i: Int, _ n: Int) -> UInt64 { (0..<n).reduce(0) { $0 | UInt64(b[i + $1]) << UInt64(8 * $1) } }
        let d = Int(int(4, 4)), n = Int(int(8, 4))
        guard d > 0, d <= 4096, n <= 2_000_000, b.count == 12 + n * (8 + d) else { return nil }
        dim = d
        keys = (0..<n).map { int(12 + $0 * 8, 8) }
        rows = b[(12 + n * 8)...].map { Int8(bitPattern: $0) }
        at = Dictionary(keys.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    }
}

// MARK: الوصف بالعربي ⇒ إنجليزي

private enum Word { case noun(String), adj(String) }

/// كلمات الوصف الشائعة في الصور: لبس، ألوان، شعر، مكان، وضعية، إضاءة. بعد التطبيع (arNorm)، والعبارات قبل الكلمات.
private let clipPhrases: [(String, String)] = [
    ("ملابس داخليه", "lingerie"), ("ملابس رياضيه", "sportswear"), ("ملابس السباحه", "swimsuit"), ("مايوه", "swimsuit"), ("كعب عالي", "high heels"), ("تنوره قصيره", "miniskirt"), ("غرفه النوم", "bedroom"), ("غرفه نوم", "bedroom"),
    ("غروب الشمس", "sunset"), ("خلفيه بيضاء", "white background"), ("خلفيه سوداء", "black background"), ("ابيض واسود", "black and white photo"), ("تطالع الكاميرا", "looking at the camera"), ("تنظر للكاميرا", "looking at the camera"),
    ("من ورا", "from behind"), ("من الخلف", "from behind"), ("صوره قريبه", "close-up portrait"), ("وجه قريب", "close-up of the face"), ("شعر طويل", "long hair"), ("شعر قصير", "short hair"), ("شعر مجعد", "curly hair"), ("شعر كيرلي", "curly hair"),
    ("نظاره شمسيه", "sunglasses"), ("نظارات شمسيه", "sunglasses"), ("احمر شفايف", "red lipstick"), ("روج احمر", "red lipstick"), ("السجاده الحمرا", "red carpet"), ("السجاده الحمراء", "red carpet"), ("حوض السباحه", "swimming pool"), ("بدون مكياج", "no makeup"), ("ذيل حصان", "ponytail"),
]
private let clipWords: [(stem: String, word: Word)] = [
    ("شقر", .adj("blonde")), ("اشقر", .adj("blonde")), ("صهباء", .adj("red-haired")), ("سمراء", .adj("dark-skinned")),
    ("احمر", .adj("red")), ("حمرا", .adj("red")), ("ازرق", .adj("blue")), ("زرقا", .adj("blue")), ("اسود", .adj("black")), ("سودا", .adj("black")), ("ابيض", .adj("white")), ("بيضا", .adj("white")), ("اخضر", .adj("green")), ("خضرا", .adj("green")),
    ("اصفر", .adj("yellow")), ("صفرا", .adj("yellow")), ("وردي", .adj("pink")), ("بنفسجي", .adj("purple")), ("برتقالي", .adj("orange")), ("ذهبي", .adj("gold")), ("فضي", .adj("silver")), ("رمادي", .adj("grey")), ("بني", .adj("brown")),
    ("طويل", .adj("long")), ("قصير", .adj("short")), ("شفاف", .adj("sheer")), ("جلد", .adj("leather")), ("دانتيل", .adj("lace")), ("ضيق", .adj("tight")),
    ("فستان", .noun("dress")), ("تنور", .noun("skirt")), ("بنطلون", .noun("trousers")), ("جينز", .noun("jeans")), ("شورت", .noun("shorts")), ("قميص", .noun("shirt")), ("بلوز", .noun("top")), ("جاكيت", .noun("jacket")), ("معطف", .noun("coat")), ("بكيني", .noun("bikini")),
    ("بدله", .noun("suit")), ("جوارب", .noun("stockings")), ("كعب", .noun("high heels")), ("حذاء", .noun("shoes")), ("بوت", .noun("boots")), ("قبعه", .noun("hat")), ("نظار", .noun("glasses")), ("مجوهرات", .noun("jewelry")), ("سلسال", .noun("necklace")), ("حلق", .noun("earrings")),
    ("وشم", .noun("tattoos")), ("وشوم", .noun("tattoos")), ("تاتو", .noun("tattoos")), ("شعر", .noun("hair")), ("عيون", .noun("eyes")), ("وجه", .noun("face")), ("ضفير", .noun("braids")), ("مكياج", .noun("makeup")),
    ("بحر", .noun("sea")), ("شاطي", .noun("beach")), ("شاطئ", .noun("beach")), ("مسبح", .noun("swimming pool")), ("حديقه", .noun("garden")), ("غابه", .noun("forest")), ("صحراء", .noun("desert")), ("ثلج", .noun("snow")), ("جبل", .noun("mountain")), ("شارع", .noun("street")), ("مدينه", .noun("city")),
    ("سياره", .noun("car")), ("دراجه", .noun("motorcycle")), ("مطبخ", .noun("kitchen")), ("حمام", .noun("bathroom")), ("دش", .noun("shower")), ("سرير", .noun("bed")), ("كنب", .noun("sofa")), ("كرسي", .noun("chair")), ("مكتب", .noun("office")), ("درج", .noun("stairs")), ("شباك", .noun("window")), ("نافذه", .noun("window")), ("مرايه", .noun("mirror")), ("مراه", .noun("mirror")), ("نادي", .noun("gym")), ("استوديو", .noun("photo studio")), ("مسرح", .noun("stage")), ("حفل", .noun("event")), ("ورد", .noun("flowers")), ("كلب", .noun("dog")), ("قطه", .noun("cat")), ("كتاب", .noun("book")), ("قهوه", .noun("coffee")), ("جوال", .noun("phone")), ("سيلفي", .noun("selfie")), ("بورتريه", .noun("portrait")),
    ("واقفه", .adj("standing")), ("جالسه", .adj("sitting")), ("منسدحه", .adj("lying down")), ("مستلقيه", .adj("lying down")), ("تمشي", .adj("walking")), ("ترقص", .adj("dancing")), ("تضحك", .adj("laughing")), ("تبتسم", .adj("smiling")), ("مبتسمه", .adj("smiling")), ("جديه", .adj("serious")),
    ("ليل", .noun("night")), ("نهار", .noun("daylight")), ("غروب", .noun("sunset")), ("شمس", .noun("sunlight")), ("مطر", .noun("rain")), ("نيون", .noun("neon lights")), ("اضاءه", .noun("lighting")),
    ("ثنتين", .noun("two women")), ("بنتين", .noun("two women")), ("رجال", .noun("a man")), ("رجل", .noun("a man")),
]
/// صفات توصفها هي، مو الشي اللي قبلها («فستان واقفة»).
private let ofPerson: Set<String> = ["standing", "sitting", "lying down", "walking", "dancing", "laughing", "smiling", "serious", "blonde", "red-haired", "dark-skinned"]

/// وصف عربي أو مخلوط ⇒ جملة لـCLIP. الإنجليزي يبقى مثل ما هو، والكلمة اللي ما نعرفها ترجع في [unknown]. nil إذا ما فهمنا ولا كلمة.
public func clipPrompt(_ text: String) -> (prompt: String, unknown: [String])? {
    var s = " " + arNorm(text).replacingOccurrences(of: #"[،,.؛;:!؟?()«»"]"#, with: " ", options: .regularExpression) + " "
    var things: [String] = [], unknown: [String] = [], about: [String] = []
    for (ar, en) in clipPhrases where s.contains(" " + ar + " ") || s.contains(" ال" + ar + " ") {
        s = s.replacingOccurrences(of: " ال" + ar + " ", with: "  ").replacingOccurrences(of: " " + ar + " ", with: "  ")
        things.append(en)
    }
    let fillers: Set<String> = ["في", "علي", "على", "مع", "و", "من", "عند", "عندها", "لابسه", "تلبس", "بنت", "وحده", "امراه", "ممثله", "صوره", "صور", "فيها", "هي", "داخل", "برا", "جنب", "قدام", "فوق", "تحت", "لها", "اللي", "وهي", "ابغى", "ابي", "a", "the", "of", "in", "on", "with", "photo", "woman"]
    var last: Int?, negated = false
    for raw in s.split(separator: " ").map(String.init) {
        if ["بدون", "بلا", "without", "no"].contains(raw) { negated = true; continue }   // CLIP ما يفهم النفي: نترك الكلمة بدل ما يجيبها
        if negated { negated = false; last = nil; continue }
        if fillers.contains(raw) { continue }
        if raw.allSatisfy(\.isASCII) { things.append(raw); last = nil; continue }
        var word: Word?
        for cut in ["", "وال", "بال", "لل", "ال", "و", "ب"] where word == nil && raw.hasPrefix(cut) {
            let w = String(raw.dropFirst(cut.count))
            word = w.count < 2 ? nil : clipWords.first { w == $0.stem || (w.hasPrefix($0.stem) && w.count - $0.stem.count <= 2) }?.word
        }
        switch word {
        case .noun(let n)?: things.append(n); last = things.count - 1
        case .adj(let a)? where ofPerson.contains(a) && !(a == "blonde" && last.map { things[$0].hasSuffix("hair") } == true): about.append(a)
        case .adj(let a)?: if let i = last { things[i] = a + " " + things[i] } else { things.append(a) }   // «فستان أحمر» ⇒ red dress
        case nil: unknown.append(raw); last = nil
        }
    }
    guard !things.isEmpty || !about.isEmpty else { return nil }
    var seen = Set<String>()
    let tail = things.filter { seen.insert($0).inserted }
    return ("a photo of a " + (about + ["woman"]).joined(separator: " ") + (tail.isEmpty ? "" : ", " + tail.joined(separator: ", ")), unknown)
}

/// لنموذج Apple على الجهاز (إن توفر): ترجمة الوصف لجملة وحدة.
public let clipTranslateInstructions = "Translate the user's description of a photo (Arabic, possibly dialect) into one short English image caption starting with 'a photo of'. Output only the caption. Do not add details that are not in the text."
