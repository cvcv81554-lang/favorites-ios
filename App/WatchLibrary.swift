import SwiftUI
import FavCore

// «المشاهدة» مربوطة بمكتبتك: النتائج فقط لأعمال ممثلاتك، مدموجة من كل الإضافات،
// وسجل مشاهدة (أكمل من حيث وقفت) يحدّث مكتبتك تلقائيًا (شاهدته + تقييم).

// MARK: النماذج

/// نسخة قابلة للحفظ من عنصر إضافة (Stremio meta).
struct WMeta: Codable, Hashable, Identifiable {
    var id: String, type: String, name: String
    var poster = "", background = "", releaseInfo = "", posterShape = "", description = ""
    var cast: [String] = []
    init(_ m: AddonMeta) {
        id = m.id; type = m.type; name = m.name; poster = m.poster; background = m.background
        releaseInfo = m.releaseInfo; posterShape = m.posterShape; description = m.description; cast = m.cast
    }
    var image: String { poster.isEmpty ? background : poster }
}

/// عمل واحد (قد يأتي من عدة إضافات) — مربوط بممثلاتك وبعمل المكتبة إن وُجد.
struct WatchItem: Codable, Hashable, Identifiable {
    var key: String
    var title: String
    var date: String
    var poster: String
    var performerIds: [String]
    var metas: [WMeta]
    var workKey: String?
    var id: String { key }
}

struct WatchProgress: Codable, Hashable {
    var item: WatchItem
    var pos: Double = 0
    var len: Double = 0
    var updated: Double = 0
    var done = false
    /// آخر رابط شُغّل (للاستكمال المباشر) — يبقى في ملف على الجهاز فقط، خارج النسخ الاحتياطية.
    var streamURL = ""
    var headers: [String: String] = [:]
    var fraction: Double { len > 0 ? min(1, pos / len) : 0 }
    var remaining: Double { max(0, len - pos) }
}

// MARK: سجل المشاهدة (على الجهاز فقط)

@MainActor @Observable final class WatchHistory {
    static let shared = WatchHistory()
    private(set) var entries: [String: WatchProgress] = [:]
    private let url: URL = {
        let dir = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent("watch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var d = dir; var rv = URLResourceValues(); rv.isExcludedFromBackup = true; try? d.setResourceValues(rv)
        return dir.appendingPathComponent("history.json")
    }()
    init() {
        if let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([String: WatchProgress].self, from: d) { entries = e }
    }
    private func persist() {
        // أقدم من 200 عنصر يُحذف
        if entries.count > 200 { for k in entries.values.sorted(by: { $0.updated < $1.updated }).prefix(entries.count - 200).map(\.item.key) { entries[k] = nil } }
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: url, options: [.atomic, .completeFileProtection]) }
    }
    func entry(_ key: String) -> WatchProgress? { entries[key] }
    /// ما لم يكتمل (أكمل المشاهدة) — الأحدث أولًا.
    var inProgress: [WatchProgress] { entries.values.filter { !$0.done && $0.pos >= 20 && $0.remaining > 60 }.sorted { $0.updated > $1.updated } }
    var finished: [WatchProgress] { entries.values.filter(\.done).sorted { $0.updated > $1.updated } }

    func progress(_ item: WatchItem, pos: Double, len: Double, stream: PlayItem?) {
        var e = entries[item.key] ?? WatchProgress(item: item)
        e.item = item; e.pos = pos; if len > 0 { e.len = len }
        e.updated = Date().timeIntervalSince1970
        if let stream { e.streamURL = stream.url; e.headers = stream.headers }
        entries[item.key] = e
        persist()
    }
    func markDone(_ item: WatchItem, _ done: Bool = true) {
        var e = entries[item.key] ?? WatchProgress(item: item)
        e.done = done; e.updated = Date().timeIntervalSince1970
        if done { e.pos = 0 }
        entries[item.key] = e; persist()
    }
    func remove(_ key: String) { entries[key] = nil; persist() }
    func clear() { entries = [:]; persist() }
}

