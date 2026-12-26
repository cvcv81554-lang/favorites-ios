import SwiftUI
import FavCore

// «ليش طلعت؟»، «كمّلها لي»، «على قد وقتك». القواعد في FavCore/WatchPlus.swift ونفسها على التلفزيون (tv/.../ui/watch/WatchPlusUi.kt).

// MARK: ميزانية الأسئلة

/// أي سؤال يطلع لحاله في التطبيق ياخذ إذنه من هنا أول: واحد في الزيارة، وثلاثة في اليوم من كل الأنواع.
@MainActor final class AskCenter {
    static let shared = AskCenter()
    private static let key = "ask_budget"
    private var budget: AskBudget
    /// الزيارة تبدأ مع التطبيق، وبعد ما يغيب عنه خمس دقايق.
    private(set) var visit = nowMs()
    private var left: Date?
    private var watchers: [NSObjectProtocol] = []

    private init() {
        budget = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(AskBudget.self, from: $0) } ?? AskBudget()
        let n = NotificationCenter.default
        watchers = [n.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { AskCenter.shared.left = Date() } },
                    n.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { AskCenter.shared.back() } }]
    }
    private func back() { if let l = left, Date().timeIntervalSince(l) > 300 { visit = nowMs() }; left = nil }
    /// true = اسأله الحين، وانحسب السؤال.
    func take() -> Bool {
        if DemoData.enabled { return true }
        guard budget.take(now: nowMs(), visit: visit) else { return false }
        if let d = try? JSONEncoder().encode(budget) { UserDefaults.standard.set(d, forKey: Self.key) }
        return true
    }
}

// MARK: «ليش طلعت؟»

/// فيديو قفله خلال دقيقتين وهو في أوله: سؤال صغير لمن يهدأ التطبيق، مو فوق الفيديو. اللمس على الشاشة يأجّله، وما هدأ خلال عشرين ثانية = بدون سؤال.
@MainActor @Observable final class QuickExits {
    static let shared = QuickExits()
    struct Ask: Identifiable { let item: WatchItem; var page = "", addon = ""; var id: String { item.key } }
    private(set) var asking: Ask?
    @ObservationIgnored private var state: QuickExit
    @ObservationIgnored private var open: (ask: Ask, since: Date, pos: Double, len: Double)?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    private static let key = "quick_exit"

    private init() { state = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(QuickExit.self, from: $0) } ?? QuickExit() }
    private func save() { if let d = try? JSONEncoder().encode(state) { UserDefaults.standard.set(d, forKey: Self.key) } }

    /// من المشغّلات مع كل موضع. [page]: النسخة اللي تشتغل من فيديو موقع.
    func tick(_ item: WatchItem, pos: Double, len: Double, page: String = "", addon: String = "") {
        guard !WatchPrefs.incognito else { open = nil; return }
        waiting?.cancel()
        if open?.ask.item.key != item.key { open = (Ask(item: item, page: page, addon: addon), Date(), pos, len) }
        open?.pos = pos; open?.len = len
    }
    /// آخر مشغّل تقفل ([PlayerActivity]).
    func closed() {
        guard let o = open else { return }
        open = nil
        guard QuickExit.left(open: Date().timeIntervalSince(o.since), pos: o.pos, len: o.len), state.may(o.ask.item.key) else { return }
        waiting = Task {
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled || PlayerActivity.shared.playing { return }
                guard UIState.active, AppModel.shared?.privacy.locked == false, Date().timeIntervalSince(TouchClock.last) > 1.2 else { continue }
                if AskCenter.shared.take() { show(o.ask) }
                return
            }
        }
    }
    func show(_ a: Ask) {
        state.ask(a.item.key, now: nowMs()); save()
        withAnimation(.snappy) { asking = a }
    }
    /// [ignored]: قفله أو تركه.
    func done(ignored: Bool) {
        if ignored { state.dismissed() } else { state.answered() }
        save()
        withAnimation(.snappy) { asking = nil }
    }

    func answer(_ x: QuickExit.Answer, _ m: AppModel) {
        guard let a = asking else { return }
        done(ignored: false)
        Haptic.tap()
        let site = SiteCatalog.byHost(SiteCapture.host(a.page.isEmpty ? a.item.sitePage ?? "" : a.page))
        switch x {
        case .quality:
            if let site { SitesPrefs.shared.record(site.id, ok: false, ms: 0, height: 0); m.flash("نزّلت ترتيب \(site.name) في مصادرك") }
            else { AddonHealth.shared.play(a.addon, ok: false); m.flash("هالإضافة تنزل في ترتيب مصادرك") }
        case .taste:
            WatchHistory.shared.remove(a.item.key)
            m.dontSuggest(Ignored.work(WatchLink.work(a.item)?.key ?? a.item.workKey ?? a.item.key), title: a.item.title)
        case .later:
            if let page = a.item.sitePage {
                if !SiteStore.shared.isSaved(page), let h = SitePlayQueue.hit(page) ?? site.map({ SiteHit(siteId: $0.id, title: a.item.title, page: page, thumb: a.item.poster) }) {
                    SiteStore.shared.toggleSaved(h, who: SitePlayQueue.who(page).isEmpty ? a.item.performerIds : SitePlayQueue.who(page))
                }
            } else if !WatchQueue.shared.contains(a.item) { WatchQueue.shared.toggle(a.item) }
            m.flash("تلقاه في «للمشاهدة»")
        }
    }
}

