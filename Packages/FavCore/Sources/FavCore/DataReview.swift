import Foundation

// MARK: - «مراجعة البيانات»
// صور ليست لها، سجلات انضافت بالغلط، وحالة المسيرة من المصدر.
// كل شي هنا بلا شبكة: يقرأ نتيجة آخر فحص محفوظة في سجلها نفسه (حقول اختيارية جديدة فقط، متوافقة مع النسخ الاحتياطية):
//   photoCheck  {at, recs:[{r:"s:<id>"|"t:<id>", ok, strong, why, img:[…]}]}  نتيجة آخر مقارنة لصورها بسجلاتها في المصدر
//   photoSrc    {url: "s:<id>"|"t:<id>"}   من أي سجل جات كل صورة
//   career      {st:"retired"|"active", end, start, src, at}   حالة المسيرة من المصدر
//   careerManual "active"|"retired"         اختيارك أنت — يغلب المصدر دائمًا
//   reviewOk    [مفتاح]                     ملاحظات قلت عنها «خلّها» فما تطلع مرة ثانية
//   notHer      ["s:<id>"|"t:<id>"]         سجلات فكّيت ربطها — ما ترجع تنربط بالبحث بالاسم
//   herIds      ["s:<id>"|"t:<id>"]         سجلات ربطتها أنت بيدك — ما تنفك تلقائيًا أبدًا
// لا حذف تلقائي لأي ممثلة أبدًا، و«صلّح الكل» يطبّق الإصلاحات المؤكدة فقط.

public enum ReviewGroup: String, CaseIterable, Sendable {
    case photos, identity, career
    public var title: String {
        switch self { case .photos: return "الصور"; case .identity: return "الهوية"; case .career: return "المسيرة" }
    }
}

public enum ReviewKind: String, CaseIterable, Sendable {
    case wrongRecord, foreignPhoto, sharedPhoto, unknownPhoto, faceMismatch
    case autoAdded, weakRecord, nameClash, mergedRecord
    case careerSource
    public var group: ReviewGroup {
        switch self {
        case .wrongRecord, .foreignPhoto, .sharedPhoto, .unknownPhoto, .faceMismatch: return .photos
        case .autoAdded, .weakRecord, .nameClash, .mergedRecord: return .identity
        case .careerSource: return .career
        }
    }
    public var title: String {
        switch self {
        case .wrongRecord: return "سجل مربوط فيها وهو مو لها"
        case .foreignPhoto: return "صور من سجل ثاني"
        case .sharedPhoto: return "نفس الصورة عند ممثلتين"
        case .unknownPhoto: return "صور ما لقيناها في سجلها"
        case .faceMismatch: return "الوجه ما يشبهها"
        case .autoAdded: return "انضافت من الاقتراحات"
        case .weakRecord: return "سجل ضعيف بلا مصدر"
        case .nameClash: return "نفس الاسم وشخص ثاني"
        case .mergedRecord: return "سجلها تغيّر في StashDB"
        case .careerSource: return "معتزلة حسب المصدر"
        }
    }
    /// كلمة الفلتر في التلفزيون (قصيرة).
    public var short: String {
        switch self {
        case .wrongRecord: return "سجل غلط"
        case .foreignPhoto, .sharedPhoto, .unknownPhoto, .faceMismatch: return "صورة مشكوك فيها"
        case .autoAdded, .weakRecord, .nameClash, .mergedRecord: return "هوية للمراجعة"
        case .careerSource: return "مسيرة"
        }
    }
}

public struct ReviewIssue: Identifiable, Hashable, Sendable {
    public let kind: ReviewKind
    public let performerId: String
    public var photo = ""      // الصورة المعنية
    public var record = ""     // "s:<id>" / "t:<id>"
    public var otherId = ""    // الممثلة الثانية (صورة مشتركة / نفس الاسم)
    public var detail = ""
    /// إصلاح مؤكد يدخل «صلّح الكل».
    public var safe = false
    public init(kind: ReviewKind, performerId: String, photo: String = "", record: String = "", otherId: String = "", detail: String = "", safe: Bool = false) {
        self.kind = kind; self.performerId = performerId; self.photo = photo; self.record = record; self.otherId = otherId; self.detail = detail; self.safe = safe
    }
    /// مفتاح ثابت يُحفظ في reviewOk عند «خلّها».
    public var key: String { kind.rawValue + "|" + (!photo.isEmpty ? photo : !record.isEmpty ? record : otherId) }
    public var id: String { performerId + "|" + key }
}

