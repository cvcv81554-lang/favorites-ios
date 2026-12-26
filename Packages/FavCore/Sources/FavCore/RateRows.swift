import Foundation

// سطور تقييم العمل: وحدة للتطبيقين (التلفزيون ui/menus/RateRows.kt، نفس الاختبارات). سطر جديد ينضاف هنا أول.

public enum RateRow: String, CaseIterable, Sendable, Identifiable {
    case stars, when, fx, redo
    /// ورا «أكثر».
    case heat, like, her, note
    public var id: String { rawValue }

    /// [seen]: شافه. [rated]: له نجوم. [hasWork]: له سجل. [cast]: كم ممثلة فيه. [more]: فتح «أكثر».
    public static func shown(_ p: RatePlace, seen: Bool, rated: Bool, hasWork: Bool, cast: Int = 1, more: Bool = false) -> [RateRow] {
        allCases.filter {
            switch $0 {
            case .stars, .fx, .redo: return true
            // المشغّل علّمه اليوم؛ وفي صفحته زر «شفته» فوق، فما نسأل إلا لو قيّمه. ولو شافه: تغيير اليوم داخل «أكثر»
            case .when: return (p == .sheet && (!seen || more)) || (p == .page && !seen && rated)
            case .heat, .like: return more
            case .her: return more && cast > 1
            case .note: return more && p == .sheet && hasWork
            }
        }
    }
}

public enum RatePlace: Sendable { case sheet, page, player, session }

/// «وش عجبك؟»: ثابتة، وبعدها لين ثلاثة من وسوم العمل.
public enum LikeChoice {
    public static let fixed: [(id: String, title: String)] = [("her", "هي"), ("perf", "الأداء"), ("story", "القصة"), ("photo", "التصوير")]
    /// [had]: اللي اختاره قبل يبقى ظاهر.
    public static func all(tags: [String], had: [String] = []) -> [(id: String, title: String)] {
        var t = Array(tags.filter { !$0.isEmpty }.prefix(3))
        for x in had where x.hasPrefix("#") { let n = String(x.dropFirst()); if !t.contains(n) { t.append(n) } }
        return fixed + t.map { (id: "#" + $0, title: $0) }
    }
}