// MARK: الربط بالمكتبة

@MainActor enum WatchLink {
    static func work(_ item: WatchItem, _ model: AppModel) -> FavCore.WorkGroup? {
        if let k = item.workKey, let g = model.works.first(where: { $0.key == k }) { return g }
        let ws = model.works.filter { g in g.who.contains { item.performerIds.contains($0.id) } }
        for m in item.metas { if let g = matchLibraryWork(title: m.name, date: item.date, performerIds: item.performerIds, works: ws) { return g } }
        return nil
    }

    /// يسجّل «شاهدته اليوم» على العمل في المكتبة، ويضيفه لأعمال الممثلة إن لم يكن موجودًا.
    static func markSeen(_ item: WatchItem, _ model: AppModel, rating: Int? = nil) {
        let today = todayStr()
        if let g = work(item, model) {
            let lib = Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            model.save(applyToGroup(g, in: lib) { w in
                w["w"] = 1; if w["wd"]?.text.isEmpty ?? true { w["wd"] = .string(today) }; w["q"] = nil
                if let rating { w["r"] = .int(Int64(rating)) }
            })
            return
        }
        var w: JSONObject = ["t": .string(item.title), "w": 1, "wd": .string(today), "src": .string("watch")]
        if !item.date.isEmpty { w["d"] = .string(item.date) }
        if let rating { w["r"] = .int(Int64(rating)) }
        if item.poster.hasPrefix("https://"), let u = URL(string: item.poster), PhotoView.isTrusted(u) { w["p"] = .string(item.poster) }
        var out: [Performer] = []
        for pid in item.performerIds.prefix(4) {
            guard let p = model.performers.first(where: { $0.id == pid }) else { continue }
            let merged = mergeWorks(p.works, [w])
            out.append(p.with(["works": .array(merged.list.map { .object($0) })]))
        }
        if !out.isEmpty { model.save(out) }
    }

    static func rate(_ item: WatchItem, _ model: AppModel, _ v: Int) { markSeen(item, model, rating: v) }

    static func unmark(_ item: WatchItem, _ model: AppModel) {
        guard let g = work(item, model) else { return }
        let lib = Dictionary(model.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        model.save(applyToGroup(g, in: lib) { w in w["w"] = nil; w["wd"] = nil })
    }
}

// MARK: بناء القوائم من نتائج الإضافات

struct WatchBuilder {
    let matcher: PerformerMatcher
    let worksBy: [String: [FavCore.WorkGroup]]

    @MainActor init(_ model: AppModel) {
        matcher = PerformerMatcher(model.performers)
        var by: [String: [FavCore.WorkGroup]] = [:]
        for g in model.works { for p in g.who { by[p.id, default: []].append(g) } }
        worksBy = by
    }

