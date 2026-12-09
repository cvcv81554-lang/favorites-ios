import Foundation

/// روابطها الرسمية (حساباتها ومواقعها) من StashDB وThePornDB — https فقط، بلا تكرار. كل عنصر: {n: الاسم، u: الرابط}.
public func officialLinks(stash: JSONObject?, tpdb: JSONObject?) -> [JSONObject] {
    var out: [JSONObject] = [], seen = Set<String>()
    func add(_ name: String, _ v: JSONValue?) {
        guard let v, safeHttps(v), let u = URL(string: v.text), let h = u.host?.lowercased() else { return }
        let key = h.replacingOccurrences(of: "www.", with: "") + u.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard seen.insert(key).inserted else { return }
        let n = name.isEmpty ? h.replacingOccurrences(of: "www.", with: "") : name
        out.append(["n": .string(n), "u": .string(v.text)])
    }
    for x in (stash?["urls"]?.array ?? []).compactMap({ $0.object }) {
        add(x["site"]?["name"]?.text ?? x["type"]?.text.capitalized ?? "", x["url"])
    }
    let ex = tpdb?["extras"]?.object ?? [:]
    for src in [ex["links"], tpdb?["links"]] {
        if let o = src?.object { for (k, v) in o.sorted(by: { $0.key < $1.key }) { add(k, v) } }
        else if let a = src?.array { for x in a { if let o = x.object { add(o["name"]?.text ?? o["site"]?.text ?? "", o["url"]) } else { add("", x) } } }
    }
    return out
}

/// حقائق موثّقة من ملفها (بصيغة StashDB) للعرض: (العنوان، القيمة). الحقول الفارغة لا تظهر.
public func officialFacts(_ d: JSONObject) -> [(String, String)] {
    var out: [(String, String)] = []
    func cat(_ label: String, _ k: String) { if let v = d[k]?.string, !v.isEmpty, v != "NA" { out.append((label, attrLabel(k, v))) } }
    cat("العرق", "ethnicity"); cat("الشعر", "hair_color"); cat("العيون", "eye_color")
    if let h = d["height"]?.number, h > 0 { out.append(("الطول", "\(Int(h)) سم")) }
    let band = d["band_size"]?.int.map { "\($0)" } ?? "", cup = d["cup_size"]?.text ?? ""
    let w = d["waist_size"]?.int.map { "\($0)" } ?? "", hp = d["hip_size"]?.int.map { "\($0)" } ?? ""
    if !(band + cup).isEmpty || !w.isEmpty || !hp.isEmpty { out.append(("القياسات", [band + cup, w, hp].map { $0.isEmpty ? "?" : $0 }.joined(separator: "-"))) }
    cat("الصدر", "breast_type")
    func marks(_ k: String) -> String? {
        guard let a = d[k]?.array else { return nil }
        if a.isEmpty { return "لا" }
        let l = a.compactMap { x -> String? in let loc = x["location"]?.text ?? "", ds = x["description"]?.text ?? ""; let s = [loc, ds].filter { !$0.isEmpty }.joined(separator: ": "); return s.isEmpty ? nil : s }
        return l.isEmpty ? "\(a.count)" : l.prefix(6).joined(separator: "، ")
    }
    if let t = marks("tattoos") { out.append(("الوشوم", t)) }
    if let p = marks("piercings") { out.append(("الثقوب", p)) }
    if let s = careerStatus(d) { out.append(("المسيرة", s)) }
    return out
}

/// حالتها: نشطة منذ… / معتزلة منذ… (من سنوات المسيرة الموثّقة فقط).
public func careerStatus(_ d: JSONObject, now: Date = Date()) -> String? {
    let s = d["career_start_year"]?.int, e = d["career_end_year"]?.int
    if let e, e > 0 { return s.map { "معتزلة (\($0)–\(e))" } ?? "معتزلة منذ \(e)" }
    // بلا سنة نهاية لا نستطيع القول إنها «نشطة» (StashDB كثيرًا لا يحدّث النهاية) — الحالة الفعلية تُحسب من تواريخ أعمالها
    if let s, s > 0 { return "بدأت \(s)" }
    return nil
}

/// من عملت معهن من مكتبتك (عدد الأعمال المشتركة)، الأكثر أولًا.
public func coStarsInLibrary(_ id: String, works: [WorkGroup]) -> [(Performer, Int)] {
    var c: [String: (Performer, Int)] = [:]
    for g in works where g.who.contains(where: { $0.id == id }) {
        for p in g.who where p.id != id { c[p.id] = (p, (c[p.id]?.1 ?? 0) + 1) }
    }
    return c.values.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
}