/// بطاقة السؤال فوق شريط التبويبات. ما تغطي شي ولا توقفه، وتروح لحالها.
struct QuickExitCard: View {
    @Environment(AppModel.self) private var model
    @State private var exits = QuickExits.shared
    var body: some View {
        if let a = exits.asking {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ليش طلعت منه؟").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text)
                        Text(a.item.title).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: Space.s)
                    Button { exits.done(ignored: true) } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 36) }
                        .buttonStyle(.plain).accessibilityLabel("تجاهل")
                }
                HStack(spacing: Space.s) {
                    ForEach(QuickExit.Answer.allCases, id: \.self) { x in
                        Button { exits.answer(x, model) } label: {
                            Text(x.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).frame(maxWidth: .infinity, minHeight: 44).background(Theme.surface2, in: Capsule())
                        }.buttonStyle(PressScale())
                    }
                }
            }
            .padding(Space.m)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .padding(.horizontal, Space.page).padding(.bottom, 64)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain).accessibilityIdentifier("quick.exit")
            .task(id: a.id) {
                guard !DemoData.enabled else { return }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if !Task.isCancelled { exits.done(ignored: true) }
            }
        }
    }
}

// MARK: «كمّلها لي»

/// اللي وقف فيها من ٢١ يوم وأكثر: بطاقة وحدة في الأسبوع فوق «لك» و«كمّل».
@MainActor @Observable final class StaleCenter {
    static let shared = StaleCenter()
    private static let key = "stale_card_at"
    private(set) var card: String?
    private init() {}

    func list(_ m: AppModel) -> [WatchProgress] {
        let e = WatchHistory.shared.entries, blocked = Set(m.unverified.map(\.id))
        let all = e.values.map { (p: WatchProgress) -> StaleRules.Item in StaleRules.Item(key: p.item.key, pos: p.pos, len: p.len, done: p.done, updated: Int64(p.updated * 1000)) }
        return StaleRules.stale(all, now: nowMs()).compactMap { e[$0] }.filter { (p: WatchProgress) -> Bool in
            if p.item.performerIds.contains(where: blocked.contains) { return false }
            return p.item.sitePage == nil || SiteGate.allows(p.item.title)
        }
    }
    /// مع فتح «المشاهدة»: تطلع أو ما تطلع من أولها، فما تنزّل القائمة تحت يده.
    func offer(_ m: AppModel) {
        guard card == nil, !WatchPrefs.incognito else { return }
        let last = Int64(UserDefaults.standard.double(forKey: Self.key))
        guard StaleRules.due(last: DemoData.enabled ? 0 : last, now: nowMs()), let first = list(m).first, AskCenter.shared.take() else { return }
        card = first.item.key
        UserDefaults.standard.set(Double(nowMs()), forKey: Self.key)
    }
    func close() { withAnimation { card = nil } }
    /// يشيلها من «كمّل»، والتراجع يرجّع كل وحدة مكانها.
    func clear(_ l: [WatchProgress], _ m: AppModel) {
        for p in l { WatchHistory.shared.remove(p.item.key) }
        if l.contains(where: { $0.item.key == card }) { close() }
        m.flash(l.count == 1 ? "شلته من «كمّل»" : "شلت \(l.count) من «كمّل»") {
            let back = l.map { (p: WatchProgress) -> WatchProgress in
                var x = p
                x.updated = (WatchHistory.shared.entry(p.item.key)?.updated ?? p.updated) + 1
                return x
            }
            WatchHistory.shared.mergeRemote(back)
            TVLiveNote.post()
        }
    }
    static func line(_ p: WatchProgress) -> String {
        let days = max(1, Int((Date().timeIntervalSince1970 - p.updated) / 86_400)), months = days / 30
        let ago: String
        if days < 60 { ago = "\(days) يوم" } else if months == 2 { ago = "شهرين" } else { ago = months <= 10 ? "\(months) شهور" : "\(months) شهر" }
        return "وقفت عند \(fmtTime(p.pos)) قبل \(ago)"
    }
}

