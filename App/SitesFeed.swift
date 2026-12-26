import Foundation
import CryptoKit
import FavCore

// نتايج ممثلة وحدة من المواقع: كل أسمائها × كل موقع × كل صفحة، قطعة قطعة. كل قطعة تنحفظ (ذاكرة + ملف لكل ممثلة)،
// والقديم ينعرض على طول وهو يتحدث، والنتايج اللي ما تأكدنا منها تنقرا صفحاتها. نفس tv/.../ui/sites/SiteRows.kt (SiteFeed).

// MARK: أسماؤها

/// StashDB (بمفتاح صاحب التطبيق): أي أسمائها يستخدمها غيرها، والاسم المكتوب في عمل بعينه. مرة كل 45 يوم.
actor SiteNames {
    static let shared = SiteNames()
    private struct Known: Codable { var sig: String; var at: Int64; var taken: [String] }
    private var names: [String: Known]?
    private var scenes: [String: [SceneCredit]] = [:]
    private static let file = "site_names.json", ttl: Int64 = 45 * 24 * 3_600_000

    private static func ask(_ query: String, _ variables: [String: String]) async -> String? {
        let key = Net.shared.keys(.stash).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, let u = URL(string: "https://stashdb.org/graphql") else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.httpMethod = "POST"
        r.setValue(key, forHTTPHeaderField: "ApiKey"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    /// أسماؤها اللي تستخدمها غيرها؛ nil = ما قدرنا نسأل.
    private func taken(_ p: Performer) async -> Set<String>? {
        let ask = AliasGuard.toAsk(p)
        if ask.isEmpty { return [] }
        if names == nil { names = WatchFiles.read(Self.file, [String: Known].self) ?? [:] }
        let sig = ask.map(normTitle).joined(separator: "|")
        let old = names?[p.id].flatMap { $0.sig == sig ? $0 : nil }
        if let old, nowMs() - old.at < Self.ttl { return Set(old.taken) }
        guard let mine = p.stashIds.first else { return old.map { Set($0.taken) } }
        var out = Set<String>()
        for i in stride(from: 0, to: ask.count, by: 8) {
            let part = Array(ask[i..<min(i + 8, ask.count)])
            guard let raw = await Self.ask(AliasGuard.query(part), Dictionary(uniqueKeysWithValues: part.enumerated().map { ("n\($0)", $1) })),
                  let t = AliasGuard.parse(raw, names: part, mine: mine) else { return old.map { Set($0.taken) } }
            out.formUnion(t)
        }
        names?[p.id] = Known(sig: sig, at: nowMs(), taken: Array(out))
        if let names { WatchFiles.write(Self.file, names, delay: 2) }
        return out
    }

    func her(_ p: Performer, library: [Performer], wrong: [String]) async -> HitRules.Her {
        let t = await taken(p)
        return AliasGuard.split(p, library: library, taken: t.map { $0.union(AliasGuard.misleading(p, wrong: wrong)) })
    }

    private func credits(_ id: String) async -> [SceneCredit]? {
        if let c = scenes[id] { return c }
        guard let raw = await Self.ask(SceneCredits.query, ["id": id]) else { return nil }
        let c = SceneCredits.parse(raw)
        if scenes.count > 200 { scenes = [:] }
        scenes[id] = c
        return c
    }

    /// البحث ومعه الأسماء المكتوبة في العمل نفسه؛ بدون مفتاح أو رد يبقى كما هو.
    static func fill(_ q: SiteQuery) async -> SiteQuery {
        guard !q.performers.isEmpty, q.credits.isEmpty, let id = SceneCredits.sceneId(q.source),
              let c = (try? await withTimeout(6, { await shared.credits(id) })) ?? nil else { return q }
        let ids = await MainActor.run { () -> [String: String] in
            Dictionary((AppModel.shared?.performers ?? []).filter { q.performers.contains($0.name) }.map { ($0.name, $0.stashId) }, uniquingKeysWith: { a, _ in a })
        }
        let names = SceneCredits.pair(q.performers, c) { ids[$0] ?? "" }
        var out = q
        if names.contains(where: { !$0.isEmpty }) { out.credits = names }
        return out
    }
}

// MARK: الكاش

/// نتيجة محفوظة، بأسماء حقول قصيرة (آلاف منها في الملف).
private struct Kept: Codable, Sendable {
    var s: String, t: String, p: String, th: String?, d: Int?, n: [String]?, sc: Double?, q: Int?
    /// 1 = يمكن تكون لها.
    var ck: Int?
    var pv: String?, st: [String]?, w: [String]?
    /// وسوم الموقع.
    var g: [String]?

    init(_ h: SiteHit, check: Bool) {
        s = h.siteId; t = h.title; p = h.page; th = h.thumb.isEmpty ? nil : h.thumb; d = h.durSec > 0 ? h.durSec : nil; n = h.names.isEmpty ? nil : h.names
        sc = h.score; q = h.q > 0 ? h.q : nil; ck = check ? 1 : nil; pv = h.clip.isEmpty ? nil : h.clip; st = h.stills.isEmpty ? nil : h.stills; w = h.weak.isEmpty ? nil : h.weak
        g = h.tags.isEmpty ? nil : h.tags
    }
    var hit: SiteHit {
        SiteHit(siteId: s, title: t, page: p, thumb: th ?? "", durSec: d ?? 0, names: n ?? [], score: sc ?? 0, q: q ?? 0, weak: w ?? [], sure: ck != 1, clip: pv ?? "", stills: st ?? [], tags: g ?? [])
    }
}

/// قطعة: متى انجابت، كم عطى الموقع قبل الفلترة، واللي لها منها.
private struct Slice: Codable, Sendable { var at: Int64; var raw: Int; var hits: [Kept] }

/// كل المحفوظ لممثلة وحدة.
private final class FeedFile: @unchecked Sendable {
    static let keep: Int64 = 5 * 24 * 3_600_000
    private static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("sitefeed", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var recent: [FeedFile] = []

    private let key: String
    private let url: URL
    private let lock = NSLock()
    private var slices: [String: Slice]
    private var dirty = false

    static func open(_ key: String) -> FeedFile {
        if let f = lock.withLock({ recent.first { $0.key == key } }) { return f }
        let f = FeedFile(key)
        return lock.withLock {
            if let g = recent.first(where: { $0.key == key }) { return g }
            recent = Array(([f] + recent).prefix(3))
            return f
        }
    }

    private init(_ key: String) {
        self.key = key
        url = Self.dir.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".json")
        let now = nowMs()
        slices = ((try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Slice].self, from: $0) } ?? [:]).filter { now - $0.value.at < Self.keep }
    }
    func get(_ k: String, _ ttl: Int64) -> Slice? { lock.withLock { slices[k].flatMap { nowMs() - $0.at < ttl ? $0 : nil } } }
    func put(_ k: String, _ s: Slice) { lock.withLock { slices[k] = s; dirty = true } }
    /// الأقدم أول، بترتيب ثابت.
    var all: [(key: String, slice: Slice)] { lock.withLock { slices }.map { (key: $0.key, slice: $0.value) }.sorted { ($0.slice.at, $0.key) < ($1.slice.at, $1.key) } }

    func save() {
        let copy = lock.withLock { () -> [String: Slice]? in if !dirty { return nil }; dirty = false; return slices }
        guard let copy, let d = try? JSONEncoder().encode(copy) else { return }
        try? d.write(to: url, options: .atomic)
        // المجلد يبقى صغير: أحدث 60 ممثلة
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard files.count > 60 else { return }
        func age(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        for f in files.sorted(by: { age($0) > age($1) }).dropFirst(60) where f.pathExtension == "json" { try? fm.removeItem(at: f) }
    }
}

// MARK: البحث

enum SiteFeed {
    enum Depth: Sendable { case row, first, all, deep }
    fileprivate static let ttl: Int64 = 6 * 3_600_000
    fileprivate static let ttlAlias: Int64 = 24 * 3_600_000
    fileprivate static let fullPage = 20
    /// ممثلة وحدة في المرة.
    fileprivate static let turn = AsyncGate(1)

    /// كل اللي يحتاجه البحث من الواجهة، نسخة وحدة.
    struct Setup: Sendable {
        let owner: Performer
        let library: [Performer]
        let works: [FavCore.WorkGroup]
        let marks: SiteMarks
        let pool: [SiteDef]
        let order: [String]
        let stats: [String: SiteStats]
        let fullOnly: Bool

        /// nil = ما ندوّر: اسمها في المكتبة (أو نسخة ثانية منه) مو مؤكد إنها فوق 18، أو ما فيه مواقع مفعّلة.
        @MainActor init?(_ name: String, depth: Depth, model: AppModel) {
            library = model.performers + model.unverified
            guard let p = AliasGuard.searchable(name, library: library) else { return nil }
            owner = p; works = model.works
            marks = SiteStore.shared.marks
            let prefs = SitesPrefs.shared, on = prefs.enabled
            pool = depth == .row ? Array(on.filter { on.count <= 7 || SiteCatalog.homeSet.contains($0.id) || SiteCatalog.isOptional($0.id) }.prefix(12)) : on
            order = prefs.order; stats = prefs.stats; fullOnly = prefs.fullOnly
            if pool.isEmpty { return nil }
        }
    }

    /// [depth] صف: المواقع الخفيفة. أول: اسمين بكل المواقع (التبويب يفتح فيها). الكل: كل أسمائها. عميق: وصفحات النتايج اللي بعدها.
    /// [update] توصله القائمة وهي تكبر، من خيط خلفي.
    static func hits(_ s: Setup, depth: Depth, limit: Int = .max, update: (@Sendable ([SiteHit]) -> Void)? = nil) async -> [SiteHit] {
        let run = await Run(s, depth: depth, limit: limit, update: update)
        let l = await run.go()
        if !Task.isCancelled { await run.report() }
        return l
    }

    private actor Run {
        let s: Setup, depth: Depth, limit: Int
        let update: (@Sendable ([SiteHit]) -> Void)?
        let her: HitRules.Her
        let judge: SiteJudge
        let file: FeedFile
        let names: [String]
        private var found: [String: SiteHit] = [:]
        private var sequence: [String] = []
        private var origin: [String: String] = [:]
        private var lastEmit = Date.distantPast
        private var quiet = true
        var wide: Bool { depth != .row }
        var deep: Bool { depth == .deep }

        init(_ s: Setup, depth: Depth, limit: Int, update: (@Sendable ([SiteHit]) -> Void)?) async {
            self.s = s; self.depth = depth; self.limit = limit; self.update = update
            let h = await SiteNames.shared.her(s.owner, library: s.library, wrong: s.marks.wrong[s.owner.id] ?? [])
            her = h
            judge = SiteJudge(pid: s.owner.id, her: h, works: s.works, marks: s.marks, library: s.library)
            names = depth == .first || depth == .row ? Array(h.firm.prefix(depth == .row ? 3 : 2)) : h.all
            file = FeedFile.open("v1|" + s.owner.id + "|" + h.key)
        }

        func go() async -> [SiteHit] {
            // المحفوظ من آخر الأيام ينعرض على طول مهما كان عمره، والمواقع تنسأل وراه
            let facts = SiteFacts.shared.all()
            for (k, sl) in file.all { add(sl, k.components(separatedBy: "|").last ?? "", facts) }
            if !found.isEmpty { update?(list()) }
            quiet = false
            guard await SiteFeed.turn.enter() else { return list() }
            defer { SiteFeed.turn.leave() }
            // اسمها الأساسي في كل موقع وإثباته قبل باقي الأسماء: أول شاشة تكون صح بدري
            for part in [Array(names.prefix(1)), Array(names.dropFirst())] where !part.isEmpty && !Task.isCancelled {
                let jobs = part.flatMap { n in s.pool.map { (n, $0) } }
                await workers(jobs, 4) { await self.pass($0.1, $0.0) }
                await verify()
            }
            file.save(); SiteFacts.shared.save()
            return list()
        }

        /// عمّال محدودين على قائمة شغل.
        private func workers<T: Sendable>(_ jobs: [T], _ n: Int, _ f: @escaping @Sendable (T) async -> Void) async {
            _ = await boundedMap(jobs, limit: n) { j -> Bool in if !Task.isCancelled { await f(j) }; return true }
        }

        private func add(_ sl: Slice?, _ query: String, _ facts: [String: SiteFact]? = nil) {
            guard let sl, !sl.hits.isEmpty else { return }
            let on = Set(s.pool.map(\.id))
            var fresh = false
            for k in sl.hits {
                if found[k.p]?.sure == true || (wide && !on.contains(k.s)) || SiteCatalog.def(k.s) == nil { continue }
                guard let h = judge.judge(k.hit, facts.map { $0[k.p] } ?? SiteFacts.shared.get(k.p)) else { continue }
                if found[k.p] != nil && !h.sure { continue }
                if found[k.p] == nil { sequence.append(k.p) }
                found[k.p] = h; origin[k.p] = query
                fresh = true
            }
            if fresh { emit(1.2) }
        }
        private func emit(_ every: Double) {
            guard let update, !quiet, Date().timeIntervalSince(lastEmit) >= every else { return }
            lastEmit = Date()
            update(list())
        }

        /// القائمة كما تنعرض: نفس الفيديو بطاقة وحدة، والمؤكدة الكاملة أول. أسماء البحث تتناوب عشان الاسم الأول ما يخفي الباقي.
        private func list() -> [SiteHit] {
            let l = sequence.compactMap { found[$0] }.filter { wide || $0.sure }
            let turns = SiteChoice.takeTurns(l) { origin[$0.page] ?? "" }
            return SiteChoice.order(SiteChoice.group(turns, fullOnly: s.fullOnly, order: s.order, stats: s.stats), wide: wide, limit: limit, stats: s.stats)
        }

        /// اسم واحد في موقع واحد: صفحتها، ثم أول صفحة نتايج لو صفحتها عطت قليل، ثم (عميق) اللي بعدها ما دامت مليانة.
        private func pass(_ def: SiteDef, _ n: String) async {
            // موقع له صفحة لها يجمع فيديوهاتها كلها مهما كان الاسم في العنوان: الأسماء المشتركة ما تزيد شي
            if !def.performer.isEmpty, her.loose.contains(n), (file.get(key(def, 0, names[0]), SiteFeed.ttlAlias)?.raw ?? 0) >= 8 { return }
            let steps = def.steps
            let first = await slice(def, steps[0], n)
            add(first, normTitle(n))
            var prev = first
            if steps[0] == 0, steps.count > 1, (first?.raw ?? 0) < 8 || deep { prev = await slice(def, 1, n); add(prev, normTitle(n)) }
            guard deep else { return }
            for st in steps where st >= 2 {
                guard (prev?.raw ?? 0) >= SiteFeed.fullPage, !Task.isCancelled else { break }
                prev = await slice(def, st, n); add(prev, normTitle(n))
            }
        }
        private func key(_ def: SiteDef, _ step: Int, _ n: String) -> String { "\(def.id)|\(step)|\(normTitle(n))" }

        private func slice(_ def: SiteDef, _ step: Int, _ n: String) async -> Slice? {
            let k = key(def, step, n), main = n == her.all[0]
            if let c = file.get(k, main ? SiteFeed.ttl : SiteFeed.ttlAlias) { return c }
            let r = await SitesNet.guarded(def, seconds: deep ? 20 : 12, skipFailed: true) { try await SitesNet.performerStep(def, n, step) }
            guard r.state == .ok || r.state == .empty else { return nil }   // الفشل ما ينحفظ
            let q = SiteQuery(title: "", performers: [n])
            var yes: [Kept] = [], maybe: [Kept] = []
            for h in r.hits {
                var x = h; x.score = SiteMatch.score(q, h)
                switch HitRules.claim(her, h) {
                case .yes: yes.append(Kept(x, check: false))
                case .check: maybe.append(Kept(x, check: true))
                case .no: break
                }
            }
            if her.loose.contains(n) { maybe = Array(maybe.prefix(12)) }
            // ولا نتيجة باسمها الأساسي: ينعاد بعد ٣ دقايق مو ٦ ساعات
            let at = r.hits.isEmpty && main ? nowMs() - SiteFeed.ttl + 180_000 : nowMs()
            let sl = Slice(at: at, raw: r.hits.count, hits: Array((yes + maybe).prefix(200)))
            file.put(k, sl)
            return sl
        }

        /// يقرا صفحات اللي ما ثبتت، أو ناقصتها المدة أو الجودة؛ اللي ينعرض أول ينقرا أول.
        private func verify() async {
            let facts = SiteFacts.shared.all()
            let todo = found.values.filter { facts[$0.page] == nil && (!$0.sure || $0.q == 0 || $0.durSec == 0) }
                .sorted { a, b in
                    if a.sure != b.sure { return !a.sure }
                    let x = a.durSec >= HitRules.fullSec, y = b.durSec >= HitRules.fullSec
                    return x != y ? x : a.page < b.page
                }.prefix(deep ? 90 : wide ? 45 : 8)
            await workers(Array(todo), 3) { await self.check($0) }
        }
        private func check(_ h: SiteHit) async {
            if await SitesPrefs.shared.recentlyFailed(h.siteId) { return }
            guard let f = await SitesNet.readFact(h), let old = found[h.page] else { return }
            if let x = judge.judge(old, f) { found[h.page] = x } else { found[h.page] = nil; sequence.removeAll { $0 == h.page } }
            emit(2)
        }

        /// نسخ كاملة لأعمال المكتبة طلعت بالطريق («لقيت لك»).
        func report() async {
            let all = Array(found.values), l = all.filter { $0.work != nil }
            let works = Dictionary(s.works.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }), pid = s.owner.id
            await MainActor.run {
                SitesPrefs.shared.count(all)
                if !l.isEmpty { SiteNewsStore.shared.update { _ = $0.met(l, pid: pid, works: works, now: nowMs()) } }
            }
        }
    }
}

