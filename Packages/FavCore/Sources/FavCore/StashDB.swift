import Foundation

// «اكتشف» من StashDB: مسارات مبنية على ذوقك (فلاتر queryPerformers)، صفحات متتالية بين التحديثات،
// ووسوم/استوديوهات مشاهد المرشحة. قيم الفلاتر تُكتب حرفيًا من قوائم ثابتة (enum) أو أرقام وتواريخ نبنيها نحن —
// لا نص حر داخل الاستعلام. بوابة +18 محلية على كل نتيجة (discoverCandidate) مهما قال الخادم.

/// مسار جلب واحد: فلتر + ترتيب + حد للصفحات (المؤشر يُحفظ في التطبيق ويتقدم كل تحديث).
public struct DiscoverLane: Sendable, Hashable {
    public let id: String
    public let filter: String
    public let sort: String
    public let lane: String
    public let maxPages: Int
    public init(id: String, filter: String, sort: String, lane: String, maxPages: Int) {
        self.id = id; self.filter = filter; self.sort = sort; self.lane = lane; self.maxPages = maxPages
    }
}

extension StashDB {
    static let hairValues: Set<String> = ["BLONDE", "BRUNETTE", "BLACK", "RED", "AUBURN", "GREY", "BALD", "VARIOUS", "WHITE", "OTHER"]
    static let ethnicityValues: Set<String> = ["CAUCASIAN", "BLACK", "ASIAN", "INDIAN", "LATIN", "MIDDLE_EASTERN", "MIXED", "OTHER"]
    static let breastValues: Set<String> = ["NATURAL", "FAKE"]
    static let sortValues: Set<String> = ["POPULARITY", "DEBUT", "SCENE_COUNT", "CREATED_AT", "BIRTHDATE", "LAST_SCENE"]

    /// الحقول: الكاملة + استوديوهاتها (PerformerStudio) ثم الكاملة ثم الأساسية إن رفضها الخادم.
    static var discoverFieldSets: [String] { [perfFull + " studios{scene_count studio{id name}}", perfFull, perfBasic] }

    /// تاريخ قبل 22 سنة بالضبط (YYYY-MM-DD): مواليد بعده أعمارهن 21 أو أقل. العمر الحقيقي يُتحقق محليًا.
    public static func youngCutoff(_ now: Date = Date()) -> String {
        let t = ymd(now)
        let d = (t.1 == 2 && t.2 == 29) ? 28 : t.2
        return String(format: "%04d-%02d-%02d", t.0 - 22, t.1, d)
    }