struct StaleCard: View {
    @Environment(AppModel.self) private var model
    @State private var center = StaleCenter.shared
    @State private var hist = WatchHistory.shared
    @State private var all = false
    /// يشغّل من الأول.
    let restart: (WatchItem) -> Void
    var body: some View {
        if let k = center.card, let p = hist.entry(k), !p.done, p.pos >= 20 {
            let more = center.list(model).count - 1
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.m) {
                    CardImage(ratio: 16 / 9, width: 116) { PhotoView(ref: p.item.poster, trusted: true) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("نسيت هذا؟").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                        Text(p.item.title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                        Text(StaleCenter.line(p)).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.accessibilityElement(children: .combine)
                HStack(spacing: Space.s) {
                    NavigationLink(value: Route.watchItem(p.item)) { face("كمّله", main: true) }
                    Button { center.close(); restart(p.item) } label: { face("من البداية") }
                    Button { center.clear([p], model) } label: { face("شيله") }
                }.buttonStyle(PressScale())
                if more > 0 {
                    Button { all = true } label: { Text("معه \(more) غيره واقفة من زمان، رتّبها").font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).frame(minHeight: 40).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityIdentifier("stale.all")
                }
            }
            .padding(Space.m).background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .padding(.horizontal, Space.page)
            .sheet(isPresented: $all) { NavigationStack { StaleSheet() } }
            .accessibilityElement(children: .contain).accessibilityIdentifier("stale.card")
        }
    }
    private func face(_ t: String, main: Bool = false) -> some View {
        Text(t).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(main ? Theme.onPrimary : Theme.text).frame(maxWidth: .infinity, minHeight: 44)
            .background(main ? Theme.primary : Theme.surface2, in: Capsule())
    }
}

/// كل الواقفة من زمان: يشيل اللي يبغى مرة وحدة.
struct StaleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var rows: [WatchProgress] = []
    @State private var picked: Set<String> = []
    var body: some View {
        ThemedList {
            Text("علّم اللي ما عاد تبغاها وتنشال من «كمّل» مرة وحدة.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            ForEach(rows, id: \.item.key) { p in
                let on = picked.contains(p.item.key)
                Button { if on { picked.remove(p.item.key) } else { picked.insert(p.item.key) } } label: {
                    HStack(spacing: Space.m) {
                        CardImage(ratio: 16 / 9, width: 96) { PhotoView(ref: p.item.poster, trusted: true) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.item.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                            Text(StaleCenter.line(p)).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20)).foregroundStyle(on ? Theme.gold : Theme.muted)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .themedScreen()
        .navigationTitle("واقفة من زمان").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button(picked.count == rows.count ? "ولا وحدة" : "كلها") { picked = picked.count == rows.count ? [] : Set(rows.map(\.item.key)) } }
        }
        .safeAreaInset(edge: .bottom) {
            if !picked.isEmpty {
                Button { StaleCenter.shared.clear(rows.filter { picked.contains($0.item.key) }, model); dismiss() } label: { PrimaryLabel(text: "شيل المحددة (\(picked.count))") }
                    .buttonStyle(PressScale()).padding(.bottom, Space.m)
            }
        }
        .onAppear { if rows.isEmpty { rows = StaleCenter.shared.list(model) } }
        .presentationDetents([.medium, .large])
    }
}

// MARK: «على قد وقتك»

struct SessionTime: Identifiable, Hashable { let minutes: Int; var id: Int { minutes } }

/// أربع مدد: تضغط وتنبني لك جلسة تخلص قريب منها.
struct SessionStrip: View {
    let pick: (SessionTime) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeader(title: "على قد وقتك")
            HStack(spacing: Space.s) {
                ForEach(SessionPlan.choices, id: \.self) { m in
                    Button { Haptic.select(); pick(SessionTime(minutes: m)) } label: {
                        Text("\(m) د").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).frame(maxWidth: .infinity, minHeight: 44).background(Theme.surface, in: Capsule())
                    }.buttonStyle(PressScale()).accessibilityLabel("جلسة \(m) دقيقة").accessibilityIdentifier("session.\(m)")
                }
            }
        }.padding(.horizontal, Space.page)
    }
}

extension BrowseMaker {
    /// اللي ممكن يدخل جلسة: ما شافه، مدته معروفة، وما هو من اللي ما يبغاه يُقترح. [taste] 0…1.
    func session(_ news: SiteNews) -> [(entry: BrowseEntry, item: SessionPlan.Item)] {
        let found = shelves([], news).flatMap(\.entries)
        let all = WatchBrowse.merge([found, saved(), entries(.watchlist, picked: []), entries(.forYou, picked: []), entries(.performers, picked: [])])
        return all.compactMap { (e: BrowseEntry) -> (entry: BrowseEntry, item: SessionPlan.Item)? in
            guard !e.seen, e.durSec > 0, e.note != SiteRescue.gone, !i.ignored.hides(e) else { return nil }
            let link = e.workKey.flatMap { i.quality[$0] } ?? 0
            let ready = e.cached || e.siteHit != nil || e.page != nil || link > 0
            return (e, .init(id: e.id, minutes: (e.durSec + 30) / 60, score: like(e), ready: ready, who: e.performerIds))
        }
    }
}

