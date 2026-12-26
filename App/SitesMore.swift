import SwiftUI
import AVFoundation
import Observation
import FavCore

// «مثل هذا»، القنوات اللي يتابعها، إنقاذ المحفوظ اللي انحذف، «لمحات»، وفلتر الوسوم.
// القواعد في FavCore (SiteTags / SiteChannels / SiteRescue / SiteSimilar) ونفسها على التلفزيون tv/.../sites و ui/sites/SiteMore.kt.

// MARK: «مثل هذا»

enum SimilarFinder {
    struct Answer: Sendable {
        var hits: [SimilarHit] = []
        /// ليش القائمة فاضية.
        var why = ""
    }
    @MainActor private static var kept: [String: (at: Date, answer: Answer)] = [:]

    @MainActor static func seed(_ e: BrowseEntry, _ m: AppModel) -> SimilarSeed {
        let names = e.performerIds.compactMap { m.performer($0)?.name }
        if let page = e.page ?? e.itemKey.flatMap({ $0.hasPrefix("site:") ? String($0.dropFirst(5)) : nil }), e.workKey == nil {
            let h = e.siteHit ?? SitePlayQueue.hit(page) ?? SiteCatalog.byHost(SiteCapture.host(page)).map { SiteHit(siteId: $0.id, title: e.title, page: page, thumb: e.poster, durSec: e.durSec) }
            return seed(h, page: page, title: e.title, who: e.performerIds, names: names)
        }
        return SimilarSeed(title: e.title, who: e.performerIds, names: names, tags: SiteTags.of(e.title, tags: e.tags, names: names), studio: e.studio)
    }
    @MainActor private static func seed(_ h: SiteHit?, page: String, title: String, who: [String], names: [String]) -> SimilarSeed {
        let f = SiteFacts.shared.get(page)
        return SimilarSeed(title: h?.title ?? title, page: page, who: who, names: names, tags: SiteTags.union(h.map { SiteTags.of($0) } ?? [], f?.tags ?? []), channelName: f?.chanName ?? "", hit: h)
    }

    /// كل المرشحين من مصدر واحد؛ nil = ما رد.
    private struct Batch: Sendable { var hits: [SiteHit]?; var from: SimilarFrom; var tags: [String] = []; var channel = "" }

    /// من نتايجها وقناته وقائمة الموقع نفسه وبحثين. [update] توصله القائمة وهي تكبر. ما ترجع فاضية بدون سبب.
    @MainActor static func find(_ asked: SimilarSeed, _ m: AppModel, update: @escaping @MainActor (Answer) -> Void = { _ in }) async -> Answer {
        let key = asked.page.isEmpty ? "w:" + asked.title + asked.who.joined() : asked.page
        if let k = kept[key], Date().timeIntervalSince(k.at) < 1800 { return k.answer }
        let library = m.performers + m.unverified, works = m.works
        await SiteStore.shared.load()
        let marks = SiteStore.shared.marks, on = SitesPrefs.shared.enabled
        let (gate, taste) = await Task.detached(priority: .userInitiated) { (SiteStranger(library), SiteTaste(performers: library, works: works, marks: marks)) }.value
        if asked.who.contains(where: { !gate.adult($0) }) || asked.hit.map({ gate.who($0) == nil }) == true { return Answer(why: "ما أدوّر لفيديو ممثلته مو مؤكد عمرها") }
        if on.isEmpty { return Answer(why: "المواقع كلها مقفّلة. شغّلها من «إدارة المواقع»") }
        var s = asked, cands: [SimilarRules.Cand] = [], answered = 0, failed = 0
        func answer() async -> Answer {
            let seed = s, l = cands
            var a = Answer(hits: await Task.detached(priority: .userInitiated) { SimilarRules.rank(seed, l) { h, w in taste.of(h, who: w).score } }.value)
            if a.hits.isEmpty { a.why = answered == 0 && failed > 0 ? "المواقع ما ردت. جرّب بعد شوي أو شغّل الـVPN" : "ما لقيت شي يشبهه في مواقعك الحين" }
            return a
        }
        let people = asked.who.compactMap { m.performer($0) }.prefix(2), setups = people.compactMap { SiteFeed.Setup($0.name, depth: .row, model: m) }
        let onIds = Set(on.map(\.id))
        let near = on.filter { $0.id == asked.hit?.siteId } + on.filter { SiteCatalog.homeSet.contains($0.id) && $0.id != asked.hit?.siteId }
        let queries = SimilarRules.queries(asked)
        await withTaskGroup(of: [Batch].self) { g in
            for p in setups { g.addTask { [Batch(hits: await SiteFeed.hits(p, depth: .row, limit: 60), from: .hers)] } }
            if let h = asked.hit, let def = h.site { g.addTask { await Self.around(h, def) } }
            for q in queries { for d in near.prefix(3) { g.addTask {
                let r = await SitesNet.guarded(d, seconds: 15, skipFailed: true) { try await SitesNet.search(d, q) }
                return [Batch(hits: r.state == .ok || r.state == .empty ? Array(r.hits.prefix(30)) : nil, from: .search)]
            } } }
            for await batches in g where !Task.isCancelled {
                for b in batches {
                    s.tags = SiteTags.union(s.tags, b.tags)
                    if !b.channel.isEmpty { s.channelName = b.channel }
                    guard let hits = b.hits else { failed += 1; continue }
                    answered += 1
                    for h in hits where !marks.hidden.contains(h.page) && onIds.contains(h.siteId) {
                        guard let who = gate.who(h) else { continue }
                        if who.contains(where: { marks.ignored.contains("p:" + $0) || marks.notHer.contains($0 + "|" + h.page) }) { continue }
                        cands.append(.init(h, b.from == .hers && who.isEmpty ? Array(s.who.prefix(1)) : who, b.from))
                    }
                }
                if !cands.isEmpty { update(await answer()) }
            }
        }
        if Task.isCancelled { return Answer() }
        let a = await answer()
        if !a.hits.isEmpty {
            if kept.count > 6 { kept = [:] }
            kept[key] = (Date(), a)
        }
        SitePlayQueue.note(a.hits.map(\.hit))
        for x in a.hits { SitePlayQueue.setWho(x.hit.page, x.who) }
        return a
    }