// MARK: - قراءة الحقول

extension Performer {
    var reviewOk: Set<String> { Set(strings("reviewOk")) }
    var notHer: Set<String> { Set(strings("notHer")) }
    var herIds: Set<String> { Set(strings("herIds")) }
    /// كل وسوم سجلاتها المربوطة الآن.
    public var recordTags: [String] { stashIds.map { "s:" + $0 } + pdbIds.map { "t:" + $0 } }
    public var photoSources: [String: String] { (raw["photoSrc"]?.object ?? [:]).compactMapValues { $0.string } }
    public var careerManual: String { raw["careerManual"]?.string ?? "" }
    public var providerCareerFact: JSONObject? { raw["career"]?.object }
    /// تاريخ آخر فحص لصورها (ms) أو 0.
    public var photoCheckedAt: Double { raw["photoCheck"]?["at"]?.number ?? 0 }
}

struct CheckedRecord {
    let tag: String
    let ok: Bool
    let strong: Bool
    let why: String
    let images: [String]
}

/// سجلات المصدر اللي آخر فحص قال إنها مو لها، أو فكّيت ربطها ("s:<id>" / "t:<id>") — معارض التقييم ما تاخذ منها صور.
public func wrongRecordTags(_ p: Performer) -> Set<String> {
    Set(checkedRecords(p).filter { !$0.ok && !p.herIds.contains($0.tag) }.map(\.tag)).union(p.notHer)
}

func checkedRecords(_ p: Performer) -> [CheckedRecord] {
    (p.raw["photoCheck"]?["recs"]?.array ?? []).compactMap { v in
        guard let o = v.object, let tag = o["r"]?.string, !tag.isEmpty else { return nil }
        return CheckedRecord(tag: tag, ok: o["ok"]?.bool ?? false, strong: o["strong"]?.bool ?? false, why: o["why"]?.text ?? "",
                             images: (o["img"]?.array ?? []).compactMap { $0.string })
    }
}