/// الجلسة: أعمالها ومجموعها، تشغّلها أو تغيّرها.
struct SessionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let time: SessionTime
    let inputs: BrowseInputs
    let names: [String: String]
    let play: ([BrowseEntry]) -> Void
    @State private var pool: [(entry: BrowseEntry, item: SessionPlan.Item)]?
    @State private var line: [BrowseEntry] = []
    @State private var before: Set<String> = []

    private var total: Int { line.reduce(0) { $0 + ($1.durSec + 30) / 60 } }
    var body: some View {
        Group {
            if pool == nil { LoadingRows(count: 4).padding(Space.page) }
            else if line.isEmpty { EmptyStateView(icon: "clock", title: "ما لقيت أعمال تكفي", message: "أحتاج أعمال ما شفتها ومدتها معروفة. جرّب مدة أطول.") }
            else { list }
        }
        .frame(maxHeight: .infinity)
        .themedScreen()
        .navigationTitle("جلسة \(time.minutes) دقيقة").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } }
            if !line.isEmpty { ToolbarItem(placement: .confirmationAction) { Button("غيّرها") { build(again: true) } } }
        }
        .task {
            guard pool == nil else { return }
            let i = inputs, news = SiteNewsStore.shared.news
            pool = await Task.detached(priority: .userInitiated) { BrowseMaker(i).session(news) }.value
            build(again: false)
        }
        .presentationDetents([.medium, .large])
    }
    private var summary: String {
        let t = total
        return t < time.minutes * 2 / 3 ? "ما لقيت شي يكمّل الوقت: \(t) دقيقة" : "\(line.count) أعمال، \(t) دقيقة. تشتغل ورا بعض."
    }
    private func facts(_ e: BrowseEntry) -> String {
        let who = e.performerIds.prefix(2).compactMap { names[$0] }.joined(separator: "، ")
        return [who, "\((e.durSec + 30) / 60) د"].facts()
    }
    private var list: some View {
        ThemedList {
            Text(summary).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            ForEach(line) { e in
                HStack(spacing: Space.m) {
                    CardImage(ratio: 16 / 9, width: 116) { PhotoView(ref: e.poster, trusted: true) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(e.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                        Text(facts(e)).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.accessibilityElement(children: .combine)
            }.onDelete { line.remove(atOffsets: $0) }
        }
        .safeAreaInset(edge: .bottom) {
            Button { let l = line; dismiss(); play(l) } label: { PrimaryLabel(text: "شغّلها", icon: "play.fill") }.buttonStyle(PressScale()).padding(.bottom, Space.m).accessibilityIdentifier("session.play")
        }
    }
    private func build(again: Bool) {
        guard let pool else { return }
        if again { before.formUnion(line.map(\.id)) }
        let ids = SessionPlan.build(pool.map(\.item), minutes: time.minutes, without: before)
        if again, ids.contains(where: before.contains) { before = [] }   // خلصت: من جديد
        let by = Dictionary(pool.map { ($0.entry.id, $0.entry) }, uniquingKeysWith: { a, _ in a })
        withAnimation { line = ids.compactMap { by[$0] } }
    }
}

extension WatchSmartPlay {
    /// البطاقة كعنصر في «التالي».
    func queueItem(_ e: BrowseEntry, _ m: AppModel) -> WatchItem? {
        if let k = e.itemKey, let it = known(k) { return it }
        if let h = e.siteHit, e.workKey == nil { return WatchItem(site: h, who: e.performerIds) }
        return work(e.workKey ?? e.link, m).map { WatchItem(work: $0) } ?? e.siteHit.map { WatchItem(site: $0, who: e.performerIds) }
    }
    /// يشغّل الأول، والباقي قبل كل شي في «التالي».
    func run(_ l: [BrowseEntry], title: String, _ m: AppModel) {
        guard let first = l.first else { return }
        for e in l { if let h = e.siteHit { SitePlayQueue.note([h]); SitePlayQueue.setWho(h.page, e.performerIds) } }
        PlayQueue.shared.fill(l.dropFirst().compactMap { queueItem($0, m) }, title: title)
        line = []
        Task { try? await Task.sleep(nanoseconds: 600_000_000); await auto(first, m) }   // بعد ما تنزل الورقة
    }
}
