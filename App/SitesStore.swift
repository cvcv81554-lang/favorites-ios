import Foundation
import Observation
import FavCore

// اللي يحفظه قسم المواقع على الجوال: العلامات (تتزامن مع التلفزيون)، الجديد اللي لقاه، ومعلومات صفحات الفيديو.
// كل ملف واحد، يُكتب كاملًا في الخلفية (WatchFiles).

func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

/// المحفوظة، شفته، أخفه، «مو فلانة»، وش انشغل فعلًا.
@MainActor @Observable final class SiteStore {
    static let shared = SiteStore()
    private(set) var marks = SiteMarks()
    /// يزيد مع كل تغيير ظاهر.
    private(set) var rev = 0
    @ObservationIgnored private(set) var data = SiteData()
    /// لكل تلفزيون: مفاتيح ما وصلته للحين. تلفزيون مو هنا = ياخذ نسخة كاملة.
    @ObservationIgnored private var pending: [String: Set<String>] = [:]
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var loaded = false
    nonisolated private static let file = "site_data.json"
    nonisolated private static let syncFile = "site_sync.json"

    private init() {}

    /// يقرا الملف في الخلفية مرة وحدة؛ تعديل صار قبل ما يخلص ينحفظ فوقه.
    func load() async {
        if loaded { return }
        if loading == nil {
            loading = Task { [self] in
                let r = await Task.detached(priority: .userInitiated) { () -> (SiteData, [String: Set<String>]) in
                    // الملف ضاع أو ما ينقرا: قائمة «وش وصل كل تلفزيون» ما لها معنى بدونه
                    guard let d = WatchFiles.read(Self.file, SiteData.self) else { return (SiteData(), [:]) }
                    return (d, WatchFiles.read(Self.syncFile, [String: Set<String>].self) ?? [:])
                }.value
                var d = r.0
                let early = d.merge(data)
                data = d; pending = r.1; loaded = true
                changed(early, from: nil)
                if let m = AppModel.shared { takeIgnored(m.ignored); giveIgnored() }
            }
        }
        await loading?.value
    }

    private func changed(_ keys: Set<String>, from tv: String?) {
        for id in pending.keys where id != tv { pending[id]!.formUnion(keys) }
        marks = data.marks
        rev &+= 1
        guard loaded, !keys.isEmpty else { return }
        WatchFiles.write(Self.file, data)
        WatchFiles.write(Self.syncFile, pending)
        if tv == nil { TVLiveNote.post() }
    }
    func edit(_ f: (inout SiteData) -> Set<String>) { let k = f(&data); if !k.isEmpty { changed(k, from: nil) } }

