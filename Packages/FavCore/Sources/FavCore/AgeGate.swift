import Foundation

// بوابة +18 — منقولة حرفيًا من التطبيق السابق (sdAge / minorRec / adultOk) بنفس الدلالات:
// - تاريخ ناقص ⇒ أسوأ حالة: سنة فقط = 31 ديسمبر، سنة وشهر = آخر يوم في الشهر.
// - تاريخ مستحيل (مثل 2001-02-30) أو مستقبلي ⇒ غير صالح ⇒ يُرفض.
// قاعدة لا تُكسر: لا تُضعَف أبدًا، وتُطبَّق قبل أي طلب شبكة لأي سجل أو مرشح. لا يُستنتج العمر من الصور أبدًا.

public struct AgeResult: Equatable, Sendable {
    public let age: Int?
    public let invalid: Bool
    public static let none = AgeResult(age: nil, invalid: false)
    public static let bad = AgeResult(age: nil, invalid: true)
    public static func of(_ a: Int) -> AgeResult { AgeResult(age: a, invalid: false) }
    public var isNone: Bool { age == nil && !invalid }
}

/// تقويم ميلادي ثابت (UTC) لحساب الأعمار بلا تأثير المنطقة الزمنية.
let gregorian: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

/// (سنة، شهر، يوم) لتاريخ «اليوم» بالتقويم المحلي للجهاز (كما في التطبيق السابق).
func ymd(_ d: Date) -> (Int, Int, Int) {
    var c = Calendar(identifier: .gregorian); c.timeZone = .current
    let x = c.dateComponents([.year, .month, .day], from: d)
    return (x.year!, x.month!, x.day!)
}

/// العمر بالسنوات الكاملة (يوم الميلاد نفسه يُحتسب).
func ageOn(birth: (Int, Int, Int), today: (Int, Int, Int)) -> Int {
    var a = today.0 - birth.0
    if today.1 < birth.1 || (today.1 == birth.1 && today.2 < birth.2) { a -= 1 }
    return a
}

