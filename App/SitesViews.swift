import SwiftUI
import FavCore

// «من المواقع» على الآيفون: النتائج، صفوف «فلانة من المواقع»، الإعدادات، وسؤال التشغيل.
// المشغّلات (صفحة الموقع + مشغّل الآيفون) في App/SitesPlayer.swift، والشبكة في App/SitesNet.swift.

// MARK: بناء البحث (بوابة +18)

enum SitesQuery {
    /// مدة العمل بالدقايق في المكتبة، والمواقع بالثواني.
    static func seconds(_ du: Int) -> Int { workSeconds(du) }

    /// nil لو ما فيه ممثلات أو وحدة منهن مو مؤكد إنها فوق 18 — ما ندوّر في المواقع أبدًا.
    static func forWork(_ g: FavCore.WorkGroup) -> SiteQuery? {
        guard !g.who.isEmpty, g.who.allSatisfy({ !$0.isMinor }) else { return nil }
        return SiteQuery(title: g.t, performers: g.who.map(\.name), studio: g.s, durSec: g.od > 0 ? g.od : seconds(g.du), source: g.u)
    }

    @MainActor static func forWatch(_ item: WatchItem, model: AppModel) -> SiteQuery? {
        let ps = item.performerIds.compactMap { model.performer($0) }
        guard !ps.isEmpty, ps.count == item.performerIds.count, ps.allSatisfy({ !$0.isMinor }) else { return nil }
        let g = WatchLink.work(item)
        return SiteQuery(title: item.title.isEmpty ? (g?.t ?? "") : item.title, performers: ps.map(\.name),
                         studio: item.studio.isEmpty ? (g?.s ?? "") : item.studio, durSec: seconds(g?.du ?? 0), source: g?.u ?? "")
    }

    @MainActor static func forPerformer(_ p: Performer) -> SiteQuery? {
        p.isMinor || p.name.isEmpty ? nil : SiteQuery(title: "", performers: [p.name])
    }

    /// بحث عمل في كل المواقع لين ٢٢ ثانية: اللي وصل لين وقتها يكفي.
    @MainActor static func search(_ q: SiteQuery) async -> [SiteHit] {
        final class Box { var hits: [SiteHit] = [] }
        let box = Box(), sites = SitesPrefs.shared.enabled
        let done = try? await withTimeout(22) { await SitesNet.searchAll(q, sites: sites, onPartial: { box.hits = $0 }) }
        let hits = (done ?? nil) ?? box.hits
        SitePlayQueue.offer(q, hits)
        return hits
    }
}

// MARK: البحث

@MainActor @Observable final class SitesSearch {
    var hits: [SiteHit]?
    var perSite: [String: SiteResult] = [:]
    var busy = false

    @ObservationIgnored private var ran = (key: "", done: false)

    /// عمل: كل المواقع بصيغه. ممثلة لحالها: كل أسمائها وصفحاتها (نفس «من المواقع»).
    /// [round]: طلب بحث جديد. الرجوع من فيديو ما يعيد بحث خلص، وتغيّر المواقع ما يفضّي القائمة.
    func run(_ q: SiteQuery, model: AppModel, round: Int = 0) async {
        let sites = SitesPrefs.shared.asked, key = "\(round)|\(q.hashValue)|"
        if ran == (key + sites, true) { return }
        if !ran.key.hasPrefix(key) { hits = nil; perSite = [:] }
        ran = (key + sites, false); busy = true
        defer { if !Task.isCancelled { busy = false; ran.done = true } }
        await SiteStore.shared.load()
        let prefs = SitesPrefs.shared
        guard q.performerOnly, let name = q.performers.first else {
            let l = await SitesNet.searchAll(q, sites: prefs.enabled, onSite: { [weak self] id, r in self?.perSite[id] = r }, onPartial: { [weak self] l in self?.hits = SiteChoice.neverShrink(self?.hits ?? [], l) })
            if !Task.isCancelled { hits = l; SitePlayQueue.offer(q, l) }
            return
        }
        for d in [SiteFeed.Depth.first, .all, .deep] {
            guard let s = SiteFeed.Setup(name, depth: d, model: model) else { hits = []; return }
            let l = await SiteFeed.hits(s, depth: d) { l in
                Task { @MainActor [weak self] in if let self, self.busy { self.hits = SiteChoice.neverShrink(self.hits ?? [], l); self.perSite = prefs.health } }
            }
            if Task.isCancelled { return }
            hits = d == .deep ? l : SiteChoice.neverShrink(hits ?? [], l); perSite = prefs.health
            SitePlayQueue.note(l)
        }
    }
}

struct SitePlayItem: Identifiable, Hashable {
    let page: String
    let title: String
    /// صفحة بحث الموقع (تصفّح بنفسك): تفتح بالمتصفح مباشرة.
    var browse = false
    /// صورة العمل (لـ«كمّل المشاهدة»).
    var thumb = ""
    var id: String { page }
}