// MARK: النتايج على الشاشة

/// نتايج المواقع للممثلات المختارة، تبقى بالذاكرة: الرجوع من المشغّل يعرضها على طول. بحث ما عاد تحتاجه الشاشة ينلغي.
@MainActor @Observable final class SiteFetch {
    static let shared = SiteFetch()
    private(set) var hits: [String: [SiteHit]] = [:]
    /// يزيد مع كل نتيجة جديدة.
    private(set) var rev = 0
    private(set) var busy = false
    @ObservationIgnored private var done: [String: Date] = [:]     // "row|معرّفها" أو "deep|معرّفها"
    @ObservationIgnored private var sig = ""
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var jobKey = ""
    private init() {}

    /// [wide]: تبويب «من المواقع» (كل المواقع والأسماء والصفحات)، وإلا صف خفيف.
    func want(_ ps: [Performer], wide: Bool, model: AppModel) {
        let s = SitesPrefs.shared.signature + "|" + ps.map { "\($0.name)|\($0.aliases)|\($0.birth)" }.joined(separator: ";")
        if s != sig {
            // المواقع تغيّرت: تنسأل من جديد، واللي على الشاشة يبقى إلا نسخ موقع طفّاه
            if !sig.isEmpty, sig.components(separatedBy: "|").first != s.components(separatedBy: "|").first { done = [:]; dropOff() }
            sig = s
        }
        let key = "\(wide)|" + s
        if jobKey == key, job != nil { return }
        stop()
        let todo = ps.filter { p in Date().timeIntervalSince(done[(wide ? "deep|" : "row|") + p.id] ?? .distantPast) > 1800 }
        if todo.isEmpty { return }
        jobKey = key; busy = true
        job = Task { [weak self] in
            await SiteStore.shared.load()
            // أول شاشة للكل قبل التعمّق في وحدة
            for depth in wide ? [SiteFeed.Depth.first, .all, .deep] : [.row] {
                for p in todo { if Task.isCancelled { return }; await self?.fetch(p, depth, model) }
            }
            if Task.isCancelled { return }
            self?.busy = false; self?.job = nil
        }
    }
    func stop() { job?.cancel(); job = nil; jobKey = ""; if busy { busy = false } }
    private func dropOff() {
        let on = Set(SitesPrefs.shared.enabled.map(\.id))
        let l = hits.mapValues { $0.filter { on.contains($0.siteId) }.map { h in var x = h; x.others = h.others.filter { on.contains($0.siteId) }; return x } }
        if l != hits { hits = l; rev &+= 1 }
    }
    /// رجّع المخفي أو سحب للتحديث: ينسأل كل شي من جديد، والقائمة ما تفضى وهو ينتظر.
    func again() { stop(); done = [:]; sig = "" }

