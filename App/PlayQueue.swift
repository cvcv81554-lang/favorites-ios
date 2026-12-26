import SwiftUI
import FavCore

// «التالي»: اللي اختاره يشتغل بعد الحالي. الترتيب في كل مشغّل: قائمته ← السلسلة أو الجلسة الشغالة ← اختيار التطبيق.
// مشتركة مع التلفزيون (`playQueue`)، و«موعد الليلة» نفس الشكل بقائمة ثانية (`tonight`).

/// قائمة محفوظة على الجهاز وتتزامن. القواعد في `PlayLine` (FavCore).
@MainActor @Observable final class PlayQueue {
    static let shared = PlayQueue("play_queue.json")
    /// «موعد الليلة»: تروح بعد ١٢ ساعة.
    static let tonight = PlayQueue("tonight.json", life: PlayLine.tonightMs)

    private(set) var line: PlayLine
    private(set) var rev = 0
    @ObservationIgnored private let file: String
    @ObservationIgnored private let life: Int64
    private init(_ file: String, life: Int64 = 0) {
        self.file = file; self.life = life
        line = PlayLine(wire: WatchFiles.read(file, JSONValue.self))
    }

    struct Row: Identifiable, Equatable { let item: WatchItem; let from: String; var id: String { item.key } }
    /// اللي تنعرض وتشتغل: بوابة +18 مثل اللحظات.
    var rows: [Row] {
        guard let m = AppModel.shared else { return [] }
        if let c = made, c.rev == rev, c.lib == m.revision, c.marks == SiteStore.shared.rev, life == 0 { return c.rows }
        let blocked = Set(m.unverified.map(\.id))
        let l = line.rows(since: life > 0 ? nowMs() - life : 0).compactMap { row($0, blocked) }
        made = (rev, m.revision, SiteStore.shared.rev, l)
        return l
    }
    @ObservationIgnored private var made: (rev: Int, lib: Int, marks: Int, rows: [Row])?
    var items: [WatchItem] { rows.map(\.item) }
    var isEmpty: Bool { rows.isEmpty }
    /// اسم الجلسة إذا أول واحد منها.
    var title: String { rows.first?.from ?? "" }

    private func row(_ r: PlayLine.Row, _ blocked: Set<String>) -> Row? {
        guard var it = fromJSON(r.item, WatchItem.self), !it.performerIds.contains(where: blocked.contains) else { return nil }
        if r.key.hasPrefix("site:") {
            guard SiteGate.allows(it.title), !SiteStore.shared.marks.hidden.contains(String(r.key.dropFirst(5))) else { return nil }
        }
        it.key = r.key
        return Row(item: it, from: r.from)
    }

    func contains(_ key: String) -> Bool { line.contains(key) }
    /// آخر القائمة.
    @discardableResult func add(_ it: WatchItem) -> Bool { edit { l in toJSON(it).map { l.add(it.key, $0, now: nowMs()) } ?? false } }
    /// أول القائمة: «شغّله بعده».
    @discardableResult func addNext(_ it: WatchItem) -> Bool { edit { l in toJSON(it).map { l.addNext(it.key, $0, now: nowMs()) } ?? false } }
    func remove(_ key: String) { guard line.contains(key) else { return }; edit { $0.remove(key, now: nowMs()); return true } }
    func move(_ key: String, to index: Int) { edit { $0.move(key, to: index, now: nowMs()); return true } }
    /// جلسة تبدأ الحين: قبل اللي أضافه بيده، وبدل الجلسة السابقة.
    func fill(_ items: [WatchItem], title: String) {
        edit { l in l.fill(items.compactMap { i in toJSON(i).map { (key: i.key, item: $0) } }, title: title, now: nowMs()); return true }
    }
    /// [skip]: اللي ما اشتغل في هالجلسة.
    func next(after key: String, work: String? = nil, skip: Set<String> = []) -> WatchItem? {
        items.first { $0.key != key && (work == nil || $0.workKey != work) && !skip.contains($0.key) }
    }
    /// بدا يشتغل: يطلع من القائمة هو ونفس العمل من أي مكان ثاني.
    func started(_ key: String, work: String?) {
        let w = work ?? ""
        for r in line.rows() where r.key == key || (!w.isEmpty && r.item["workKey"]?.string == w) { remove(r.key) }
    }
    func clear() { edit { $0.clear(now: nowMs()); return true } }
    /// من التلفزيون.
    func merge(_ o: PlayLine) { edit(remote: true) { $0.merge(o) } }

    @discardableResult private func edit(remote: Bool = false, _ f: (inout PlayLine) -> Bool) -> Bool {
        var l = line
        guard f(&l) else { return false }
        guard l != line else { return true }
        line = l; rev += 1
        WatchFiles.write(file, l.wire)
        if !remote { TVLiveNote.post() }
        return true
    }
}

extension WatchItem {
    /// عمل من المكتبة: المشغّل يدوّر له رابط وقت يجي دوره.
    @MainActor init(work g: FavCore.WorkGroup) {
        if let s = g.site { self.init(key: "site:" + s.page, title: g.t, date: g.d, poster: g.p, performerIds: g.who.map(\.id), metas: [], workKey: nil, studio: g.s) }
        else if let a = WatchAvail.shared.map[g.key]?.item { self = a; workKey = g.key }
        else { self.init(key: "work:" + g.key, title: g.t, date: g.d, poster: g.p, performerIds: g.who.map(\.id), metas: [], workKey: g.key, studio: g.s) }
    }
    /// فيديو موقع.
    init(site h: SiteHit, who: [String]) {
        self.init(key: "site:" + h.page, title: HitRules.display(h.title), date: "", poster: h.thumb, performerIds: who, metas: [], workKey: nil, studio: h.siteName)
    }
    /// صفحة الموقع لو هو فيديو منه.
    var sitePage: String? { key.hasPrefix("site:") ? String(key.dropFirst(5)) : nil }
}