    func isSaved(_ page: String) -> Bool { marks.savedPages.contains(page) }
    func toggleSaved(_ h: SiteHit, who: [String]) { let on = !isSaved(h.page); edit { $0.setSaved(h, on, who: who, now: nowMs()) } }
    /// «علّمه شفته» / «ما شفته»: يصير له سجل كعمل (SiteWorks.swift). [work]: عمل المكتبة اللي هو، لو عرفناه.
    func setSeen(_ h: SiteHit, _ on: Bool, who: [String] = [], work: String? = nil) {
        let now = nowMs()
        edit { d in
            var k = on ? d.setWork(h, who: who, at: now, work: work, now: now) : []
            k.formUnion(d.setWatched(h.page, on, at: on ? now : 0, now: now))
            return k.union(d.setSeen(h.copies.map(\.page), on, now: now))
        }
    }
    /// «شفته من زمان» أو بسنة: عمل من أعماله بدون يوم.
    func setOld(_ h: SiteHit, who: [String] = [], work: String? = nil, _ wo: String) {
        let now = nowMs()
        if let m = AppModel.shared { SeriesRunStore.shared.passed([m.work(SiteWorks.key(h.page))?.key ?? work ?? ""], m) }
        edit { d in
            var k = d.setWork(h, who: who, work: work, now: now)
            k.formUnion(d.setOld(h.page, wo, now: now))
            return k.union(d.setSeen(h.copies.map(\.page), true, now: now))   // بدون عنوان ما له سجل: العلامة بس
        }
    }
    /// شافه في المشغّل.
    func watched(_ h: SiteHit, who: [String], work: String?) {
        guard !WatchPrefs.incognito else { return }
        setSeen(h, true, who: who.isEmpty ? self.who(h.page) : who, work: work)
    }
    /// ممثلات الفيديو من أي مكان انحفظ فيه.
    func who(_ page: String) -> [String] {
        [data.works[page]?.who, data.saved[page]?.who, data.played.last { $0.page == page }?.who].compactMap { $0 }.first { !$0.isEmpty } ?? []
    }
    func rate(_ h: SiteHit, who: [String], work: String? = nil, _ stars: Double) {
        let now = nowMs()
        edit { d in d.setWork(h, who: who, work: work, now: now).union(d.rate(h.page, stars, now: now)) }
    }
    func edit(_ a: FavCore.WorkGroup, _ b: FavCore.WorkGroup) -> SiteData.Before? {
        guard let page = a.site?.page else { return nil }
        let before = data.before(page)
        edit { $0.apply(a, b, now: nowMs()) }
        return before
    }
    func putBack(_ b: SiteData.Before) { edit { $0.putBack(b, now: nowMs()) } }
    /// اللي شافه قبل ما تصير فيديوهات المواقع أعمال، أو على تلفزيون قديم.
    func adopt(_ old: SiteData) { edit { $0.merge(old) } }
    func link(_ l: [SiteWorkOutput.Join]) {
        let now = nowMs()
        edit { d in l.reduce(into: Set<String>()) { $0.formUnion(d.linkWork($1.pages, $1.key, at: $1.at, now: now)) } }
    }
    /// المكتبة رجعت من نسخة احتياطية.
    func relink() async { await load(); edit { $0.relink() } }
    /// سجلات اندمجت في [id].
    func moveWho(_ old: [String], to id: String) { edit { $0.moveWho(Set(old), to: id, now: nowMs()) } }
    /// «ما شفته» على عمل المكتبة: بطاقات فيديوهاته في المواقع ما تبقى «شفته».
    func unseen(_ pages: [String]) { edit { d in pages.reduce(into: Set<String>()) { if d.seen[$1]?.on == true { $0.formUnion(d.setWatched($1, false, at: 0, now: nowMs())) } } } }
    func hide(_ h: SiteHit) { edit { $0.hide(h, now: nowMs()) } }
    func notHer(_ h: SiteHit, pid: String) { edit { $0.notHer(h, pid: pid, now: nowMs()) } }
    func bringBack(_ h: SiteHit, pid: String?) { edit { $0.bringBack(h, pid: pid, now: nowMs()) } }
    /// «لا تقترح لي هذا» محفوظ في المكتبة (AppModel.ignored)؛ هنا نسخة تروح للتلفزيون، واللي يجي منه يرجع للمكتبة. الأحدث يغلب في الجهتين.
    func takeIgnored(_ i: Ignored) {
        var o = SiteData()
        o.ignored = i.entries.mapValues { SiteData.Mark(on: $0.on, ts: $0.ts, title: $0.title.isEmpty ? nil : $0.title) }
        edit { $0.merge(o) }
    }
    /// من نسخة احتياطية: الأحدث يغلب، والموجود يبقى.
    func restore(_ v: JSONValue) async {
        await load()
        guard let d = try? v.encoded(), let o = try? JSONDecoder().decode(SiteData.self, from: d) else { return }
        edit { $0.merge(o) }
        giveIgnored()
    }
    private func giveIgnored() {
        guard let m = AppModel.shared, !data.ignored.isEmpty else { return }
        m.adoptIgnored(m.ignored.merged(Ignored(marks: data.ignored)))
    }
    /// «تابع»: قناة أو استديو في موقع.
    func follow(_ site: SiteDef, _ c: SiteChannel, thumb: String = "") { edit { $0.setFollow(site, c, thumb: thumb, true, now: nowMs()) } }
    func unfollow(_ key: String) { edit { $0.setFollow(key: key, false, now: nowMs()) } }
    func follows(_ site: String, _ url: String) -> Bool { marks.follows.contains { $0.key == site + "|" + url } }
    /// صفحة محفوظة انحذفت ولقينا نفس الفيديو في مكان ثاني ([SiteRescue]).
    func replace(_ old: String, with h: SiteHit) { edit { $0.replace(old, with: h, now: nowMs()) } }
    func showHidden() { edit { $0.showHidden(now: nowMs()) } }
    func played(_ h: SiteHit, watched: Int, dur: Int, who: [String]) {
        guard !WatchPrefs.incognito else { return }
        edit { $0.addPlayed(.init(page: h.page, title: h.title, site: h.siteId, watched: watched, dur: max(dur, h.durSec), who: who, at: nowMs())) }
    }

    // MARK: المزامنة (tv/SYNC.md «siteData») — يستدعيها TVSync

    private enum Sent { case all(rev: Int), keys(Set<String>) }
    @ObservationIgnored private var sent: [String: Sent] = [:]

