import SwiftUI
import FavCore

/// بيانات تجريبية محايدة لاختبارات الواجهة على المحاكي فقط (تُفعَّل بـ ‎-UITestDemo).
/// تعمل في مجلد مؤقت منفصل — لا تلمس مكتبتك أبدًا، ولا شبكة، ولا صور حقيقية (مناظر مرسومة على الجهاز).
enum DemoData {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-UITestDemo") }
    /// «من المواقع» بمسارها الحقيقي: كل موقع يرد متأخر بنتايج مخترعة، وموقع يشتغل لحاله بالنص (testListStaysPut).
    static var waves: Bool { enabled && ProcessInfo.processInfo.arguments.contains("-UITestWaves") }
    static func wave(_ site: String) async {
        guard waves, let i = SiteDemo.sites.firstIndex(of: site) else { return }
        try? await Task.sleep(nanoseconds: UInt64(i + 1) * 2_000_000_000)
    }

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
        let pics = makePhotos(store)
        let refs = pics.tall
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
                var w: JSONObject = ["t": .string(title(scene)), "s": .string(studios[scene % 14]),
                                     "d": .string(String(format: "%04d-%02d-%02d", 2018 + k % 9, 1 + k % 12, 1 + scene % 27)),
                                     "is": .string("demo-s-\(scene)"), "du": .int(Int64(20 + scene % 40))]
                if !pics.wide.isEmpty && scene % 9 != 0 { w["p"] = .string(pics.wide[scene % pics.wide.count]) }   // واحد من كل تسعة بدون صورة
                if k % 4 == 0 { w["w"] = .int(1); w["wd"] = .string(String(format: "%04d-%02d-%02d", ymdNow().0, 1 + (i * 5 + k * k) % ymdNow().1, 1 + scene % 23)) }
                if k == 8 || k == 20 { w["wd"] = nil; w["wo"] = .string(k == 8 ? "old" : "2021") }   // شافه من زمان
                if k % 6 == 0 { w["r"] = .int(Int64(1 + scene % 5)) }
                works.append(.object(w))
            }
            let photos = (0..<3).map { refs.isEmpty ? JSONValue.null : .string(refs[(i + $0 * 5) % refs.count]) }.filter { !$0.isNull }
            var raw: JSONObject = ["id": .string(id), "name": .string(name(i)), "birth": .string(birth), "country": .string(country),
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
        DemoClips.seed(store, refs)
        // مرشحات اكتشاف (بلا شبكة): يعمل معها الترتيب والعرض كاملًا
        var pool: [JSONValue] = [], cand: JSONObject = [:]
        for j in 0..<150 {
            let birth = j % 10 == 0 ? String(format: "%04d-%02d-%02d", ymdNow().0 - 20, 1 + j % 12, 1 + j % 27)
                                     : String(format: "%04d-%02d-%02d", 1992 + j % 10, 1 + j % 12, 1 + j % 27)
            var c = RecCand(id: "demo-c-\(j)", name: "\(firstNames[(j * 3 + 1) % 40]) \(["Calderane", "Embermoor", "Fallowmere", "Greystell"][(j / 40 + j) % 4])", birth: birth, country: countries[j % countries.count], image: refs.isEmpty ? "" : refs[(j * 7 + 3) % refs.count], careerStart: 2016 + j % 9, scenes: 10 + j * 3)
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
                                   "performerIds": .array([.string("demo-\(i)")]), "metas": .array([]), "studio": .string(site ? "" : "استديو \(scene % 14)")]
            for k in 0..<3 { moments.add(key, item: item, at: Double(95 + k * 410 + i * 20), label: k == 1 ? "بداية القصة" : "", now: now - Int64(i) * day) }
            for k in 0..<(6 - i) { plays.add("is:demo-s-\(scene)", at: now - Int64(k * 9 + i + 1) * day) }
        }
        // علامات مخترعة لأعمال مخترعة
        var fx = FxMarks()
        for i in 0..<9 { for k in 0..<(1 + (i * 5) % 4) { fx.add("is:demo-s-\((i * 7) % 6000)", now - Int64(k * 17 + i * 3) * day, now: now) } }
        fx.add("is:demo-s-111", FxMarks.undated, now: now)
        try? store.setKV("fx", fx.json)
        var takes = Takes()
        for (i, k) in fx.marks.keys.sorted().enumerated() {
            takes.set([k], Takes.Field.heat, "\(3 + Double(i % 5) / 2)", now: now)
            for t in fx.times([k]) where t > 9_999 {
                takes.set([k], Takes.Field.spot(t), "\(600 + i * 130)|\(k)", now: now)
                takes.set([k], Takes.Field.minutes(t), "\(9 + i * 3)", now: now)
            }
        }
        for i in [3, 6, 12, 15] { takes.set(["is:demo-s-\(i)"], Takes.Field.redo, "1", now: now) }
        try? store.setKV("takes", takes.json)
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

    static let firstNames = ["Kira", "Lexa", "Mira", "Alina", "Elle", "Zoe", "Nora", "Vera", "Ivy", "Tessa", "Runa", "Selin", "Odette", "Maren", "Liora", "Petra", "Cassia", "Yelena", "Noemi", "Freya",
                             "Dalia", "Ines", "Romy", "Thea", "Bianca", "Oriel", "Sanna", "Marit", "Livia", "Esme", "Talia", "Wren", "Coral", "Linnea", "Anouk", "Greta", "Pilar", "Senna", "Isolde", "Jorun"]
    static let lastNames = ["Valemont", "Rowanley", "Stormere", "Frostwyn", "Moonridge", "Wildermoor", "Ashcombe", "Larkspire", "Hollowell", "Brightmere",
                            "Stonehaven", "Marlowen", "Fairwick", "Duskmoor", "Silverlane", "Northgale", "Amberfall", "Winterhall", "Seabrooke", "Thornfield"]
    static func name(_ i: Int) -> String { "\(firstNames[(i * 7) % 40]) \(lastNames[(i / 40 + i) % 20])" }
    static let titleA = ["City", "Desert", "Open", "Golden", "Evening", "Weekend", "Quiet", "Northern", "Paper", "Glass", "Velvet", "Distant", "Second", "Midnight", "Coastal"]
    static let titleB = ["Lights", "Night", "Water", "Field", "Shore", "by the Coast", "Garden", "Sky", "Boats", "House", "Room", "Hills", "Summer", "Train", "Road"]
    static func title(_ i: Int) -> String { "\(titleA[i % 15]) \(titleB[(i / 15 + i) % 15])" + (i >= 225 ? " \(i / 225 + 1)" : "") }
    static let studios = ["Northlight", "Amber Gate", "Velvet Room", "Harbor Nine", "Glasshouse", "Second Sun", "Tall Trees", "Blue Lantern", "Old Mill", "Paper Moon", "Quiet Hours", "West Pier", "Cedar Hall", "Long Road"]

    /// «كمّل»: أعمال موقّفة في النص، حتى يبان شكل الرف والتقدّم.
    @MainActor static func seedHistory(_ m: AppModel) {
        for (i, g) in m.works.filter({ !$0.seen && !$0.isUpcoming() && !$0.p.isEmpty }).prefix(5).enumerated() {
            let item = WatchItem(key: "demo:\(g.key)", title: g.t, date: g.d, poster: g.p, performerIds: g.who.map(\.id), metas: [], workKey: g.key, studio: g.s)
            WatchHistory.shared.progress(item, pos: Double(400 + i * 330), len: Double(max(20, g.du) * 60), stream: nil)
        }
        // واقفة من زمان («كمّلها لي»)، ومشي في أعمال وحدة بالترتيب
        let old = m.works.filter { !$0.seen && !$0.isUpcoming() && !$0.p.isEmpty }.dropFirst(9).prefix(4).enumerated().map { i, g in
            WatchProgress(item: WatchItem(key: "demo-old:\(g.key)", title: g.t, date: g.d, poster: g.p, performerIds: g.who.map(\.id), metas: [], workKey: g.key, studio: g.s),
                          pos: Double(500 + i * 200), len: Double(max(20, g.du) * 60), updated: Date().timeIntervalSince1970 - Double(26 + i * 19) * 86_400)
        }
        WatchHistory.shared.mergeRemote(Array(old))
        let line = Timeline.line(m.works, pid: "demo-5")
        if line.count > 6 { SeriesRunStore.shared.start("demo-5", after: line[5]) }
        if ProcessInfo.processInfo.arguments.contains("-UITestQuickExit"), let p = old.first { QuickExits.shared.show(.init(item: p.item)) }
        seedSites(m)
        let next = m.works.filter { !$0.seen && !$0.isUpcoming() && !$0.p.isEmpty }.dropFirst(6).prefix(4).map { WatchItem(work: $0) }
        PlayQueue.shared.clear(); PlayQueue.tonight.clear()
        for it in next.dropLast() { PlayQueue.shared.add(it) }
        if let last = next.last { PlayQueue.tonight.add(last) }
    }

    /// فيديوهات مواقع شافها وقيّم بعضها: عشان تبين في الأعمال والإحصائيات وصفحة العمل.
    @MainActor static func seedSites(_ m: AppModel) {
        let day: Int64 = 86_400_000, now = Int64(Date().timeIntervalSince1970) / 86_400 * day, titles = ["Rooftop Evening", "Rain on the Window", "Train to the Coast", "Lemon Trees", "Late Checkout", "Empty Theatre", "First Snow"]
        var d = SiteData()
        for (i, t) in titles.enumerated() {
            let id = "demo-\(i * 5)", at = now - Int64(i * 3) * day - 7_200_000, name = m.performer(id)?.name ?? ""
            let h = SiteHit(siteId: SiteDemo.sites[i % 4], title: i == 6 ? t : "\(name) \(t)", page: "https://demo.invalid/watched/\(i)", thumb: "file:demo-w-\(i * 3 + 1).jpg", durSec: 1300 + i * 260)
            _ = d.setWork(h, who: i == 6 ? [] : [id], at: i == 5 ? 0 : at, now: at)
            if i != 5 { _ = d.setWatched(h.page, true, at: at, now: at) }
            if i % 2 == 0 || i == 5 { _ = d.rate(h.page, 3.5 + Double(i % 4) / 2, now: at) }
        }
        // محفوظ كان 480 وصار 1080: «رجّع النسخة القديمة» في قائمته
        let who = "demo-10", low = SiteHit(siteId: SiteDemo.sites[0], title: "\(m.performer(who)?.name ?? "") Harbor Lights", page: "https://demo.invalid/saved/1", thumb: "file:demo-w-9.jpg", durSec: 1911, q: 480)
        let high = SiteHit(siteId: SiteDemo.sites[1], title: low.title, page: "https://demo.invalid/saved/1-hd", thumb: low.thumb, durSec: 1911, q: 1080), real = nowMs()
        _ = d.setSaved(low, true, who: [who], now: real - 5 * day)
        _ = d.upgrade(low, who: [who], with: high, q: 1080, now: real - 3_600_000)
        SiteStore.shared.adopt(d)
    }

    // MARK: مناظر مرسومة (بلا أشخاص): جبال وبحر وصحراء ومدينة، حتى تنحكم اللقطات على شكل قريب من الواقع

    static let portraits = 30, wides = 36
    static func makePhotos(_ store: Store) -> (tall: [String], wide: [String]) {
        func write(_ i: Int, _ size: CGSize, _ name: String) -> String? {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
            let img = UIGraphicsImageRenderer(size: size, format: f).image { Landscape(seed: i, size: size).draw($0.cgContext) }
            guard let data = img.jpegData(compressionQuality: 0.85), (try? data.write(to: store.photosDir.appendingPathComponent(name))) != nil else { return nil }
            return "file:\(name)"
        }
        return ((0..<portraits).compactMap { write($0, CGSize(width: 900, height: 1350), "demo-\($0).jpg") },
                (0..<wides).compactMap { write($0 + 101, CGSize(width: 960, height: 540), "demo-w-\($0).jpg") })
    }
}

