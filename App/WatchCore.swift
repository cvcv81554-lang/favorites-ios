import SwiftUI
import FavCore

// «المشاهدة» — طبقة البيانات: كل الحسابات الثقيلة خارج خيط الواجهة، والبطاقات تقرأ من قواميس جاهزة.

// MARK: النماذج

/// نسخة قابلة للحفظ من عنصر إضافة (Stremio meta).
struct WMeta: Codable, Hashable, Identifiable, Sendable {
    var id: String, type: String, name: String
    var poster = "", background = "", releaseInfo = "", posterShape = "", description = ""
    var cast: [String] = []
    init(_ m: AddonMeta) {
        id = m.id; type = m.type; name = m.name; poster = m.poster; background = m.background
        releaseInfo = m.releaseInfo; posterShape = m.posterShape; description = m.description; cast = m.cast
    }
    var meta: AddonMeta {
        var m = AddonMeta(id: id, type: type, name: name)
        m.poster = poster; m.background = background; m.releaseInfo = releaseInfo; m.posterShape = posterShape; m.description = description; m.cast = cast
        return m
    }
}

/// عمل واحد (قد يأتي من عدة إضافات) — مربوط بممثلاتك وبعمل المكتبة إن وُجد.
struct WatchItem: Codable, Hashable, Identifiable, Sendable {
    var key: String
    var title: String
    var date: String
    var poster: String
    var performerIds: [String]
    var metas: [WMeta]
    var workKey: String?
    var studio: String = ""
    var id: String { key }
}

struct WatchProgress: Codable, Hashable {
    var item: WatchItem
    var pos: Double = 0
    var len: Double = 0
    var updated: Double = 0
    var done = false
    /// آخر رابط شُغّل (للاستكمال المباشر) — في ملف على الجهاز فقط، خارج النسخ الاحتياطية.
    var streamURL = ""
    var headers: [String: String] = [:]
    var fraction: Double { len > 0 ? min(1, pos / len) : 0 }
    var remaining: Double { max(0, len - pos) }
}

// قراءة متسامحة: الحقل الناقص (من نسخة أقدم أو من التلفزيون اللي ما يكتب القيم الافتراضية) ياخذ قيمته الافتراضية بدل ما يرفض السجل كله.
// الكتابة ما تغيّرت (نفس المفاتيح).
extension WMeta {
    private enum LK: String, CodingKey { case id, type, name, poster, background, releaseInfo, posterShape, description, cast }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LK.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "movie"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        background = try c.decodeIfPresent(String.self, forKey: .background) ?? ""
        releaseInfo = try c.decodeIfPresent(String.self, forKey: .releaseInfo) ?? ""
        posterShape = try c.decodeIfPresent(String.self, forKey: .posterShape) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        cast = try c.decodeIfPresent([String].self, forKey: .cast) ?? []
    }
}

extension WatchItem {
    private enum LK: String, CodingKey { case key, title, date, poster, performerIds, metas, workKey, studio }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LK.self)
        key = try c.decode(String.self, forKey: .key)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        performerIds = try c.decodeIfPresent([String].self, forKey: .performerIds) ?? []
        metas = try c.decodeIfPresent([WMeta].self, forKey: .metas) ?? []
        workKey = try c.decodeIfPresent(String.self, forKey: .workKey)
        studio = try c.decodeIfPresent(String.self, forKey: .studio) ?? ""
    }
}

extension WatchProgress {
    private enum LK: String, CodingKey { case item, pos, len, updated, done, streamURL, headers }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LK.self)
        item = try c.decode(WatchItem.self, forKey: .item)
        pos = try c.decodeIfPresent(Double.self, forKey: .pos) ?? 0
        len = try c.decodeIfPresent(Double.self, forKey: .len) ?? 0
        updated = try c.decodeIfPresent(Double.self, forKey: .updated) ?? 0
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        streamURL = try c.decodeIfPresent(String.self, forKey: .streamURL) ?? ""
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
    }
}

/// مجلد بيانات المشاهدة على الجهاز (خارج النسخ الاحتياطية).
enum WatchFiles {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        var d = base.appendingPathComponent("watch", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var rv = URLResourceValues(); rv.isExcludedFromBackup = true; try? d.setResourceValues(rv)
        return d
    }()
    static func read<T: Decodable>(_ name: String, _ t: T.Type) -> T? {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    private static let lock = NSLock()
    /// طابور واحد للكتابة: الأقدم ما يقدر يكتب فوق الأحدث.
    private static let io = DispatchQueue(label: "favorites.watch.io", qos: .utility)
    nonisolated(unsafe) private static var pending: [String: (gen: Int, run: () -> Void)] = [:]
    nonisolated(unsafe) private static var gen = 0
    /// الترميز والكتابة في الخلفية (كان الترميز على الخيط الرئيسي ويعلّق التصفح)، مع دمج الكتابات المتتالية.
    static func write<T: Encodable>(_ name: String, _ v: T, delay: Double = 0.6) {
        let u = dir.appendingPathComponent(name)
        let job: () -> Void = { if let d = try? JSONEncoder().encode(v) { try? d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } }
        lock.lock(); gen &+= 1; let g = gen; pending[name] = (g, job); lock.unlock()
        io.asyncAfter(deadline: .now() + max(0, delay)) { runIfCurrent(name, g) }
    }
    private static func runIfCurrent(_ name: String, _ g: Int) {
        lock.lock()
        guard let p = pending[name], p.gen == g else { lock.unlock(); return }
        pending[name] = nil
        lock.unlock()
        p.run()
    }
    /// يكتب كل المؤجّل فورًا (عند الذهاب للخلفية — ما يضيع شي لو انقفل التطبيق).
    static func flushAll() {
        io.sync {
            lock.lock(); let all = pending; pending = [:]; lock.unlock()
            for (_, p) in all { p.run() }
        }
    }
}

/// «تغيّر شي يهم التلفزيون» — TVSync يزامن بعد ~1.5 ث (tv/SYNC.md «v2»). ما يُستدعى للي جا من التلفزيون نفسه.
enum TVLiveNote {
    static func post() { NotificationCenter.default.post(name: .tvLocalChange, object: nil) }
}

func toJSON<T: Encodable>(_ x: T) -> JSONValue? { (try? JSONEncoder().encode(x)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } }
func fromJSON<T: Decodable>(_ v: JSONValue, _ t: T.Type) -> T? { (try? v.encoded()).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }

// MARK: التفضيلات

enum WatchPrefs {
    static var d: UserDefaults { .standard }
    static var incognito: Bool { d.bool(forKey: "watch_incog") }
    static var maxRes: Int { d.integer(forKey: "watch_maxres") }
    static var maxGB: Int { d.integer(forKey: "watch_maxgb") }
    static var cachedFirst: Bool { d.object(forKey: "watch_cached") as? Bool ?? true }
    static var autoNext: Bool { d.object(forKey: "watch_autonext") as? Bool ?? true }
    static var showAll: Bool { d.bool(forKey: "watch_all") }
}

// MARK: لقطة المكتبة (تُبنى في الخلفية)

struct WatchSnapshot: Sendable {
    let works: [String: FavCore.WorkGroup]
    let worksBy: [String: [FavCore.WorkGroup]]
    let perf: [String: Performer]
    let matcher: PerformerMatcher
    /// أسماء ممثلات المكتبة مطبّعة (تُبنى مرة في الخلفية بدل كل رسم).
    let nameSet: Set<String>
    let fixes: [String: WatchFix]
    let sig: Int

