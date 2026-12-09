import SwiftUI
import FavCore

/// بيانات مشتقة ثقيلة (ترتيب الاقتراحات، ملف الذوق، أقوى ما يرفع تقييمك، أخبار الرئيسية) —
/// تُحسب مرة واحدة خارج خيط الواجهة بعد كل تغيير حقيقي، والشاشات تقرأ النتيجة الجاهزة فقط.
/// قبل هذا كانت تُحسب داخل body في كل رسم (حتى 900 مرشحة)، فتعلّق الرئيسية واكتشف أثناء التنقل.
@Observable
final class Derived {
    /// ملف ذوقك (مفضلاتك ذوات البيانات الموثّقة).
    private(set) var profile: TasteProfile = buildProfile([])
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
    private(set) var ready = false

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var lastKey = ""

    struct Input: Sendable {
        let performers: [Performer]; let works: [FavCore.WorkGroup]; let feats: [String: Features]; let cooled: Set<String>
        let pool: [RecCand]; let candFeats: [String: Features]; let feedback: [String: Double]; let hidden: Set<String>
        let ignore: Set<String>; let answers: [String: String]; let newsLog: [JSONObject]; let myRank: [String]
    }
    struct Output: Sendable {
        let profile: TasteProfile; let scored: [Scored]; let cooled: Int; let insight: TraitEffect?; let samples: Int; let news: [NewsItem]
        let because: (anchor: Performer, items: [Scored])?
        let upcomingCount: Int; let upcomingFav: [FavCore.WorkGroup]; let birthdays: [(Performer, Int, Int)]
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
        let inp = Input(performers: m.performers, works: m.works, feats: m.feats,
                        cooled: cooledDown(d.seen, interacted: d.saved.union(d.hidden)),
                        pool: m.discover.pool, candFeats: m.discover.candFeats,
                        feedback: m.discover.feedback, hidden: m.discover.hidden,
                        ignore: Set((m.store.kv("taste_ignore")?.array ?? []).compactMap { $0.string }),
                        answers: (m.store.kv("intel_answers")?.object ?? [:]).compactMapValues { $0.string },
                        newsLog: (m.store.kv("news_log")?.array ?? []).compactMap { $0.object },
                        myRank: (m.store.kv("my_rank")?.array ?? []).compactMap { $0.string })
        job?.cancel()
        let delay: UInt64 = ready ? 200_000_000 : 0   // دمج التغييرات المتتالية
        job = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            if Task.isCancelled { return }
            let out = await Task.detached(priority: .userInitiated) { Derived.compute(inp) }.value
            if Task.isCancelled { return }
            self?.apply(out)
        }
    }

    @MainActor private func apply(_ o: Output) {
        profile = o.profile; scored = o.scored; cooledCount = o.cooled; insight = o.insight; samplesCount = o.samples; topNews = o.news; because = o.because
        upcomingCount = o.upcomingCount; upcomingFav = o.upcomingFav; birthdays = o.birthdays; ready = true
    }

    static func compute(_ i: Input) -> Output {
        let favs = i.performers.filter { $0.fav || $0.rating >= 4 }
        let withF = favs.filter { i.feats[$0.id] != nil }
        let profile = buildProfile(withF.compactMap { i.feats[$0.id] }, total: favs.count,
                                   weights: withF.map { tasteWeight(fav: $0.fav, rating: $0.rating) }, ignore: i.ignore)
        let all = hybridRecommend(pool: i.pool, lib: i.performers, works: i.works, feats: i.candFeats, profile: profile,
                                  feedback: i.feedback, fieldWeights: userFieldWeights(i.answers), hidden: i.hidden)
        let scored = all.filter { !i.cooled.contains($0.id) }
        let s = samples(i.performers, i.feats)
        let insight = s.count >= 6 ? tasteDNA(s).strong.first : nil
        let news = Array(newsFeed(lib: i.performers, log: i.newsLog).filter { $0.date <= todayStr() }.prefix(3))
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
        let up = i.works.filter { $0.isUpcoming(now: now) }
        let upFav = Array(up.filter { $0.who.contains(where: \.fav) }.sorted { $0.date < $1.date }.prefix(8))
        return Output(profile: profile, scored: scored, cooled: all.count - scored.count, insight: insight, samples: s.count, news: news, because: because,
                      upcomingCount: up.count, upcomingFav: upFav, birthdays: Array(upcomingBirthdays(i.performers.filter { !$0.isMinor }).prefix(20)))
    }
}

/// عنصر غير مرئي في الجذر: يراقب مفتاح التغيير ويطلب إعادة الحساب في الخلفية.
struct DerivedDriver: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: Derived.key(model), initial: true) { _, _ in model.derived.refresh(model) }
    }
}
