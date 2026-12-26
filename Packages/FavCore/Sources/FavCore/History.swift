import Foundation

// سجل التغييرات: لكل ممثلة وعمل، وش تغيّر ومتى ومن وين، مع التراجع عن تغيير واحد.
// التخزين جدول `hist` في Store (محدود العدد)، ويدخل النسخ الاحتياطية بمفتاح kv «history».
// التقييم له سجله الخاص (Rating.swift): هنا نجومه العامة فقط، والمعايير هناك.

public enum ChangeSource: String, Sendable, CaseIterable {
    case me, source, enrich, tv, restore, undo
    case imported = "import"
    public var label: String {
        switch self {
        case .me: "أنت"
        case .source: "StashDB / ThePornDB"
        case .enrich: "تعبئة المعلومات"
        case .tv: "التلفزيون"
        case .restore: "استرجاع"
        case .undo: "تراجع"
        case .imported: "استيراد نسخة"
        }
    }
}

public struct ChangeEntry: Equatable, Sendable, Identifiable {
    /// رقم السطر في القاعدة (0 = للحين ما انحفظ).
    public var id: Int64 = 0
    /// ملي ثانية.
    public var at: Int64
    public var pid: String
    /// معرّف العمل ("" = تغيير على الممثلة نفسها): أول معرّف مصدر له، أو مفتاح عنوانه.
    public var work: String
    public var field: String
    public var old: JSONValue
    public var new: JSONValue
    public var source: ChangeSource
    /// اسم وقت التغيير (يبقى لو انحذفت).
    public var title: String
    public init(at: Int64, pid: String, work: String = "", field: String, old: JSONValue, new: JSONValue, source: ChangeSource, title: String = "") {
        self.at = at; self.pid = pid; self.work = work; self.field = field; self.old = old; self.new = new; self.source = source; self.title = title
    }
    public init?(json: JSONValue) {
        guard let at = json["at"]?.int64, at > 0, let p = json["p"]?.string, !p.isEmpty, let f = json["f"]?.string, !f.isEmpty else { return nil }
        self.init(at: at, pid: p, work: json["w"]?.string ?? "", field: f, old: json["o"] ?? .null, new: json["n"] ?? .null,
                  source: ChangeSource(rawValue: json["s"]?.string ?? "") ?? .me, title: json["t"]?.string ?? "")
    }
    public var json: JSONValue {
        var o: JSONObject = ["at": .int(at), "p": .string(pid), "f": .string(field), "s": .string(source.rawValue)]
        if !work.isEmpty { o["w"] = .string(work) }
        if !old.isNull { o["o"] = old }
        if !new.isNull { o["n"] = new }
        if !title.isEmpty { o["t"] = .string(title) }
        return .object(o)
    }
    var identity: String { "\(at)|\(pid)|\(work)|\(field)" }
}

public enum History {
    /// أقصى عدد في القاعدة، ولكل ممثلة، وفي النسخة الاحتياطية.
    public static let maxRows = 12_000, maxPerPerformer = 400, maxBackup = 4000
    /// تعديل واحد لممثلة فيه تغييرات أعمال أكثر من كذا (تحديث كبير) ينكتب سطر مجموع.
    static let maxWorksEach = 30