    /// صفحة الفيديو نفسه: اللي يقترحه الموقع معه، وقناته.
    private static func around(_ h: SiteHit, _ def: SiteDef) async -> [Batch] {
        let p = await SitesNet.openPage(h)
        guard let f = p.fact, !p.html.isEmpty else { return [Batch(hits: nil, from: .related)] }
        var out = [Batch(hits: SiteParse.page(def, p.html, at: p.url).filter { $0.page != h.page }, from: .related, tags: f.tags ?? [], channel: f.chanName ?? "")]
        if let c = f.channel { out.append(Batch(hits: await SitesNet.channel(def, c.url)?.hits, from: .channel)) }
        return out
    }

    /// لـ«وش بعده» في المشغّل: أحسن واحد مثله ما شافه؛ nil = ما فيه.
    @MainActor static func next(_ page: String, _ m: AppModel) async -> SiteHit? {
        guard let h = SitePlayQueue.hit(page) else { return nil }
        let who = SitePlayQueue.who(page), marks = SiteStore.shared.marks, played = Set(marks.played.map(\.page))
        let a = await find(seed(h, page: page, title: h.title, who: who, names: who.compactMap { m.performer($0)?.name }), m)
        return a.hits.first { !marks.seen.contains($0.hit.page) && !played.contains($0.hit.page) && HitRules.full($0.hit.durSec, 0) }?.hit
    }
}

/// صفحة «مثل هذا».
struct SiteSimilarView: View {
    @Environment(AppModel.self) private var model
    let entry: BrowseEntry
    @State private var store = SiteStore.shared
    @State private var answer: SimilarFinder.Answer?
    @State private var found = -1
    @State private var busy = true
    @State private var round = 0
    @State private var smart = WatchSmartPlay()

    var body: some View {
        let list = (answer?.hits ?? []).filter { !store.marks.hidden.contains($0.hit.page) }.map { BrowseEntry.site($0.hit, who: $0.who, marks: store.marks, why: $0.why) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.m) {
                Text(HitRules.display(entry.title)).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2).padding(.horizontal, Space.page)
                if busy || !list.isEmpty {
                    HStack(spacing: Space.s) {
                        if busy, !list.isEmpty { ProgressView().controlSize(.small) }
                        Text(list.isEmpty ? "أدوّر على اللي يشبهه…" : "\(list.count) فيديو").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }.padding(.horizontal, Space.page)
                    if list.isEmpty { LoadingRows().padding(.horizontal, Space.page) }
                    SteadyGrid(entries: list, key: "\(round)", hidden: store.marks.hidden, names: Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }), smart: smart, showWhy: true)
                } else {
                    EmptyStateView(icon: "sparkles", title: "ما لقيت شي يشبهه", message: answer?.why ?? "كل اللي لقيته مخفي عندك", actionTitle: "جرّب مرة ثانية") { round += 1 }
                }
            }.padding(.vertical, Space.m)
        }
        .themedScreen()
        .navigationTitle("مثل هذا").navigationBarTitleDisplayMode(.inline)
        .watchSmartPlay(smart)
        .task(id: round) {
            if !busy, found == round { return }   // رجع من فيديو: نفس القائمة
            if found != round { answer = nil }
            busy = true; found = round
            if DemoData.enabled {
                let l = SiteFetch.demoHits(Array(model.performers.filter { !$0.isMinor }.prefix(2)))
                answer = SimilarFinder.Answer(hits: l.map { SimilarHit(hit: $0.hit, who: $0.who, why: SiteTags.of($0.hit).first.map { SiteTags.title($0) } ?? "نفس الممثلة") }); busy = false
                return
            }
            let a = await SimilarFinder.find(SimilarFinder.seed(entry, model), model) { a in answer = a }
            if !Task.isCancelled { answer = a; busy = false }
        }
    }
}

/// شبكة كروت المواقع برا المتصفح، وتحت كل واحد ليش طلع.
struct SiteCardsGrid: View {
    @Environment(AppModel.self) private var model
    let entries: [BrowseEntry]
    let smart: WatchSmartPlay
    var body: some View {
        let names = Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: Space.m, alignment: .top)], spacing: Space.page) {
            ForEach(entries.uniqued) { e in BrowseCell(e: e, names: names, smart: smart, line: entries, showWhy: true) }
        }.padding(.horizontal, Space.page)
    }
}