    init(_ ps: [Performer], _ ws: [FavCore.WorkGroup], fixes: [String: WatchFix], sig: Int) {
        var w: [String: FavCore.WorkGroup] = [:], by: [String: [FavCore.WorkGroup]] = [:]
        for g in ws { w[g.key] = g; for p in g.who { by[p.id, default: []].append(g) } }
        works = w; worksBy = by
        perf = Dictionary(ps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        matcher = PerformerMatcher(ps.filter { !$0.isMinor })
        nameSet = Set(ps.map { normTitle($0.name) })
        self.fixes = fixes; self.sig = sig
    }

    /// يحول نتائج الإضافات إلى أعمال: فقط ما فيه ممثلة من مكتبتك (إلا إذا [all])، مع دمج المكرر.
    /// [target]: عمل من مكتبتك ندوّر عليه بالاسم — النتيجة اللي عنوانها نفس عنوانه (مطابقة متسامحة لكن صارمة)
    /// تنربط فيه وبممثلاته حتى لو العنوان ما فيه اسمها (أغلب الإضافات تكتب «الاستديو - العنوان» بس).
    func items(_ metas: [AddonMeta], all: Bool = false, target: FavCore.WorkGroup? = nil) -> [WatchItem] {
        struct Row { let m: AddonMeta; let ids: [String]; let date: String; let studio: String; let g: FavCore.WorkGroup?; let base: String }
        // المرور الأول: الممثلات والتاريخ والاستديو والربط بالمكتبة لكل نتيجة
        var rows: [Row] = []
        var studiosByBase: [String: Set<String>] = [:]
        let targetIds = target.map { t in t.who.filter { !$0.isMinor && perf[$0.id] != nil }.map(\.id) } ?? []
        for m in dedupMetas(metas) {
            let fix = fixes[m.id]
            if fix?.hidden == true { continue }
            var ids = matcher.match(title: m.name, cast: m.cast)
            var hitTarget = false
            if let target, !targetIds.isEmpty, fix?.work == nil,
               watchTitlesMatch(library: target.t, result: m.name, studio: target.s, names: target.who.map(\.name)) {
                // قائمة ممثلين تناقض العمل (ولا وحدة منهم فيها) → مو هو
                let castIds = m.cast.isEmpty ? targetIds : ids
                if castIds.contains(where: { targetIds.contains($0) }) {
                    hitTarget = true
                    for a in targetIds where !ids.contains(a) { ids.append(a) }
                }
            }
            if let fix { ids.removeAll { fix.exclude.contains($0) }; for a in fix.add where !ids.contains(a) { ids.append(a) } }
            if ids.isEmpty && !all { continue }
            let date = watchDate(title: m.name, releaseInfo: m.releaseInfo)
            var guessed = guessStudio(m.name)
            // «Eva - …»: اسم الممثلة الأول مو استديو
            let firstNames = Set(ids.compactMap { perf[$0].map { normTitle($0.name).split(separator: " ").first.map(String.init) ?? "" } })
            if firstNames.contains(normTitle(guessed)) { guessed = "" }
            var g: FavCore.WorkGroup?
            if let wk = fix?.work { g = works[wk] }
            if g == nil, hitTarget, let target { g = works[target.key] ?? target }
            if g == nil {
                var cands: [FavCore.WorkGroup] = []
                var seen = Set<String>()
                for id in ids { for x in worksBy[id] ?? [] where seen.insert(x.key).inserted { cands.append(x) } }
                g = matchLibraryWork(title: m.name, date: date, performerIds: ids, works: cands, studio: guessed)
            }
            let base = watchDedupKey(title: m.name, date: date, performerIds: ids)
            if g == nil, !guessed.isEmpty { studiosByBase[base, default: []].insert(norm(guessed)) }
            rows.append(Row(m: m, ids: ids, date: date, studio: guessed, g: g, base: base))
        }
        // المرور الثاني: المفتاح ما يعتمد على ترتيب النتائج — الاستديو يُضاف فقط إذا فعلًا فيه استديوهين لنفس اليوم والممثلات
        var order: [String] = []
        var byKey: [String: WatchItem] = [:]
        for r in rows {
            let m = r.m, ids = r.ids, date = r.date, g = r.g, guessed = r.studio
            let conflict = (studiosByBase[r.base]?.count ?? 0) > 1
            let key = g.map { "w:" + $0.key } ?? (conflict && !guessed.isEmpty ? r.base + "|" + norm(guessed) : r.base)
            let poster = httpsRef(m.poster.isEmpty ? m.background : m.poster)
            if var cur = byKey[key] {
                if !cur.metas.contains(where: { $0.id == m.id }) { cur.metas.append(WMeta(m)) }
                if cur.poster.isEmpty { cur.poster = poster }
                if cur.date.isEmpty { cur.date = date }
                if cur.studio.isEmpty { cur.studio = guessed }
                if g == nil, !cur.title.contains(" "), m.name.contains(" ") { cur.title = watchCleanTitle(m.name) }
                byKey[key] = cur
            } else {
                let lp = g.map(\.p) ?? ""
                byKey[key] = WatchItem(key: key, title: g?.t ?? watchCleanTitle(m.name), date: date.isEmpty ? (g?.d ?? "") : date,
                                       poster: lp.hasPrefix("https://") ? lp : poster, performerIds: ids, metas: [WMeta(m)], workKey: g?.key,
                                       studio: g?.s ?? guessed)
                order.append(key)
            }
        }
        return sortedByDate(order.compactMap { byKey[$0] })
    }
}

func httpsRef(_ s: String) -> String { s.hasPrefix("http://") ? "https://" + s.dropFirst(7) : s }

/// الاستديو من بداية اسم الملف («WowGirls.26.11.26…» أو «WOWGIRLS – …»).
func guessStudio(_ name: String) -> String {
    let t = name.replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
    guard let r = t.range(of: #"^\s*([A-Za-z][A-Za-z0-9]{2,24})\s*(?:[-–—,:]|\d{2} \d{2} \d{2})"#, options: .regularExpression) else { return "" }
    let s = t[r].replacingOccurrences(of: #"[^A-Za-z0-9].*$"#, with: "", options: .regularExpression)
    return s.count >= 3 ? s : ""
}

/// الأحدث تاريخًا أولًا، وما بلا تاريخ بعده بترتيب ظهوره.
func sortedByDate(_ l: [WatchItem]) -> [WatchItem] {
    l.enumerated().sorted { a, b in
        let da = a.element.date, db = b.element.date
        if da != db { return da > db }
        return a.offset < b.offset
    }.map(\.element)
}

/// تصحيحات الربط اللي تسويها بنفسك (تُحفظ في النسخة الاحتياطية).
struct WatchFix: Codable, Hashable, Sendable {
    var exclude: [String] = []
    var add: [String] = []
    var work: String?
    var hidden = false
    /// آخر تعديل (ملي ثانية) — لمزامنة التلفزيون: الأحدث يفوز. التصحيحات القديمة بلا هذا الحقل = 0.
    var updated: Int64 = 0
}

extension WatchFix {
    private enum LK: String, CodingKey { case exclude, add, work, hidden, updated }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LK.self)
        exclude = try c.decodeIfPresent([String].self, forKey: .exclude) ?? []
        add = try c.decodeIfPresent([String].self, forKey: .add) ?? []
        work = try c.decodeIfPresent(String.self, forKey: .work)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        if let i = try? c.decodeIfPresent(Int64.self, forKey: .updated) { updated = i }
        else if let d = try? c.decodeIfPresent(Double.self, forKey: .updated), d.isFinite, abs(d) < 9e18 { updated = Int64(d) }
        else { updated = 0 }
    }
}

// MARK: الفهرس (قواميس جاهزة للبطاقات)

@MainActor @Observable final class WatchIndex {
    static let shared = WatchIndex()
    private(set) var snap: WatchSnapshot?
    private(set) var fixes: [String: WatchFix] = [:]
    private var building = false
    private var fixesLoaded = false