    static let performerFields: [(key: String, label: String)] = [
        ("name", "الاسم"), ("aliases", "الأسماء الثانية"), ("birth", "تاريخ الميلاد"), ("country", "البلد"), ("height", "الطول"), ("fav", "المفضلة"), ("rating", "التقييم"),
        ("tier", "المستوى"), ("tags", "الوسوم"), ("lists", "القوائم"), ("notes", "الملاحظات"), ("bio", "النبذة"), ("photos", "الصور"), ("accounts", "الحسابات"),
        ("stashIds", "ربط StashDB"), ("pdbIds", "ربط ThePornDB"), ("careerManual", "حالة المسيرة"), ("cs", "بداية المسيرة"), ("ce", "نهاية المسيرة"), ("own", "معلومة صحّحتها")]
    static let workState: [(key: String, label: String)] = [("w", "شفته"), ("r", "تقييم العمل"), ("q", "للمشاهدة"), ("fav", "مفضّل"), ("rec", "أنصح به"), ("n", "ملاحظة العمل"), ("ls", "قوائم الأعمال"), ("rc", "معايير العمل")]
    static let workFacts: [(key: String, label: String)] = [("t", "العنوان"), ("s", "الاستديو"), ("d", "التاريخ"), ("du", "المدة")]
    private static let labels: [String: String] = Dictionary(performerFields.map { ($0.key, $0.label) }, uniquingKeysWith: { a, _ in a })
    private static let workLabels: [String: String] = Dictionary((workState + workFacts).map { ($0.key, $0.label) }, uniquingKeysWith: { a, _ in a })

    public static func label(_ e: ChangeEntry) -> String {
        switch e.field {
        case "+": return "أُضيفت للمكتبة"
        case "-": return "انحذفت من المكتبة"
        case "works+": return "أعمال أُضيفت"
        case "works-": return "أعمال انشالت"
        case "works~": return "أعمال تحدّثت"
        default: return (e.work.isEmpty ? labels[e.field] : workLabels[e.field]) ?? e.field
        }
    }

    /// معرّف ثابت لسجل عمل: مصدره أو عنوانه.
    public static func workId(_ w: JSONObject) -> String { sceneIdsOf(w).first ?? "t:" + wKeyOf(w) }

    private static func value(_ k: String, _ o: JSONObject) -> JSONValue {
        guard let v = o[k], !v.isNull else { return .null }
        if let s = v.string { return s.isEmpty ? .null : v }
        if let a = v.array { return a.isEmpty ? .null : v }
        if k == "fav" || k == "w" || k == "q" || k == "rec" { return v.isOn ? .bool(true) : .null }
        if let n = v.number { return n == 0 ? .null : .double(n) }   // 5 و5.0 نفس القيمة
        return v
    }

    /// وش تغيّر بين نسختين من نفس السجل. [old] = nil ⇒ أُضيفت. تعبئة الفاضي في معلومات العمل ما تنكتب (تجي بالمئات مع كل تحديث).
    public static func diff(_ old: Performer?, _ new: Performer, by src: ChangeSource, at: Int64 = nowMs()) -> [ChangeEntry] {
        func entry(_ f: String, _ o: JSONValue, _ n: JSONValue, work: String = "", title: String = "") -> ChangeEntry {
            ChangeEntry(at: at, pid: new.id, work: work, field: f, old: o, new: n, source: src, title: String((title.isEmpty ? new.name : title).prefix(160)))
        }
        guard let old else { return [entry("+", .null, .int(Int64(new.works.count)))] }
        if old.raw == new.raw { return [] }
        var out: [ChangeEntry] = []
        for f in performerFields where old.raw[f.key] != new.raw[f.key] {
            let a = value(f.key, old.raw), b = value(f.key, new.raw)
            if a != b { out.append(entry(f.key, a, b)) }
        }
        guard old.raw["works"] != new.raw["works"] else { return out }
        return out + worksDiff(old.works, new.works, entry: entry, all: src == .me || src == .undo)
    }

