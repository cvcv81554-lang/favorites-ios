import Foundation
import FavCore

// «بصمة الملف» (OSHASH ← StashDB) + المطابقة بالمدة + وسيط محلي للروابط اللي تحتاج بيانات خاصة.

// MARK: البصمة

struct SceneMatch: Codable {
    var sceneId: String
    var title: String
    var date: String
    var studio: String
    var image: String
    var duration: Int
    var performers: [String]          // معرفات مكتبتك
    var unknown: [String]             // أسماء مو في مكتبتك
    var work: JSONObject
}

@MainActor enum Fingerprint {
    private static var cache: [String: SceneMatch] = WatchFiles.read("fingerprints.json", [String: SceneMatch].self) ?? [:]
    private static var tried: Set<String> = []
    static func match(_ itemKey: String) -> SceneMatch? { cache[itemKey] }

    /// يحسب بصمة الملف من الرابط بطلبين صغار (أول وآخر 64KB) بدون تنزيل العمل.
    nonisolated static func compute(_ url: String, headers: [String: String]) async -> String? {
        guard let u = URL(string: url) else { return nil }
        func get(_ range: String) async -> (Data, HTTPURLResponse)? {
            var r = URLRequest(url: u, timeoutInterval: 15)
            r.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            guard let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse, h.statusCode == 206 else { return nil }
            return (d, h)
        }
        guard let first = await get("0-65535") else { return nil }
        guard let cr = first.1.value(forHTTPHeaderField: "Content-Range"), let total = cr.split(separator: "/").last.flatMap({ UInt64($0) }), total > 131072 else { return nil }
        guard let last = await get("\(total - 65536)-\(total - 1)") else { return nil }
        return oshash(size: total, head: first.0, tail: last.0)
    }

    /// يسأل StashDB عن صاحب البصمة، ويربط النتيجة بمكتبتك.
    static func identify(_ item: WatchItem, url: String, headers: [String: String], _ m: AppModel) async -> SceneMatch? {
        if let c = cache[item.key] { return c }
        guard !tried.contains(item.key), !Net.shared.keys(.stash).isEmpty else { return nil }
        tried.insert(item.key)
        guard let h = await compute(url, headers: headers) else { return nil }
        let fields = "id title release_date duration studio{name} images{url width height} performers{performer{id name gender}}"
        let fieldsOld = "id title date duration studio{name} images{url width height} performers{performer{id name gender}}"
        var scene: JSONObject?
        let queries = [
            "query($h:String!){findSceneByFingerprint(fingerprint:{hash:$h,algorithm:OSHASH}){\(fields)}}",
            "query($h:String!){findSceneByFingerprint(fingerprint:{hash:$h,algorithm:OSHASH}){\(fieldsOld)}}",
            "query($h:String!){findScenesByFullFingerprints(fingerprints:[{hash:$h,algorithm:OSHASH}]){\(fields)}}",
        ]
        for q in queries {
            guard let d = try? await StashDB.q(q, ["h": .string(h)]) else { continue }
            scene = (d["findSceneByFingerprint"] ?? d["findScenesByFullFingerprints"])?.array?.first?.object
            break
        }
        guard let s = scene, let sid = s["id"]?.text else { return nil }
        var mine: [String] = [], unknown: [String] = []
        for pv in s["performers"]?.array ?? [] {
            guard let p = pv["performer"], let pid = p["id"]?.text else { continue }
            if p["gender"]?.string == "MALE" { continue }
            // 18+: القاصر ما تنربط أبدًا
            if let lp = m.performers.first(where: { $0.stashIds.contains(pid) }) { if !lp.isMinor { mine.append(lp.id) } } else { unknown.append(p["name"]?.text ?? "") }
        }
        let date = (s["release_date"] ?? s["date"])?.text ?? ""
        let img = bestImage(s["images"], wide: true)
        var w: JSONObject = ["t": .string((s["title"]?.text ?? "").trimmingCharacters(in: .whitespaces)), "s": .string(s["studio"]?["name"]?.text ?? ""),
                             "u": .string("https://stashdb.org/scenes/\(sid)"), "is": .string(sid), "src": .string("watch")]
        for (k, v) in ydOf(date) { w[k] = .string(v) }
        var du = 0
        if let x = s["duration"]?.number { du = Int((x > 180 ? x / 60 : x).rounded()); w["du"] = .int(Int64(du)) }
        if !img.isEmpty { w["p"] = .string(img) }
        let res = SceneMatch(sceneId: sid, title: w["t"]?.text ?? "", date: date, studio: w["s"]?.text ?? "", image: img, duration: du,
                             performers: mine, unknown: unknown.filter { !$0.isEmpty }, work: w)
        cache[item.key] = res
        WatchFiles.write("fingerprints.json", cache)
        DiagLog.shared.info("Fingerprint: matched scene (\(mine.count) mine, \(unknown.count) new)")
        return res
    }

    /// عمل مكتبتك اللي له نفس معرّف StashDB.
    static func libraryWork(sceneId: String, _ m: AppModel) -> FavCore.WorkGroup? {
        for g in m.works {
            for r in g.refs {
                guard let p = m.performers.first(where: { $0.id == r.performerId }), r.index < p.works.count else { continue }
                if p.works[r.index]["is"]?.text == sceneId { return g }
            }
        }
        return nil
    }

    /// يحدّث العنصر ببيانات المشهد الرسمية ويربطه بمكتبتك (ويحفظ الربط للمرات الجاية).
    static func enrich(_ item: WatchItem, _ s: SceneMatch, _ m: AppModel) async -> WatchItem {
        var it = item
        for p in s.performers where !it.performerIds.contains(p) { it.performerIds.append(p) }
        if !s.title.isEmpty { it.title = s.title }
        if !s.date.isEmpty { it.date = s.date }
        if !s.studio.isEmpty { it.studio = s.studio }
        if s.image.hasPrefix("https://") { it.poster = s.image }
        let g = libraryWork(sceneId: s.sceneId, m)
            ?? matchLibraryWork(title: s.title, date: s.date, performerIds: it.performerIds, works: it.performerIds.flatMap { WatchIndex.shared.snap?.worksBy[$0] ?? [] }, studio: s.studio)
        if let g { it.workKey = g.key }
        for meta in it.metas {
            await WatchIndex.shared.setFix(meta.id, m) { f in
                for p in s.performers where !f.add.contains(p) { f.add.append(p) }
                if let g { f.work = g.key }
            }
        }
        return it
    }

    /// مطابقة بالمدة: عمل واحد بنفس المدة (±1 د) لنفس الممثلة.
    static func byDuration(_ item: WatchItem, seconds: Double) -> FavCore.WorkGroup? {
        guard item.workKey == nil, seconds > 120, let snap = WatchIndex.shared.snap else { return nil }
        let mins = seconds / 60
        var cands: [FavCore.WorkGroup] = []
        for p in item.performerIds { for g in snap.worksBy[p] ?? [] where g.du > 0 && abs(Double(g.du) - mins) <= 1 && !cands.contains(where: { $0.key == g.key }) { cands.append(g) } }
        // المدة وحدها تخدع (مشاهد كثيرة بنفس الطول): لازم نفس الشهر كمان
        guard !item.date.isEmpty else { return nil }
        cands = cands.filter { !$0.d.isEmpty && $0.d.prefix(7) == item.date.prefix(7) }
        return cands.count == 1 ? cands[0] : nil
    }
}