// MARK: القنوات

@MainActor @Observable final class SiteFollows {
    static let shared = SiteFollows()
    /// وش صار في آخر «تابع».
    var said = ""
    private(set) var busy = false
    private init() {}

    /// رابط قناة ملصوق من موقع نعرفه؛ nil = شي ثاني.
    static func parse(_ text: String) -> (def: SiteDef, url: String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let d = SiteCatalog.byHost(SiteCapture.host(t.contains("://") ? t : "https://" + t)), let u = SiteChannels.clean(t, own: { SiteCatalog.byHost($0)?.id == d.id }) else { return nil }
        return (d, u)
    }

    func add(_ text: String, _ m: AppModel) async {
        guard let (d, u) = Self.parse(text) else { said = "هذا مو رابط قناة. افتح صفحة القناة أو الاستديو في الموقع والصق رابطها"; return }
        if SiteStore.shared.follows(d.id, u) { said = "تتابعها من قبل"; return }
        said = "أفتح القناة…"; busy = true
        defer { busy = false }
        guard let got = await SitesNet.channel(d, u) else { said = "ما قدرت أفتح \(d.name) الحين. جرّب بعد شوي"; return }
        guard let first = got.hits.first else { said = "فتحت الصفحة بس ما لقيت فيها فيديوهات"; return }
        SiteStore.shared.follow(d, SiteChannel(u, got.title.isEmpty ? SiteChannels.slug(u) : got.title), thumb: first.thumb)
        said = "تابعتها، وجديدها يطلع لك"
        await look(m, max: 1)
    }

    /// قناة فيديو: من صفحته.
    func fromVideo(_ h: SiteHit, _ m: AppModel) async {
        guard let def = h.site else { return }
        m.flash("أشوف مين صاحب الفيديو…")
        var f = SiteFacts.shared.get(h.page)
        if f?.tags == nil { f = await SitesNet.readFact(h) }
        guard let c = f?.channel, !c.url.isEmpty else { m.flash("صفحة الفيديو ما تذكر قناة أو استديو"); return }
        if SiteStore.shared.follows(def.id, c.url) { m.flash("تتابع «\(c.title)» من قبل"); return }
        SiteStore.shared.follow(def, c, thumb: h.thumb)
        m.flash("تابعت «\(c.title)»، وجديدها يطلع لك") { SiteStore.shared.unfollow(def.id + "|" + c.url) }
        await look(m, max: 1)
    }

    /// القنوات اللي جا دورها، وحدة وحدة. false = ما فيه.
    @discardableResult func look(_ m: AppModel, max: Int) async -> Bool {
        await SiteStore.shared.load(); await SiteNewsStore.shared.load()
        let follows = SiteStore.shared.marks.follows, keys = Set(follows.map(\.key)), store = SiteNewsStore.shared
        if store.news.items.contains(where: { $0.from.map { !keys.contains($0) } ?? false }) { store.update { $0.forget(except: keys) } }
        let due = Array(store.news.dueChannels(follows.filter { SitesPrefs.shared.isOn($0.site) }, now: nowMs()).prefix(max))
        if due.isEmpty { return false }
        let library = m.performers + m.unverified
        let gate = await Task.detached(priority: .utility) { SiteStranger(library) }.value
        for f in due {
            guard let def = SiteCatalog.def(f.site) else { continue }
            let got = await SitesNet.channel(def, f.page)
            if Task.isCancelled { return true }
            let hits = got?.hits ?? []
            store.update { n in
                if hits.isEmpty { n.channelNothing(f.key, now: nowMs()) } else { n.channelStep(f.key, hits, now: nowMs(), who: { h in gate.who(h) }) }
            }
        }
        return true
    }
    func checkAll(_ m: AppModel) async {
        busy = true
        defer { busy = false }
        let keys = SiteStore.shared.marks.follows.map(\.key)
        SiteNewsStore.shared.update { n in for k in keys { n.at["c:" + k] = nil } }
        await look(m, max: keys.count)
    }
}