    func work(_ key: String?) -> FavCore.WorkGroup? { key.flatMap { snap?.works[$0] } }
    func perf(_ id: String) -> Performer? { snap?.perf[id] }

    static func signature(_ m: AppModel) -> Int {
        var h = Hasher()
        h.combine(m.performers.count); h.combine(m.works.count)
        var seen = 0, rsum = 0
        for g in m.works { if g.seen { seen += 1 }; rsum &+= g.r }
        h.combine(seen); h.combine(rsum)
        return h.finalize()
    }

    /// يعيد بناء اللقطة في الخلفية إذا تغيّرت المكتبة.
    func refresh(_ m: AppModel, force: Bool = false) async {
        if !fixesLoaded {
            fixes = (m.store.kv("watch_fix")?.object ?? [:]).compactMapValues { fromJSON($0, WatchFix.self) }
            fixesLoaded = true
        }
        let sig = Self.signature(m)
        if !force, let s = snap, s.sig == sig { return }
        if building { return }
        building = true; defer { building = false }
        let ps = m.performers, ws = m.works, fx = fixes
        snap = await Task.detached(priority: .userInitiated) { WatchSnapshot(ps, ws, fixes: fx, sig: sig) }.value
    }

    func setFix(_ metaId: String, _ m: AppModel, _ f: (inout WatchFix) -> Void) async {
        var x = fixes[metaId] ?? WatchFix(); f(&x); x.updated = Int64(Date().timeIntervalSince1970 * 1000); fixes[metaId] = x
        let obj = fixes.compactMapValues { toJSON($0) }
        try? m.store.setKV("watch_fix", .object(obj))
        TVLiveNote.post()
        await refresh(m, force: true)
        await WatchFeed.shared.rebuild()
    }

    /// تصحيحات وصلت من التلفزيون: الأحدث (`updated`) يفوز لكل عمل. يرجع true إذا تغيّر شي.
    @discardableResult func mergeRemote(_ remote: [String: WatchFix], _ m: AppModel) async -> Bool {
        if !fixesLoaded { await refresh(m) }
        var changed = false
        for (id, f) in remote where f.updated > (fixes[id]?.updated ?? -1) && fixes[id] != f { fixes[id] = f; changed = true }
        guard changed else { return false }
        try? m.store.setKV("watch_fix", .object(fixes.compactMapValues { toJSON($0) }))
        await refresh(m, force: true)
        await WatchFeed.shared.rebuild()
        return true
    }

