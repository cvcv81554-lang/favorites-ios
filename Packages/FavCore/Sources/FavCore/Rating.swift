import Foundation

// نظام التقييم 2.0 — الأساس: طريقة وحدة يمشي عليها كل مكان يغيّر التقييم، وسجل للتغييرات مع التراجع والاستعادة.
//
// القواعد (من طلب المالك، لا تتغير):
// - خمس نجوم بأنصاف، بدون أوزان، والمعيار اللي ما انقيّم ما ينحسب.
// - الجسم التفصيلي ⇒ criteria.body = متوسطه (مقرّب لنص نجمة)، والتقييم العام = متوسط الأساسية المقيّمة (مقرّب لنص نجمة).
// - ما يتغيّر أي تقييم تلقائيًا، وما ينعاد حساب التقييمات القديمة.
//
// الحقول الجديدة (اختيارية، داخل سجل الممثلة فتنحفظ في النسخ الاحتياطي تلقائيًا):
//   ratingUpdated  وقت آخر تغيير للتقييم (ms) — يحسم تعارض المزامنة مع التلفزيون.
//   rhist          سجل التغييرات [{t, s, r, c?, b?, n?}] (الأحدث آخر، لين 60).
//   cnotes         ملاحظة لكل معيار {key: text}.
//   rmanual        true لما التقييم العام انحط يدويًا وعندها معايير متوسطها مختلف.

public enum RatingSource: String, Sendable, CaseIterable {
    case base, quick, detail, session, batch, tv, restore, undo, compare
    public var label: String {
        switch self {
        case .base: return "قبل السجل"
        case .quick: return "تقييم سريع"
        case .detail: return "تقييم تفصيلي"
        case .session: return "جلسة تقييم"
        case .batch: return "تقييم جماعي"
        case .tv: return "من التلفزيون"
        case .restore: return "استعادة"
        case .undo: return "تراجع"
        case .compare: return "بعد المقارنة"
        }
    }
}

/// لقطة من حالة التقييم.
public struct RatingEntry: Equatable, Sendable {
    public var t: Int64
    public var source: RatingSource
    public var rating: Double
    public var criteria: [String: Double]
    public var body: [String: Double]
    public var notes: [String: String]

    public init(t: Int64, source: RatingSource, rating: Double, criteria: [String: Double] = [:], body: [String: Double] = [:], notes: [String: String] = [:]) {
        self.t = t; self.source = source; self.rating = rating; self.criteria = criteria; self.body = body; self.notes = notes
    }

    /// نفس القيم (بدون الوقت والمصدر).
    public func sameValues(_ o: RatingEntry) -> Bool { rating == o.rating && criteria == o.criteria && body == o.body && notes == o.notes }
    public var isEmpty: Bool { rating == 0 && criteria.isEmpty && body.isEmpty && notes.isEmpty }

    var json: JSONValue {
        var o: JSONObject = ["t": .int(t), "s": .string(source.rawValue), "r": .double(rating)]
        if !criteria.isEmpty { o["c"] = .object(criteria.mapValues { .double($0) }) }
        if !body.isEmpty { o["b"] = .object(body.mapValues { .double($0) }) }
        if !notes.isEmpty { o["n"] = .object(notes.mapValues { .string($0) }) }
        return .object(o)
    }
    init?(json: JSONValue) {
        guard let o = json.object, let t = o["t"]?.number else { return nil }
        self.t = Int64(t)
        source = RatingSource(rawValue: o["s"]?.string ?? "") ?? .detail
        rating = o["r"]?.number ?? 0
        criteria = (o["c"]?.object ?? [:]).compactMapValues { $0.number }
        body = (o["b"]?.object ?? [:]).compactMapValues { $0.number }
        notes = (o["n"]?.object ?? [:]).compactMapValues { $0.string }
    }
}

public func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

/// تقريب لنص نجمة داخل 0…5.
public func halfStar(_ v: Double) -> Double { v.isFinite ? max(0, min(5, (v * 2).rounded() / 2)) : 0 }

public extension Performer {
    var ratingUpdated: Int64 { Int64(raw["ratingUpdated"]?.number ?? 0) }
    var ratingHistory: [RatingEntry] { (raw["rhist"]?.array ?? []).compactMap(RatingEntry.init(json:)) }
    var criterionNotes: [String: String] { (raw["cnotes"]?.object ?? [:]).compactMapValues { $0.string }.filter { !$0.value.isEmpty } }
    /// التقييم العام انحط يدويًا ويختلف عن متوسط المعايير.
    var ratingIsManual: Bool { raw["rmanual"]?.isOn == true }
    /// متوسط المعايير المحفوظة (بنفس طريقة الحساب)، أو nil لو ما فيه معايير.
    var criteriaMean: Double? {
        let r = applyRatings(criteria: criteriaValues, body: bodyValues)
        return r.criteria.isEmpty ? nil : r.rating
    }
    /// الحالة الحالية كلقطة.
    func ratingSnapshot(source: RatingSource = .base, t: Int64? = nil) -> RatingEntry {
        RatingEntry(t: t ?? (ratingUpdated > 0 ? ratingUpdated : updated), source: source, rating: rating, criteria: criteriaValues, body: bodyValues, notes: criterionNotes)
    }
    /// عدد المعايير المقيّمة من الـ16 (الثمانية الأساسية + تفاصيل الجسم الثمانية). «الجسم» ينحسب مقيّم لو له تفاصيل (هو متوسطها).
    var ratedCriteriaCount: Int {
        let c = criteriaValues.filter { $0.value > 0 }, b = bodyValues.filter { $0.value > 0 }
        var keys = Set(c.keys); if !b.isEmpty { keys.insert("body") }
        return keys.count + b.count
    }
}