/// «القنوات اللي تتابعها»: القائمة، جديدها، وإضافة برابط.
struct SiteFollowsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var store = SiteStore.shared
    @State private var news = SiteNewsStore.shared
    @State private var follows = SiteFollows.shared
    @State private var text = ""
    @State private var opened: Follow?
    @State private var smart = WatchSmartPlay()
    @FocusState private var typing: Bool

    var body: some View {
        ThemedList {
            SwiftUI.Section {
                HStack(spacing: Space.s) {
                    TextField("رابط القناة أو الاستديو", text: $text).focused($typing).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(send).fieldFace()
                    if follows.busy { ProgressView().frame(width: 64) } else { Button("تابع", action: send).buttonStyle(.primary).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty) }
                }
                if !follows.said.isEmpty { Text(follows.said).font(Theme.font(TextSize.note)).foregroundStyle(Theme.text) }
            } footer: { Text("أو اضغط مطوّل على أي فيديو من المواقع واختر «تابع القناة». جديدها يوصلك هنا وفي «المشاهدة» والتنبيهات.").font(Theme.font(TextSize.small)) }
            if store.marks.follows.isEmpty { EmptyNote(icon: "play.rectangle.on.rectangle", title: "ما تتابع قنوات للحين", message: "الصق رابط قناة أو استديو فوق.") } else { list }
        }
        .navigationTitle("القنوات").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) { Button { Task { await follows.checkAll(model) } } label: { Image(systemName: "arrow.clockwise") }.disabled(follows.busy || store.marks.follows.isEmpty).accessibilityLabel("شف الجديد الحين") }
        }
        .themedScreen()
        .navigationDestination(item: $opened) { f in SiteChannelView(follow: f) }
        .task { await store.load(); await news.load(); if DemoData.enabled { demo() } }
        .onDisappear { follows.said = "" }
    }
    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        text = ""; typing = false; Haptic.tap()
        Task { await follows.add(t, model) }
    }
    private func demo() {
        guard store.marks.follows.isEmpty, let d = SiteCatalog.def("redtube") else { return }
        for n in ["Blue Room Studio", "Garden House"] { store.follow(d, SiteChannel("https://demo.invalid/channels/\(n.count)", n)) }
    }

    private var list: some View {
        SwiftUI.Section {
            ForEach(store.marks.follows) { f in
                Button { opened = f } label: {
                    HStack(spacing: 14) {
                        CardImage(ratio: 16 / 9, width: 112) { PhotoView(ref: f.thumb, trusted: true) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(SiteCatalog.def(f.site)?.name ?? f.site).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                        let n = news.news.items.filter { $0.from == f.key && $0.fresh && !store.marks.seen.contains($0.hit.page) }.count
                        if n > 0 { TagBadge(text: "\(n) جديد") }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .onDelete { idx in let l = store.marks.follows; for i in idx where l.indices.contains(i) { store.unfollow(l[i].key) } }
        } header: { ListHeader("تتابع \(store.marks.follows.count)") } footer: { Text("اسحب لليسار عشان توقف المتابعة.").font(Theme.font(TextSize.small)) }
    }
}

/// أجدد فيديوهات قناة، تنقرا الحين.
struct SiteChannelView: View {
    @Environment(AppModel.self) private var model
    let follow: Follow
    @State private var store = SiteStore.shared
    @State private var got: [SimilarHit]?
    @State private var round = 0
    @State private var smart = WatchSmartPlay()
    var body: some View {
        ScrollView {
            if let got {
                let list = got.filter { !store.marks.hidden.contains($0.hit.page) }.map { BrowseEntry.site($0.hit, who: $0.who, marks: store.marks) }
                if list.isEmpty { EmptyStateView(icon: "play.rectangle.on.rectangle", title: "ما طلع لي شي منها", message: "الموقع ما رد أو ما فيها فيديوهات تنعرض. جرّب بعد شوي أو شغّل الـVPN.", actionTitle: "جرّب مرة ثانية") { round += 1 } }
                else { SiteCardsGrid(entries: list, smart: smart).padding(.vertical, Space.m) }
            } else { LoadingRows().padding(.horizontal, Space.page).padding(.top, Space.m) }
        }
        .themedScreen()
        .navigationTitle(follow.title).navigationBarTitleDisplayMode(.inline)
        .watchSmartPlay(smart)
        .task(id: round) {
            got = nil
            if DemoData.enabled { got = SiteFetch.demoHits(Array(model.performers.filter { !$0.isMinor }.prefix(1))).map { SimilarHit(hit: $0.hit, who: $0.who, why: "") }; return }
            let library = model.performers + model.unverified, f = follow
            var l: [SimilarHit] = []
            if let def = SiteCatalog.def(f.site), let r = await SitesNet.channel(def, f.page) {
                l = await Task.detached(priority: .userInitiated) { let g = SiteStranger(library); return r.hits.compactMap { h in g.who(h).map { SimilarHit(hit: h, who: $0, why: "") } } }.value
            }
            if Task.isCancelled { return }
            SitePlayQueue.note(l.map(\.hit))
            for x in l { SitePlayQueue.setWho(x.hit.page, x.who) }
            got = l
        }
    }
}

// MARK: الإنقاذ

/// الفيديوهات المحفوظة واللي وقف في نصها تنفتح صفحاتها كل فترة والجوال مرتاح ([SitePrep]). اللي انحذف مرتين في يومين تنحط مكانه نسخة
/// أكيدة من نفس الفيديو، وبدونها يتعلّم «انحذف من الموقع».
@MainActor @Observable final class SiteRescue {
    static let shared = SiteRescue()
    private struct Kept: Codable { var marks: [String: RescueMark] = [:]; var fresh: [String: Int64] = [:] }
    private var state = Kept()
    @ObservationIgnored private var loaded = false
    nonisolated private static let file = "site_rescue.json"
    nonisolated static let gone = "انحذف من الموقع", found = "لقيت له نسخة ثانية"
    private init() {}

    func load() async {
        if loaded { return }
        let s = await Task.detached(priority: .utility) { WatchFiles.read(Self.file, Kept.self) }.value
        if loaded { return }
        loaded = true
        if let s { state = s }
    }
    private func save() { WatchFiles.write(Self.file, state, delay: 1) }

    func lost(_ page: String) -> Bool { (state.marks[page]?.lost ?? 0) > 0 }
    /// الملاحظات على الكروت: الصفحة ← وش صار لها.
    var notes: [String: String] {
        let from = nowMs() - 30 * 24 * 3_600_000
        var out = state.fresh.filter { $0.value > from }.mapValues { _ in Self.found }
        for (p, m) in state.marks where m.lost > 0 { out[p] = Self.gone }
        return out
    }

    private func waiting() -> [(page: String, hit: SiteHit)] {
        var out: [(page: String, hit: SiteHit)] = [], seen = Set<String>()
        for k in SiteStore.shared.marks.saved { if let h = k.hit, seen.insert(k.page).inserted { out.append((k.page, h)) } }
        for e in WatchHistory.shared.inProgress where e.item.key.hasPrefix("site:") {
            let page = String(e.item.key.dropFirst(5))
            guard let d = SiteCatalog.byHost(SiteCapture.host(page)), seen.insert(page).inserted else { continue }
            out.append((page, SiteHit(siteId: d.id, title: e.item.title, page: page, thumb: e.item.poster, durSec: safeInt(e.len))))
        }
        return out.filter { SitesPrefs.shared.isOn($0.hit.siteId) }
    }

    /// نظرة وحدة. false = ما فيه شي جا دوره.
    func step(_ m: AppModel) async -> Bool {
        await load()
        let all = waiting(), now = nowMs()
        // بدّلها الجهاز الثاني ووصلت بالمزامنة: نقولها هنا بعد
        for k in SiteStore.shared.marks.saved where k.was != nil && SiteStore.shared.marks.upgraded[k.page] == nil && state.fresh[k.page] == nil { state.fresh[k.page] = now }
        let open = all.filter { !SitesPrefs.shared.recentlyFailed($0.hit.siteId) }.map(\.page)
        guard let page = RescueRules.next(open, state.marks, now: now), let h = all.first(where: { $0.page == page })?.hit else { return false }
        let p = await SitesNet.openPage(h)
        if Task.isCancelled { return true }
        let r = RescueRules.seen(state.marks[page], p.gone ? .gone : p.fact != nil ? .alive : .unknown, now: now)
        let keep = Set(all.map(\.page))
        state.marks = state.marks.filter { keep.contains($0.key) }
        state.marks[page] = r.mark
        save()
        if r.search { await search(h, m) }
        return true
    }

    /// يدوّر له نسخة الحين («دوّر له نسخة»). nil = ما فيه نسخة أكيدة.
    @discardableResult func search(_ h: SiteHit, _ m: AppModel) async -> SiteHit? {
        await load()
        guard let (people, hers) = await Self.people(h, m) else { return await give(h, nil) }
        let q = SiteQuery(title: HitRules.display(h.title), performers: people.prefix(2).map(\.name), durSec: h.durSec)
        let hits = await SitesNet.searchAll(q, sites: SitesPrefs.shared.enabled)
        if Task.isCancelled { return nil }
        // ولا موقع رد: ما نقول «انحذف» والشبكة طايحة
        if hits.isEmpty, !SitesPrefs.shared.health.values.contains(where: { !$0.failed && Date().timeIntervalSince($0.at) < 120 }) { return nil }
        let marks = state.marks, hidden = SiteStore.shared.marks.hidden, names = hers
        var best = RescueRules.replacement(h, hits, hers: { x in names.contains { $0.isFirm(x.title, x.names) } }, dead: { hidden.contains($0) || (marks[$0]?.dead ?? 0) > 0 })
        if let b = best { let p = await SitesNet.openPage(b); if p.gone || p.fact == nil { best = nil } }
        return await give(h, best)
    }

    /// ممثلاته من المكتبة وأسماؤهن. nil = ما نعرفهن، أو وحدة مو مؤكد إنها فوق 18: ما ندوّر له.
    static func people(_ h: SiteHit, _ m: AppModel) async -> (people: [Performer], hers: [HitRules.Her])? {
        let library = m.performers + m.unverified
        var ids = SiteStore.shared.marks.saved.first { $0.page == h.page }?.who ?? []
        if ids.isEmpty { ids = SitePlayQueue.who(h.page) }
        if ids.isEmpty { ids = SiteStore.shared.who(h.page) }
        if ids.isEmpty { ids = await Task.detached(priority: .utility) { SiteStranger(library).who(h) }.value ?? [] }
        let people = ids.compactMap { id in library.first { $0.id == id } }
        guard !people.isEmpty, people.count == ids.count, !people.contains(where: \.isMinor) else { return nil }
        var hers: [HitRules.Her] = []
        for p in people { hers.append(await SiteNames.shared.her(p, library: library, wrong: [])) }
        return (people, hers)
    }

    /// مكان الوقوف و«كمّل»: من نفس الثانية وبنفس المكان.
    static func moveProgress(_ old: String, _ b: SiteHit) {
        let at = SitesPrefs.shared.position(old)
        if at > 0 { SitesPrefs.shared.savePosition(b.page, at, dur: Double(max(b.durSec, Int(at) + 60))) }
        guard var e = WatchHistory.shared.entry("site:" + old), e.done || e.pos >= 20 else { return }
        e.item.key = "site:" + b.page
        if !b.thumb.isEmpty { e.item.poster = b.thumb }
        e.item.studio = b.siteName
        if b.durSec > 0 { e.len = Double(b.durSec) }
        if let had = WatchHistory.shared.entry(e.item.key), !had.done, had.pos < 20 { e.updated = max(e.updated, had.updated + 1) }   // كان مشال من هنا («رجّع القديمة»)
        WatchHistory.shared.mergeRemote([e])
        WatchHistory.shared.remove("site:" + old)
    }

    private func give(_ h: SiteHit, _ best: SiteHit?) async -> SiteHit? {
        let now = nowMs()
        guard let b = best else {
            var x = state.marks[h.page] ?? RescueMark()
            x.at = now; x.lost = now
            if x.dead == 0 { x.dead = now }
            state.marks[h.page] = x; save()
            return nil
        }
        SiteStore.shared.replace(h.page, with: b)
        Self.moveProgress(h.page, b)
        state.marks[h.page] = nil; state.marks[b.page] = RescueMark(at: now)
        state.fresh[b.page] = now
        if state.fresh.count > 600 { state.fresh = Dictionary(uniqueKeysWithValues: state.fresh.sorted { $0.value > $1.value }.prefix(600).map { ($0.key, $0.value) }) }
        save()
        return b
    }
}

// MARK: «لمحات»

/// قائمة «لمحات»: تكمل من مكانها لو طلع ورجع، واللي مر عليه ما يرجع.
@MainActor @Observable final class GlimpseFeed {
    static let shared = GlimpseFeed()
    private(set) var items: [GlimpseRules.Item] = []
    var at: String?
    private(set) var dry = false
    private(set) var busy = false
    @ObservationIgnored private var asked = Set<String>()
    @ObservationIgnored private var shown: [UInt32] = []
    @ObservationIgnored private var loaded = false
    nonisolated private static let file = "site_glimpse.json"
    private init() {}

    func again() { items = []; at = nil; asked = []; dry = false }
    func met(_ i: GlimpseRules.Item) { shown = GlimpseRules.met(shown, i.hit); WatchFiles.write(Self.file, shown, delay: 2) }
    func drop(_ i: GlimpseRules.Item) {
        guard let n = items.firstIndex(of: i) else { return }
        let next = n + 1 < items.count ? items[n + 1].id : n > 0 ? items[n - 1].id : nil
        items.remove(at: n)
        at = next
    }

    /// يزيد القائمة قبل ما يوصل آخرها: ثلاث ممثلات في المرة، ومع الأولى جديد القنوات والبحث اليومي.
    func fill(_ m: AppModel) async {
        guard !busy, !dry else { return }
        busy = true
        defer { busy = false }
        await SiteStore.shared.load(); await SiteNewsStore.shared.load()
        if !loaded { shown = await Task.detached(priority: .utility) { WatchFiles.read(Self.file, [UInt32].self) }.value ?? []; loaded = true }
        let library = m.performers + m.unverified, works = m.works, marks = SiteStore.shared.marks, on = Set(SitesPrefs.shared.enabled.map(\.id))
        let day = Int(nowMs() / 86_400_000)
        while items.count - (items.firstIndex { $0.id == at } ?? 0) < 5, !Task.isCancelled {
            let ok = m.performers.filter { !$0.isMinor && !$0.name.isEmpty && !marks.ignored.contains("p:" + $0.id) }
            let favs = ok.filter { $0.fav || $0.rating >= 4 }
            let turn = Array((favs.isEmpty ? ok : favs).filter { !asked.contains($0.id) }.sorted { SiteNewsKey.of($0.id, day) < SiteNewsKey.of($1.id, day) }.prefix(3))
            var found: [(h: SiteHit, pid: String?)] = []
            if asked.isEmpty { for i in SiteNewsStore.shared.news.items { if let h = i.hit.hit { found.append((h, i.hit.who.first)) } } }
            for p in turn {
                if DemoData.enabled { for x in SiteFetch.demoHits([p]) { found.append((x.hit, p.id)) }; continue }
                guard let s = SiteFeed.Setup(p.name, depth: .row, model: m) else { continue }
                let l = (try? await withTimeout(25) { await SiteFeed.hits(s, depth: .row, limit: 80) }) ?? nil
                for h in l ?? [] { found.append((h, p.id)) }
            }
            if Task.isCancelled { return }
            asked.formUnion(turn.map(\.id))
            let have = Set(items.flatMap { $0.hit.copies.map(\.page) }), met = Set(shown), last = items.last?.who ?? [], all = found, demo = DemoData.enabled
            let more = await Task.detached(priority: .userInitiated) { () -> [GlimpseRules.Item] in
                let gate = SiteStranger(library), taste = SiteTaste(performers: library, works: works, marks: marks), played = Set(marks.played.map(\.page))
                func like(_ h: SiteHit, _ who: [String]) -> (score: Double, why: String) { taste.of(h, who: who, tags: h.tags.map { SiteTags.query($0) }) }
                var out: [GlimpseRules.Item] = []
                for (h, pid) in all {
                    if have.contains(h.page) || marks.seen.contains(h.page) || marks.hidden.contains(h.page) || played.contains(h.page) || !(demo || on.contains(h.siteId)) { continue }
                    guard let named = gate.who(h) else { continue }
                    var who = pid.map { gate.adult($0) ? [$0] : [] } ?? []
                    for id in named where !who.contains(id) { who.append(id) }
                    if who.contains(where: { marks.notHer.contains($0 + "|" + h.page) }) || (!who.isEmpty && who.allSatisfy { marks.ignored.contains("p:" + $0) }) { continue }
                    let w = like(h, who).why
                    out.append(.init(h, who, w.isEmpty ? "" : "تحب «\(w)»"))
                }
                return GlimpseRules.order(out, shown: met, last: last) { like($0.hit, $0.who).score }
            }.value
            items += more
            if at == nil { at = items.first?.id }
            if more.isEmpty, turn.isEmpty { dry = true; return }
        }
    }
}
/// ترتيب ثابت لليوم، ويتغيّر كل يوم.
private enum SiteNewsKey { static func of(_ id: String, _ day: Int) -> UInt32 { GlimpseRules.key("\(day)|" + id) } }

/// «لمحات»: ثواني صامتة من كل فيديو تملا الشاشة. تسحب للي بعده، وضغطة تشغّله كامل.
struct GlimpseView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var feed = GlimpseFeed.shared
    @State private var store = SiteStore.shared
    @State private var play: SitePlayItem?
    @State private var similar: BrowseEntry?
    @State private var active = true

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if feed.items.isEmpty { empty } else { pages }
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }.accessibilityLabel("إغلاق")
                Spacer()
                BlackoutButton(pause: { active = false }, resume: { active = true })
            }.foregroundStyle(.white).padding(.horizontal, Space.page)
        }
        .statusBarHidden()
        .task { await feed.fill(model) }
        .onChange(of: feed.at) { Task { await feed.fill(model) } }
        .fullScreenCover(item: $play, onDismiss: { active = true }) { p in SitePlayerView(item: p) }
        .sheet(item: $similar, onDismiss: { active = true }) { e in NavigationStack { SiteSimilarView(entry: e) } }
        .playerScreen()
    }

    @ViewBuilder private var empty: some View {
        VStack(spacing: Space.page) {
            Spacer()
            if feed.dry {
                EmptyStateView(icon: "rectangle.stack", title: "خلصت اللمحات", message: "شفت كل الجديد لمفضلاتك. تطلع لك غيرها أول ما ينزل شي.", actionTitle: "دوّر مرة ثانية") { feed.again(); Task { await feed.fill(model) } }
            } else {
                ProgressView().tint(.white)
                Text("أجهّز لك لمحات…").foregroundStyle(.white)
            }
            Spacer()
        }.frame(maxWidth: .infinity)
    }

    private var pages: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(feed.items) { i in page(i).containerRelativeFrame([.horizontal, .vertical]) }
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $feed.at)
        .ignoresSafeArea()
    }

    private func page(_ i: GlimpseRules.Item) -> some View {
        let now = feed.items.firstIndex { $0.id == feed.at } ?? 0, mine = feed.items.firstIndex(of: i) ?? 0
        return ZStack(alignment: .bottom) {
            Color.black
            GlimpseLook(hit: i.hit, on: mine == now && active, near: mine == now || mine == now + 1)
                .contentShape(Rectangle()).onTapGesture { whole(i) }
                .accessibilityLabel(HitRules.display(i.hit.title)).accessibilityHint("يشغّله كامل").accessibilityAddTraits(.isButton)
            GlimpseBar(item: i, names: i.who.compactMap { model.performer($0)?.name }, saved: store.marks.savedPages.contains(i.hit.page),
                       play: { whole(i) }, save: { store.toggleSaved(i.hit, who: i.who) }, like: { active = false; similar = BrowseEntry.site(i.hit, who: i.who, marks: store.marks) }, no: { dislike(i) })
        }
        .clipped()
        .task(id: mine == now) {
            guard mine == now else { return }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { feed.met(i) }
        }
    }
    private func whole(_ i: GlimpseRules.Item) {
        SitePlayQueue.note(feed.items.map(\.hit))
        for x in feed.items { SitePlayQueue.setWho(x.hit.page, x.who) }
        SitePlayQueue.setLine(Array(feed.items.drop { $0.id != i.id }.map(\.hit)))
        active = false
        play = SitePlayItem(page: i.hit.page, title: HitRules.display(i.hit.title), thumb: i.hit.thumb)
    }
    private func dislike(_ i: GlimpseRules.Item) {
        store.hide(i.hit)
        withAnimation { feed.drop(i) }
        model.flash("تمام، أقلل اللي مثله") { SiteStore.shared.bringBack(i.hit, pid: nil) }
        Task { await feed.fill(model) }
    }
}