func daysIn(year: Int, month: Int) -> Int {
    switch month {
    case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
}

/// «YYYY-MM-DD» بالضبط (الشكل الغالب) بلا تعبير نمطي — البوابة تُستدعى آلاف المرات. أي شكل ثاني ⇒ nil والقراءة الكاملة.
private func plainYMD(_ s: String) -> (Int, Int, Int)? {
    guard s.utf8.count == 10 else { return nil }
    var n = [0, 0, 0], part = 0
    for (i, c) in s.utf8.enumerated() {
        if i == 4 || i == 7 { if c != 45 { return nil }; part += 1; continue }
        guard c >= 48, c <= 57 else { return nil }
        n[part] = n[part] * 10 + Int(c - 48)
    }
    return (n[0], n[1], n[2])
}

private let ageRe = try! NSRegularExpression(pattern: #"^(\d{4})(?:-(\d{1,2}))?(?:-(\d{1,2}))?(?:$|[T\s])"#)

/// sdAge: يقبل YYYY أو YYYY-MM أو YYYY-MM-DD (ويتجاهل ما بعد T أو مسافة).
public func sdAge(_ raw: JSONValue?, now: Date = Date()) -> AgeResult {
    let s = (raw?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { return .none }
    if let b = plainYMD(s) {
        guard b.0 > 0, (1...12).contains(b.1), b.2 >= 1, b.2 <= daysIn(year: b.0, month: b.1) else { return .bad }
        let t = ymd(now)
        return b > t ? .bad : .of(ageOn(birth: b, today: t))
    }
    let ns = s as NSString
    guard let m = ageRe.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return .bad }
    func g(_ i: Int) -> Int? { let r = m.range(at: i); return r.location == NSNotFound ? nil : Int(ns.substring(with: r)) }
    guard let y = g(1), y > 0 else { return .bad }
    let mo = g(2) ?? 12
    if mo < 1 || mo > 12 { return .bad }
    let last = daysIn(year: y, month: mo)
    let da = g(3) ?? last
    if da < 1 || da > last { return .bad }
    let t = ymd(now)
    if (y, mo, da) > t { return .bad }   // تاريخ في المستقبل
    return .of(ageOn(birth: (y, mo, da), today: t))
}

public func sdAge(_ s: String, now: Date = Date()) -> AgeResult { sdAge(.string(s), now: now) }

/// سجل في المكتبة: قاصر إن كان له تاريخ ميلاد يقول أقل من 18، أو تاريخه غير مفهوم. (بلا تاريخ ⇒ محجوب.)
public func minorRec(_ x: JSONObject?, now: Date = Date()) -> Bool {
    guard let x else { return true }
    let b = x["birth"]
    if b == nil || b!.isNull || b!.text.trimmingCharacters(in: .whitespaces).isEmpty { return true }
    let a = sdAge(b, now: now)
    return a.invalid || (a.age ?? 0) < 18 || maybeMinor(b!.text, now: now)
}

/// يوم ميلادها معروف؟ المصادر تكتب 1 يناير لما ما تعرف إلا السنة، فما نعتبره يوم.
public func birthDayKnown(_ birth: String) -> Bool { matches(birth, #"^\d{4}-\d{2}-\d{2}"#) && !birth.dropFirst(4).hasPrefix("-01-01") }
/// 1 يناير = السنة بس: ننتظر آخرها قبل نقول 18.
private func maybeMinor(_ birth: String, now: Date) -> Bool {
    let b = birth.trimmingCharacters(in: .whitespacesAndNewlines)
    return b.dropFirst(4).hasPrefix("-01-01") && (sdAge(String(b.prefix(4)), now: now).age ?? 0) < 18
}

/// مرشح خارجي (له birthRaw أو birth): مقبول فقط إن كان تاريخه يؤكد 18+.
public func adultOk(_ m: JSONObject?, now: Date = Date()) -> Bool {
    guard let m else { return false }
    let raw = (m["birthRaw"]?.text ?? "").isEmpty ? m["birth"] : m["birthRaw"]
    let a = sdAge(raw, now: now)
    return !a.invalid && (a.age ?? 0) >= 18 && !maybeMinor(raw?.text ?? "", now: now)
}

/// فئة 18–21 في «اكتشف»: تاريخ كامل مؤكد فقط (لا سنة وحدها ولا سنة وشهر).
public func verifiedYoungAdult(_ birth: String, now: Date = Date()) -> Int? {
    guard birth.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
    let a = sdAge(birth, now: now)
    guard !a.invalid, let age = a.age, age >= 18, age <= 21 else { return nil }
    return age
}


// MARK: العمر وقت التصوير (معارض التقييم والفترات)

/// كانت بالغة (18+) في [date]؟ يحتاج تاريخ ميلاد كامل. التاريخ الناقص («2019» أو «2019-05») يُؤخذ بأسوأ حالة (أول يوم ممكن).
/// بدون تاريخ: نقبل بس لو بداية مسيرتها المسجلة بعد ما صار عمرها 18 أكيد (سنة بدايتها ≥ سنة ميلادها + 19).
public func adultAtCapture(birth: String, date: String, careerStart: Int? = nil) -> Bool {
    guard matches(birth, #"^\d{4}-\d{2}-\d{2}"#), !minorRec(["birth": .string(birth)]) else { return false }
    let by = Int(birth.prefix(4)) ?? 0, bmd = String(birth.dropFirst(5).prefix(5))   // "MM-DD"
    let d = date.trimmingCharacters(in: .whitespaces)
    if matches(d, #"^\d{4}"#) {
        let y = Int(d.prefix(4)) ?? 0
        let md: String = matches(d, #"^\d{4}-\d{2}-\d{2}"#) ? String(d.dropFirst(5).prefix(5)) : (matches(d, #"^\d{4}-\d{2}"#) ? String(d.dropFirst(5).prefix(2)) + "-01" : "01-01")
        if y - by > 18 { return true }
        if y - by < 18 { return false }
        return md >= bmd   // نفس سنة الـ18: لازم يكون بعد عيد ميلادها
    }
    if let cs = careerStart, cs >= by + 19 { return true }
    return false
}
