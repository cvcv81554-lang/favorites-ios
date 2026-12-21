import Foundation

/// مجموعات التكرار المحتمل: نفس الاسم (بعد التطبيع، أو اسم أحدهما ضمن أسماء الأخرى الفنية) أو معرّف مصدر مشترك.
public func duplicateGroups(_ lib: [Performer]) -> [[Performer]] {
    var parent = Array(lib.indices)
    func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
    func unite(_ a: Int, _ b: Int) { let x = find(a), y = find(b); if x != y { parent[y] = x } }
    var byKey: [String: Int] = [:]
    for (i, p) in lib.enumerated() {
        var keys = ["n:" + norm(p.name)]
        keys += p.stashIds.map { "s:" + $0 } + p.pdbIds.map { "t:" + $0 }
        // سجلها اندمج في StashDB مع سجل ممثلة ثانية عندك ⇒ غالبًا نفس الشخص
        keys += (p.raw["photoCheck"]?["moved"]?.array ?? []).compactMap { m in m["to"]?.string.map { "s:" + $0 } }
        for k in keys where k.count > 2 { if let j = byKey[k] { unite(i, j) } else { byKey[k] = i } }
    }
    for (i, p) in lib.enumerated() {
        for a in p.aliases.components(separatedBy: ",").map({ norm($0) }) where a.count >= 4 { if let j = byKey["n:" + a], j != i { unite(i, j) } }
    }
    var groups: [Int: [Performer]] = [:]
    for i in lib.indices { groups[find(i), default: []].append(lib[i]) }
    return groups.values.filter { $0.count > 1 }.map { g in g.sorted { richness($0) > richness($1) } }.sorted { $0[0].name < $1[0].name }
}

/// كمية البيانات في السجل (لاختيار السجل الأساسي عند الدمج).
public func richness(_ p: Performer) -> Int { p.raw.count + p.works.count + p.photos.count * 2 + (p.rating > 0 ? 5 : 0) }

