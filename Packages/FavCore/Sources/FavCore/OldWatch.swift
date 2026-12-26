import Foundation

// «شفته من زمان»: شافه وما نحسبه مشاهدة جديدة (docs/RATING-WORKS.md). نفس القواعد في التلفزيون data/OldWatch.kt ونفس الاختبارات: غيّر الاثنين.
// في سجل العمل: `w` = 1 بدون `wd`، و`wo` = "old" أو السنة. لو فيه يوم (`wd`) فهو اللي يحكم، و`wo` تبقى معلومة إنه شافه قبل.

/// متى شافه، لمن يعلّمه أو يقيّمه.
public enum SeenWhen: Hashable, Sendable {
    case today, old, year(Int)

    /// قيمة `wo`: فاضية = اليوم.
    public var wo: String {
        switch self {
        case .today: return ""
        case .old: return OldWatch.long
        case .year(let y): return String(y)
        }
    }
    public init?(wo: String) {
        let c = OldWatch.clean(wo)
        guard !c.isEmpty else { return nil }
        if let y = Int(c) { self = .year(y) } else { self = .old }
    }
    public var title: String {
        switch self {
        case .today: return "اليوم"
        case .old: return "من زمان"
        case .year(let y): return String(y)
        }
    }
}

public enum OldWatch {
    public static let long = "old"
    static let years = 1950...2200

    /// "old" أو سنة بأربع أرقام، وغيرها فاضي.
    public static func clean(_ s: String) -> String {
        if s == long { return s }
        guard s.count == 4, let y = Int(s), years.contains(y), String(y) == s else { return "" }
        return s
    }
    /// نسختين من نفس العمل: السنة أوضح من «من زمان»، والأقدم أول مرة.
    public static func better(_ a: String, _ b: String) -> String {
        let x = clean(a), y = clean(b)
        if x.isEmpty || y.isEmpty { return x.isEmpty ? y : x }
        if x == long || y == long { return x == long ? y : x }
        return min(x, y)
    }
    /// أحدث السنوات أول، لقائمة «سنة…».
    public static func choices(now: Date = Date(), count: Int = 25) -> [Int] { let y = ymd(now).0; return (0..<count).map { y - $0 } }

    /// يعلّمه «شفته».
    public static func write(_ w: inout JSONObject, _ when: SeenWhen, today: String) {
        w["w"] = 1; w["q"] = nil
        if when == .today { w["wd"] = .string(today); w["wo"] = nil } else { w["wd"] = nil; w["wo"] = .string(when.wo) }
    }
    /// انشغل قدامه لين خلص: اليوم، إلا لو له يوم من قبل. «من زمان» تبقى معه.
    public static func played(_ w: inout JSONObject, today: String) {
        w["w"] = 1; w["q"] = nil
        if (w["wd"]?.text ?? "").isEmpty { w["wd"] = .string(today) }
    }
    /// سطر في سجل المشاهدة لعمل قال عنه «من زمان»: ينشال؟ وقف في نصه، أو خلص بعلامة بيده. اللي خلص في المشغّل (له طول) مشاهدة صدق بيومها: يبقى.
    public static func closes(pos: Double, len: Double, done: Bool) -> Bool { done ? len <= 0 : pos > 0 }
    public static func clear(_ w: inout JSONObject) { w["w"] = nil; w["wd"] = nil; w["wo"] = nil }

    /// «شفته من زمان» / «شفته 2019» / "".
    public static func label(_ wo: String) -> String {
        switch SeenWhen(wo: wo) {
        case .old: return "شفته من زمان"
        case .year(let y): return "شفته \(y)"
        default: return ""
        }
    }
    /// شافه قبل هالسنة أكيد؟ «من زمان» = نعم.
    static func before(_ wo: String, year: Int) -> Bool {
        switch SeenWhen(wo: wo) {
        case .old: return true
        case .year(let y): return y < year
        default: return false
        }
    }
}

extension WorkGroup {
    /// شافه من زمان وما له يوم.
    public var isOldWatch: Bool { seen && wd.isEmpty && !wo.isEmpty }
    /// متى شافه، للعرض. فاضي = ما شافه.
    public var seenLabel: String {
        guard seen else { return "" }
        if !wd.isEmpty { let d = workDateLabel(wd); return "شفته " + (d.isEmpty ? wd : d) }
        return isOldWatch ? OldWatch.label(wo) : "شفته"
    }
    /// للترتيب بآخر مشاهدة: اللي له يوم أول، ثم السنوات، ثم «من زمان».
    var seenOrder: String { !wd.isEmpty ? wd : isOldWatch && wo != OldWatch.long ? wo : "" }
}