    /// يبني أعمالًا من نتائج الإضافات في الخلفية.
    func build(_ metas: [AddonMeta], all: Bool, target: FavCore.WorkGroup? = nil) async -> [WatchItem] {
        guard let s = snap else { return [] }
        return await Task.detached(priority: .userInitiated) { s.items(metas, all: all, target: target) }.value
    }
}

// MARK: سجل المشاهدة

@MainActor @Observable final class WatchHistory {
    static let shared = WatchHistory()
    /// غير مراقَب مباشرة: تحديث الموضع كل بضع ثواني كان يعيد رسم كل الكروت والشاشة اللي ورا المشغّل.
    /// الواجهات تتبع `rev` اللي يتغير فقط إذا تغيّر شي ظاهر (عنصر جديد/منتهي/تقدم بفرق ملحوظ).
    @ObservationIgnored private var store: [String: WatchProgress] = [:]
    /// آخر مرة بلّغنا التلفزيون عن تقدم كل عنصر (مرة كل 20 ث على الأكثر أثناء التشغيل).
    @ObservationIgnored private var tvNoted: [String: Date] = [:]
    private(set) var rev = 0
    var entries: [String: WatchProgress] { _ = rev; return store }

    init() { store = WatchFiles.read("history.json", [String: WatchProgress].self) ?? [:] }

    private func persist(visible: Bool = true, now: Bool = false) {
        if store.count > 250 { for k in store.values.sorted(by: { $0.updated < $1.updated }).prefix(store.count - 250).map(\.item.key) { store[k] = nil } }
        if visible { rev &+= 1 }
        WatchFiles.write("history.json", store, delay: now ? 0 : 1.5)
    }
    /// كتابة فورية (عند إغلاق المشغّل) وتحديث الواجهات.
    func flush() { persist(visible: true, now: true); TVLiveNote.post() }
    func entry(_ key: String) -> WatchProgress? { _ = rev; return store[key] }
    var inProgress: [WatchProgress] { entries.values.filter { !$0.done && $0.pos >= 20 && $0.remaining > 60 }.sorted { $0.updated > $1.updated } }
    var finished: [WatchProgress] { entries.values.filter(\.done).sorted { $0.updated > $1.updated } }

    func progress(_ item: WatchItem, pos: Double, len: Double, stream: PlayItem?) {
        guard !WatchPrefs.incognito else { return }
        let old = store[item.key]
        var e = old ?? WatchProgress(item: item)
        e.item = item; e.pos = pos; if len > 0 { e.len = len }
        e.updated = Date().timeIntervalSince1970
        if let stream, !stream.url.hasPrefix("file:") { e.streamURL = stream.url; e.headers = stream.headers }
        store[item.key] = e
        let frac = { (x: WatchProgress) -> Double in x.len > 0 ? x.pos / x.len : 0 }
        let visible = old == nil || old!.done != e.done || abs(frac(old!) - frac(e)) >= 0.05 || (old!.pos < 20) != (e.pos < 20)
        persist(visible: visible)
        if visible || Date().timeIntervalSince(tvNoted[item.key] ?? .distantPast) >= 20 {
            tvNoted[item.key] = Date()
            TVLiveNote.post()
        }
    }
    func markDone(_ item: WatchItem, _ done: Bool = true) {
        guard !WatchPrefs.incognito else { return }
        var e = store[item.key] ?? WatchProgress(item: item)
        e.done = done; e.updated = Date().timeIntervalSince1970
        if done { e.pos = 0 }
        store[item.key] = e; persist()
        TVLiveNote.post()
    }
    /// «شفته من زمان»: ما هو من آخر ما شافه، وما عاد يكمّله. [keep]: مكانه يبقى («ما شفته»).
    func notRecent(_ key: String, keep: Bool = false) {
        guard !WatchPrefs.incognito, var e = store[key], e.done || (!keep && e.pos > 0) else { return }
        e.done = false; if !keep { e.pos = 0 }
        e.updated = Date().timeIntervalSince1970
        store[key] = e; persist()
        TVLiveNote.post()
    }
    /// «من زمان» على عمل: سطوره في السجل تنقفل (القاعدة في OldWatch.closes). يرجّع التراجع.
    @discardableResult func close(_ g: FavCore.WorkGroup, _ m: AppModel) -> () -> Void {
        let who = Set(g.who.map(\.id)), pages = Set((g.site?.pages ?? m.siteLinked[g.key] ?? []).map(SiteWorks.key))
        var had: [WatchProgress] = []
        for e in store.values where OldWatch.closes(pos: e.pos, len: e.len, done: e.done) {
            let mine: Bool
            if e.item.key.hasPrefix("site:") { mine = pages.contains(e.item.key) }
            else if let k = e.item.workKey { mine = k == g.key }
            else { mine = e.item.performerIds.contains(where: who.contains) && WatchLink.work(e.item)?.key == g.key }
            if mine { had.append(e) }
        }
        for e in had { notRecent(e.item.key) }
        return {
            let hist = WatchHistory.shared
            var l: [WatchProgress] = []
            for e in had { var x = e; x.updated = max(e.updated, (hist.entry(e.item.key)?.updated ?? 0) + 0.001); l.append(x) }
            if !l.isEmpty { hist.mergeRemote(l); TVLiveNote.post() }
        }
    }
    /// «شيله من القائمة»: ما ينحذف المفتاح (السجل يتزامن مع التلفزيون كاتحاد، فالمحذوف يرجع منه) —
    /// يصير الموضع 0 بتاريخ جديد، فيختفي من «أكمل المشاهدة» (pos < 20) على الجهازين. مثل WatchStore.removeProgress في التلفزيون.
    func remove(_ key: String) {
        guard var e = store[key] else { return }
        e.pos = 0; e.updated = Date().timeIntervalSince1970
        store[key] = e; persist()
        TVLiveNote.post()
    }
    func clear() { store = [:]; persist() }


    /// سجل وصل من التلفزيون: اتحاد بالمفتاح، والأحدث (`updated`) يفوز. رابط التشغيل المحلي يبقى إذا التلفزيون ما أرسل رابط.
    @discardableResult func mergeRemote(_ remote: [WatchProgress]) -> Bool {
        var changed = false
        for r in remote {
            let k = r.item.key
            guard !k.isEmpty, r.updated > (store[k]?.updated ?? -1) else { continue }
            var e = r
            if e.streamURL.isEmpty, let old = store[k] { e.streamURL = old.streamURL; e.headers = old.headers }
            store[k] = e; changed = true
        }
        if changed { persist() }
        return changed
    }

