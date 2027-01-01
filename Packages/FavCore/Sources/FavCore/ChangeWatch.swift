import Foundation

// «تغيّرات المصادر»: وين بياناتك تختلف عن StashDB وThePornDB والمواقع اللي عبّت الناقص. كل فرق تقبله أو تتجاهله، ويُحفظ قرارك.
// المقارنة بلا شبكة على آخر ما وصل من كل مصدر: kv `src_facts` {معرّفها: {"StashDB": {حقول}, …}} و`enrich`، وفروق الأعمال في kv `chg_work`.
// القبول: الميلاد والبلد والطول والاسم والمسيرة تروح لسجلها، والباقي (شعر، عيون…) في `own` ويغلب المصدر. التجاهل: kv `chg_ok`.

public struct FieldDiff: Identifiable, Equatable, Sendable {
    public var pid: String
    /// "" = الممثلة نفسها، وإلا معرّف العمل (History.workId).
    public var work: String
    public var field: String
    public var mine: JSONValue
    public var theirs: JSONValue
    /// أسماء المصادر اللي تقول نفس القيمة.
    public var sources: [String]
    public var title = ""
    public init(pid: String, work: String = "", field: String, mine: JSONValue, theirs: JSONValue, sources: [String], title: String = "") {
        self.pid = pid; self.work = work; self.field = field; self.mine = mine; self.theirs = theirs; self.sources = sources; self.title = title
    }
    public init?(json: JSONValue) {
        guard let p = json["p"]?.string, let f = json["f"]?.string, let n = json["n"] else { return nil }
        self.init(pid: p, work: json["w"]?.string ?? "", field: f, mine: json["o"] ?? .null, theirs: n, sources: (json["s"]?.array ?? []).compactMap(\.string), title: json["t"]?.string ?? "")
    }
    public var json: JSONValue {
        ["p": .string(pid), "w": .string(work), "f": .string(field), "o": mine, "n": theirs, "s": .array(sources.map { .string($0) }), "t": .string(title)]
    }
    /// ثابت للقيمة نفسها: لو المصدر غيّرها بعدين يطلع الفرق من جديد.
    public var id: String { "\(work.isEmpty ? pid : work)|\(field)|\(theirs.text.lowercased())" }

    public static let labels: [String: String] = ["name": "الاسم", "birth": "تاريخ الميلاد", "country": "البلد", "height": "الطول", "hair_color": "لون الشعر", "eye_color": "لون العيون", "ethnicity": "العرق",
                                                  "breast_type": "الصدر", "career_start_year": "بداية المسيرة", "career_end_year": "نهاية المسيرة", "t": "العنوان", "s": "الاستديو", "d": "التاريخ", "du": "المدة"]
    public var label: String { Self.labels[field] ?? field }
    public func show(_ v: JSONValue) -> String {
        if v.isNull || v.text.isEmpty { return "فاضي" }
        switch field {
        case "country": return countryNameAr(v.text)
        case "height": return "\(Int(v.number ?? Double(v.text) ?? 0)) سم"
        case "du": return "\(Int(v.number ?? 0)) د"
        case "career_start_year", "career_end_year": return String(Int(v.number ?? Double(v.text) ?? 0))
        default: return attrLabel(field, v.text)
        }
    }
}

private let compared = ["birth_date", "country", "height", "hair_color", "eye_color", "ethnicity", "breast_type", "career_start_year", "career_end_year", "name"]

/// ما نحتاجه للمقارنة من سجل مصدر (بصيغة StashDB)، عشان ما نحفظ السجل كله مرتين.
public func sourceFacts(_ d: JSONObject) -> JSONObject { d.filter { compared.contains($0.key) && !$0.value.isNull && !$0.value.text.isEmpty } }

private func num(_ v: JSONValue?) -> Double? { v?.number ?? Double(v?.text ?? "") }
private func iso(_ s: String) -> String { let t = s.trimmingCharacters(in: .whitespaces); return t.count == 2 ? t.uppercased() : (isoCountry(t) ?? t.uppercased()) }

