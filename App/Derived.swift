import SwiftUI
import FavCore

/// بيانات مشتقة ثقيلة (ترتيب الاقتراحات، ملف الذوق، أقوى ما يرفع تقييمك، أخبار الرئيسية) —
/// تُحسب مرة واحدة خارج خيط الواجهة بعد كل تغيير حقيقي، والشاشات تقرأ النتيجة الجاهزة فقط.
/// قبل هذا كانت تُحسب داخل body في كل رسم (حتى 900 مرشحة)، فتعلّق الرئيسية واكتشف أثناء التنقل.
@Observable
final class Derived {
    /// ملف ذوقك (مفضلاتك ذوات البيانات الموثّقة).
    private(set) var profile: TasteProfile = buildProfile([])
    /// «ذوقك» الصريح (اكتشف): صفات تحبها وتقيّمها أقل بأوزان.
    private(set) var taste = TasteModel()
    /// كل المرشحات البالغات مرتبة (الأعلى أولًا، متنوعة) — بعد استبعاد المبرَّدة، وقبل فلاتر العرض.
    private(set) var scored: [Scored] = []
    /// للتشخيص: كم استُبعدت لأنها ظهرت مرارًا بلا تفاعل.
    private(set) var cooledCount = 0
    /// أقوى خاصية ترفع تقييمك (لبطاقة الرئيسية).
    private(set) var insight: TraitEffect?
    private(set) var samplesCount = 0
    /// آخر 3 أخبار للرئيسية.
    private(set) var topNews: [NewsItem] = []
    /// «لأنك تحب…»: الممثلة المرجع وأشبه المرشحات بها.
    private(set) var because: (anchor: Performer, items: [Scored])?
    /// الرئيسية: الإصدارات القادمة (العدد + 8 لمفضلاتك) وأعياد الميلاد — كانت تُحسب على كل الأعمال في كل رسم.
    private(set) var upcomingCount = 0
    private(set) var upcomingFav: [FavCore.WorkGroup] = []
    private(set) var birthdays: [(Performer, Int, Int)] = []
    /// «يومك» والمكتبة والأعمال: كل ما يحتاج حسابًا على المكتبة كاملة، مرة واحدة في الخلفية.
    private(set) var today = TodayData()
    private(set) var ready = false

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var lastKey = ""
    /// يزيد مع كل نتيجة جديدة (مفتاح رخيص لمن يبني عليها، مثل مزامنة التلفزيون).
    @ObservationIgnored private(set) var version = 0

    init() {
        // بعد استيراد نسخة أو التراجع عنها: إشارات المقاطع والاكتشاف المحمّلة في الذاكرة تُقرأ من جديد، وإلا تنكتب فوق المسترجع
        NotificationCenter.default.addObserver(forName: Store.didRestore, object: nil, queue: .main) { _ in
            Task { @MainActor in
                guard let m = AppModel.shared else { return }
                m.reelSig = ReelSignals(json: m.store.kv("reels_sig"))
                m.discover.load(m.store); m.discover.revision += 1
                SiteStore.shared.takeIgnored(Ignored(json: m.store.kv("ignored")))   // من القاعدة: الذاكرة يمكن للحين قديمة
                await SiteStore.shared.relink()
                if let v = m.store.kv("in_site_data"), !v.isNull { await SiteStore.shared.restore(v); try? m.store.setKV("in_site_data", .null) }
                if let v = m.store.kv("in_user_sites"), !v.isNull { UserSites.shared.restore(v); try? m.store.setKV("in_user_sites", .null) }
                await WatchIndex.shared.mergeRemote((m.store.kv("watch_fix")?.object ?? [:]).compactMapValues { fromJSON($0, WatchFix.self) }, m)
            }
        }
    }