    /// مزامنة بين أجهزتك: التقدم (بدون الروابط) يُحفظ في بيانات التطبيق اللي تنتقل مع النسخة الاحتياطية.
    func exportProgress(_ m: AppModel) {
        guard !WatchPrefs.incognito else { return }
        var o: JSONObject = [:]
        for e in entries.values.sorted(by: { $0.updated > $1.updated }).prefix(60) {
            guard let iv = toJSON(e.item) else { continue }
            o[e.item.key] = .object(["i": iv, "p": .double(e.pos), "l": .double(e.len), "u": .double(e.updated), "d": .bool(e.done)])
        }
        try? m.store.setKV("watch_prog", .object(o))
    }
    func importProgress(_ m: AppModel) {
        var changed = false
        for (_, v) in m.store.kv("watch_prog")?.object ?? [:] {
            let u = v["u"]?.number ?? 0
            guard let iv = v["i"], let item = fromJSON(iv, WatchItem.self) else { continue }
            let k = item.key
            guard u > (store[k]?.updated ?? 0) + 1 else { continue }
            var e = store[k] ?? WatchProgress(item: item)
            e.item = item; e.pos = v["p"]?.number ?? 0; e.len = v["l"]?.number ?? 0; e.updated = u; e.done = v["d"]?.bool ?? false
            store[k] = e; changed = true
        }
        if changed { persist() }
    }
}

// MARK: الربط بالمكتبة

@MainActor enum WatchLink {
    private static var memo: [String: String?] = [:]
    private static var memoSig = 0
    static func work(_ item: WatchItem) -> FavCore.WorkGroup? {
        if let g = WatchIndex.shared.work(item.workKey) { return g }
        guard let s = WatchIndex.shared.snap else { return nil }
        if memoSig != s.sig { memo = [:]; memoSig = s.sig }
        let mk = item.key + "|" + item.performerIds.joined(separator: ",")
        if let hit = memo[mk] { return hit.flatMap { s.works[$0] } }
        var cands: [FavCore.WorkGroup] = []
        for id in item.performerIds { cands += s.worksBy[id] ?? [] }
        var found: FavCore.WorkGroup?
        for m in item.metas { if let g = matchLibraryWork(title: m.name, date: item.date, performerIds: item.performerIds, works: cands, studio: item.studio) { found = g; break } }
        memo[mk] = .some(found?.key)
        return found
    }

    private static func apply(_ g: FavCore.WorkGroup, _ m: AppModel, _ fn: (inout JSONObject) -> Void) {
        let lib = Dictionary(m.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        m.save(applyToGroup(g, in: lib, fn))
        Task { await WatchIndex.shared.refresh(m) }
    }

    /// «شاهدته» على العمل في المكتبة (اليوم، إلا لو له يوم من قبل؛ أو من زمان)؛ وإن لم يوجد يُضاف — ويحاول أولًا جلب نسخته الرسمية (StashDB/TPDB) بنفس التاريخ.
    static func markSeen(_ item: WatchItem, _ m: AppModel, when: SeenWhen = .today) {
        memo = [:]
        guard !WatchPrefs.incognito else { return }
        let today = todayStr()
        if let g = work(item) {
            if when != .today { SeriesRunStore.shared.passed([g.key], m) }
            apply(g, m) { w in
                if when == .today { OldWatch.played(&w, today: today) } else { OldWatch.write(&w, when, today: today) }
            }
            return
        }
        Task { await addNew(item, m, when: when) }
    }

    /// يضيف العمل لأعمال الممثلة (مع محاولة جلب بياناته الرسمية).
    /// بدون [when] و[queue]: ينضاف بس (قيّمه وما علّمه).
    static func addNew(_ item: WatchItem, _ m: AppModel, when: SeenWhen? = nil, queue: Bool = false, rating: Double? = nil) async {
        defer { memo = [:] }
        let today = todayStr()
        var raw: JSONObject = ["t": .string(item.title), "src": .string("watch")]
        if !item.date.isEmpty { raw["d"] = .string(item.date) }
        if !item.studio.isEmpty { raw["s"] = .string(item.studio) }
        if item.poster.hasPrefix("https://"), let u = URL(string: item.poster), PhotoView.isTrusted(u) { raw["p"] = .string(item.poster) }
        func mark(_ w: inout JSONObject) {
            if let when { OldWatch.write(&w, when, today: today) } else if queue { w["q"] = 1 }
            if let rating { w["r"] = workRatingJSON(rating) }
        }
        var out: [Performer] = []
        for pid in item.performerIds.prefix(4) {
            guard let p = m.performers.first(where: { $0.id == pid }) else { continue }
            var incoming: [JSONObject] = []
            // نسخة رسمية بنفس التاريخ؟
            if !item.date.isEmpty, (!p.stashIds.isEmpty || !p.pdbIds.isEmpty) {
                let r = await AppModel.latestWorks(p, pages: 2)
                if var off = r.works.first(where: { ($0["d"]?.text ?? "") == item.date }) { mark(&off); incoming = [off] }
            }
            if incoming.isEmpty { var w = raw; mark(&w); incoming = [w] }
            let cur = m.performers.first(where: { $0.id == pid }) ?? p
            let merged = mergeWorks(cur.works, incoming)
            // إن كان موجودًا بنفس العنوان: علّمه
            var list = merged.list
            let nt = normTitle(incoming[0]["t"]?.text ?? "")
            for i in list.indices where normTitle(list[i]["t"]?.text ?? "") == nt { mark(&list[i]) }
            out.append(cur.with(["works": .array(list.map { .object($0) })]))
        }
        guard !out.isEmpty else { return }
        m.save(out)
        await WatchIndex.shared.refresh(m, force: true)
        // علامته ورأيه انكتبوا بمفتاح العنصر قبل ما يصير عمل: ينتقلون له، وإلا ما يطلع في قائمته
        memo = [:]
        if let g = work(item), g.key != item.key { FxStore.shared.copy([item.key], to: g.key) }
    }

    static func tags(_ item: WatchItem, _ m: AppModel, _ t: [String]) {
        guard let g = work(item) else { return }
        apply(g, m) { w in w["wt"] = t.isEmpty ? nil : .array(t.map { .string($0) }) }
    }

    static func unmark(_ item: WatchItem, _ m: AppModel) {
        memo = [:]
        guard let g = work(item) else { return }
        apply(g, m) { OldWatch.clear(&$0) }
        m.unseenVideos([g.key])
    }
}

// MARK: الكتالوجات والبحث والروابط (مع ذاكرة)

@MainActor @Observable final class WatchFeed {
    static let shared = WatchFeed()
    private(set) var metas: [AddonMeta] = []
    private(set) var items: [WatchItem] = []
    private(set) var loading = false
    private(set) var loadedAt: Date?
    private var searches: [String: (Date, [AddonMeta])] = [:]
    /// ممثلين كل عنصر من /meta (فاضي = الإضافة ما عندها).
    private var castMemo: [String: [String]] = [:]
    private var streamCache: [String: (Date, [AddonStream])] = [:]
    /// الروابط اللي جبناها قبل شوي لعنصر (للمتصفح: «جاهز» والجودة) — بدون أي طلب شبكة.
    func cachedStreams(_ key: String) -> [AddonStream]? {
        guard let hit = streamCache[key], Date().timeIntervalSince(hit.0) < 1800 else { return nil }
        return hit.1
    }