    private static func worksDiff(_ a: [JSONObject], _ b: [JSONObject], entry: (String, JSONValue, JSONValue, String, String) -> ChangeEntry, all: Bool) -> [ChangeEntry] {
        lazy var left: [String: [Int]] = {   // تعديل سريع على عمل واحد ما يحتاج الفهرس
            var m: [String: [Int]] = [:]
            for (i, w) in a.enumerated() { for k in keys(w) { m[k, default: []].append(i) } }
            return m
        }()
        var used = Set<Int>(), changed: [ChangeEntry] = [], added: [JSONValue] = [], touched = 0
        for (i, w) in b.enumerated() {
            // نفس المكان أول (الغالب)، وإلا بالمعرّف
            let j: Int?
            if i < a.count, !used.contains(i), a[i] == w || !Set(keys(a[i])).isDisjoint(with: keys(w)) { j = i }
            else { var hit: Int?; for k in keys(w) where hit == nil { hit = left[k]?.first { !used.contains($0) } }; j = hit }
            guard let j else { added.append(brief(w)); continue }
            used.insert(j)
            if a[j] == w { continue }
            var mine: [ChangeEntry] = []
            for f in workState { let x = value(f.key, a[j]), y = value(f.key, w); if x != y { mine.append(entry(f.key, x, y, workId(w), w["t"]?.text ?? "")) } }
            for f in workFacts { let x = value(f.key, a[j]), y = value(f.key, w); if x != y, all || !x.isNull { mine.append(entry(f.key, x, y, workId(w), w["t"]?.text ?? "")) } }
            if !mine.isEmpty { touched += 1; changed += mine }
        }
        if touched > maxWorksEach { changed = [entry("works~", .null, .int(Int64(touched)), "", "")] }
        var out = changed
        if !added.isEmpty { out.append(entry("works+", .int(Int64(added.count)), .array(Array(added.prefix(60))), "", "")) }
        let gone = a.indices.filter { !used.contains($0) }.map { a[$0] }
        if !gone.isEmpty { out.append(entry("works-", .array(gone.prefix(40).map { .object($0) }), .int(Int64(gone.count)), "", "")) }
        return out
    }
    private static func keys(_ w: JSONObject) -> [String] { sceneIdsOf(w) + ["t:" + wKeyOf(w)] }
    private static func brief(_ w: JSONObject) -> JSONValue { ["k": .string(workId(w)), "t": .string(String((w["t"]?.text ?? "").prefix(120)))] }

    /// نفس تعديل العمل عند كل ممثلاته سطر واحد. والتعديل اللي تكرر خلال دقيقتين (نجوم تضغطها ورا بعض) يندمج مع اللي قبله وقت العرض.
    public static func collapse(_ l: [ChangeEntry]) -> [ChangeEntry] {
        var seen = Set<String>()
        return l.filter { $0.work.isEmpty || seen.insert("\($0.at)|\($0.work)|\($0.field)").inserted }
    }

    // MARK: التراجع

    public enum UndoResult: Equatable, Sendable { case ok(Performer), changedSince, cannot }

    /// يرجّع قيمة تغيير واحد. ما نرجّعها لو تغيّرت بعده (كان يمسح الأحدث). الإضافة والحذف الكامل للممثلة مو من هنا.
    public static func undo(_ e: ChangeEntry, on p: Performer) -> UndoResult {
        guard e.pid == p.id else { return .cannot }
        if !e.work.isEmpty { return undoWork(e, p) }
        switch e.field {
        case "+", "-", "works~": return .cannot
        case "works+":
            let ids = Set((e.new.array ?? []).compactMap { $0["k"]?.string })
            guard let n = e.old.int, n == ids.count else { return .cannot }   // قائمة مقصوصة: ما نشيل بعضها
            // اللي شافه أو قيّمه منها يبقى
            let kept = p.works.filter { w in !ids.contains(workId(w)) || workState.contains { !value($0.key, w).isNull } }
            return kept.count == p.works.count ? .changedSince : .ok(p.with(["works": .array(kept.map { .object($0) })]))
        case "works-":
            let gone = (e.old.array ?? []).compactMap(\.object)
            guard !gone.isEmpty, e.new.int == gone.count else { return .cannot }
            let have = Set(p.works.map(workId)), back = gone.filter { !have.contains(workId($0)) }
            return back.isEmpty ? .changedSince : .ok(p.with(["works": .array((p.works + back).map { .object($0) })]))
        case "rating":
            guard value("rating", p.raw) == e.new else { return .changedSince }
            return .ok(rate(p, RatingChange(rating: e.old.number ?? 0), source: .undo))
        default:
            guard labels[e.field] != nil else { return .cannot }
            guard value(e.field, p.raw) == e.new else { return .changedSince }
            var ch: JSONObject = [e.field: e.old]
            if e.field == "photos" { let l = (e.old.array ?? []).compactMap(\.string); if !l.contains(p.thumb) { ch["thumb"] = .string(l.first ?? "") } }
            if e.field == "stashIds" { ch["stashId"] = e.old.array?.first ?? .string("") }
            if e.field == "pdbIds" { ch["pdbId"] = e.old.array?.first ?? .string("") }
            return .ok(p.with(ch))
        }
    }