/// نتائج عمل واحد (أو ممثلة) من كل المواقع المفعّلة، الأقرب أول.
struct SitesResultsView: View {
    @Environment(AppModel.self) private var model
    let query: SiteQuery
    @State private var store = SiteStore.shared
    @State private var smart = WatchSmartPlay()
    @State private var prefs = SitesPrefs.shared
    @State private var search = SitesSearch()
    @State private var round = 0
    @State private var playing: SitePlayItem?
    @State private var settings = false

    var body: some View {
        let active = prefs.enabled
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                header(active)
                if search.hits != nil {
                    let l = cards
                    if l.isEmpty && !active.isEmpty && !search.busy { empty }
                    SteadyGrid(entries: l, key: "\(round)", hidden: store.marks.hidden, names: Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }), smart: smart).padding(.horizontal, -Space.page)
                    browse(active)
                } else if !active.isEmpty {
                    HStack(spacing: 10) { ProgressView(); Text("أدوّر في \(active.count) موقع…").foregroundStyle(Theme.muted) }
                        .font(Theme.font(13)).frame(maxWidth: .infinity).padding(.vertical, 30)
                }
            }.padding(Space.page)
        }
        .themedScreen()
        .navigationTitle("من المواقع").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button { settings = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("إعدادات المواقع") }
        .sheet(isPresented: $settings) { NavigationStack { SitesSettingsView() } }
        .fullScreenCover(item: $playing) { p in SitePlayerView(item: p) }
        .watchSmartPlay(smart)
        .task(id: "\(round)|" + prefs.asked) { await search.run(query, model: model, round: round) }
    }

    /// المؤكدة لها أول، وعلاماته عليها.
    private var cards: [BrowseEntry] {
        let ids = query.performers.compactMap { n in model.performers.first { $0.name == n }?.id }
        return (search.hits ?? []).filter { h in !store.marks.hidden.contains(h.page) && !(query.performerOnly && ids.contains { store.marks.notHer.contains($0 + "|" + h.page) }) }.prefix(600).map { h in
            BrowseEntry.site(h, who: ids, marks: store.marks, why: !h.sure ? "مو مؤكد إنها لها" : query.performerOnly ? "" : SiteMatch.label(h.score))
        }
    }

    func header(_ active: [SiteDef]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(query.performerOnly ? "\(query.performers.first ?? "") من المواقع" : query.title)
                .font(Theme.display(24)).lineLimit(2)
            if !query.performerOnly && !query.performers.isEmpty {
                Text(query.performers.joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(active) { s in chip(s) }
                }.padding(.vertical, 2)
            }
            status(active)
        }
    }

    func chip(_ s: SiteDef) -> some View {
        let on = prefs.isOn(s.id)
        let r = search.perSite[s.id]
        let text = !on ? s.name : r.map { "\(s.name)، \($0.label)" } ?? (search.hits == nil ? "\(s.name) …" : s.name)
        let tint: Color = !on ? Theme.muted : (r?.failed == true ? Theme.rose : (r?.state == .ok ? Theme.text : Theme.muted))
        return Button { prefs.set(s.id, on: !on) } label: {
            HStack(spacing: 4) {
                if s.official { Image(systemName: "checkmark.seal.fill").font(.system(size: 10)) }
                Text(text).font(Theme.font(12, .semibold))
            }
            .padding(.horizontal, 14).frame(minHeight: 38)
            .background(on ? Theme.glass : Color.clear, in: Capsule())
            .foregroundStyle(tint)
        }.buttonStyle(.plain)
    }

    @ViewBuilder func status(_ active: [SiteDef]) -> some View {
        let failed = search.perSite.values.filter(\.failed).count
        let unreachable = search.perSite.values.filter { $0.state == .offline || $0.state == .blocked }.count
        if active.isEmpty {
            Text("فعّل موقع واحد على الأقل").font(Theme.font(13)).foregroundStyle(Theme.muted)
        } else if let hits = search.hits {
            HStack {
                if search.busy { ProgressView().controlSize(.small) }
                Text("\(hits.count) نتيجة، " + (query.performerOnly ? "المؤكدة الكاملة أول" : "الأقرب للعمل أول")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                Spacer()
                if failed > 0 { Button { round += 1 } label: { Label("جرّب مرة ثانية", systemImage: "arrow.clockwise") }.font(Theme.font(TextSize.note, .semibold)) }
            }
            if unreachable >= 3 {
                Label("\(unreachable) مواقع ما فتحت — غالبًا محجوبة عن الشبكة. شغّل الـVPN وجرّب مرة ثانية.", systemImage: "exclamationmark.shield")
                    .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
        }
    }

    var empty: some View {
        let manyFailed = search.perSite.values.filter(\.failed).count >= 3
        return VStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 34)).foregroundStyle(Theme.muted)
            Text("ما لقيت شي").font(Theme.display(19))
            Text(manyFailed ? "أغلب المواقع ما فتحت. تأكد من الـVPN، أو افتح بحث أي موقع وتصفّحه بنفسك."
                 : "ما لقيت هالعمل في المواقع المفعّلة. يمكن الاسم مكتوب بطريقة ثانية — جرّب تصفّح موقع بنفسك.")
                .font(Theme.font(13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 24)
    }

    func browse(_ active: [SiteDef]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "تصفّح بنفسك")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(active) { s in
                        if let u = s.browseURL(query.text) {
                            Button { playing = SitePlayItem(page: u.absoluteString, title: "بحث \(s.name)", browse: true) } label: {
                                Label(s.name, systemImage: "safari").font(Theme.font(12.5, .semibold))
                                    .padding(.horizontal, 14).frame(minHeight: 38).background(Theme.glass, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.padding(.top, 10)
    }
}

// MARK: «فلانة من المواقع»

/// صف أعمالها من المواقع؛ يختفي لو أقل من 3 نتايج.
struct SitePerformerRow: View {
    @Environment(AppModel.self) private var model
    let name: String
    var aliases = ""
    @State private var prefs = SitesPrefs.shared
    @State private var store = SiteStore.shared
    @State private var hits: [SiteHit] = []
    @State private var smart = WatchSmartPlay()
    var body: some View {
        let pid = model.performers.first { $0.name == name }?.id
        let shown = hits.filter { h in !store.marks.hidden.contains(h.page) && !store.marks.notHer.contains((pid ?? "") + "|" + h.page) }
        Group {
            if shown.count >= 3 {
                let entries = shown.map { BrowseEntry.site($0, who: pid.map { [$0] } ?? [], marks: store.marks) }
                VStack(alignment: .leading, spacing: Space.m) {
                    SectionHeader("\(name) من المواقع") { NavigationLink(value: Route.sites(SiteQuery(title: "", performers: [name]))) { MoreLabel() } }
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Space.m) {
                            ForEach(entries.uniqued) { e in BrowseCell(e: e, names: [pid ?? "": name], smart: smart, line: entries, width: 190) }
                        }
                    }
                }
                .fullScreenCover(item: $smart.sitePlay) { p in SitePlayerView(item: p) }
                .sheet(item: $smart.sources) { e in SiteSourcesSheet(entry: e, play: { h in smart.sources = nil; smart.open(e, h) }, similar: { smart.sources = nil; smart.similarSoon(e) }) }
                .sheet(item: $smart.similar) { e in NavigationStack { SiteSimilarView(entry: e) } }
            } else { Color.clear.frame(height: 0) }
        }
        .task(id: name + aliases + prefs.asked) {
            await SiteStore.shared.load()
            guard !DemoData.enabled, let s = SiteFeed.Setup(name, depth: .row, model: model) else { return }
            let l = await SiteFeed.hits(s, depth: .row, limit: 20) { l in Task { @MainActor in if hits.count < l.count { hits = Steady.order(hits, l) { $0.page } } } }
            // الصف اللي شافه ما تتبدّل أماكنه: الجديد في آخره
            if !Task.isCancelled { hits = Steady.order(hits, l) { $0.page }; SitePlayQueue.note(l) }
        }
    }
}

// MARK: سؤال التشغيل

/// «من وين تبغى تشغّل؟» — ريل ديبريد والإضافات، أو من المواقع (يفتح النتائج).
struct SitesPlayChoice: ViewModifier {
    @Binding var isPresented: Bool
    let query: SiteQuery?
    let onAddons: () -> Void
    @State private var openSites = false
    func body(content: Content) -> some View {
        content
            .confirmationDialog("من وين تبغى تشغّل؟", isPresented: $isPresented, titleVisibility: .visible) {
                Button("ريل ديبريد والإضافات") { SitesPrefs.shared.lastChoice = "rd"; onAddons() }
                if query != nil { Button("من المواقع") { SitesPrefs.shared.lastChoice = "sites"; openSites = true } }
                Button("إلغاء", role: .cancel) {}
            }
            .navigationDestination(isPresented: $openSites) {
                if let query { SitesResultsView(query: query).themedScreen() }
            }
    }
}

extension View {
    /// يربط سؤال التشغيل بزر: [isPresented] يظهره، [onAddons] التشغيل المعتاد.
    func sitesPlayChoice(_ isPresented: Binding<Bool>, query: SiteQuery?, onAddons: @escaping () -> Void) -> some View {
        modifier(SitesPlayChoice(isPresented: isPresented, query: query, onAddons: onAddons))
    }
}

/// زر «من المواقع» لصفحة العمل وصفحة المشاهدة (يختفي لو البوابة ما سمحت).
struct SitesLinkButton: View {
    let query: SiteQuery?
    var title = "شغّل من المواقع"
    var body: some View {
        if let query {
            NavigationLink(value: Route.sites(query)) { QuietLabel(text: title, icon: "globe") }
                .buttonStyle(PressScale())
        }
    }
}
