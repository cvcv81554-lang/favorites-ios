import Foundation

// «أفضل غلاف»: مقارنة تقنية بين صور ممثلة وحدة (وضوح، وجه ظاهر، حجم، ودرجة الصورة من Apple على iOS 18). ما تحكم على شكلها، وما تقارنها بغيرها.

public struct CoverFacts: Codable, Equatable, Sendable {
    public static let version = 1
    public var v = CoverFacts.version
    /// درجة الصورة ‎-1…1‎ (iOS 18+)، nil = الجهاز ما يعطيها.
    public var look: Double?
    /// لقطة شاشة أو صورة ورقة: مو صورة تصلح غلاف.
    public var utility = false
    public var faces = 0, people = 0
    public var faceQ = 0.0, faceSize = 0.0
    public var sharp = 0.0
    public var badLight = false
    public var w = 0, h = 0
    public var dh = "", dhm = ""
    public init() {}
    public init(_ a: MediaAnalysis, look: Double?, utility: Bool) {
        self.look = look; self.utility = utility; faces = a.faces; people = a.people; faceQ = a.faceQ; faceSize = a.faceSize
        sharp = a.sharp; badLight = a.dark || a.blownOut; w = a.w; h = a.h; dh = a.dh; dhm = a.dhm
    }

    /// 0…1.
    public var score: Double {
        if utility || w == 0 { return 0 }
        let clear = min(1, sharp / 500), size = min(1, Double(min(w, h)) / 700)
        let face = faces == 1 ? (faceSize < 0.06 ? 0.45 : 0.55 + 0.45 * faceQ) : faces == 0 ? 0.15 : 0.25
        var s: Double
        if let look { s = (max(-1, min(1, look)) + 1) / 2 * 0.4 + face * 0.3 + clear * 0.15 + size * 0.15 }
        else { s = face * 0.45 + clear * 0.3 + size * 0.25 }
        if people > 1 || faces > 1 { s *= 0.6 }     // الغلاف لها وحدها
        if Double(w) > Double(h) * 1.15 { s *= 0.85 }   // البطاقة طولية: العريضة تنقص
        if badLight { s *= 0.8 }
        return s
    }
    public var blurry: Bool { sharp > 0 && sharp < 60 }
    /// أطول ضلع أقل من 500: تتشوش في البطاقة.
    public var tiny: Bool { w > 0 && max(w, h) < 500 }
    /// تصلح نقترحها: وجه واحد واضح وحجم كافي.
    public var fits: Bool { !utility && faces == 1 && people <= 1 && !blurry && !tiny && !badLight && faceSize >= 0.06 && min(w, h) >= 400 }

    func same(_ o: CoverFacts) -> Bool {
        guard let a = UInt64(dh, radix: 16), let b = UInt64(o.dh, radix: 16), a.nonzeroBitCount > 4, b.nonzeroBitCount > 4 else { return false }   // صورة لون واحد بصمتها أصفار
        return hamming(a, b) <= 4 || UInt64(o.dhm, radix: 16).map { hamming(a, $0) <= 4 } ?? false
    }
}

public enum CoverPick {
    /// الفرق اللي يستاهل نسأل عنه، والفرق اللي نغيّر معه لحالنا.
    public static let ask = 0.12, sure = 0.2

    public struct Pick: Equatable, Sendable { public let ref: String; public let gain: Double }
    /// أحسن من غلافها الحالي بفرق واضح، وإلا nil. [current] ما انفحصت (ما تحمّلت) = ما نحكم.
    public static func better(current: String, _ facts: [String: CoverFacts], candidates: [String], min gain: Double = CoverPick.ask) -> Pick? {
        guard let now = facts[current] else { return nil }
        var best: (ref: String, s: Double)?
        for r in candidates where r != current {
            guard let f = facts[r], f.fits, !f.same(now) else { continue }
            let s = f.score
            if best.map({ s != $0.s ? s > $0.s : r < $0.ref }) ?? true { best = (r, s) }
        }
        guard let best, best.s - now.score >= gain else { return nil }
        return Pick(ref: best.ref, gain: best.s - now.score)
    }

    public enum Weak: String, Sendable, CaseIterable {
        case blurry, tiny, double
        public var title: String {
            switch self { case .blurry: "مغبّشة"; case .tiny: "صغيرة"; case .double: "مكررة" }
        }
    }
    /// صورها الضعيفة. غلافها ما يدخل (يتغيّر من الاقتراح)، ومن كل مكررتين تبقى الأوضح.
    public static func weak(_ photos: [String], cover: String, _ facts: [String: CoverFacts]) -> [(ref: String, why: Weak)] {
        var kept: [String] = facts[cover] == nil ? [] : [cover], out: [(ref: String, why: Weak)] = []
        let order = photos.filter { $0 != cover && facts[$0] != nil }.sorted { let a = facts[$0]!.score, b = facts[$1]!.score; return a != b ? a > b : $0 < $1 }
        for r in order {
            let f = facts[r]!
            if kept.contains(where: { facts[$0]!.same(f) }) { out.append((r, .double)) }
            else if f.tiny { out.append((r, .tiny)) }
            else if f.blurry { out.append((r, .blurry)) }
            else { kept.append(r) }
        }
        return out
    }

    /// غيّرت غلافها بنفسك؟ علامة صريحة، أو سجل التغييرات فيه إنك رتّبت صورها، أو صورة أضفتها من جوالك.
    public static func chosen(_ p: Performer, history: Set<String> = []) -> Bool {
        switch p.raw["coverBy"]?.string {
        case "me": return true
        case "auto": return false
        default: return history.contains(p.id) || !p.cover.hasPrefix("https://")
        }
    }
    /// [ref] أول صورها. [by]: `me` أو `auto` (ومعها الغلاف السابق للتراجع).
    public static func set(_ p: Performer, _ ref: String, by: String) -> Performer {
        var l = p.photos.filter { $0 != ref }
        let was = p.cover
        l.insert(ref, at: 0)
        let cap = Swift.max(30, p.photos.count)   // ترتيب بس ما يحذف شي من صوره
        if l.count > cap { l = Array(l.prefix(cap)) }
        return p.with(["photos": .array(l.map { .string($0) }), "thumb": .string(ref), "coverBy": .string(by), "coverWas": by == "auto" ? .string(was) : .null])
    }
    /// يرجّع اللي قبل، وما نغيّره لحالنا بعدها.
    public static func undo(_ p: Performer) -> Performer? {
        guard p.raw["coverBy"]?.string == "auto", let was = p.raw["coverWas"]?.string, !was.isEmpty else { return nil }
        return set(p, was, by: "me")
    }
}

public extension Store {
    /// اللي عدّلت صورهن بنفسك (سجل التغييرات).
    func photosEditedByMe() -> Set<String> {
        Set(histRead("ORDER BY at DESC, id DESC LIMIT \(History.maxRows)", []).filter { $0.field == "photos" && $0.source == .me }.map(\.pid))
    }
}