/// تغيير على التقييم.
public struct RatingChange: Sendable {
    /// تقييم عام بالنجوم (التقييم السريع). nil = يُحسب من المعايير لو انعطت.
    public var rating: Double?
    /// المعايير الأساسية. nil = بدون تغيير، [:] = مسحها.
    public var criteria: [String: Double]?
    /// تفاصيل الجسم. nil = بدون تغيير، [:] = مسحها.
    public var body: [String: Double]?
    /// ملاحظات المعايير. nil = بدون تغيير.
    public var notes: [String: String]?
    public init(rating: Double? = nil, criteria: [String: Double]? = nil, body: [String: Double]? = nil, notes: [String: String]? = nil) {
        self.rating = rating; self.criteria = criteria; self.body = body; self.notes = notes
    }
}

/// مدة دمج التعديلات المتتالية من نفس النوع في سطر سجل واحد.
public let ratingCoalesceMs: Int64 = 15 * 60 * 1000
public let ratingHistoryCap = 60

/// الطريقة الوحيدة لتغيير تقييم ممثلة. ترجع نفس السجل لو ما تغيّر شي.
/// - التقييم السريع (rating بدون معايير): يغيّر النجوم بس، والمعايير تبقى. لو اختلف عن متوسطها ينعلّم «يدوي».
/// - التفصيلي (criteria/body): التقييم العام = الحساب المعتاد، ويرجع غير يدوي.
public func rate(_ p: Performer, _ ch: RatingChange, source: RatingSource, now: Int64 = nowMs()) -> Performer {
    let before = p.ratingSnapshot()
    var crit = p.criteriaValues.filter { $0.value > 0 }
    var body = p.bodyValues.filter { $0.value > 0 }
    var notes = p.criterionNotes
    var rating = p.rating
    var manual = p.ratingIsManual
    if let c = ch.criteria { crit = c.mapValues(halfStar).filter { $0.value > 0 } }
    if let b = ch.body { body = b.mapValues(halfStar).filter { $0.value > 0 } }
    if let n = ch.notes { notes = n.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.value.isEmpty } }
    if ch.criteria != nil || ch.body != nil {
        let r = applyRatings(criteria: crit, body: body)
        crit = r.criteria
        if crit.isEmpty {
            // مسحت كل المعايير: يرجع آخر تقييم سريع كان قبلها (بدل ما تصير «بدون تقييم»)، وإلا يبقى الحالي
            if let r = ch.rating { rating = halfStar(r) }
            else if let q = p.ratingHistory.last(where: { $0.criteria.isEmpty && $0.body.isEmpty && $0.rating > 0 }) { rating = q.rating }
            else if before.criteria.isEmpty && before.body.isEmpty { rating = p.rating }
            manual = false
        }
        else { rating = r.rating; manual = false }
    } else if let r = ch.rating {
        rating = halfStar(r)
        let m = applyRatings(criteria: crit, body: body)
        manual = !m.criteria.isEmpty && rating > 0 && rating != m.rating
    }
    let after = RatingEntry(t: now, source: source, rating: rating, criteria: crit, body: body, notes: notes)
    if after.sameValues(before) { return p }   // نفس القيم ⇒ ولا شي (حتى علامة «يدوي» ما تتغير)

    var hist = p.ratingHistory
    if hist.isEmpty && !before.isEmpty { hist.append(before) }   // الحالة قبل السجل، عشان يقدر يرجع لها
    // بس التقييم التفصيلي والجلسات تنجمع (معيار ورا معيار)؛ السريع والتلفزيون والجماعي كل وحدة سطر (عشان «تراجع» يرجع خطوة وحدة)
    if let last = hist.last, last.source == source, source == .detail || source == .session,
       now >= last.t, now - last.t < ratingCoalesceMs {
        hist[hist.count - 1] = after
    } else {
        hist.append(after)
    }
    if hist.count > ratingHistoryCap { hist.removeFirst(hist.count - ratingHistoryCap) }

    var c: JSONObject = [
        "rating": rating > 0 ? .double(rating) : .null,
        "criteria": crit.isEmpty ? .null : .object(crit.mapValues { .double($0) }),
        "bodyD": body.isEmpty ? .null : .object(body.mapValues { .double($0) }),
        "cnotes": notes.isEmpty ? .null : .object(notes.mapValues { .string($0) }),
        "rmanual": manual ? .bool(true) : .null,
        "ratingUpdated": .int(now),
        "rhist": .array(hist.map(\.json)),
    ]
    if p.tier.isEmpty, rating > 0 { c["tier"] = .string(tierFromRating(rating)) }
    return p.with(c)
}