    init() {
        if let l = WatchFiles.read("feed.json", [WMeta].self) { metas = l.map(\.meta) }
    }

    func rebuild() async {
        let l = await WatchIndex.shared.build(metas, all: WatchPrefs.showAll)
        items = l
        WatchAvail.shared.note(l)
    }

    /// يجلب كتالوجات التصفح من كل الإضافات المفعّلة (أول 3 لكل إضافة)، 6 طلبات بنفس الوقت.
    func load(_ store: AddonStore, force: Bool = false) async {
        if loading { return }
        if !force, let t = loadedAt, Date().timeIntervalSince(t) < 20 * 60 { if items.isEmpty { await rebuild() }; return }
        if items.isEmpty && !metas.isEmpty { await rebuild() }
        loading = true; defer { loading = false }
        await store.refresh()
        var jobs3: [(String, String, String)] = []
        for e in store.enabled {
            guard let m = store.manifests[e.id] else { continue }
            // كتالوجات التصفح فقط (اللي تطلب genre أو search إجباري ترد خطأ بدونها)
            for c in m.catalogs.filter(\.browsable).prefix(12) { jobs3.append((e.id, addonCatalogURL(e.base, c), c.type)) }
        }
        let res = await boundedMap(Array(jobs3.prefix(48)), limit: 6) { j in await AddonClient.timedMetas(j.0, j.1, type: j.2) }
        AddonHealth.shared.record(res.map { ($0.addon, $0.ok, $0.ms) })
        let all = dedupMetas(res.flatMap(\.metas))
        guard !all.isEmpty else { return }
        metas = all; loadedAt = Date()
        WatchFiles.write("feed.json", all.prefix(1500).map(WMeta.init))
        await rebuild()
    }

    /// بحث في كل كتالوجات البحث في كل الإضافات (كل الأنواع)، مع الصفحة الثانية إذا الكتالوج يدعم skip (ذاكرة 30 دقيقة).
    /// [partial]: النتائج أول بأول — ما ننتظر أبطأ إضافة.
    func search(_ q: String, _ store: AddonStore, partial: (([AddonMeta]) -> Void)? = nil) async -> [AddonMeta] {
        let term = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let k = norm(term) + "|" + store.enabled.map { $0.id }.joined(separator: "|")
        if let hit = searches[k], Date().timeIntervalSince(hit.0) < 1800 { partial?(hit.1); return hit.1 }
        await store.refresh()
        var jobs: [(String, String, AddonCatalog)] = []
        for e in store.enabled { guard let m = store.manifests[e.id] else { continue }
            for c in m.catalogs where c.searchUsable { jobs.append((e.id, e.base, c)) }
        }
        var all: [AddonMeta] = []
        var timed: [(String, Bool, Double)] = []
        let fetch: @Sendable ((String, String, AddonCatalog)) async -> AddonClient.Timed = { j in
            let first = await AddonClient.timedMetas(j.0, addonCatalogURL(j.1, j.2, search: term), type: j.2.type)
            guard first.ok, j.2.supportsSkip, first.metas.count >= 20, !Task.isCancelled else { return first }
            let second = await AddonClient.timedMetas(j.0, addonCatalogURL(j.1, j.2, search: term, skip: first.metas.count), type: j.2.type)
            return AddonClient.Timed(addon: first.addon, ok: true, ms: first.ms + second.ms, metas: first.metas + second.metas)
        }
        await withTaskGroup(of: AddonClient.Timed.self) { g in
            var it = Array(jobs.prefix(48)).makeIterator()
            for _ in 0..<6 { if let j = it.next() { g.addTask { await fetch(j) } } }
            while let r = await g.next() {
                timed.append((r.addon, r.ok, r.ms))
                if !r.metas.isEmpty { all = dedupMetas(all + r.metas); partial?(all) }
                if let j = it.next() { g.addTask { await fetch(j) } }
            }
        }
        AddonHealth.shared.record(timed)
        if !all.isEmpty && !Task.isCancelled {
            if searches.count >= 24, let oldest = searches.min(by: { $0.value.0 < $1.value.0 }) { searches.removeValue(forKey: oldest.key) }
            searches[k] = (Date(), all)
        }
        return all
    }

    /// عدة عبارات بحث بنفس الوقت (العنوان، الاستديو + العنوان، الاسم…)، النتائج مدموجة أول بأول.
    func searchAll(_ qs: [String], _ store: AddonStore, partial: (([AddonMeta]) -> Void)? = nil) async -> [AddonMeta] {
        var seenQ = Set<String>()
        let list = Array(qs.filter { !$0.isEmpty && seenQ.insert(norm($0)).inserted }.prefix(4))
        let box = MetaBox()
        await withTaskGroup(of: Void.self) { g in
            for q in list {
                g.addTask { @MainActor in
                    let r = await self.search(q, store) { p in box.m[q] = p; partial?(box.merged(list)) }
                    box.m[q] = r
                    partial?(box.merged(list))
                }
            }
        }
        return box.merged(list)
    }