    struct Input: Sendable {
        let performers: [Performer]; let works: [FavCore.WorkGroup]; let feats: [String: Features]; let cooled: Set<String>
        let pool: [RecCand]; let candFeats: [String: Features]; let feedback: [String: Double]; let hidden: Set<String>
        let ignore: Set<String>; let answers: [String: String]; let newsLog: [JSONObject]; let myRank: [String]
        var followed: Set<String> = []
        var tasteIn = TasteInputs(performers: [], works: [], feats: [:])
        var candExtra: [String: CandExtra] = [:]
        /// «لا تقترح لي هذا»: ينشال من كل الرفوف والاقتراحات والأخبار.
        var ignored = Ignored()
        /// المكتبة بدون المخفيات (للاقتراح فقط؛ الذوق والإحصاء على الكل).
        /// سلسلته وتحدياته تنحسب من كل اللي شافه، حتى من المواقع.
        var sites: [FavCore.WorkGroup] = []
        var suggestable: [Performer] { performers.filter { !ignored.hides($0) } }
    }
    struct Output: Sendable {
        var taste = TasteModel()
        let profile: TasteProfile; let scored: [Scored]; let cooled: Int; let insight: TraitEffect?; let samples: Int; let news: [NewsItem]
        let because: (anchor: Performer, items: [Scored])?
        let upcomingCount: Int; let upcomingFav: [FavCore.WorkGroup]; let birthdays: [(Performer, Int, Int)]
        var today = TodayData()
    }

    /// مفتاح التغيير: يُعاد الحساب فقط حين يتغير ما يؤثر في النتيجة (لا عند زيارة ملف مثلًا).
    @MainActor static func key(_ m: AppModel) -> String {
        let d = m.discover
        return "\(m.tasteRevision)|\(m.works.count)|\(m.performers.count)|\(todayStr())|\(d.at)|\(d.pool.count)|\(d.candFeats.count)|\(d.feedback.count)|\(d.hidden.count)|\(d.revision)|\(d.seenRevision)"
    }