private struct GlimpseBar: View {
    let item: GlimpseRules.Item
    let names: [String]
    let saved: Bool
    let play: () -> Void, save: () -> Void, like: () -> Void, no: () -> Void
    var body: some View {
        let h = item.hit, q = SiteChoice.quality(h)
        VStack(alignment: .leading, spacing: Space.s) {
            if !names.isEmpty { Text(names.prefix(3).joined(separator: "، ")).font(Theme.display(24)).foregroundStyle(.white).lineLimit(1) }
            Text(HitRules.display(h.title)).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(.white).lineLimit(2)
            Text([h.siteName, h.durSec > 0 ? "\(h.durSec / 60) د" : "", q > 0 ? WatchBrowse.qualityLabel(q) : "", item.why].facts("  "))
                .font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: Space.s) {
                Chip(text: "شغّله كامل", on: true, icon: "play.fill", action: play)
                Chip(text: saved ? "محفوظ" : "احفظه", on: saved, icon: saved ? "bookmark.fill" : "bookmark", action: save)
                Chip(text: "مثله", icon: "sparkles", action: like)
                Chip(text: "مو ذوقي", icon: "hand.thumbsdown", action: no)
            } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.page).padding(.bottom, 44).padding(.top, 60)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
    }
}

/// المقطع القصير، وإلا صور الفيديو بالدور. اللي بعده يتحمّل قبل دوره ويبقى واقف.
private struct GlimpseLook: View {
    let hit: SiteHit
    let on: Bool
    let near: Bool
    @State private var stills = false
    @State private var at = 0
    var body: some View {
        let l = stills || hit.clip.isEmpty ? SitePeek.stills(hit) : []
        ZStack {
            if near || on { Color.clear.overlay { PhotoView(ref: l.isEmpty ? hit.thumb : l[at % l.count], trusted: true).id(l.isEmpty ? -1 : at % l.count) }.clipped() }
            if near, !stills, let u = URL(string: hit.clip), !hit.clip.isEmpty {
                GlimpseClip(url: u, headers: SitesNet.headers(referer: (hit.site?.base ?? "") + "/"), on: on) { stills = true }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .task(id: on && !l.isEmpty) {
            while on, !l.isEmpty, !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_300_000_000); at += 1 }
        }
    }
}