    private static func undoWork(_ e: ChangeEntry, _ p: Performer) -> UndoResult {
        guard workLabels[e.field] != nil else { return .cannot }
        var ws = p.works
        guard let i = ws.firstIndex(where: { keys($0).contains(e.work) }) else { return .changedSince }
        guard value(e.field, ws[i]) == e.new else { return .changedSince }
        ws[i][e.field] = e.old.isNull ? nil : (e.field == "w" || e.field == "q" || e.field == "fav" || e.field == "rec") ? .int(1) : e.old
        if e.field == "w" { ws[i]["wd"] = nil; ws[i]["wo"] = nil }   // تاريخ المشاهدة ما انحفظ: ما نخمّنه
        return .ok(p.with(["works": .array(ws.map { .object($0) })]))
    }

    /// القيمة للعرض.
    public static func show(_ v: JSONValue, field: String) -> String {
        if v.isNull { return "فاضي" }
        if let b = v.bool { return b ? "نعم" : "لا" }
        if let a = v.array {
            if ["photos", "accounts", "stashIds", "pdbIds", "lists", "ls"].contains(field) || field.hasPrefix("works") { return "\(a.count)" }
            return a.compactMap(\.string).joined(separator: "، ")
        }
        if let o = v.object { return o.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.text)" }.joined(separator: "، ") }
        if let n = v.number { return n == n.rounded() ? String(Int(n)) : String(format: "%.1f", n) }
        if field == "careerManual" { return v.string == "retired" ? "معتزلة" : "نشطة" }
        return v.text
    }
}

// MARK: - التخزين

extension Store {
    /// يكتب التغييرات ويقصّ القديم: أحدث [History.maxRows] سطر، و[History.maxPerPerformer] لكل ممثلة تغيّرت.
    public func logChanges(_ l: [ChangeEntry]) throws { try histWrite(History.collapse(l)) }
    /// الأحدث أول.
    public func changes(performer id: String, limit: Int = 200) -> [ChangeEntry] { histRead("WHERE pid=? ORDER BY at DESC, id DESC LIMIT \(limit)", [id]) }
    /// تغييرات عمل بأي معرّف من معرّفاته.
    public func changes(works ids: [String], limit: Int = 100) -> [ChangeEntry] {
        guard !ids.isEmpty else { return [] }
        return histRead("WHERE wid IN (\(ids.prefix(20).map { _ in "?" }.joined(separator: ","))) ORDER BY at DESC, id DESC LIMIT \(limit)", Array(ids.prefix(20)))
    }
    public func recentChanges(limit: Int = 300) -> [ChangeEntry] { histRead("ORDER BY at DESC, id DESC LIMIT \(limit)", []) }
    /// من نسخة احتياطية: يضيف اللي ما عندنا.
    public func importHistory(_ v: JSONValue) throws {
        let have = Set(histRead("ORDER BY at DESC LIMIT \(History.maxRows)", []).map(\.identity))
        let l = (v.array ?? []).suffix(History.maxBackup).compactMap(ChangeEntry.init(json:)).filter { !have.contains($0.identity) }
        if !l.isEmpty { try histWrite(l) }
    }
    var historyBackup: JSONValue? {
        let l = recentChanges(limit: History.maxBackup)
        return l.isEmpty ? nil : .array(l.reversed().map(\.json))
    }
}