/// فروق ممثلة. [shown]: بياناتها الظاهرة (StashDB + المضاف). مصدر ميلاده ما يؤكد إنها بالغة ما نأخذ منه شي.
public func performerDiffs(_ p: Performer, shown: JSONObject, sources: [(name: String, facts: JSONObject)], ignored: Set<String> = [], now: Date = Date()) -> [FieldDiff] {
    guard !p.isMinor else { return [] }
    let own = p.raw["own"]?.object ?? [:]
    var out: [FieldDiff] = []
    func add(_ field: String, _ mine: JSONValue, _ theirs: JSONValue, _ src: String) {
        if let i = out.firstIndex(where: { $0.field == field && same(field, $0.theirs, theirs) }) { if !out[i].sources.contains(src) { out[i].sources.append(src) }; return }
        out.append(FieldDiff(pid: p.id, field: field, mine: mine, theirs: theirs, sources: [src], title: p.name))
    }
    func same(_ f: String, _ a: JSONValue, _ b: JSONValue) -> Bool {
        switch f {
        case "height": return abs((num(a) ?? 0) - (num(b) ?? 0)) <= 2
        case "career_start_year", "career_end_year": return abs((num(a) ?? 0) - (num(b) ?? 0)) <= 1
        case "country": return iso(a.text) == iso(b.text)
        case "birth": return a.text.hasPrefix(b.text)   // «1994» عندهم و«1994-05-03» عندك: نفس الشي
        case "name": return norm(a.text) == norm(b.text)
        default: return a.text.uppercased() == b.text.uppercased()
        }
    }
    let names = namesOf(p.name, p.aliases)
    for (src, f) in sources {
        if let b = f["birth_date"]?.text, !b.isEmpty {
            guard adultOk(["birth": .string(b)], now: now) else { continue }
            if !same("birth", .string(p.birth), .string(b)) { add("birth", .string(p.birth), .string(b), src) }
            // سنة ثانية = غالبًا شخص ثاني مربوط بالغلط: الميلاد بس، وباقي بياناته ما نعرضها
            if b.count >= 4, p.birth.count >= 4, b.prefix(4) != p.birth.prefix(4) { continue }
        }
        if let n = f["name"]?.text, !n.isEmpty, !names.contains(norm(n)), src == "StashDB" || src == "ThePornDB" { add("name", .string(p.name), .string(n), src) }
        let mine: [(String, JSONValue)] = [("country", p.country.isEmpty ? .null : .string(p.country)), ("height", p.height.map { .double($0) } ?? shown["height"] ?? .null),
                                           ("career_start_year", p.raw["cs"] ?? shown["career_start_year"] ?? .null), ("career_end_year", p.raw["ce"] ?? shown["career_end_year"] ?? .null)]
            + ["hair_color", "eye_color", "ethnicity", "breast_type"].map { ($0, own[$0] ?? shown[$0] ?? .null) }
        for (k, m) in mine {
            // الفاضي عندك شغل «تعبئة المعلومات»، هنا الاختلاف بس
            guard let t = f[k], !t.isNull, !t.text.isEmpty, t.text != "NA", t.text != "OTHER", !m.isNull, !m.text.isEmpty, !same(k, m, t) else { continue }
            add(k, m, t, src)
        }
    }
    return out.filter { !ignored.contains($0.id) }
}

/// يقبل قيمة المصدر. nil إذا النتيجة ما تعدّي بوابة +18 أو الحقل غير معروف.
public func acceptDiff(_ d: FieldDiff, on p: Performer) -> Performer? {
    guard d.pid == p.id, d.work.isEmpty else { return nil }
    var ch: JSONObject = [:]
    switch d.field {
    case "birth": ch["birth"] = d.theirs
    case "country": ch["country"] = .string(iso(d.theirs.text))
    case "height": ch["height"] = num(d.theirs).map { .int(Int64($0.rounded())) } ?? .null
    case "career_start_year": ch["cs"] = num(d.theirs).map { .int(Int64($0)) } ?? .null
    case "career_end_year": ch["ce"] = num(d.theirs).map { .int(Int64($0)) } ?? .null
    case "name":
        ch["name"] = d.theirs
        var al = p.aliases.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && norm($0) != norm(d.theirs.text) }
        if !al.contains(where: { norm($0) == norm(p.name) }) { al.append(p.name) }   // الاسم القديم يبقى للبحث والمطابقة
        ch["aliases"] = .string(al.joined(separator: ", "))
    case "hair_color", "eye_color", "ethnicity", "breast_type":
        var own = p.raw["own"]?.object ?? [:]; own[d.field] = d.theirs; ch["own"] = .object(own)
    default: return nil
    }
    let n = p.with(ch)
    return n.isMinor || n.name.isEmpty ? nil : n
}