private struct GlimpseClip: UIViewRepresentable {
    let url: URL
    let headers: [String: String]
    let on: Bool
    let failed: () -> Void
    @MainActor final class Coordinator {
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
        var watch: Task<Void, Never>?
        var on = false
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> PlayerLayerView.V {
        let v = PlayerLayerView.V(), c = context.coordinator
        c.player.isMuted = true
        c.player.preventsDisplaySleepDuringVideoPlayback = false
        if DemoWall.allows(url, demo: DemoData.enabled) { c.looper = AVPlayerLooper(player: c.player, templateItem: AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))) }
        v.pl.player = c.player
        v.pl.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: PlayerLayerView.V, context: Context) {
        let c = context.coordinator
        guard c.on != on else { return }
        c.on = on
        c.watch?.cancel()
        if !on { c.player.pause(); return }
        c.player.play()
        let fail = failed
        c.watch = Task { [weak c] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled, let c, c.player.currentTime().seconds < 0.1 { fail() }
        }
    }
    static func dismantleUIView(_ v: PlayerLayerView.V, coordinator c: Coordinator) {
        c.watch?.cancel()
        c.looper?.disableLooping(); c.looper = nil
        c.player.pause(); c.player.removeAllItems()
        v.pl.player = nil
    }
}

// MARK: فلتر الوسوم

