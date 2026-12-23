import SwiftUI
import FavCore

/// بيانات تجريبية محايدة لاختبارات الواجهة على المحاكي فقط (تُفعَّل بـ ‎-UITestDemo).
/// تعمل في مجلد مؤقت منفصل — لا تلمس مكتبتك أبدًا، ولا شبكة، ولا صور حقيقية (تدرجات لونية مرسومة).
enum DemoData {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-UITestDemo") }

    /// مجلد مؤقت جديد لكل تشغيل اختبار.
    static func directory() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("FavoritesDemo", isDirectory: true)
        try? FileManager.default.removeItem(at: d)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static let countries = ["US", "CZ", "HU", "GB", "BR", "RU", "FR", "ES"]
    static let hair = ["BLONDE", "BRUNETTE", "BLACK", "RED"]
    static let eyes = ["BLUE", "BROWN", "GREEN", "HAZEL"]
    static let eth = ["CAUCASIAN", "LATIN", "ASIAN", "MIXED"]

    /// مكتبة كبيرة (للضغط على الأداء): [count] ممثلة × 25 عملًا، بعضها مشترك بين الممثلات، + مرشحات اكتشاف.
    static func seed(_ store: Store, count: Int = 800) {
        let refs = makePhotos(store)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var batch: [Performer] = []
        var attrs: JSONObject = [:]
        for i in 0..<count {
            let id = "demo-\(i)"
            let birth = String(format: "%04d-%02d-%02d", 1988 + i % 12, 1 + i % 12, 1 + i % 27)
            let country = countries[i % countries.count]
            var works: [JSONValue] = []
            for k in 0..<25 {
                let scene = (i * 7 + k * 13) % 6000
                var w: JSONObject = ["t": .string("عمل \(scene)"), "s": .string("استوديو \(scene % 14)"),
                                     "d": .string(String(format: "%04d-%02d-%02d", 2018 + k % 9, 1 + k % 12, 1 + scene % 27)),
                                     "is": .string("demo-s-\(scene)"), "du": .int(Int64(20 + scene % 40))]
                if k % 4 == 0 { w["w"] = .int(1); w["wd"] = .string("2026-0\(1 + k % 9)-15") }
                if i < 24, !refs.isEmpty { w["p"] = .string(refs[(i + k) % refs.count]) }
                if k % 6 == 0 { w["r"] = .int(Int64(1 + scene % 5)) }
                works.append(.object(w))
            }
            let photos = (0..<3).map { refs.isEmpty ? JSONValue.null : .string(refs[(i + $0 * 5) % refs.count]) }.filter { !$0.isNull }
            var raw: JSONObject = ["id": .string(id), "name": .string("ممثلة \(i + 1)"), "birth": .string(birth), "country": .string(country),
                                   "photos": .array(photos), "works": .array(works), "stashIds": .array([.string("demo-st-\(i)")]),
                                   "added": .int(nowMs - Int64(i) * 3_600_000), "updated": .int(nowMs - Int64(i) * 60_000)]
            if i % 5 == 0 { raw["fav"] = .bool(true) }
            if i % 2 == 0 { raw["rating"] = .double(Double(1 + i % 5)) }
            batch.append(Performer(raw))
            attrs[id] = ["t": .double(Double(nowMs)), "d": .object(profile(i, birth: birth, country: country))]
            if batch.count >= 100 { _ = try? store.save(batch); batch.removeAll() }
        }
        _ = try? store.save(batch)
        // «معلومات مضافة» لممثلة وحدة: تبين في صفحتها بمصدرها
        if var d = attrs["demo-23"]?["d"]?.object { d["height"] = nil; attrs["demo-23"] = ["t": .double(Double(nowMs)), "d": .object(d)] }
        try? store.setKV("enrich", ["demo-23": ["s": ["iafd": ["st": "ok", "at": 1], "babepedia": ["st": "none", "at": 1]], "f": ["height": 168, "band_size": 34, "waist_size": 24, "hip_size": 35],
                                                "fs": ["height": "IAFD", "band_size": "FreeOnes", "cup_size": "FreeOnes", "waist_size": "FreeOnes", "hip_size": "FreeOnes"], "al": ["Demo Alias"]]])
        try? store.setKV("attr_cache", .object(attrs))
        seedMarks(store, refs, nowMs)
        // مرشحات اكتشاف (بلا صور ولا شبكة): يعمل معها الترتيب والعرض كاملًا
        var pool: [JSONValue] = [], cand: JSONObject = [:]
        for j in 0..<150 {
            let birth = j % 10 == 0 ? String(format: "%04d-%02d-%02d", ymdNow().0 - 20, 1 + j % 12, 1 + j % 27)
                                     : String(format: "%04d-%02d-%02d", 1992 + j % 10, 1 + j % 12, 1 + j % 27)
            var c = RecCand(id: "demo-c-\(j)", name: "مرشحة \(j + 1)", birth: birth, country: countries[j % countries.count], careerStart: 2016 + j % 9, scenes: 10 + j * 3)
            c.withSeeds = Set((0..<(j % 4)).map { "demo-st-\(($0 * 5 + j * 5) % count)" })
            if j % 10 == 0 { c.lanes.insert("young") }
            pool.append(c.json)
            cand[c.id] = .object(profile(j * 3 + 1, birth: birth, country: c.country))
        }
        try? store.setKV("rec_pool", .array(pool))
        try? store.setKV("rec_pool_at", .double(Date().timeIntervalSince1970))
        try? store.setKV("cand_attrs", .object(cand))
    }