    /// اللي ينرسل لهالتلفزيون: الناقص عنده، أو الكل أول مرة. nil = ما فيه شي ينرسل.
    func outgoing(for tv: String) async -> SiteData? {
        await load()
        guard let keys = pending[tv] else { sent[tv] = .all(rev: rev); return data.isEmpty ? nil : data }
        sent[tv] = .keys(keys)
        return keys.isEmpty ? nil : data.only(keys)
    }
    /// رد التلفزيون وصل: اللي أرسلناه خلص، وندمج اللي عنده. [empty] = مخزنه جديد: الجولة الجاية نسخة كاملة.
    func received(_ theirs: SiteData?, empty: Bool, from tv: String) {
        switch sent.removeValue(forKey: tv) {
        case .keys(let k)?:
            if empty, !data.isEmpty { pending[tv] = nil; TVLiveNote.post() }
            else if !k.isEmpty { pending[tv]?.subtract(k) }
            if empty || !k.isEmpty { WatchFiles.write(Self.syncFile, pending) }
        case .all(let r)?:
            // تعديل صار والطلب في الطريق: النسخة الكاملة تنرسل مرة ثانية
            if r == rev { pending[tv] = []; WatchFiles.write(Self.syncFile, pending) }
        case nil: break
        }
        if let theirs {
            let k = data.merge(theirs)
            if !k.isEmpty { changed(k, from: tv) }
            if k.contains(where: { $0.hasPrefix("i:") }) { giveIgnored() }
        }
    }
}

/// «لقيت لك» و«جديد مفضلاتك في المواقع»: على هالجوال بس.
@MainActor @Observable final class SiteNewsStore {
    static let shared = SiteNewsStore()
    private(set) var news = SiteNews()
    @ObservationIgnored private var loaded = false
    nonisolated private static let file = "site_news.json"
    private init() {}

    func load() async {
        if loaded { return }
        let n = await Task.detached(priority: .utility) { WatchFiles.read(Self.file, SiteNews.self) }.value
        if loaded { return }
        loaded = true
        if let n { news = n }
    }
    func update(_ f: (inout SiteNews) -> Void) {
        f(&news)
        WatchFiles.write(Self.file, news, delay: 2)
    }
}

/// معلومات صفحات الفيديو المفردة (الدقة، المدة، الطاقم)، تبقى 45 يوم. تنقرا من خيوط البحث.
final class SiteFacts: @unchecked Sendable {
    static let shared = SiteFacts()
    private let lock = NSLock()
    private var mem: [String: SiteFact] = [:]
    private var loaded = false
    private var dirty = false
    private static let ttl: Int64 = 45 * 24 * 3_600_000, cap = 6000, file = "site_facts.json"

    private func ready() {   // داخل القفل
        if loaded { return }
        loaded = true
        let now = nowMs()
        mem = (WatchFiles.read(Self.file, [String: SiteFact].self) ?? [:]).filter { now - $0.value.at < Self.ttl }
    }
    /// نسخة كاملة لمرور واحد على نتايج كثيرة.
    func all() -> [String: SiteFact] { lock.withLock { ready(); return mem } }
    func get(_ page: String) -> SiteFact? { lock.withLock { ready(); return mem[page] } }
    func put(_ page: String, _ f: SiteFact) { lock.withLock { ready(); mem[page] = f; dirty = true } }
    func save() {
        let copy: [String: SiteFact]? = lock.withLock {
            guard dirty else { return nil }
            dirty = false
            if mem.count > Self.cap { mem = Dictionary(uniqueKeysWithValues: mem.sorted { $0.value.at > $1.value.at }.prefix(Self.cap - 500).map { ($0.key, $0.value) }) }
            return mem
        }
        if let copy { WatchFiles.write(Self.file, copy, delay: 2) }
    }
    /// اللي اشتغل فعلًا أصدق من أي صفحة.
    func played(_ page: String, height: Int, sec: Int) {
        var f = get(page) ?? SiteFact()
        if height > 0 { f.h = height }
        if sec > 60 { f.d = sec }
        f.at = nowMs()
        put(page, f)
        save()
    }
}

// MARK: التفضيلات

/// المواقع المفعّلة وترتيبها، المشغّل المفضّل، آخر اختيار، مكان الوقوف لكل فيديو، وحالة كل موقع (بالذاكرة).
@MainActor @Observable final class SitesPrefs {
    static let shared = SitesPrefs()
    private let d = UserDefaults.standard