/// التراجع عن آخر تعديل: يرجع للحالة اللي قبله (آخر سطر ينشال من السجل). nil لو ما فيه شي يتراجع عنه.
public func undoRating(_ p: Performer, now: Int64 = nowMs()) -> Performer? {
    var hist = p.ratingHistory
    guard hist.count >= 2 else {
        // سطر وحيد بدون حالة قبله: التراجع = بدون تقييم
        guard hist.count == 1, hist[0].source != .base else { return nil }
        return applyEntry(p, RatingEntry(t: now, source: .undo, rating: 0), hist: [], now: now)
    }
    hist.removeLast()
    return applyEntry(p, hist.last!, hist: hist, now: now)
}

/// استعادة لقطة سابقة من السجل كتعديل جديد (يبقى السجل كامل، والقيم ترجع زي ما كانت بالضبط).
public func restoreRating(_ p: Performer, _ e: RatingEntry, now: Int64 = nowMs()) -> Performer {
    var hist = p.ratingHistory
    let cur = p.ratingSnapshot()
    if hist.isEmpty && !cur.isEmpty { hist.append(cur) }
    var x = e; x.t = now; x.source = .restore
    hist.append(x)
    if hist.count > ratingHistoryCap { hist.removeFirst(hist.count - ratingHistoryCap) }
    return applyEntry(p, x, hist: hist, now: now)
}

private func applyEntry(_ p: Performer, _ e: RatingEntry, hist: [RatingEntry], now: Int64) -> Performer {
    let mean = applyRatings(criteria: e.criteria, body: e.body)
    let manual = !mean.criteria.isEmpty && e.rating > 0 && e.rating != mean.rating
    return p.with([
        "rating": e.rating > 0 ? .double(e.rating) : .null,
        "criteria": e.criteria.isEmpty ? .null : .object(e.criteria.mapValues { .double($0) }),
        "bodyD": e.body.isEmpty ? .null : .object(e.body.mapValues { .double($0) }),
        "cnotes": e.notes.isEmpty ? .null : .object(e.notes.mapValues { .string($0) }),
        "rmanual": manual ? .bool(true) : .null,
        "ratingUpdated": .int(now),
        "rhist": hist.isEmpty ? .null : .array(hist.map(\.json)),
    ])
}

/// تعديل التقييم العام من التلفزيون: ما يغطي على تعديل أحدث من الجوال (ts بتوقيت التلفزيون، ms).
/// يرجع nil لو التعديل أقدم من آخر تغيير هنا (يُقرّ به ويُتجاهل).
public func rateFromTV(_ p: Performer, rating: Double, ts: Int64, now: Int64 = nowMs()) -> Performer? {
    if ts > 0, p.ratingUpdated > 0, ts <= p.ratingUpdated { return nil }
    return rate(p, RatingChange(rating: rating), source: .tv, now: max(now, ts))
}

/// أكثر المعايير تغيّرًا في السجل (عدد المرات اللي تغيّرت فيها قيمته).
public func mostChangedCriteria(_ hist: [RatingEntry]) -> [(key: String, changes: Int)] {
    var n: [String: Int] = [:]
    for (a, b) in zip(hist, hist.dropFirst()) {
        for k in Set(a.criteria.keys).union(b.criteria.keys) where a.criteria[k] != b.criteria[k] { n[k, default: 0] += 1 }
        for k in Set(a.body.keys).union(b.body.keys) where a.body[k] != b.body[k] { n[k, default: 0] += 1 }
    }
    var l: [(key: String, changes: Int)] = n.map { x in (key: x.key, changes: x.value) }
    l.sort { x, y in x.changes != y.changes ? x.changes > y.changes : x.key < y.key }
    return l
}

/// اسم المعيار بالعربي لأي مفتاح من الـ16.
public func criterionLabel(_ key: String) -> String {
    (Performer.criteria + Performer.bodyDetails).first { $0.0 == key }?.1 ?? key
}

// MARK: تقييم الأعمال بأنصاف النجوم

/// تقييم العمل كما انحفظ (3.5 تبقى 3.5). القديم أرقام صحيحة.
public func workRating(_ w: JSONObject) -> Double { halfStar(w["r"]?.number ?? 0) }
/// قيمة التخزين: رقم صحيح لو بدون نص، وإلا رقم عشري.
public func workRatingJSON(_ v: Double) -> JSONValue? {
    let x = halfStar(v)
    if x <= 0 { return nil }
    return x == x.rounded() ? .int(Int64(x)) : .double(x)
}