    @MainActor func refresh(_ m: AppModel, force: Bool = false) {
        let k = Self.key(m)
        guard force || k != lastKey else { return }
        lastKey = k
        if m.discover.pool.isEmpty && !m.discover.loaded { m.discover.load(m.store) }
        let d = m.discover
        var inp = Input(performers: m.performers, works: m.works, feats: m.feats,
                        cooled: cooledDown(d.seen, interacted: d.saved.union(d.hidden)),
                        pool: m.discover.pool, candFeats: m.discover.candFeats,
                        feedback: m.discover.feedback, hidden: m.discover.hidden.union(m.ignored.suggestionIds).union(d.youngVerify.compactMap { $0.value == "x" ? $0.key : nil }),
                        ignore: Set((m.store.kv("taste_ignore")?.array ?? []).compactMap { $0.string }),
                        answers: (m.store.kv("intel_answers")?.object ?? [:]).compactMapValues { $0.string },
                        newsLog: (m.store.kv("news_log")?.array ?? []).compactMap { $0.object },
                        myRank: (m.store.kv("my_rank")?.array ?? []).compactMap { $0.string },
                        followed: Set((m.store.kv("my_studios")?.array ?? []).compactMap { $0.string.map(norm) }))
        inp.tasteIn = m.tasteInputs()
        inp.candExtra = d.candExtra
        inp.ignored = m.ignored
        inp.sites = m.siteWorks
        job?.cancel()
        let delay: UInt64 = ready ? 200_000_000 : 0   // دمج التغييرات المتتالية
        job = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            if Task.isCancelled { return }
            let out = await Task.detached(priority: .userInitiated) { Derived.compute(inp) }.value
            if Task.isCancelled { return }
            let changed = self?.scored.map(\.id) != out.scored.map(\.id)
            self?.apply(out)
            if changed { TVSync.shared.noteLocalChange() }
        }
    }

    @MainActor private func apply(_ o: Output) {
        version += 1
        taste = o.taste; profile = o.profile; scored = o.scored; cooledCount = o.cooled; insight = o.insight; samplesCount = o.samples; topNews = o.news; because = o.because
        upcomingCount = o.upcomingCount; upcomingFav = o.upcomingFav; birthdays = o.birthdays; today = o.today; ready = true
    }

    static func compute(_ i: Input) -> Output {
        let favs = i.performers.filter { $0.fav || $0.rating >= 4 }
        let withF = favs.filter { i.feats[$0.id] != nil }
        let profile = buildProfile(withF.compactMap { i.feats[$0.id] }, total: favs.count,
                                   weights: withF.map { tasteWeight(fav: $0.fav, rating: $0.rating) }, ignore: i.ignore)
        let taste = buildTasteModel(i.tasteIn)
        let all = discoverRank(pool: i.pool, lib: i.performers, model: taste, feats: i.candFeats, extra: i.candExtra,
                               feedback: i.feedback, hidden: i.hidden)
        let fresh = all.filter { !i.cooled.contains($0.id) }
        var scored = fresh.isEmpty ? all : fresh
        if !scored.contains(where: { $0.c.young18to21 }) {
            scored += all.filter { $0.c.young18to21 }.prefix(12)
        }
        let s = samples(i.performers, i.feats)
        let insight = s.count >= 6 ? tasteDNA(s).strong.first : nil
        let news = Array(newsFeed(lib: i.suggestable, log: i.newsLog).filter { $0.date <= todayStr() }.prefix(3))
        // «لأنك تحب…»: أول من في ترتيبك لها بيانات، وإلا الأعلى تقييمًا
        let byId = Dictionary(i.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let anchor = i.myRank.lazy.compactMap { byId[$0] }.first { i.feats[$0.id] != nil }
            ?? i.performers.filter { i.feats[$0.id] != nil }.max { $0.rating < $1.rating }
        var because: (anchor: Performer, items: [Scored])? = nil
        if let a = anchor, let f = i.feats[a.id] {
            let names = Set(i.performers.map { norm($0.name) })
            let cands = i.pool.filter { $0.adult && !i.hidden.contains($0.id) && !names.contains(norm($0.name)) }.compactMap { c in i.candFeats[c.id].map { (c, $0) } }
            let l = mostSimilar(to: f, among: cands, limit: 12)
            if !l.isEmpty { because = (a, l.map { Scored(c: $0.0, score: $0.1.match, confidence: 0.7, why: $0.1.same, diff: $0.1.different, match: $0.1.match) }) }
        }
        let now = Date()
        let shown = i.works.filter { !i.ignored.hides($0) }
        let up = shown.filter { $0.isUpcoming(now: now) }
        let upFav = Array(up.filter { $0.who.contains(where: \.fav) }.sorted { $0.date < $1.date }.prefix(8))
        var o = Output(profile: profile, scored: scored, cooled: all.count - scored.count, insight: insight, samples: s.count, news: news, because: because,
                       upcomingCount: up.count, upcomingFav: upFav, birthdays: Array(upcomingBirthdays(i.suggestable.filter { !$0.isMinor }).prefix(20)))
        o.today = TodayData.compute(i, shown: shown, now: now)
        o.taste = taste
        return o
    }
}

/// عنصر غير مرئي في الجذر: يراقب مفتاح التغيير ويطلب إعادة الحساب في الخلفية.
struct DerivedDriver: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: Derived.key(model), initial: true) { _, _ in model.derived.refresh(model) }
            .background { SiteWorksDriver(); TakesDriver() }
    }
}

/// بيانات «يومك» وشارات المكتبة والأعمال.
struct TodayData: Sendable {
    var fresh: [FreshWork] = []
    var returned: [(Performer, Int)] = []
    var missed: [MissedWork] = []
    var missedCount = 0
    var memories: [Memory] = []
    var mixes: [WorkMix] = []
    var dreams: [DreamPair] = []
    var dreamHits: [(DreamPair, FavCore.WorkGroup)] = []
    var upcomingWeek: [FavCore.WorkGroup] = []
    /// شارات: حالة كل ممثلة، وعدد أعمالها غير المشاهدة (الصادرة).
    var status: [String: CareerStatus] = [:]
    var unseen: [String: Int] = [:]
    /// «جديد عليها» لكل عمل، والسلاسل.
    var firstTime: [String: [(performer: String, tag: String)]] = [:]
    var series: [WorkSeries] = []
    var seriesOf: [String: String] = [:]
    var titles: [String: [String]] = [:]
    var challenges: [WeeklyChallenge] = []
    var streak: (current: Int, best: Int) = (0, 0)
    var studioMonth: [StudioMonth] = []

