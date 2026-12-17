import Foundation

/// «آخر الأخبار»: أخبار ومعلومات عن ممثلاتك — لا قوائم أعمال (تلك في «الأعمال»).
/// المصدر: تغيّر ملفها الرسمي في StashDB/ThePornDB بين تحديث وآخر، ومراحل مسيرتها، وأعياد الميلاد. لا شيء مخترع.
public struct NewsItem: Identifiable, Sendable {
    public enum Kind: String, Sendable { case career, name, look, photos, milestone, birthday, info, press }
    public let kind: Kind
    /// تاريخ الخبر yyyy-mm-dd (تاريخ اكتشاف التغيير، أو عيد الميلاد).
    public let date: String
    public let performerId: String
    public let name: String
    public let text: String
    public let image: String
    /// أخبار الصحافة: رابط الخبر الأصلي، اسم المصدر، وتصنيفه (مقابلة، جوائز…).
    public var url = ""
    public var source = ""
    public var category = ""
    public var id: String { "\(kind.rawValue)|\(performerId)|\(date)|\(text)" }
}

/// لقطة مختصرة من ملفها الرسمي (بصيغة StashDB) للمقارنة بين التحديثات.
public func profileSnapshot(_ d: JSONObject, images: Int) -> JSONObject {
    func s(_ k: String) -> JSONValue { .string((d[k]?.text ?? "").trimmingCharacters(in: .whitespaces)) }
    let aliases = (d["aliases"]?.array?.compactMap { $0.string } ?? (d["aliases"]?.text ?? "").components(separatedBy: ","))
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return ["name": s("name"), "aliases": .array(Set(aliases.map(norm)).sorted().map { .string($0) }), "aliasesRaw": .array(aliases.map { .string($0) }),
            "country": s("country"), "start": s("career_start_year"), "end": s("career_end_year"), "hair": s("hair_color"), "eyes": s("eye_color"),
            "breast": s("breast_type"), "cup": s("cup_size"), "height": s("height"),
            "tattoos": .int(Int64(d["tattoos"]?.array?.count ?? -1)), "piercings": .int(Int64(d["piercings"]?.array?.count ?? -1)),
            "images": .int(Int64(images))]
}

/// ما تغيّر بين لقطتين ⇒ أخبار مفهومة. قيمة فارغة في الجديدة لا تُعد تغييرًا (نقص بيانات ≠ خبر).
public func profileChanges(old o: JSONObject, new n: JSONObject) -> [(NewsItem.Kind, String)] {
    var out: [(NewsItem.Kind, String)] = []
    func t(_ x: JSONObject, _ k: String) -> String { x[k]?.text ?? "" }
    func changed(_ k: String) -> Bool { !t(n, k).isEmpty && !t(o, k).isEmpty && t(n, k) != t(o, k) }
    // المسيرة
    if t(o, "end").isEmpty && !t(n, "end").isEmpty { out.append((.career, "أعلنت اعتزالها (\(t(n, "end")))")) }
    else if !t(o, "end").isEmpty && t(n, "end").isEmpty && !t(n, "start").isEmpty { out.append((.career, "عادت للعمل بعد الاعتزال")) }
    if t(o, "start").isEmpty && !t(n, "start").isEmpty { out.append((.info, "بداية مسيرتها: \(t(n, "start"))")) }
    // الاسم والأسماء الفنية
    if changed("name") { out.append((.name, "تغيّر اسمها إلى \(t(n, "name"))")) }
    let oldA = Set((o["aliases"]?.array ?? []).compactMap { $0.string })
    let raw = (n["aliasesRaw"]?.array ?? []).compactMap { $0.string }
    let added = raw.filter { !oldA.contains(norm($0)) && norm($0) != norm(t(n, "name")) }
    if !added.isEmpty && o["aliases"] != nil {
        out.append((.name, "اسم فني جديد: \(added.prefix(3).joined(separator: "، "))"))
    }
    // المظهر (بيانات موثّقة فقط)
    if changed("hair") { out.append((.look, "لون شعرها الآن: \(attrLabel("hair_color", t(n, "hair")))")) }
    if changed("breast") { out.append((.look, "تحديث في بياناتها: \(attrLabel("breast_type", t(n, "breast")))")) }
    if changed("cup") || changed("height") { out.append((.look, "تحديث قياساتها\(changed("height") ? " (الطول \(t(n, "height")) سم)" : "")")) }
    let ot = o["tattoos"]?.int ?? -1, nt = n["tattoos"]?.int ?? -1
    if ot >= 0 && nt > ot { out.append((.look, nt - ot == 1 ? "وشم جديد" : "\(nt - ot) وشوم جديدة")) }
    let op = o["piercings"]?.int ?? -1, np = n["piercings"]?.int ?? -1
    if op >= 0 && np > op { out.append((.look, "ثقب جديد")) }
    if changed("country") { out.append((.info, "تحديث بلدها: \(t(n, "country"))")) }
    // الصور
    let oi = o["images"]?.int ?? 0, ni = n["images"]?.int ?? 0
    if oi > 0 && ni > oi { out.append((.photos, "\(ni - oi) صورة رسمية جديدة في المصادر")) }
    return out
}

