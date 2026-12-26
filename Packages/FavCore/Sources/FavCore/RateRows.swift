import Foundation

// سطور تقييم العمل: وحدة للتطبيقين (التلفزيون ui/menus/RateRows.kt، نفس الاختبارات). سطر جديد ينضاف هنا أول.

public enum RateRow: String, CaseIterable, Sendable, Identifiable {
    case stars, when, fx, note
    public var id: String { rawValue }

    /// [seen]: شافه. [rated]: له نجوم. [hasWork]: له سجل (الملاحظة تنكتب عليه).
    public static func shown(_ p: RatePlace, seen: Bool, rated: Bool, hasWork: Bool) -> [RateRow] {
        allCases.filter {
            switch $0 {
            case .stars, .fx: return true
            case .when: return p == .sheet || (p == .page && !seen && rated)   // المشغّل علّمه اليوم؛ وفي صفحته زر «شفته» فوق، فما نسأل إلا لو قيّمه
            case .note: return p == .sheet && hasWork
            }
        }
    }
}

public enum RatePlace: Sendable { case sheet, page, player }