    /// لحظات، مرات مشاهدة، وتذكيرات: عشان شاشاتها ما تطلع فاضية في الجولة.
    static func seedMarks(_ store: Store, _ refs: [String], _ now: Int64) {
        let day: Int64 = 86_400_000
        var moments = Moments(), plays = Plays(), book = Reminders(json: nil)
        for i in 0..<6 {
            let site = i % 2 == 1, scene = i * 7, key = site ? "site:https://www.eporner.com/video-demo\(i)/" : "w:is:demo-s-\(scene)"
            let item: JSONValue = ["key": .string(key), "title": .string(site ? "لقطة تجريبية \(i)" : "عمل \(scene)"), "date": "", "poster": .string(refs.isEmpty ? "" : refs[i % refs.count]),
                                   "performerIds": .array([.string("demo-\(i)")]), "metas": .array([]), "studio": .string(site ? "" : "استوديو \(scene % 14)")]
            for k in 0..<3 { moments.add(key, item: item, at: Double(95 + k * 410 + i * 20), label: k == 1 ? "بداية القصة" : "", now: now - Int64(i) * day) }
            for k in 0..<(6 - i) { plays.add("is:demo-s-\(scene)", at: now - Int64(k * 9 + i + 1) * day) }
        }
        book.add(Reminder(id: "d1", target: "w:is:demo-s-7", title: "عمل 7", thumb: refs.first ?? "", at: now + day / 4, exact: false))
        book.add(Reminder(id: "d2", target: "p:demo-3", title: "ممثلة 4", thumb: refs.last ?? "", at: now + 2 * day, exact: true))
        try? store.setKV("watch_moments", moments.store); try? store.setKV("plays", plays.store); try? store.setKV("reminders", book.json)
    }

    static func ymdNow() -> (Int, Int, Int) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return (c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    /// ملف بصيغة StashDB (للخصائص والذوق).
    static func profile(_ i: Int, birth: String, country: String) -> JSONObject {
        ["ethnicity": .string(eth[i % eth.count]), "hair_color": .string(hair[(i / 2) % hair.count]), "eye_color": .string(eyes[(i / 3) % eyes.count]),
         "breast_type": .string(i % 3 == 0 ? "FAKE" : "NATURAL"), "country": .string(country), "height": .int(Int64(158 + i % 18)),
         "career_start_year": .int(Int64(2012 + i % 12)), "birth_date": .string(birth), "tattoos": .array(i % 2 == 0 ? [] : [.string("x")]),
         "piercings": .array([]), "cup_size": .string(["B", "C", "D"][i % 3])]
    }

    /// 24 صورة تدرّج بنسب مختلفة (طولية وعرضية) مع «وجه» بيضاوي — لاختبار القص والتحميل.
    static func makePhotos(_ store: Store) -> [String] {
        var refs: [String] = []
        for i in 0..<24 {
            let size = i % 4 == 3 ? CGSize(width: 1600, height: 1000) : CGSize(width: 1000, height: 1500)
            let img = UIGraphicsImageRenderer(size: size).image { ctx in
                let h1 = CGFloat(i) / 24, h2 = (CGFloat(i) / 24 + 0.1).truncatingRemainder(dividingBy: 1)
                let colors = [UIColor(hue: h1, saturation: 0.45, brightness: 0.6, alpha: 1).cgColor, UIColor(hue: h2, saturation: 0.35, brightness: 0.22, alpha: 1).cgColor]
                if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                    ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
                }
                UIColor(white: 0.88, alpha: 1).setFill()
                let fw = min(size.width, size.height) * 0.22
                ctx.cgContext.fillEllipse(in: CGRect(x: size.width * (i % 2 == 0 ? 0.5 : 0.35) - fw / 2, y: size.height * 0.12, width: fw, height: fw * 1.3))
            }
            if let data = img.jpegData(compressionQuality: 0.85) {
                let name = "demo-\(i).jpg"
                if (try? data.write(to: store.photosDir.appendingPathComponent(name))) != nil { refs.append("file:\(name)") }
            }
        }
        return refs
    }
}