/// اللي صحّحه بيده فوق بيانات المصدر.
public func applyOwn(_ d: JSONObject?, _ p: Performer?) -> JSONObject? {
    guard let own = p?.raw["own"]?.object, !own.isEmpty else { return d }
    return (d ?? [:]).merging(own) { _, mine in mine }
}

// MARK: الأعمال

private func squash(_ s: String) -> String { normTitle(s).replacingOccurrences(of: " ", with: "") }

/// فروق أعمالها عن اللي وصل من المصدر الآن (نفس المعرّف فقط، فما نخلط عملين).
public func workDiffs(_ p: Performer, incoming: [JSONObject]) -> [FieldDiff] {
    guard !p.isMinor else { return [] }
    var byId: [String: JSONObject] = [:]
    for w in p.works { for i in sceneIdsOf(w) { byId[i] = w } }
    var out: [FieldDiff] = []
    for n in incoming {
        guard let id = sceneIdsOf(n).first, let w = byId[id] else { continue }
        for f in ["t", "s", "d", "du"] where workDiffers(f, w[f], n[f]) {
            out.append(FieldDiff(pid: p.id, work: History.workId(w), field: f, mine: w[f] ?? .null, theirs: n[f] ?? .null, sources: [id.hasPrefix("is:") ? "StashDB" : "ThePornDB"], title: w["t"]?.text ?? ""))
        }
    }
    return out
}

func workDiffers(_ f: String, _ a: JSONValue?, _ b: JSONValue?) -> Bool {
    let x = a?.text ?? "", y = b?.text ?? ""
    guard !x.isEmpty, !y.isEmpty else { return false }
    switch f {
    case "t": return squash(x) != squash(y)
    case "s": let u = squash(x), v = squash(y); return !u.contains(v) && !v.contains(u)
    case "d":
        guard let u = dayNumber(x), let v = dayNumber(y) else { return false }
        return abs(u - v) > 3   // المصدرين يختلفون يوم أو يومين عادي
    case "du":
        guard let u = num(a), let v = num(b), u > 0, v > 0 else { return false }
        return abs(u - v) > max(3, 0.15 * max(u, v))
    default: return false
    }
}

/// المحفوظ + الجديد، بلا تكرار، والأحدث يبقى (حتى [cap]).
public func mergeWorkDiffs(_ old: [FieldDiff], _ new: [FieldDiff], cap: Int = 600) -> [FieldDiff] {
    var seen = Set<String>()
    return Array((new + old).filter { seen.insert($0.id).inserted }.prefix(cap))
}

/// اللي باقي فرق فعلًا (العمل موجود، وقيمته للحين مختلفة، وما تجاهله).
public func liveWorkDiffs(_ l: [FieldDiff], works byId: (String) -> JSONObject?, ignored: Set<String>) -> [FieldDiff] {
    l.compactMap { d in
        guard !ignored.contains(d.id), let w = byId(d.work), workDiffers(d.field, w[d.field], d.theirs) else { return nil }
        var x = d; x.mine = w[d.field] ?? .null; x.title = w["t"]?.text ?? d.title
        return x
    }
}

public func acceptWorkDiff(_ d: FieldDiff, _ w: inout JSONObject) {
    guard ["t", "s", "d", "du"].contains(d.field) else { return }
    w[d.field] = d.theirs
    if d.field == "t" { w["ot"] = nil } else if d.field == "du" { w["od"] = nil }   // اختياره يحكم على صفحته الأصلية
    if d.field == "d", d.theirs.text.count >= 4 { w["y"] = .string(String(d.theirs.text.prefix(4))) }
}