    /// يحول نتائج الإضافات إلى أعمال: فقط ما فيه ممثلة من مكتبتك (إلا إذا [all])، مع دمج المكرر.
    func items(_ metas: [AddonMeta], all: Bool = false) -> [WatchItem] {
        var order: [String] = []
        var byKey: [String: WatchItem] = [:]
        for m in metas {
            let ids = matcher.match(m.name + " " + m.cast.joined(separator: " "))
            if ids.isEmpty && !all { continue }
            let date = watchDate(title: m.name, releaseInfo: m.releaseInfo)
            var cands: [FavCore.WorkGroup] = []
            for id in ids { for g in worksBy[id] ?? [] where !cands.contains(where: { $0.key == g.key }) { cands.append(g) } }
            let g = matchLibraryWork(title: m.name, date: date, performerIds: ids, works: cands)
            let key = g.map { "w:" + $0.key } ?? watchDedupKey(title: m.name, date: date, performerIds: ids)
            if var cur = byKey[key] {
                if !cur.metas.contains(where: { $0.id == m.id }) { cur.metas.append(WMeta(m)) }
                if cur.poster.isEmpty { cur.poster = m.poster.isEmpty ? m.background : m.poster }
                if cur.date.isEmpty { cur.date = date }
                if !cur.title.contains(" "), m.name.contains(" "), g == nil { cur.title = watchCleanTitle(m.name) }
                byKey[key] = cur
            } else {
                let poster = (g?.p).flatMap { $0.isEmpty ? nil : $0 } ?? (m.poster.isEmpty ? m.background : m.poster)
                byKey[key] = WatchItem(key: key, title: g?.t ?? watchCleanTitle(m.name), date: date.isEmpty ? (g?.d ?? "") : date,
                                       poster: poster, performerIds: ids, metas: [WMeta(m)], workKey: g?.key)
                order.append(key)
            }
        }
        return order.compactMap { byKey[$0] }
    }
}

/// ترتيب: الأحدث تاريخًا أولًا، وما بلا تاريخ بعده بترتيب ظهوره.
func sortedByDate(_ l: [WatchItem]) -> [WatchItem] {
    l.enumerated().sorted { a, b in
        let da = a.element.date, db = b.element.date
        if da != db { return da > db }
        return a.offset < b.offset
    }.map(\.element)
}

// MARK: الكتالوجات (مع ذاكرة على القرص لفتح فوري)

@MainActor @Observable final class WatchFeed {
    static let shared = WatchFeed()
    private(set) var metas: [AddonMeta] = []
    private(set) var loading = false
    private(set) var loadedAt: Date?
    var searches: [String: [AddonMeta]] = [:]
    private let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return dir.appendingPathComponent("watch_feed.json")
    }()

    init() {
        if let d = try? Data(contentsOf: cacheURL), let l = try? JSONDecoder().decode([WMeta].self, from: d) {
            metas = l.map { (w: WMeta) -> AddonMeta in var m = AddonMeta(id: w.id, type: w.type, name: w.name); m.poster = w.poster; m.background = w.background; m.releaseInfo = w.releaseInfo; m.posterShape = w.posterShape; m.description = w.description; m.cast = w.cast; return m }
        }
    }

    /// يجلب كتالوجات التصفح من كل الإضافات المفعّلة (أول 3 لكل إضافة).
    func load(_ store: AddonStore, force: Bool = false) async {
        if loading { return }
        if !force, let t = loadedAt, Date().timeIntervalSince(t) < 15 * 60 { return }
        loading = true; defer { loading = false }
        await store.refresh()
        var urls: [String] = []
        for e in store.enabled {
            guard let m = store.manifests[e.id] else { continue }
            for c in m.catalogs.filter({ !$0.searchRequired }).prefix(3) { urls.append(addonCatalogURL(e.base, c)) }
        }
        var all: [AddonMeta] = []
        await withTaskGroup(of: [AddonMeta].self) { g in
            for u in urls.prefix(48) { g.addTask { await AddonClient.metas(u) } }
            for await l in g { all += l }
        }
        guard !all.isEmpty else { return }
        metas = all; loadedAt = Date()
        if let d = try? JSONEncoder().encode(all.prefix(1500).map(WMeta.init)) { try? d.write(to: cacheURL, options: .atomic) }
    }

    /// بحث في كل الإضافات التي تدعم البحث (مع ذاكرة للجلسة).
    func search(_ q: String, _ store: AddonStore) async -> [AddonMeta] {
        let k = norm(q)
        if let hit = searches[k] { return hit }
        await store.refresh()
        var urls: [String] = []
        for e in store.enabled { guard let m = store.manifests[e.id] else { continue }
            for c in m.catalogs where c.searchable { urls.append(addonCatalogURL(e.base, c, search: q)) }
        }
        var all: [AddonMeta] = []
        await withTaskGroup(of: [AddonMeta].self) { g in
            for u in urls.prefix(40) { g.addTask { await AddonClient.metas(u) } }
            for await l in g { all += l }
        }
        searches[k] = all
        return all
    }
}