    /// بيانات العنصر الكاملة (/meta) — الممثلين بالأخص — لعناصر بلا قائمة ممثلين (حد [limit]، ذاكرة بالجلسة).
    /// قائمة الممثلين أدق من تخمين الاسم من العنوان.
    func withCast(_ metas: [AddonMeta], _ store: AddonStore, limit: Int = 12) async -> [AddonMeta] {
        let need = metas.filter { $0.cast.isEmpty && castMemo[$0.type + "|" + $0.id] == nil }.prefix(limit)
        if !need.isEmpty {
            var jobs: [(String, String)] = []
            for m in need {
                guard let e = store.enabled.first(where: { store.manifests[$0.id]?.supports("meta", type: m.type, id: m.id) == true }) else { continue }
                jobs.append((m.type + "|" + m.id, addonMetaURL(e.base, type: m.type, id: m.id)))
            }
            let res = await boundedMap(jobs, limit: 4) { j -> (String, [String]) in
                guard let v = try? await AddonClient.json(j.1), let mv = v["meta"], let mm = AddonMeta(mv) else { return (j.0, []) }
                return (j.0, mm.cast)
            }
            for (k, c) in res { castMemo[k] = c }
            if castMemo.count > 600 { castMemo = [:] }
        }
        return metas.map { m in
            guard m.cast.isEmpty, let c = castMemo[m.type + "|" + m.id], !c.isEmpty else { return m }
            var x = m; x.cast = c; return x
        }
    }

    /// روابط عمل من كل مصادره (ذاكرة 20 دقيقة)، مرتبة حسب تفضيلاتك.
    /// مثل Nuvio: تظهر أول بأول ([partial])، وما ننتظر إضافة بطيئة أكثر من 12 ثانية.
    func streams(_ item: WatchItem, _ store: AddonStore, force: Bool = false, partial: (([AddonStream]) -> Void)? = nil) async -> [AddonStream] {
        if !force, let hit = streamCache[item.key], Date().timeIntervalSince(hit.0) < 300 { return order(hit.1) }
        await store.refresh()
        var jobs: [(String, String)] = []
        for m in item.metas {
            for e in store.enabled where store.manifests[e.id]?.supports("stream", type: m.type, id: m.id) ?? false {
                jobs.append((e.id, addonStreamURL(e.base, type: m.type, id: m.id)))
            }
        }
        var endpoints = Set<String>()
        jobs = jobs.filter { endpoints.insert($0.1).inserted }
        var all: [AddonStream] = []
        var seen = Set<String>()
        await withTaskGroup(of: [AddonStream]?.self) { g in
            var it = jobs.makeIterator()
            var pending = 0
            for _ in 0..<6 { if let j = it.next() { pending += 1; g.addTask { await Self.fetchStreams(j.0, j.1) } } }
            guard pending > 0 else { return }
            g.addTask { try? await Task.sleep(nanoseconds: 12_000_000_000); return nil }   // مهلة عامة
            while let r = await g.next() {
                guard let r else { break }
                pending -= 1
                for s in r where seen.insert(s.url.isEmpty ? s.id : s.url).inserted { all.append(s) }
                if !r.isEmpty { partial?(order(all)) }
                if let j = it.next() { pending += 1; g.addTask { await Self.fetchStreams(j.0, j.1) } }
                if pending == 0 { break }
            }
            g.cancelAll()
        }
        if !all.isEmpty { streamCache[item.key] = (Date(), all) }   // «ما فيه روابط» من نت طايح ما ينحفظ
        let best = all.filter(\.playable).map(\.resolution).max() ?? 0
        if let wk = item.workKey { WatchAvail.shared.setQuality(wk, item, best, any: all.contains(where: \.playable)) }
        return order(all)
    }
    nonisolated static func fetchStreams(_ addon: String, _ url: String) async -> [AddonStream] {
        ((try? await AddonClient.json(url))?["streams"]?.array ?? []).compactMap { AddonStream($0, addon: addon) }
    }
    func order(_ l: [AddonStream]) -> [AddonStream] {
        smartOrder(l, maxRes: WatchPrefs.maxRes, maxBytes: Int64(WatchPrefs.maxGB) * 1_073_741_824, cachedFirst: WatchPrefs.cachedFirst, addonScore: AddonHealth.shared.playScores,
                   keepTorrents: RealDebrid.shared.enabled)
    }
}

/// نتائج كل عبارة بحث (للدمج أول بأول).
@MainActor final class MetaBox {
    var m: [String: [AddonMeta]] = [:]
    func merged(_ order: [String]) -> [AddonMeta] { dedupMetas(order.flatMap { m[$0] ?? [] }) }
}

// MARK: «متاح الحين» لأعمال مكتبتك

@MainActor @Observable final class WatchAvail {
    static let shared = WatchAvail()
    struct Info: Codable, Hashable { var item: WatchItem; var q: Int; var u: Double }
    private(set) var map: [String: Info] = [:]