/// ضغطة: لازم يكون فيه. الثانية: ما يكون فيه. الثالثة: عادي.
struct SiteTagSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: BrowseFilter
    /// عدد كل وسم في اللي ينعرض الحين، قبل ما تفلتره الوسوم.
    let counts: [(id: String, n: Int)]
    @State private var order: [String] = []

    var body: some View {
        let n = Dictionary(counts.map { ($0.id, $0.n) }, uniquingKeysWith: { a, _ in a })
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text("اضغط الوسم مرة عشان يكون فيه، ومرة ثانية عشان ما يكون فيه.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    if order.isEmpty { EmptyNote(icon: "tag", title: "ما قريت وسوم للنتايج للحين") }
                    FlowLayout(spacing: Space.s) {
                        ForEach(order, id: \.self) { t in
                            let on = filter.siteTags.contains(t), off = filter.noTags.contains(t)
                            Chip(text: (off ? "بدون " : "") + SiteTags.title(t) + " \(n[t] ?? 0)", on: on || off, icon: on ? "checkmark" : off ? "minus.circle" : nil) { turn(t, on, off) }
                        }
                    }
                }.padding(Space.page).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("وش تبغى تشوف؟").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) { Button("امسح") { filter.siteTags = []; filter.noTags = [] }.disabled(filter.siteTags.isEmpty && filter.noTags.isEmpty) }
            }
            .themedScreen()
        }
        .presentationDetents([.medium, .large])
        .onAppear { order = SiteTags.union(filter.siteTags + filter.noTags, counts.map(\.id)) }
    }
    private func turn(_ t: String, _ on: Bool, _ off: Bool) {
        var f = filter
        f.siteTags.removeAll { $0 == t }; f.noTags.removeAll { $0 == t }
        if on { f.noTags.append(t) } else if !off { f.siteTags.append(t) }
        filter = f
    }
}
