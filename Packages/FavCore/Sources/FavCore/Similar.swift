import Foundation

/// تشابه ممثلتين من خصائصهما الموثّقة فقط (لا شيء يُستنتج من الصور).
public struct PairSimilarity: Sendable {
    /// 0..1 بعد السحب نحو 50٪ حين تكون الخصائص المشتركة قليلة.
    public let match: Double
    public let same: [String]
    public let different: [String]
    public let evidence: Double
}

/// أوزان الخصائص في المقارنة الثنائية.
let pairCatWeights: [String: Double] = ["ethnicity": 1.2, "hair_color": 1.0, "eye_color": 0.6, "breast_type": 0.8, "country": 0.5, "tattoos": 0.5, "piercings": 0.3]
let pairNumWeights: [String: (Double, Double)] = ["height": (0.9, 5), "age": (0.7, 4), "cup": (0.7, 1), "waist_size": (0.3, 3), "hip_size": (0.3, 3), "career_start_year": (0.3, 3)]

public func pairSimilarity(_ a: Features, _ b: Features, fullEvidence: Double = 3.0) -> PairSimilarity {
    var got = 0.0, total = 0.0
    var same: [String] = [], diff: [String] = []
    for (k, w) in pairCatWeights {
        guard let x = a[k]?.str, let y = b[k]?.str else { continue }
        total += w
        if x == y { got += w; same.append("\(fieldNames[k] ?? k): \(attrLabel(k, x))") }
        else { diff.append("\(fieldNames[k] ?? k): \(attrLabel(k, x)) ↔ \(attrLabel(k, y))") }
    }
    for (k, v) in pairNumWeights {
        let w = v.0, sd = v.1
        guard let x = a[k]?.num, let y = b[k]?.num else { continue }
        total += w
        let z = abs(x - y) / sd, m = exp(-z * z / 2)
        got += w * m
        if m > 0.75 { if k == "height" { same.append("طول متقارب (\(Int(x)) و\(Int(y)) سم)") } else if k == "age" { same.append("عمر متقارب") } }
        else if m < 0.3 && k == "height" { diff.append("فرق طول \(Int(abs(x - y))) سم") }
    }
    let raw = total == 0 ? 0 : got / total
    let k = min(1, total / fullEvidence)
    return PairSimilarity(match: min(1, max(0, 0.5 + (raw - 0.5) * k)), same: same, different: diff, evidence: total)
}

/// الأشبه بممثلة معيّنة من قائمة (مع خصائصها) — حد أدنى [min]، الأعلى أولًا.
public func mostSimilar<T>(to f: Features, among items: [(T, Features)], min: Double = 0.7, limit: Int = 30) -> [(T, PairSimilarity)] {
    items.map { ($0.0, pairSimilarity(f, $0.1)) }.filter { $0.1.match >= min }.sorted { $0.1.match > $1.1.match }.prefix(limit).map { $0 }
}

/// حركة الترتيب منذ لقطة سابقة: موجب = صعدت، سالب = نزلت. من ليست في الناتج = جديدة في الترتيب.
public func rankMovement(current: [String], before: [String]) -> [String: Int] {
    let old = Dictionary(before.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    var out: [String: Int] = [:]
    for (i, id) in current.enumerated() { if let o = old[id] { out[id] = o - i } }
    return out
}