    /// [shown]: الأعمال بدون «لا تقترح لي هذا».
    static func compute(_ i: Derived.Input, shown: [FavCore.WorkGroup], now: Date) -> TodayData {
        var t = TodayData()
        let lib = i.performers.filter { !$0.isMinor }
        t.fresh = Array(freshInLibrary(shown, followedStudios: i.followed, days: 7, now: now).prefix(12))
        let today = Int(now.timeIntervalSince1970 / 86400)
        for p in lib {
            let st = careerStatus(p, activeFlag: i.feats[p.id]?["active"]?.str, endYear: i.feats[p.id]?["career_end_year"]?.num.map { Int($0) }, now: now)
            t.status[p.id] = st
            if case .returned(_, let back) = st, today - back <= 120, p.fav || p.rating >= 3, !i.ignored.hides(p) { t.returned.append((p, back)) }
            var n = 0
            for w in p.works where w["w"]?.isOn != true { let d = w["d"]?.text ?? ""; if !d.isEmpty && d <= todayStr(now) { n += 1 } }
            t.unseen[p.id] = n
        }
        t.returned.sort { $0.1 > $1.1 }
        let missed = missedWorks(shown, now: now)
        t.missedCount = missed.count; t.missed = Array(missed.prefix(12))
        t.memories = Array(FavCore.memories(lib.filter { !i.ignored.hides($0) }, days: 7, now: now).prefix(10))
        t.mixes = FavCore.weeklyMixes(shown, seed: weekSeed(now), now: now)
        t.dreams = FavCore.dreamPairs(lib.filter { !i.ignored.hides($0) }, groups: i.works, limit: 30, now: now)
        // تحقّقت أمنية: عمل صدر خلال 60 يومًا يجمع ثنائيًا كان «متمنّى» (مفضلتان لم تجتمعا قبله)
        let recent = i.works.filter { g in g.who.filter { $0.fav || $0.rating >= 4 }.count >= 2 && (g.date >= todayStr(now.addingTimeInterval(-60 * 86400))) && g.date <= todayStr(now) }
        for g in recent {
            let favs = g.who.filter { $0.fav || $0.rating >= 4 }
            for a in 0..<favs.count { for b in (a + 1)..<favs.count {
                let x = favs[a], y = favs[b]
                let earlier = i.works.contains { o in o.key != g.key && o.date < g.date && o.who.contains { $0.id == x.id } && o.who.contains { $0.id == y.id } }
                if !earlier { t.dreamHits.append((DreamPair(a: x, b: y, score: 0, why: ["أول عمل يجمعهما"]), g)) }
            } }
        }
        let weekEnd = todayStr(now.addingTimeInterval(7 * 86400))
        t.upcomingWeek = i.works.filter { $0.isUpcoming(now: now) && !$0.d.isEmpty && $0.d <= weekEnd && $0.who.contains { $0.fav || $0.rating >= 3.5 } }.sorted { $0.d < $1.d }
        t.firstTime = FavCore.firstTimeTags(i.works)
        t.series = FavCore.workSeries(i.works)
        for s in t.series { for part in s.parts { t.seriesOf[part.g.key] = s.id } }
        t.titles = FavCore.performerTitles(lib, groups: i.works, now: now)
        let his = i.works.filter { !$0.wd.isEmpty } + i.sites
        t.challenges = FavCore.weeklyChallenges(lib, groups: his, now: now)
        t.streak = FavCore.watchStreak(his, now: now)
        t.studioMonth = Array(FavCore.studiosOfMonth(i.works, now: now).prefix(6))
        return t
    }
}