/// مراحل عدد الأعمال: عبرت 50/100/150/200/300/400/500/750/1000.
public func worksMilestone(before: Int, after: Int) -> Int? {
    [50, 100, 150, 200, 300, 400, 500, 750, 1000].last { before < $0 && after >= $0 }
}

/// إدخال في سجل الأخبار (kv: news_log).
public func newsLogEntry(performerId: String, kind: NewsItem.Kind, text: String, now: Date = Date(), at: String? = nil, url: String = "", source: String = "", category: String = "") -> JSONObject {
    var o: JSONObject = ["at": .string(at ?? todayStr(now)), "p": .string(performerId), "kind": .string(kind.rawValue), "txt": .string(text)]
    if !url.isEmpty { o["u"] = .string(url) }
    if !source.isEmpty { o["src"] = .string(source) }
    if !category.isEmpty { o["cat"] = .string(category) }
    return o
}

/// يبني الأخبار من السجل (آخر [days] يومًا) + أعياد الميلاد القريبة. القاصر لا تظهر أبدًا.
public func newsFeed(lib: [Performer], log: [JSONObject], now: Date = Date(), days: Int = 90) -> [NewsItem] {
    let following = lib.filter { !$0.isMinor && ($0.fav || $0.rating >= 3.5) }
    let byId = Dictionary(following.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let since = todayStr(gregorian.date(byAdding: .day, value: -days, to: now) ?? now)
    var out: [NewsItem] = []
    var seen = Set<String>()
    for e in log.reversed() {
        guard let pid = e["p"]?.string, let p = byId[pid], let at = e["at"]?.string, at >= since,
              let k = e["kind"]?.string.flatMap(NewsItem.Kind.init(rawValue:)), let txt = e["txt"]?.string, !txt.isEmpty else { continue }
        var item = NewsItem(kind: k, date: at, performerId: pid, name: p.name, text: txt, image: p.cover)
        item.url = e["u"]?.string ?? ""; item.source = e["src"]?.string ?? ""; item.category = e["cat"]?.string ?? ""
        if k == .press {
            let lower = txt.lowercased()
            let release = ["new scene", "latest scene", "new release", "new video", "new movie", "scene debut", "drops new", "stars in", "new title"]
            if release.contains(where: { lower.contains($0) }) && !["award", "interview", "career"].contains(item.category) { continue }
            if !seen.insert("press|" + pid + "|" + pressKey(txt)).inserted { continue }
        }
        if seen.insert(item.id).inserted { out.append(item) }
    }
    for (p, inDays, age) in upcomingBirthdays(following, days: 7, now: now) {
        let d = todayStr(gregorian.date(byAdding: .day, value: inDays, to: now) ?? now)
        out.append(NewsItem(kind: .birthday, date: d, performerId: p.id, name: p.name,
                            text: inDays == 0 ? "عيد ميلادها اليوم، تكمل \(age)" : "عيد ميلادها بعد \(inDays) \(inDays == 1 ? "يوم" : "أيام") — تكمل \(age)", image: p.cover))
    }
    return out.sorted { $0.date > $1.date }
}

/// إبقاء آخر [max] إدخال في سجل الأخبار.
public func trimNewsLog(_ log: [JSONObject], max: Int = 600) -> [JSONObject] { log.count > max ? Array(log.suffix(max)) : log }