    /// اختبار المحاكي فقط (بلا شبكة): نتايج مخترعة من كل نوع.
    func demo(_ ps: [Performer]) {
        guard hits.isEmpty, !ps.isEmpty else { return }
        for x in Self.demoHits(ps) { hits[x.who[0], default: []].append(x.hit) }
        rev &+= 1
    }
    static func demoHits(_ ps: [Performer]) -> [(hit: SiteHit, who: [String])] {
        let sites = SiteDemo.sites, tags = SiteDemo.tags
        var out: [(hit: SiteHit, who: [String])] = []
        for (n, p) in ps.enumerated() {
            for i in 0..<9 {
                func hit(_ s: Int, _ q: Int) -> SiteHit {
                    SiteHit(siteId: sites[(i + s) % 4], title: "\(p.name) لقطة \(n * 9 + i + 1) من عمل تجريبي طويل", page: "https://demo.invalid/\(p.id)/\(i)/\(s)", thumb: p.photos.isEmpty ? "" : p.photos[i % p.photos.count],
                            durSec: i % 3 == 2 ? 480 : 1500 + i * 130, names: [p.name], q: q)
                }
                var h = hit(0, [1080, 720, 2160, 0, 480][i % 5])
                h.others = i % 2 == 0 ? [hit(1, 720), hit(2, 480)] : []
                h.sure = i % 4 != 3
                h.tags = tags[i % 5]
                h.stills = (0..<5).map { p.photos.isEmpty ? "" : p.photos[($0 + i) % p.photos.count] }
                out.append((h, [p.id]))
            }
        }
        return out
    }