/// منظر طبيعي مرسوم: سماء، شمس أو قمر، طبقات جبال، وماء أو مدينة أو كثبان.
private struct Landscape {
    let seed: Int, size: CGSize

    /// (أعلى السماء، الأفق، الأرض البعيدة، الأرض القريبة).
    private static let skies: [(Int, Int, Int, Int)] = [
        (0x2B4C7E, 0xF2B38A, 0x7C6A86, 0x1C1A2B), (0x6FA8C9, 0xDCE9E6, 0x8FA3A0, 0x2C3A35), (0x0D1430, 0x3E4A86, 0x2A2F55, 0x0B0D1A), (0xE78A5B, 0xFBE0A8, 0xA8604C, 0x34191C),
        (0x4C3B6E, 0xE79AA6, 0x6E4C74, 0x1E1428), (0x9EC5D8, 0xF4EBDD, 0xB99C7D, 0x5A4334), (0x1F4D5C, 0xA9D3B5, 0x3F7468, 0x102A28), (0xBFC4DA, 0xE9DDE6, 0x9A8FA8, 0x3A3346),
    ]
    private static func ui(_ v: Int, _ a: CGFloat = 1) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
    private static func mix(_ a: Int, _ b: Int, _ t: CGFloat) -> UIColor {
        func c(_ s: Int) -> CGFloat { let x = CGFloat(a >> s & 255), y = CGFloat(b >> s & 255); return (x + (y - x) * t) / 255 }
        return UIColor(red: c(16), green: c(8), blue: c(0), alpha: 1)
    }
    /// رقم ثابت 0..1 لكل (بذرة، خطوة).
    private func rnd(_ k: Int) -> CGFloat {
        let v = sin(Double(seed) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return CGFloat(v - v.rounded(.down))
    }

    func draw(_ c: CGContext) {
        let w = size.width, h = size.height
        let sky = Self.skies[seed % Self.skies.count]
        let horizon = h * (0.52 + 0.12 * rnd(1))
        fill(c, Self.ui(sky.0), Self.ui(sky.1), CGRect(x: 0, y: 0, width: w, height: horizon + h * 0.05))
        sun(c, sky.1, CGPoint(x: w * (0.2 + 0.6 * rnd(2)), y: horizon * (0.35 + 0.45 * rnd(3))), h * (0.025 + 0.03 * rnd(4)))
        clouds(c, horizon)
        for layer in 0..<4 {
            let t = CGFloat(layer) / 3
            ridge(c, Self.mix(sky.2, sky.3, t), base: horizon - h * (0.02 - 0.05 * t), height: h * (0.24 - 0.055 * CGFloat(layer)) * (0.6 + 0.7 * rnd(20 + layer)), k: 30 + layer * 9)
        }
        switch seed % 3 {
        case 0: water(c, sky, horizon + h * 0.08)
        case 1: city(c, sky.3, horizon + h * 0.12)
        default: dunes(c, sky, horizon + h * 0.1)
        }
    }

    private func fill(_ c: CGContext, _ a: UIColor, _ b: UIColor, _ r: CGRect) {
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1]) else { return }
        c.saveGState(); c.clip(to: r)
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [.drawsAfterEndLocation])
        c.restoreGState()
    }
    private func sun(_ c: CGContext, _ tint: Int, _ p: CGPoint, _ r: CGFloat) {
        let glow = [Self.ui(0xFFF6DF, 0.9).cgColor, Self.ui(tint, 0.35).cgColor, Self.ui(tint, 0).cgColor]
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glow as CFArray, locations: [0, 0.18, 1]) else { return }
        c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r * 7, options: [])
        c.setFillColor(Self.ui(0xFFF9EC).cgColor); c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
    }
    private func clouds(_ c: CGContext, _ horizon: CGFloat) {
        for i in 0..<7 {
            let y = horizon * (0.12 + 0.75 * rnd(50 + i)), w = size.width * (0.25 + 0.5 * rnd(60 + i))
            c.setFillColor(UIColor(white: 1, alpha: 0.05 + 0.06 * rnd(70 + i)).cgColor)
            for j in 0..<4 { c.fillEllipse(in: CGRect(x: size.width * rnd(80 + i) - w / 2 + CGFloat(j) * w * 0.16, y: y + CGFloat(j % 2) * size.height * 0.008, width: w * 0.6, height: size.height * (0.012 + 0.012 * rnd(90 + j)))) }
        }
    }
    private func ridge(_ c: CGContext, _ color: UIColor, base: CGFloat, height: CGFloat, k: Int) {
        let path = CGMutablePath(); path.move(to: CGPoint(x: 0, y: size.height))
        let steps = 160
        for i in 0...steps {
            let x = Double(i) / Double(steps), f = Double(rnd(k)) * 6
            let y = 0.55 * sin(x * 4.2 + f) + 0.28 * sin(x * 11 + f * 2) + 0.12 * sin(x * 27 + f * 3) + 0.05 * sin(x * 71 + f)
            path.addLine(to: CGPoint(x: size.width * CGFloat(x), y: base - height * CGFloat(0.5 + y / 2)))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height)); path.closeSubpath()
        c.addPath(path); c.setFillColor(color.cgColor); c.fillPath()
    }
    private func water(_ c: CGContext, _ sky: (Int, Int, Int, Int), _ top: CGFloat) {
        fill(c, Self.mix(sky.1, sky.3, 0.35), Self.ui(sky.3), CGRect(x: 0, y: top, width: size.width, height: size.height - top))
        for i in 0..<60 {
            let t = CGFloat(i) / 60, y = top + (size.height - top) * t * t
            c.setFillColor(Self.ui(sky.1, 0.22 * (1 - t)).cgColor)
            c.fill(CGRect(x: size.width * rnd(100 + i) - size.width * 0.1, y: y, width: size.width * (0.1 + 0.35 * rnd(200 + i)), height: 1 + 3 * t))
        }
    }
    private func city(_ c: CGContext, _ dark: Int, _ base: CGFloat) {
        var x: CGFloat = 0, i = 0
        while x < size.width {
            let w = size.width * (0.04 + 0.07 * rnd(300 + i)), h = size.height * (0.06 + 0.26 * rnd(340 + i))
            c.setFillColor(Self.mix(dark, 0x000000, 0.25 + 0.3 * rnd(380 + i)).cgColor); c.fill(CGRect(x: x, y: base - h, width: w, height: size.height - base + h))
            c.setFillColor(Self.ui(0xFFD998, 0.75).cgColor)
            let cell = size.width * 0.012
            for r in 0..<Int(h / (cell * 2.2)) { for q in 0..<max(1, Int(w / (cell * 2))) where rnd(400 + i * 37 + r * 7 + q) > 0.62 {
                c.fill(CGRect(x: x + cell * (0.6 + CGFloat(q) * 2), y: base - h + cell * (1 + CGFloat(r) * 2.2), width: cell * 0.8, height: cell))
            } }
            x += w + size.width * 0.004; i += 1
        }
    }
    private func dunes(_ c: CGContext, _ sky: (Int, Int, Int, Int), _ base: CGFloat) {
        for i in 0..<4 {
            let t = CGFloat(i) / 3
            ridge(c, Self.mix(sky.1, sky.3, 0.45 + 0.5 * t), base: base + (size.height - base) * t * 0.75, height: size.height * 0.08, k: 500 + i * 3)
        }
    }
}