    init() { map = WatchFiles.read("avail.json", [String: Info].self) ?? [:] }
    func note(_ items: [WatchItem]) {
        var m = map, changed = false
        let now = Date().timeIntervalSince1970
        for it in items { guard let wk = it.workKey else { continue }
            if m[wk] == nil { m[wk] = Info(item: it, q: 0, u: now); changed = true } else if m[wk]!.item.metas.count < it.metas.count { m[wk]!.item = it; changed = true }
        }
        if changed { if m.count > 4000 { m = Dictionary(uniqueKeysWithValues: m.sorted { $0.value.u > $1.value.u }.prefix(4000).map { ($0.key, $0.value) }) }; map = m; WatchFiles.write("avail.json", m) }
    }
    func setQuality(_ wk: String, _ item: WatchItem, _ q: Int, any: Bool) {
        if !any { if map[wk] != nil { map[wk] = nil; WatchFiles.write("avail.json", map) }; return }
        if map[wk]?.q == q { return }
        map[wk] = Info(item: item, q: q, u: Date().timeIntervalSince1970); WatchFiles.write("avail.json", map)
    }
    func label(_ wk: String) -> String? {
        guard let i = map[wk] else { return nil }
        return i.q >= 2160 ? "4K" : i.q > 0 ? "\(i.q)p" : "متاح"
    }
}

// MARK: قائمة الليلة

@MainActor @Observable final class WatchQueue {
    static let shared = WatchQueue()
    private(set) var items: [WatchItem] = []
    /// آخر تعديل للقائمة (ملي ثانية) — لمزامنة التلفزيون. محفوظ لحاله عشان يبقى queue.json بنفس صيغته.
    private(set) var updated: Int64 = 0
    private static let updatedKey = "watch_queue_updated"
    init() {
        items = (WatchFiles.read("queue.json", [WatchItem].self) ?? []).uniq { $0.key }
        updated = Int64(UserDefaults.standard.double(forKey: Self.updatedKey))
        // قائمة قديمة بلا وقت: نعطيها وقت الحين عشان تنتقل للتلفزيون أول مرة
        if updated == 0 && !items.isEmpty { stamp() }
    }
    private func stamp() { updated = Int64(Date().timeIntervalSince1970 * 1000); UserDefaults.standard.set(Double(updated), forKey: Self.updatedKey) }
    /// القائمة من التلفزيون (إذا كانت أحدث).
    @discardableResult func applyRemote(_ list: [WatchItem], updated u: Int64) -> Bool {
        guard u > updated else { return false }
        items = list.uniq { $0.key }; updated = u
        UserDefaults.standard.set(Double(u), forKey: Self.updatedKey)
        WatchFiles.write("queue.json", items)
        return true
    }
    func contains(_ it: WatchItem) -> Bool { items.contains { $0.key == it.key } }
    func toggle(_ it: WatchItem) {
        if contains(it) { items.removeAll { $0.key == it.key } }
        else {
            items.append(it)
            // وكيل التجهيز: يرسله للديبريد من الحين عشان يكون جاهز
            Task { await RealDebrid.shared.precache([it]) }
        }
        save()
    }
    func remove(_ key: String) { items.removeAll { $0.key == key }; save() }
    func move(_ from: IndexSet, _ to: Int) { items.move(fromOffsets: from, toOffset: to); save() }
    func clear() { items = []; save() }
    private func save() { stamp(); WatchFiles.write("queue.json", items); TVLiveNote.post() }
    func next(after key: String) -> WatchItem? {
        if let i = items.firstIndex(where: { $0.key == key }) { return items.indices.contains(i + 1) ? items[i + 1] : nil }
        return items.first
    }
}

// MARK: إحصائيات المشاهدة (تنحفظ مع النسخة الاحتياطية)

@MainActor final class WatchStats {
    static let shared = WatchStats()
    private var pendingSecs: Double = 0
    private var pendingPerf: [String] = []
    private var lastFlush = Date()

    func tick(_ item: WatchItem, secs: Double, _ m: AppModel) {
        guard !WatchPrefs.incognito, secs > 0 else { return }
        pendingSecs += secs; pendingPerf = item.performerIds
        if Date().timeIntervalSince(lastFlush) > 30 { flush(m) }
    }
    func flush(_ m: AppModel) {
        guard pendingSecs > 0 else { return }
        var o = m.store.kv("watch_stats")?.object ?? [:]
        var days = o["d"]?.object ?? [:], perf = o["p"]?.object ?? [:]
        let day = todayStr()
        days[day] = .double((days[day]?.number ?? 0) + pendingSecs)
        for p in pendingPerf.prefix(3) { perf[p] = .double((perf[p]?.number ?? 0) + pendingSecs / Double(max(1, min(3, pendingPerf.count)))) }
        o["d"] = .object(days); o["p"] = .object(perf)
        try? m.store.setKV("watch_stats", .object(o))
        pendingSecs = 0; lastFlush = Date()
    }
    func finished(_ item: WatchItem, _ m: AppModel) {
        guard !WatchPrefs.incognito else { return }
        var o = m.store.kv("watch_stats")?.object ?? [:]
        var n = o["n"]?.object ?? [:]
        let day = todayStr()
        n[day] = .double((n[day]?.number ?? 0) + 1)
        o["n"] = .object(n)
        try? m.store.setKV("watch_stats", .object(o))
    }
}

// MARK: صحة الإضافات

@MainActor @Observable final class AddonHealth {
    static let shared = AddonHealth()
    struct H: Codable, Hashable { var ok = 0; var fail = 0; var ms = 0.0; var playOK = 0; var playFail = 0; var streak = 0; var last = 0.0 }
    private(set) var h: [String: H] = [:]
    init() { h = WatchFiles.read("health.json", [String: H].self) ?? [:] }
    func record(_ l: [(String, Bool, Double)]) {
        for (a, ok, ms) in l {
            var x = h[a] ?? H()
            if ok { x.ok += 1; x.streak = 0; x.ms = x.ms == 0 ? ms : x.ms * 0.8 + ms * 0.2 } else { x.fail += 1; x.streak += 1 }
            x.last = Date().timeIntervalSince1970
            h[a] = x
        }
        WatchFiles.write("health.json", h)
    }
    func play(_ addon: String, ok: Bool) {
        var x = h[addon] ?? H(); if ok { x.playOK += 1 } else { x.playFail += 1 }; h[addon] = x
        WatchFiles.write("health.json", h)
    }
    var playScores: [String: Double] { h.mapValues { x in Double(x.playOK + 1) / Double(x.playOK + x.playFail + 2) } }
    /// 0 جيد، 1 متذبذب، 2 ميت
    func state(_ addon: String) -> Int {
        guard let x = h[addon] else { return 0 }
        if x.streak >= 5 { return 2 }
        let total = x.ok + x.fail
        return total >= 4 && Double(x.fail) / Double(total) > 0.4 ? 1 : 0
    }
}