    private func fetch(_ p: Performer, _ depth: SiteFeed.Depth, _ model: AppModel) async {
        guard let setup = SiteFeed.Setup(p.name, depth: depth, model: model) else { return }
        let id = p.id
        let l = await SiteFeed.hits(setup, depth: depth, limit: depth == .row ? 60 : .max) { l in
            Task { @MainActor in SiteFetch.shared.grow(id, l, wide: depth != .row) }
        }
        if Task.isCancelled { return }
        if depth == .deep || depth == .row { done[(depth == .row ? "row|" : "deep|") + id] = Date() }
        if depth == .deep || (depth == .row && done["deep|" + id] == nil) { put(id, l) } else { grow(id, l, wide: true) }
    }
    /// وهو يدوّر ما يختفي شي من الشاشة؛ القائمة النهائية لها الكلمة الأخيرة.
    private func grow(_ id: String, _ l: [SiteHit], wide: Bool) {
        if let d = done["deep|" + id], !wide || Date().timeIntervalSince(d) < 5 { return }   // وصلت بعد القائمة النهائية
        put(id, SiteChoice.neverShrink(hits[id] ?? [], l))
    }
    private func put(_ id: String, _ l: [SiteHit]) { hits[id] = l; SitePlayQueue.note(l); rev &+= 1 }
}
