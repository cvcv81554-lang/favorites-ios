import Foundation

/// «عمرها وقت العمل»: 18 وفوق فقط، وبتاريخين كاملين (ميلادها وصدور العمل). الناقص ما يدخل في أي مدى.
public enum AgeThen: Int, CaseIterable, Sendable {
    case any = 0, to21 = 1, to25 = 2, to30 = 3, to35 = 4, over35 = 5
    public var range: ClosedRange<Int>? {
        switch self {
        case .any: return nil
        case .to21: return 18...21
        case .to25: return 22...25
        case .to30: return 26...30
        case .to35: return 31...35
        case .over35: return 36...80
        }
    }
    public var title: String {
        switch self {
        case .any: return "أي عمر"
        case .to21: return "18–21"
        case .to25: return "22–25"
        case .to30: return "26–30"
        case .to35: return "31–35"
        case .over35: return "36 وفوق"
        }
    }

    public func fits(birth: String, workDate: String) -> Bool {
        guard let range else { return true }
        guard let a = exactAgeAtWork(birth: birth, workDate: workDate) else { return false }
        return range.contains(a)
    }
    /// وحدة من ممثلات العمل عمرها ضمن المدى ([performerId]: هي بالذات). عمل فيه وحدة عمرها وقته أقل من 18 ما يطلع أبدًا.
    public func fits(_ g: WorkGroup, performerId: String = "") -> Bool {
        guard range != nil else { return true }
        if g.who.contains(where: { underAgeAtWork(birth: $0.birth, workDate: g.d) }) { return false }
        return g.who.contains { (performerId.isEmpty || $0.id == performerId) && fits(birth: $0.birth, workDate: g.d) }
    }
}

private func fullDay(_ s: String) -> Bool {
    guard matches(s, #"^\d{4}-\d{2}-\d{2}$"#), let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.suffix(2)) else { return false }
    return (1...12).contains(m) && d >= 1 && d <= daysIn(year: y, month: m)
}

/// عمرها يوم صدور العمل بتاريخين كاملين فقط (18…80)، وإلا nil.
public func exactAgeAtWork(birth: String, workDate: String) -> Int? {
    fullDay(birth) && fullDay(workDate) ? ageAtWork(birth: birth, workDate: workDate) : nil
}

func underAgeAtWork(birth: String, workDate: String) -> Bool {
    guard fullDay(birth), fullDay(workDate) else { return false }
    func n(_ s: String) -> (Int, Int, Int) { (Int(s.prefix(4)) ?? 0, Int(s.dropFirst(5).prefix(2)) ?? 0, Int(s.suffix(2)) ?? 0) }
    return ageOn(birth: n(birth), today: n(workDate)) < 18
}