    static func validId(_ s: String) -> Bool { s.range(of: #"^[0-9A-Za-z-]{8,64}$"#, options: .regularExpression) != nil }

    /// المسارات حسب ذوقك: أقوى شعر/عرق/صدر تحبه، أقوى استوديوهين، 18–21، والأشهر.
    /// [studioIds]: اسم الاستوديو المطبّع ⇒ معرّفه في StashDB (يُحل مرة ويُحفظ).
    public static func discoverLanes(_ m: TasteModel, studioIds: [String: String] = [:], now: Date = Date()) -> [DiscoverLane] {
        var out: [DiscoverLane] = []
        var taste: [String] = []
        var tasteId: [String] = []
        if let h = m.topByField["hair_color"], h.weight >= 0.3, let v = h.key.split(separator: "=").last.map(String.init), hairValues.contains(v) {
            taste.append("hair_color:{value:\(v),modifier:EQUALS}"); tasteId.append("h" + v)
        }
        if let e = m.topByField["ethnicity"], e.weight >= 0.3, let v = e.key.split(separator: "=").last.map(String.init), ethnicityValues.contains(v) {
            taste.append("ethnicity:\(v)"); tasteId.append("e" + v)
        }
        if let b = m.topByField["breast_type"], b.weight >= 0.4, let v = b.key.split(separator: "=").last.map(String.init), breastValues.contains(v) {
            taste.append("breast_type:{value:\(v),modifier:EQUALS}"); tasteId.append("b" + v)
        }
        let young = "birthdate:{value:\"\(youngCutoff(now))\",modifier:GREATER_THAN},age:{value:17,modifier:GREATER_THAN}"
        if !taste.isEmpty {
            out.append(DiscoverLane(id: "taste:" + tasteId.joined(separator: "|"), filter: "gender:FEMALE," + taste.joined(separator: ","), sort: "POPULARITY", lane: "taste", maxPages: 6))
            out.append(DiscoverLane(id: "tastenew:" + tasteId.joined(separator: "|"), filter: "gender:FEMALE," + taste.joined(separator: ","), sort: "DEBUT", lane: "taste", maxPages: 3))
            // 18–21 بذوقك (الشعر/العرق فقط — كي لا يضيق جدًا)
            let narrow = taste.filter { !$0.hasPrefix("breast_type") }
            if !narrow.isEmpty { out.append(DiscoverLane(id: "youngtaste:" + tasteId.joined(separator: "|"), filter: "gender:FEMALE," + young + "," + narrow.joined(separator: ","), sort: "POPULARITY", lane: "young", maxPages: 3)) }
        }
        out.append(DiscoverLane(id: "young", filter: "gender:FEMALE," + young, sort: "POPULARITY", lane: "young", maxPages: 5))
        let studios = m.likes.filter { $0.field == "st" }.prefix(2)
        for s in studios {
            guard let id = studioIds[s.key], validId(id) else { continue }
            out.append(DiscoverLane(id: "studio:" + id, filter: "gender:FEMALE,studio_id:\"\(id)\"", sort: "POPULARITY", lane: "studio", maxPages: 4))
        }
        out.append(DiscoverLane(id: "popular", filter: "gender:FEMALE", sort: "POPULARITY", lane: "popular", maxPages: 10))
        return out
    }

    /// صفحة من مسار (أعلى 40). الحقول الأغنى أولًا ثم الأبسط إن رفضها الخادم (خطأ استعلام).
    public static func lanePage(_ l: DiscoverLane, page: Int, perPage: Int = 40) async throws -> [JSONObject] {
        let sort = sortValues.contains(l.sort) ? l.sort : "POPULARITY"
        let p = max(1, min(50, page)), pp = max(1, min(60, perPage))
        let sets = discoverFieldSets
        for (i, fields) in sets.enumerated() {
            do {
                let d = try await q("query{queryPerformers(input:{\(l.filter),sort:\(sort),direction:DESC,page:\(p),per_page:\(pp)}){performers{\(fields)}}}")
                return (d["queryPerformers"]?["performers"]?.array ?? []).compactMap { $0.object }
            } catch let e as SourceError {
                if e.status != -1 || i == sets.count - 1 { throw e }
            }
        }
        return []
    }

    /// معرّف استوديو بالاسم (مطابقة الاسم المطبّع أولًا).
    public static func studioId(named name: String) async -> String? {
        guard let d = try? await q("query($n:String!){queryStudios(input:{name:$n,per_page:5}){studios{id name}}}", ["n": .string(name)]) else { return nil }
        let list = (d["queryStudios"]?["studios"]?.array ?? []).compactMap { $0.object }
        let hit = list.first { norm($0["name"]?.text ?? "") == norm(name) }
        guard let id = hit?["id"]?.text, validId(id) else { return nil }
        return id
    }

    /// ملخص مشاهدها الأخيرة: أكثر الوسوم والاستوديوهات (لأسباب مثل «تقيّم أعمال X عالي»). مشهد فيه قاصر لا يُحسب.
    public static func sceneSummary(_ performerId: String) async -> (tags: [String], studios: [String])? {
        guard validId(performerId) else { return nil }
        let qs = "query($id:ID!){queryScenes(input:{performers:{value:[$id],modifier:INCLUDES},sort:DATE,direction:DESC,per_page:40}){scenes{studio{name} tags{name} performers{performer{birth_date}}}}}"
        guard let d = try? await q(qs, ["id": .string(performerId)]) else { return nil }
        var tags: [String: Int] = [:], studios: [String: Int] = [:], label: [String: String] = [:]
        for s in (d["queryScenes"]?["scenes"]?.array ?? []).compactMap({ $0.object }) {
            let ps = (s["performers"]?.array ?? []).compactMap { $0["performer"]?.object }
            if ps.contains(where: { p in let b = p["birth_date"]?.text ?? ""; return !b.isEmpty && !adultOk(["birth": .string(b)]) }) { continue }
            if let n = s["studio"]?["name"]?.text, !n.isEmpty { studios[norm(n), default: 0] += 1; label["s" + norm(n)] = n }
            for t in (s["tags"]?.array ?? []).compactMap({ $0["name"]?.text }) where !t.isEmpty { tags[norm(t), default: 0] += 1; label["t" + norm(t)] = t }
        }
        func top(_ m: [String: Int], _ pre: String, _ k: Int) -> [String] {
            m.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(k).compactMap { label[pre + $0.key] }
        }
        return (top(tags, "t", 12), top(studios, "s", 6))
    }
}

/// سجل StashDB ⇒ مرشحة، بعد البوابة: أنثى (أو بلا جنس محدد)، تاريخ ميلاد يؤكد 18+، ليست يابانية.
public func discoverCandidate(_ p: JSONObject, lane: String, seed: String? = nil, now: Date = Date()) -> RecCand? {
    if let g = p["gender"]?.string, g != "FEMALE" { return nil }
    let birth = p["birth_date"]?.text ?? ""
    guard adultOk(["birth": .string(birth)], now: now) else { return nil }
    guard let id = p["id"]?.text, !id.isEmpty, let name = p["name"]?.text, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    let country = (p["country"]?.text ?? "").trimmingCharacters(in: .whitespaces)
    if country.uppercased() == "JP" || looksJapanese(name) { return nil }
    if (p["aliases"]?.array ?? []).contains(where: { looksJapanese($0.text) }) { return nil }
    var c = RecCand(id: id, name: name, birth: birth, country: country, image: bestImage(p["images"]),
                    careerStart: p["career_start_year"]?.int, scenes: p["scene_count"]?.int)
    c.lanes.insert(lane)
    if let s = seed { c.withSeeds.insert(s) }
    return c
}