    private(set) var off: Set<String>
    /// المواقع الاختيارية والمضافة مقفّلة إلا اللي هنا.
    private(set) var on: Set<String>
    /// ترتيبه هو؛ فاضي = اللي يشتغل أحسن أول.
    private(set) var order: [String]
    private(set) var stats: [String: SiteStats]
    /// true = جرّب مشغّل الآيفون أول (رابط مباشر من الصفحة)، false = صفحة الموقع دائمًا.
    var preferNative: Bool { didSet { d.set(preferNative, forKey: "sites_native") } }
    /// «rd» أو «sites» — الاختيار الأخير في سؤال التشغيل.
    var lastChoice: String { didSet { d.set(lastChoice, forKey: "sites_choice") } }
    /// ١٠ دقايق وفوق بس.
    var fullOnly: Bool { didSet { d.set(fullOnly, forKey: "sites_full"); adopt() } }
    /// معاينة صامتة لمن تطوّل على بطاقة.
    var peek: Bool { didSet { d.set(peek, forKey: "sites_peek") } }
    /// التجهيز لحاله على الواي فاي.
    var prepare: Bool { didSet { d.set(prepare, forKey: "sites_prepare") } }
    /// آخر رد لكل موقع: الصفوف ما تسأل موقع فشل قبل شوي.
    var health: [String: SiteResult] = [:]
    /// كم فيديو مختلف عطى كل موقع بهالجلسة.
    @ObservationIgnored private var met: [String: Set<String>] = [:]
    /// [signature] اللي تمشي عليه الشاشات. موقع شغّله التطبيق أو وقّفه لحاله (UserSites) ما يعيد البحث وهو يتصفّح: ينتظر فتحة «المشاهدة» الجاية.
    private(set) var asked = ""
    func adopt() { let s = signature; if asked != s { asked = s } }

    private init() {
        off = Set(d.stringArray(forKey: "sites_off") ?? [])
        on = Set(d.stringArray(forKey: "sites_on") ?? [])
        order = d.stringArray(forKey: "sites_order") ?? []
        stats = d.data(forKey: "sites_stats").flatMap { try? JSONDecoder().decode([String: SiteStats].self, from: $0) } ?? [:]
        preferNative = d.object(forKey: "sites_native") as? Bool ?? true
        lastChoice = d.string(forKey: "sites_choice") ?? "rd"
        fullOnly = d.bool(forKey: "sites_full")
        peek = d.object(forKey: "sites_peek") as? Bool ?? true
        prepare = d.object(forKey: "sites_prepare") as? Bool ?? true
        _ = UserSites.shared   // المواقع المضافة تدخل القائمة قبل أول بحث
        asked = signature
    }

    /// كل المواقع، ترتيبه أول ثم الأحسن هنا.
    var ordered: [SiteDef] { SiteChoice.ordered(SiteCatalog.all, order: order, stats: stats) }
    var enabled: [SiteDef] { _ = UserSites.shared.sites; return ordered.filter { isOn($0.id) } }
    /// يتغيّر لمن تتغيّر المواقع اللي ندوّر فيها.
    var signature: String { enabled.map(\.id).sorted().joined(separator: ",") + (fullOnly ? "|f" : "") }
    func isOn(_ id: String) -> Bool { !SiteCatalog.dead.contains(id) && !off.contains(id) && (!SiteCatalog.isOptional(id) || on.contains(id)) }
    /// [his]: هو اللي غيّره بيده.
    func set(_ id: String, on v: Bool, his: Bool = true) { select([id: v], his: his) }
    func select(_ m: [String: Bool], his: Bool = true) {
        for (id, v) in m {
            if v { off.remove(id) } else { off.insert(id) }
            if SiteCatalog.isOptional(id) { if v { on.insert(id) } else { on.remove(id) } }
        }
        d.set(off.sorted(), forKey: "sites_off"); d.set(on.sorted(), forKey: "sites_on")
        if his { adopt() }
    }
    func forget(_ id: String) { off.remove(id); on.remove(id); select([:]) }
    func setOrder(_ ids: [String]) { order = ids; d.set(ids, forKey: "sites_order") }

    func record(_ id: String, ok: Bool, ms: Int, height: Int) {
        stats[id] = (stats[id] ?? SiteStats()).add(ok: ok, ms: ms, height: height)
        if let x = try? JSONEncoder().encode(stats) { d.set(x, forKey: "sites_stats") }
    }
    func note(_ id: String, _ r: SiteResult) { health[id] = r; UserSites.shared.noted(id, failed: r.failed, count: r.count) }
    func count(_ hits: [SiteHit]) { for h in hits { for c in h.copies where (met[c.siteId]?.count ?? 0) < 5000 { met[c.siteId, default: []].insert(c.page) } } }
    func metCount(_ id: String) -> Int { met[id]?.count ?? 0 }
    func recentlyFailed(_ id: String) -> Bool { health[id]?.recentlyFailed() ?? false }

    func position(_ page: String) -> Double { (d.dictionary(forKey: "sites_pos")?[page] as? Double) ?? 0 }
    func savePosition(_ page: String, _ t: Double, dur: Double) {
        guard dur > 60, t > 20 else { return }
        var all = d.dictionary(forKey: "sites_pos") ?? [:]
        all[page] = t > dur - 45 ? 0 : t
        if all.count > 300 { for k in all.keys.prefix(all.count - 300) { all.removeValue(forKey: k) } }
        d.set(all, forKey: "sites_pos")
    }
}