private func yearOf(_ v: JSONValue?) -> Int? {
    if let i = v?.int { return i }
    guard let s = v?.string, matches(s, #"^\s*\d{4}"#) else { return nil }
    return Int(s.trimmingCharacters(in: .whitespaces).prefix(4))
}

/// هوية سجل في المصدر: الأسماء والميلاد والصور.
func recordIdentity(tag: String, _ rec: JSONObject) -> (name: String, aliases: String, birth: String, images: [String]) {
    let tpdb = tag.hasPrefix("t:")
    let al = (rec["aliases"]?.array ?? []).map(\.text).filter { !$0.isEmpty }.joined(separator: ", ")
    let birth = tpdb ? (rec["extras"]?["birthday"]?.text ?? "") : (rec["birth_date"]?.text ?? "")
    let imgs = tpdb ? TPDB.images(rec) : StashDB.images(rec)
    return (rec["name"]?.text ?? "", al, birth, imgs)
}

/// هل هذا السجل لها؟ strong = دليل قاطع (الميلاد مختلف أو قاصر).
public func recordVerdict(_ p: Performer, name: String, aliases: String, birth: String, now: Date = Date()) -> (ok: Bool, strong: Bool, why: String) {
    let b = birth.trimmingCharacters(in: .whitespaces)
    if !b.isEmpty && !adultOk(["birth": .string(b)], now: now) { return (false, true, "السجل يقول إن عمرها أقل من 18 أو تاريخه غير صالح") }
    let fa = fullDate(p.birth), fb = fullDate(b)
    if !fa.isEmpty && !fb.isEmpty && fa != fb { return (false, true, "ميلادها في السجل \(fb) وعندك \(fa)") }
    let ya = matches(p.birth, #"^\d{4}"#) ? String(p.birth.prefix(4)) : "", yb = matches(b, #"^\d{4}"#) ? String(b.prefix(4)) : ""
    if !ya.isEmpty && !yb.isEmpty && ya != yb { return (false, true, "سنة ميلادها في السجل \(yb) وعندك \(ya)") }
    let sameBirth = !fa.isEmpty && fa == fb
    if !name.isEmpty, namesOf(p.name, p.aliases).isDisjoint(with: namesOf(name, aliases)), !sameBirth {
        return (false, false, "اسم السجل «\(name)» ما يطابق أسماءها")
    }
    return (true, false, "")
}

// MARK: - المسيرة من المصدر

/// حالة المسيرة من سجلها (StashDB أولًا ثم ThePornDB): سنة نهاية صالحة ⇒ معتزلة. بلا نهاية وبداية صالحة ⇒ نشطة.
public func providerCareer(stash: JSONObject?, tpdb: JSONObject?, now: Date = Date()) -> JSONObject? {
    let cy = gregorian.component(.year, from: now)
    let at = JSONValue.double(now.timeIntervalSince1970 * 1000)
    let sources: [(String, JSONObject?)] = [("StashDB", stash), ("ThePornDB", tpdb?["extras"]?.object)]
    var active: JSONObject?
    for (src, d) in sources {
        guard let d else { continue }
        let start = yearOf(d["career_start_year"]).flatMap { (1950...cy).contains($0) ? $0 : nil }
        if let end = yearOf(d["career_end_year"]), (max(1950, start ?? 1950)...cy).contains(end) {
            var o: JSONObject = ["st": "retired", "end": .int(Int64(end)), "src": .string(src), "at": at]
            if let start { o["start"] = .int(Int64(start)) }
            return o
        }
        let flag = (d["active"] ?? d["status"])?.text.lowercased() ?? ""
        if ["retired", "inactive", "false", "0", "no"].contains(flag) {
            var o: JSONObject = ["st": "retired", "src": .string(src), "at": at]
            if let start { o["start"] = .int(Int64(start)) }
            return o
        }
        if active == nil, let start { active = ["st": "active", "start": .int(Int64(start)), "src": .string(src), "at": at] }
    }
    return active
}

/// أيام منذ 1970 لتاريخ ميلادي (UTC).
private func civilDay(_ y: Int, _ m: Int, _ d: Int) -> Int {
    let yy = m <= 2 ? y - 1 : y
    let era = (yy >= 0 ? yy : yy - 399) / 400
    let yoe = yy - era * 400
    let mp = (m + 9) % 12
    let doy = (153 * mp + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146097 + doe - 719468
}

/// اختيارك اليدوي أولًا، ثم «معتزلة» من المصدر — يغلبان تواريخ الأعمال (إعادة النشر تخلي المعتزلة تبان نشطة).
/// nil ⇒ تُحسب الحالة من تواريخ أعمالها كالعادة.
public func careerOverride(_ p: Performer, now: Date = Date()) -> CareerStatus? {
    let last = careerDays(p).last
    switch p.careerManual {
    case "active": return .active
    case "retired": return .stopped(lastDay: last)
    default: break
    }
    guard let c = p.providerCareerFact, c["st"]?.string == "retired" else { return nil }
    if let end = c["end"]?.int {
        let endDay = civilDay(end, 12, 31)
        let lastBefore = careerDays(p).last { $0 <= endDay }
        return .stopped(lastDay: lastBefore ?? civilDay(end, 6, 30))
    }
    return .stopped(lastDay: last)
}

/// مصدر الحالة للعرض: «اخترتها أنت» / «حسب StashDB (2019)» / "".
public func careerSourceText(_ p: Performer) -> String {
    switch p.careerManual {
    case "active": return "اخترت إنها نشطة"
    case "retired": return "اخترت إنها معتزلة"
    default: break
    }
    guard let c = p.providerCareerFact, let src = c["src"]?.string else { return "" }
    if c["st"]?.string == "retired" { return "معتزلة حسب \(src)" + (c["end"]?.int.map { " (\($0))" } ?? "") }
    return "حسب \(src): بدأت \(c["start"]?.int.map(String.init) ?? "")"
}

// MARK: - نتيجة الفحص (من سجلاتها المجلوبة)

/// يبني تغييرات السجل بعد جلب سجلاتها المربوطة: photoCheck + career. [records]: (الوسم، السجل كما جاء من المصدر).
/// [failed]: سجلات ما ردّ مصدرها هالمرة ⇒ نتيجتها السابقة تبقى (وإلا طلعت صورها «مو من سجلها» بسبب انقطاع مؤقت).
/// [moves]: سجلات StashDB اندمجت أو انحذفت وما تبعناها تلقائيًا (StashMerge.swift).
public func reviewCheckChanges(_ p: Performer, records: [(tag: String, rec: JSONObject)], now: Date = Date(), failed: Set<String> = [], moves: [StashMove] = []) -> JSONObject {
    var recs: [JSONValue] = []
    var okStash: JSONObject?, okTpdb: JSONObject?
    for (tag, rec) in records {
        let idn = recordIdentity(tag: tag, rec)
        let v = recordVerdict(p, name: idn.name, aliases: idn.aliases, birth: idn.birth, now: now)
        // سجل قاصر/غير صالح: لا نحفظ أي صورة منه
        let imgs = v.ok || !v.strong || adultOk(["birth": .string(idn.birth)], now: now) || idn.birth.isEmpty ? Array(idn.images.prefix(40)) : []
        recs.append(["r": .string(tag), "ok": .bool(v.ok), "strong": .bool(v.strong), "why": .string(v.why), "n": .string(idn.name), "img": .array(imgs.map { .string($0) })])
        if v.ok {
            if tag.hasPrefix("s:") { okStash = okStash ?? rec } else { okTpdb = okTpdb ?? rec }
        }
    }
    let fresh = Set(records.map(\.tag))
    recs += (p.raw["photoCheck"]?["recs"]?.array ?? []).filter { r in r["r"]?.string.map { failed.contains($0) && !fresh.contains($0) } ?? false }
    var check: JSONObject = ["at": .double(now.timeIntervalSince1970 * 1000), "recs": .array(recs)]
    if !moves.isEmpty { check["moved"] = .array(moves.map { ["r": .string("s:" + $0.from), "to": .string($0.to), "why": .string($0.why)] }) }
    var ch: JSONObject = ["photoCheck": .object(check)]
    if let c = providerCareer(stash: okStash, tpdb: okTpdb, now: now) { ch["career"] = .object(c) }
    return ch
}

/// صورها المؤكدة: صورك من المعرض + صور سجلاتها الصحيحة (سجلها الأساسي أولًا).
public func verifiedPhotos(_ p: Performer) -> [String] {
    var out = p.photos.filter { !$0.hasPrefix("https://") }
    let primary = Set([p.stashId.isEmpty ? "" : "s:" + p.stashId, p.pdbId.isEmpty ? "" : "t:" + p.pdbId])
    let tags = Set(p.recordTags)
    let recs = checkedRecords(p).filter { $0.ok && tags.contains($0.tag) }.sorted { primary.contains($0.tag) && !primary.contains($1.tag) }
    for r in recs { for u in r.images where !out.contains(u) { out.append(u) } }
    return Array(out.prefix(30))
}

// MARK: - الملاحظات

/// كل ملاحظات المراجعة في مكتبتك. [faceOdd]: صور قال فحص الوجه إنها ما تشبهها (performerId ⇒ روابط).
public func reviewIssues(_ lib: [Performer], faceOdd: [String: [String]] = [:], now: Date = Date()) -> [ReviewIssue] {
    let ps = lib.filter { !$0.isMinor && !$0.id.isEmpty }
    var out: [ReviewIssue] = []
    // من يملك الصورة فعلًا (مؤكدة في سجلها)
    var verifiedOwner: [String: String] = [:], users: [String: [String]] = [:]
    var verifiedSet: [String: Set<String>] = [:]
    for p in ps {
        let tags = Set(p.recordTags)
        let v = Set(checkedRecords(p).filter { $0.ok && tags.contains($0.tag) }.flatMap(\.images))
        verifiedSet[p.id] = v
        for u in p.photos where u.hasPrefix("https://") {
            users[u, default: []].append(p.id)
            if v.contains(u) && verifiedOwner[u] == nil { verifiedOwner[u] = p.id }
        }
    }
    let byId = Dictionary(ps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let stashOwner = Dictionary(ps.flatMap { p in p.stashIds.map { ($0, p.id) } }, uniquingKeysWith: { a, _ in a })
    for p in ps {
        var mine: [ReviewIssue] = []
        let tags = Set(p.recordTags)
        let recs = checkedRecords(p).filter { tags.contains($0.tag) }
        let verified = verifiedSet[p.id] ?? []
        let wrong = recs.filter { !$0.ok }
        let hasGood = recs.contains { $0.ok }
        // سجلها الأساسي (أول ربط) ما ينفك في «صلّح الكل» — يمكن ميلادها عندك هو الغلط
        let primary = Set([p.stashId.isEmpty ? "" : "s:" + p.stashId, p.pdbId.isEmpty ? "" : "t:" + p.pdbId])
        for r in wrong {
            let byOwner = p.herIds.contains(r.tag)
            mine.append(ReviewIssue(kind: .wrongRecord, performerId: p.id, record: r.tag,
                                    detail: r.why + (byOwner ? " — ربطته أنت بيدك" : ""), safe: r.strong && hasGood && !byOwner && !primary.contains(r.tag)))
        }
        let src = p.photoSources
        var flagged = Set<String>()
        let photos = p.photos.filter { $0.hasPrefix("https://") }
        for u in photos where !verified.contains(u) {
            if let r = wrong.first(where: { $0.images.contains(u) }) {
                mine.append(ReviewIssue(kind: .foreignPhoto, performerId: p.id, photo: u, record: r.tag, detail: "من سجل مو لها: " + r.why,
                                        safe: r.strong && hasGood && !p.herIds.contains(r.tag) && !primary.contains(r.tag)))
                flagged.insert(u)
            } else if let t = src[u], !tags.contains(t) {
                mine.append(ReviewIssue(kind: .foreignPhoto, performerId: p.id, photo: u, record: t, detail: "جات من سجل ما عاد مربوط فيها", safe: p.notHer.contains(t)))
                flagged.insert(u)
            }
        }
        for u in photos where !flagged.contains(u) && !verified.contains(u) && (users[u]?.count ?? 0) > 1 {
            let others = (users[u] ?? []).filter { $0 != p.id }
            if let owner = verifiedOwner[u], owner != p.id {
                mine.append(ReviewIssue(kind: .sharedPhoto, performerId: p.id, photo: u, otherId: owner,
                                        detail: "نفس الصورة عند \(byId[owner]?.name ?? "ممثلة ثانية") ومؤكدة إنها لها",
                                        safe: photos.count > 1 || p.photos.count > photos.count || !verified.isEmpty))   // ما تبقى بلا صور
            } else if let o = others.first {
                mine.append(ReviewIssue(kind: .sharedPhoto, performerId: p.id, photo: u, otherId: o, detail: "نفس الصورة عند \(byId[o]?.name ?? "ممثلة ثانية")"))
            }
            flagged.insert(u)
        }
        if !recs.isEmpty {
            for u in photos where !flagged.contains(u) && !verified.contains(u) {
                mine.append(ReviewIssue(kind: .unknownPhoto, performerId: p.id, photo: u, detail: "ما لقيناها في سجلاتها بالمصدر (يمكن قديمة أو من مكان ثاني)"))
                flagged.insert(u)
            }
        }
        for u in faceOdd[p.id] ?? [] where p.photos.contains(u) && !flagged.contains(u) {
            mine.append(ReviewIssue(kind: .faceMismatch, performerId: p.id, photo: u, detail: "فحص الوجه على جهازك يقول إنها غالبًا مو هي"))
        }
        // الهوية — للمراجعة فقط، لا حذف تلقائي
        let engaged = p.rating > 0 || p.watchedCount > 0 || p.views >= 3 || !p.lists.isEmpty
        let fromSuggest = p.raw["origin"]?.string == "suggest" || (p.raw["source"]?.text ?? "").contains("اقتراح")
        if fromSuggest && !engaged {
            mine.append(ReviewIssue(kind: .autoAdded, performerId: p.id, detail: "انضافت من الاقتراحات، وما قيّمتها ولا شفت لها شي"))
        } else if p.stashIds.isEmpty && p.pdbIds.isEmpty && !engaged && !p.fav && p.works.isEmpty {
            mine.append(ReviewIssue(kind: .weakRecord, performerId: p.id, detail: "بلا مصدر ولا أعمال ولا تقييم"))
        }
        // سجلها في StashDB اندمج في سجل ثاني أو انحذف، وما قدرنا نتبعه بأمان
        for mv in p.raw["photoCheck"]?["moved"]?.array ?? [] {
            guard let tag = mv["r"]?.string, tags.contains(tag) else { continue }
            let to = mv["to"]?.string ?? ""
            if !to.isEmpty, let o = stashOwner[to], o != p.id {
                mine.append(ReviewIssue(kind: .mergedRecord, performerId: p.id, record: tag, otherId: o,
                                        detail: "StashDB دمج سجلها مع سجل «\(byId[o]?.name ?? "ممثلة ثانية")» اللي عندك — غالبًا نفس الممثلة، ادمجهم من «سجلات مكررة» لو صح"))
            } else if let why = mv["why"]?.string, !why.isEmpty {
                mine.append(ReviewIssue(kind: .mergedRecord, performerId: p.id, record: tag, detail: why))
            }
        }
        if case .stopped = careerOverride(p, now: now), p.careerManual.isEmpty {
            let byWorks = careerStatus(p, now: now, useOverride: false)
            if byWorks.key == "active" || byWorks.key == "returned" {
                mine.append(ReviewIssue(kind: .careerSource, performerId: p.id, record: "career",
                                        detail: careerSourceText(p) + "، وأعمالها توحي إنها نشطة (غالبًا إعادة نشر)"))
            }
        }
        let ok = p.reviewOk
        out += mine.filter { !ok.contains($0.key) }
    }
    // نفس الاسم وميلاد مختلف ⇒ شخصان؛ اللي أقل تفاعل غالبًا انضافت بالغلط
    var byName: [String: [Performer]] = [:]
    for p in ps { byName[norm(p.name), default: []].append(p) }
    for (_, g) in byName where g.count > 1 {
        let sorted = g.sorted { score($0) > score($1) }
        for weak in sorted.dropFirst() {
            let strong = sorted[0]
            guard recordVerdict(weak, name: strong.name, aliases: strong.aliases, birth: strong.birth, now: now).strong else { continue }
            let i = ReviewIssue(kind: .nameClash, performerId: weak.id, otherId: strong.id,
                                detail: "نفس اسم «\(strong.name)» بس ميلاد مختلف (\(weak.birth) / \(strong.birth))")
            if !weak.reviewOk.contains(i.key) { out.append(i) }
        }
    }
    return out
}

private func score(_ p: Performer) -> Double {
    p.rating * 10 + Double(p.watchedCount * 3 + p.works.count + p.views) + (p.fav ? 5 : 0) + (p.stashIds.isEmpty && p.pdbIds.isEmpty ? 0 : 8)
}

/// أعلام مختصرة لكل ممثلة (تروح للتلفزيون للعرض فقط).
public func reviewFlags(_ issues: [ReviewIssue]) -> [String: [String]] {
    var out: [String: [String]] = [:]
    for i in issues where !(out[i.performerId] ?? []).contains(i.kind.rawValue) { out[i.performerId, default: []].append(i.kind.rawValue) }
    return out
}

// MARK: - الإصلاح

/// يطبّق إصلاحات الصور/الربط على ممثلة واحدة (بلا حذف للممثلة). يرجّع nil إن ما تغيّر شي.
/// لا تبقى بلا صور: إن انشالت كل صورها تُعبّأ من سجلها المؤكد.
public func applyReviewFixes(_ p: Performer, _ issues: [ReviewIssue]) -> Performer? {
    let mine = issues.filter { $0.performerId == p.id }
    guard !mine.isEmpty else { return nil }
    var photos = p.photos
    var src = p.photoSources
    var stash = p.stashIds, pdb = p.pdbIds
    var notHer = p.strings("notHer")
    let recs = checkedRecords(p)
    for i in mine {
        switch i.kind {
        case .foreignPhoto, .sharedPhoto, .unknownPhoto, .faceMismatch:
            photos.removeAll { $0 == i.photo }
        case .wrongRecord:
            let id = String(i.record.dropFirst(2))
            if i.record.hasPrefix("s:") { stash.removeAll { $0 == id } } else { pdb.removeAll { $0 == id } }
            if !notHer.contains(i.record) { notHer.append(i.record) }
            let keep = Set(recs.filter { $0.ok && $0.tag != i.record }.flatMap(\.images))
            let bad = Set(recs.first { $0.tag == i.record }?.images ?? [])
            photos.removeAll { (bad.contains($0) || src[$0] == i.record) && !keep.contains($0) }
        case .autoAdded, .weakRecord, .nameClash, .mergedRecord, .careerSource:
            continue
        }
    }
    src = src.filter { photos.contains($0.key) }
    var ch: JSONObject = [:]
    if stash != p.stashIds {
        ch["stashIds"] = .array(stash.map { .string($0) })
        ch["stashId"] = .string(stash.first ?? "")
    }
    if pdb != p.pdbIds {
        ch["pdbIds"] = .array(pdb.map { .string($0) })
        ch["pdbId"] = .string(pdb.first ?? "")
    }
    if notHer != p.strings("notHer") { ch["notHer"] = .array(notHer.map { .string($0) }) }
    if photos.isEmpty {
        let tmp = Performer(p.raw.merging(ch) { _, b in b })
        photos = verifiedPhotos(tmp).filter { $0.hasPrefix("https://") }
    }
    if photos != p.photos {
        ch["photos"] = .array(photos.map { .string($0) })
        if !photos.contains(p.thumb) || p.thumb.isEmpty { ch["thumb"] = .string(photos.first ?? "") }
        if p.raw["photoSrc"] != nil { ch["photoSrc"] = .object(src.mapValues { .string($0) }) }
    }
    return ch.isEmpty ? nil : p.with(ch)
}

/// «خلّها»: ما تطلع هذي الملاحظة مرة ثانية.
public func keepReview(_ p: Performer, _ issues: [ReviewIssue]) -> Performer {
    var ok = p.strings("reviewOk")
    for i in issues where i.performerId == p.id && !ok.contains(i.key) { ok.append(i.key) }
    return p.with(["reviewOk": .array(ok.suffix(200).map { .string($0) })])
}

/// يرجّع صورها من سجلها المؤكد (صورك من المعرض تبقى). nil إن ما عندنا فحص أو ما فيه صور مؤكدة.
public func refetchVerified(_ p: Performer) -> Performer? {
    let v = verifiedPhotos(p)
    guard v.contains(where: { $0.hasPrefix("https://") }) else { return nil }
    var ch: JSONObject = ["photos": .array(v.map { .string($0) })]
    if !v.contains(p.thumb) || p.thumb.isEmpty { ch["thumb"] = .string(v.first ?? "") }
    if p.raw["photoSrc"] != nil { ch["photoSrc"] = .object(p.photoSources.filter { v.contains($0.key) }.mapValues { .string($0) }) }
    return p.with(ch)
}

/// يسجّل من أي سجل جات كل صورة جديدة (ما يغيّر الموجود).
public func notePhotoSources(_ p: Performer, _ map: [String: String]) -> JSONValue? {
    var src = p.photoSources
    for (u, t) in map where src[u] == nil && p.photos.contains(u) { src[u] = t }
    return src.isEmpty ? nil : .object(src.mapValues { .string($0) })
}