/// دمج سجلين لنفس الممثلة بلا فقد: يبقى معرّف [a]، وتُكمَّل حقوله الفارغة من [b]، وتُجمع الأعمال والصور والمعرّفات والقوائم.
/// يرفض الدمج إن كانت أي منهما قاصرًا (بوابة +18).
public func mergePerformers(_ a: Performer, _ b: Performer) -> Performer? {
    guard !a.isMinor, !b.isMinor else { return nil }
    var r = a.raw
    for (k, v) in b.raw where k != "id" {
        let cur = r[k]
        if cur == nil || cur == .null || (cur?.text ?? "").isEmpty && cur?.array == nil && cur?.object == nil { r[k] = v }
    }
    func strings(_ k: String) -> [String] { (a.raw[k]?.array ?? []).compactMap { $0.string } + (b.raw[k]?.array ?? []).compactMap { $0.string } }
    func uniq(_ l: [String]) -> [String] { var s = Set<String>(); return l.filter { !$0.isEmpty && s.insert($0).inserted } }
    for k in ["photos", "lists", "stashIds", "pdbIds", "tags"] where a.raw[k] != nil || b.raw[k] != nil {
        var l = uniq(strings(k)); if k == "photos" { l = Array(l.prefix(60)) }
        r[k] = .array(l.map { .string($0) })
    }
    // مراجعة البيانات: قوائم الوسوم تتجمع، ومصدر الصور يتكامل (الموجود في a يبقى)
    for k in ["notHer", "herIds", "reviewOk"] where a.raw[k] != nil || b.raw[k] != nil { r[k] = .array(uniq(strings(k)).map { .string($0) }) }
    if a.raw["photoSrc"] != nil || b.raw["photoSrc"] != nil {
        let src = b.photoSources.merging(a.photoSources) { _, y in y }
        r["photoSrc"] = .object(src.mapValues { .string($0) })
    }
    if let x = a.raw["stashMerged"]?.object, let y = b.raw["stashMerged"]?.object { r["stashMerged"] = .object(x.merging(y) { v, _ in v }) }
    r["stashIds"] = .array(uniq(a.stashIds + b.stashIds).map { .string($0) })
    r["pdbIds"] = .array(uniq(a.pdbIds + b.pdbIds).map { .string($0) })
    r["works"] = .array(mergeWorks(a.works, b.works).list.map { .object($0) })
    // التقييم ومعاييره وسجله من نفس السجل (كان التقييم = الأعلى والمعايير من a، فيطلع تقييم ما يطابق معاييره):
    // الأحدث تعديلًا، وإلا اللي فيه معايير، وإلا الأعلى نجومًا.
    let rs: Performer = {
        if a.ratingUpdated != b.ratingUpdated { return a.ratingUpdated > b.ratingUpdated ? a : b }
        if a.criteriaValues.isEmpty != b.criteriaValues.isEmpty { return a.criteriaValues.isEmpty ? b : a }
        return b.rating > a.rating ? b : a
    }()
    for k in ["criteria", "bodyD", "rmanual", "ratingUpdated"] { r[k] = rs.raw[k] }
    r["rating"] = rs.rating > 0 ? .double(rs.rating) : .null
    let other = rs.id == a.id ? b : a
    // السجلين يتجمعون (حسب الوقت، لين 60)، والملاحظات الناقصة تكتمل من الثاني
    let hist = (rs.ratingHistory + other.ratingHistory).sorted { $0.t < $1.t }.suffix(ratingHistoryCap)
    r["rhist"] = hist.isEmpty ? nil : .array(hist.map(\.json))
    let notes = other.criterionNotes.merging(rs.criterionNotes) { _, x in x }
    r["cnotes"] = notes.isEmpty ? nil : .object(notes.mapValues { .string($0) })
    // الفترات: الاثنين، ولو نفس الفترة الأحدث تفوز
    var eras: [String: EraRating] = [:]
    for e in a.eras + b.eras { if let o = eras[e.id], o.t >= e.t { continue }; eras[e.id] = e }
    r["eras"] = eras.isEmpty ? nil : .array(eras.values.sorted { $0.from < $1.from }.map(\.json))
    // التثبيتات والاستبعادات من الاثنين
    let fa = a.mediaFeedback, fb = b.mediaFeedback
    var f = fa
    for (k, ids) in fb.pins { for id in ids { f.pin(id, k) } }
    for (id, why) in fb.excluded where f.excluded[id] == nil { f.excluded[id] = why }
    for (k, ids) in fb.excludedFrom { f.excludedFrom[k] = Array(Set((f.excludedFrom[k] ?? []) + ids)).sorted() }
    f.hashes = Array(Set(f.hashes + fb.hashes)).sorted(); f.confirmed = Array(Set(f.confirmed + fb.confirmed)).sorted()
    r["rmedia"] = f.isEmpty ? nil : f.json
    r["fav"] = .bool(a.fav || b.fav)
    r["views"] = .int(Int64(a.views + b.views))
    if a.raw["elo"] != nil || b.raw["elo"] != nil { r["elo"] = .double(max(a.elo, b.elo)) }
    var al = a.aliases.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    for x in [b.name] + b.aliases.components(separatedBy: ",").map({ $0.trimmingCharacters(in: .whitespaces) })
    where !x.isEmpty && norm(x) != norm(a.name) && !al.contains(where: { norm($0) == norm(x) }) { al.append(x) }
    r["aliases"] = .string(al.joined(separator: ", "))
    let na = a.notes.trimmingCharacters(in: .whitespacesAndNewlines), nb = b.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    if !nb.isEmpty && na != nb { r["notes"] = .string(na.isEmpty ? nb : na + "\n—\n" + nb) }
    if a.added > 0 && b.added > 0 { r["added"] = .double(Double(min(a.added, b.added))) }
    let merged = Performer(r)
    return merged.isMinor ? nil : merged
}

/// وقت تعديل جاي من التلفزيون (ملي ثانية): ساعة التلفزيون ممكن تكون غلط (قبل 2020 أول ما يشتغل، أو متقدمة).
/// غير المعقول أو المستقبلي ⇒ الآن — وإلا ينرفض تقييم جديد كأنه قديم، أو يغلب كل تعديل بعده.
public func saneEditTime(_ ts: Int64, now: Date = Date()) -> Int64 {
    let n = Int64(now.timeIntervalSince1970 * 1000)
    return ts < 1_577_836_800_000 || ts > n ? n : ts
}
