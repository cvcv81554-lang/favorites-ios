import SwiftUI
import AVFoundation
import FavCore

// «من المواقع» داخل «المشاهدة»: أنواع النتايج، موقع واحد، الرفوف، المعاينة، كل المصادر، البحث الحر، وإدارة المواقع.

// MARK: شريط الأنواع

/// كاملة / مقاطع / الكل / غير مؤكدة / المحفوظة، جودة عالية، موقع واحد، والإدارة.
struct SiteKindBar: View {
    @Binding var kind: WatchBrowse.SiteKindFilter
    @Binding var hd: Bool
    @Binding var site: String
    let counts: [WatchBrowse.SiteKindFilter: Int]
    let sites: [BrowseFacet]
    let hidden: Int
    @Binding var filter: BrowseFilter
    let base: [BrowseEntry]
    let manage: () -> Void
    @State private var tagging = false
    @State private var channels = false
    @State private var store = SiteStore.shared

    /// وسوم اللي ينعرض بهالاختيار، قبل ما تفلتره الوسوم.
    private var tagCounts: [(id: String, n: Int)] {
        var f = filter
        f.siteTags = []; f.noTags = []
        let l = WatchBrowse.siteKinds(WatchBrowse.apply(base, f, cap: 3000), hd: hd, site: site)[kind] ?? []
        return SiteTags.counts(l.map(\.siteTags), chosen: filter.siteTags + filter.noTags)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(WatchBrowse.SiteKindFilter.allCases, id: \.self) { k in
                    let n = counts[k] ?? 0
                    Chip(text: n > 0 ? "\(k.title) \(n)" : k.title, on: kind == k) { kind = k }
                }
                let tagged = !filter.siteTags.isEmpty || !filter.noTags.isEmpty
                Chip(text: tagged ? WatchBrowse.tagLine(filter) : "الوسوم", on: tagged, icon: "tag") { tagging = true }
                Chip(text: "جودة عالية", on: hd, icon: "sparkles.tv") { hd.toggle() }
                Menu {
                    Picker("الموقع", selection: $site) {
                        Text("كل المواقع").tag("")
                        ForEach(sites, id: \.value) { Text("\($0.value) (\($0.count))").tag($0.value) }
                    }
                } label: { MenuChip(text: site.isEmpty ? "كل المواقع" : site, icon: "globe", on: !site.isEmpty) }
                GlimpseChip()
                Chip(text: store.marks.follows.isEmpty ? "القنوات" : "القنوات (\(store.marks.follows.count))", icon: "play.rectangle.on.rectangle") { channels = true }
                Chip(text: "إدارة المواقع", icon: "slider.horizontal.3", action: manage)
                if hidden > 0 { Chip(text: "رجّع المخفي (\(hidden))", icon: "arrow.uturn.backward") { SiteStore.shared.showHidden(); SiteFetch.shared.again() } }
            }.padding(.horizontal, Space.page).padding(.vertical, Space.xs)
        }
        .sheet(isPresented: $tagging) { SiteTagSheet(filter: $filter, counts: tagCounts) }
        .sheet(isPresented: $channels) { NavigationStack { SiteFollowsView() } }
    }
}

// MARK: الرفوف

struct BrowseShelfRow: View {
    let shelf: BrowseShelf
    let names: [String: String]
    let smart: WatchSmartPlay
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionHeader(title: shelf.title).padding(.horizontal, Space.page)
            Text(shelf.sub).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(2).padding(.horizontal, Space.page).padding(.bottom, Space.s)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Space.m) {
                    ForEach(shelf.entries.uniqued) { e in
                        BrowseCell(e: e, names: names, smart: smart, line: shelf.entries, width: 220, showWhy: true)
                    }
                }.padding(.horizontal, Space.page)
            }
        }
    }
}

extension BrowseEntry {
    /// بطاقة لنتيجة موقع برا المتصفح (صفحة النتايج، البحث، صف الممثلة).
    static func site(_ h: SiteHit, who: [String], marks: SiteMarks, why: String = "") -> BrowseEntry {
        var e = BrowseEntry(id: "site:" + h.page, title: HitRules.display(h.title))
        e.durSec = h.durSec; e.performerIds = who; e.sources = [.site]; e.quality = SiteChoice.quality(h); e.poster = h.thumb
        e.page = h.page; e.siteName = h.siteName; e.siteHit = h; e.sure = h.sure; e.why = why
        e.seen = marks.seen.contains(h.page); e.queued = marks.savedPages.contains(h.page)
        e.siteTags = SiteTags.of(h)
        return e
    }
}

// MARK: لمحة من الفيديو

struct PeekKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue()) { a, _ in a } }
}
/// مكان البطاقة على الشاشة (اللي فيها معاينة بس).
struct PeekProbe: View {
    let id: String
    var body: some View { GeometryReader { g in let f = g.frame(in: .global); Color.clear.preference(key: PeekKey.self, value: [id: (f.midY + f.minX / 1000).rounded()]) } }
}
/// متى وقف التصفّح وأي بطاقة أقرب لنص الشاشة. وحدة بس تشتغل في المرة.
@MainActor final class PeekSpot {
    private var task: Task<Void, Never>?
    func moved(_ m: [String: CGFloat], _ rest: @escaping (String?) -> Void) {
        task?.cancel()
        rest(nil)
        guard !m.isEmpty, !DataSaver.expensive, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        task = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled, UIState.active, !PlayerActivity.shared.playing else { return }
            let h = UIScreen.main.bounds.height, mid = h * 0.45
            rest(m.filter { $0.value > 120 && $0.value < h - 120 }.min { abs($0.value - mid) < abs($1.value - mid) }?.key)
        }
    }
    func stop() { task?.cancel() }
}

/// مقطع الموقع القصير صامت؛ ما فيه أو ما اشتغل خلال ٥ ثواني ⇒ لقطات من لحظات ثانية بالدور.
struct PeekLayer: View {
    let h: SiteHit
    var wait = 0.0
    @State private var stills = false
    @State private var shown = false
    @State private var at = 0
    var body: some View {
        ZStack {
            if stills {
                let l = SitePeek.stills(h)
                if !l.isEmpty { PhotoView(ref: l[at % l.count], trusted: true).id(at % l.count) }
            } else if shown, let u = URL(string: h.clip) {
                PeekClip(url: u, headers: SitesNet.headers(referer: (h.site?.base ?? "") + "/")) { stills = true }
            }
        }
        .task(id: h.page) {
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            if h.clip.isEmpty { stills = true }
            shown = true
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 900_000_000); if stills { at += 1 } }
        }
    }
}

private struct PeekClip: UIViewRepresentable {
    let url: URL
    let headers: [String: String]
    let failed: () -> Void
    @MainActor final class Coordinator {
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
        var guardTask: Task<Void, Never>?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> PlayerLayerView.V {
        let v = PlayerLayerView.V(), c = context.coordinator
        c.player.isMuted = true
        c.player.preventsDisplaySleepDuringVideoPlayback = false
        if DemoWall.allows(url, demo: DemoData.enabled) { c.looper = AVPlayerLooper(player: c.player, templateItem: AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))) }
        v.pl.player = c.player
        v.pl.videoGravity = .resizeAspectFill
        c.player.play()
        let fail = failed
        c.guardTask = Task { [weak c] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled, let c, c.player.currentTime().seconds < 0.1 { fail() }
        }
        return v
    }
    func updateUIView(_ v: PlayerLayerView.V, context: Context) {}
    static func dismantleUIView(_ v: PlayerLayerView.V, coordinator c: Coordinator) {
        c.guardTask?.cancel()
        c.looper?.disableLooping(); c.looper = nil
        c.player.pause(); c.player.removeAllItems()
        v.pl.player = nil
    }
}

// MARK: كل المصادر

/// نسخ الفيديو في المواقع: تختار بنفسك، والباقي يبقى احتياط.
struct SiteSourcesSheet: View {
    let entry: BrowseEntry
    let play: (SiteHit) -> Void
    /// «مثل هذا».
    var similar: (() -> Void)?
    var body: some View {
        NavigationStack {
            ThemedList {
                if let similar { Button(action: similar) { Label("مثل هذا", systemImage: "sparkles") }.tint(Theme.text) }
                ForEach((entry.siteHit?.copies ?? []).uniqued) { h in
                    Button { Haptic.tap(); play(h) } label: {
                        HStack(spacing: Space.m) {
                            CardImage(ratio: 16 / 9, width: 96) { PhotoView(ref: h.thumb, trusted: true) }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(h.siteName).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text)
                                Text(HitRules.display(h.title)).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: 3) {
                                let q = SiteChoice.quality(h)
                                if q > 0 { Text(WatchBrowse.qualityLabel(q)).foregroundStyle(q >= 720 ? Theme.text : Theme.muted) }
                                if h.durSec > 0 { Text(fmtTime(Double(h.durSec))).foregroundStyle(Theme.muted) }
                            }.font(Theme.font(TextSize.small, .semibold))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).sourceActions(h, entry)
                }
            }
            .navigationTitle("كل المصادر").navigationBarTitleDisplayMode(.inline)
            .themedScreen()
        }.presentationDetents([.medium, .large])
    }
}

// MARK: البحث في المواقع

/// نص فيه اسم ممثلة من المكتبة: كل نتايجها (أو نتايج العمل). غيره: بحث حر في كل المواقع، أو موقع واحد بصفحاته.
/// ما ندوّر أبدًا عن اسم مو مؤكد إنها فوق 18، ونتيجة فيها وحدة كذا تنشال.
struct SiteSearchView: View {
    @Environment(AppModel.self) private var model
    let query: String
    let smart: WatchSmartPlay
    @State private var prefs = SitesPrefs.shared
    @State private var store = SiteStore.shared
    @State private var hits: [SiteHit] = []
    @State private var who: [String: [String]] = [:]
    @State private var state: [String: SiteResult] = [:]
    @State private var site = ""
    @State private var page = 1
    @State private var more = false
    @State private var busy = false
    @State private var refused = false
    @State private var round = 0
    @State private var managing = false
    @State private var matcher: PerformerMatcher?
    /// البحث اللي على الشاشة، وهل خلص: الرجوع من فيديو ما يعيده، وتغيّر المواقع ما يفضّي القائمة.
    @State private var ran = (key: "", sites: "", done: false)

    var body: some View {
        let entries = cards
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.m) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.s) {
                        Chip(text: "كل المواقع", on: site.isEmpty) { site = "" }
                        ForEach(prefs.enabled) { s in
                            Chip(text: state[s.id].map { "\(s.name)، \($0.label)" } ?? s.name, on: site == s.id) { site = s.id }
                        }
                        Chip(text: "إدارة المواقع", icon: "slider.horizontal.3") { managing = true }
                    }.padding(.horizontal, Space.page).padding(.vertical, Space.xs)
                }
                if refused {
                    EmptyStateText(icon: "hand.raised", title: "ما أدوّر في المواقع لهالاسم", message: "الممثلة مو مؤكد إنها فوق 18.").padding(Space.xl)
                } else {
                    HStack(spacing: Space.s) {
                        if busy { ProgressView().controlSize(.small) }
                        Text(entries.isEmpty ? (busy ? "أدوّر في المواقع…" : "ما لقيت شي. جرّب موقع ثاني أو اكتبه بشكل أقصر.") : "\(entries.count) نتيجة").foregroundStyle(Theme.muted)
                        Spacer()
                        if !busy, state.values.contains(where: \.failed) { Button("أعد المحاولة") { round += 1 }.frame(minHeight: 44) }
                    }.font(Theme.font(TextSize.note)).padding(.horizontal, Space.page)
                    SteadyGrid(entries: entries, key: "\(query)|\(site)|\(round)", hidden: store.marks.hidden, names: names, smart: smart)
                    if more && !busy && !entries.isEmpty {
                        Button { Task { await next() } } label: { Text("المزيد").font(Theme.font(TextSize.body, .semibold)).frame(maxWidth: .infinity, minHeight: 44) }
                    }
                }
            }.padding(.bottom, Space.xl)
        }
        .sheet(isPresented: $managing) { NavigationStack { SitesSettingsView() } }
        .task(id: "\(query)|\(site)|\(round)|\(prefs.asked)") { await run() }
    }

    private var names: [String: String] { Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }) }
    private var cards: [BrowseEntry] {
        hits.filter { !store.marks.hidden.contains($0.page) }.map { BrowseEntry.site($0, who: who[$0.page] ?? [], marks: store.marks) }
    }

    private func run() async {
        let key = "\(query)|\(site)|\(round)", sites = prefs.asked
        if ran == (key, sites, true) { return }
        if ran.key != key { hits = []; who = [:]; state = [:]; refused = false }
        page = 1; more = false
        ran = (key, sites, false)
        await search()
        if !Task.isCancelled { ran.done = true }
    }
    private func search() async {
        let text = SiteSearchRules.text(query), ps = model.performers + model.unverified
        guard !text.isEmpty else { return }
        await SiteStore.shared.load()
        let (named, m) = await Task.detached(priority: .userInitiated) { let m = PerformerMatcher(ps); return (SiteSearchRules.named(text, ps, matcher: m), m) }.value
        if Task.isCancelled { return }
        matcher = m
        if named.contains(where: \.isMinor) { refused = true; return }
        busy = true
        defer { if !Task.isCancelled { busy = false } }
        if site.isEmpty, let p = named.first, named.count == 1, normTitle(p.name) == normTitle(text) {
            // اسمها لحاله: نفس نتايجها في «من المواقع»
            for d in [SiteFeed.Depth.first, .all] {
                guard let s = SiteFeed.Setup(p.name, depth: d, model: model) else { return }
                let l = await SiteFeed.hits(s, depth: d) { l in Task { @MainActor in if site.isEmpty, busy { take(SiteChoice.neverShrink(hits, l), p.id) } } }
                if Task.isCancelled { return }
                take(d == .all ? l : SiteChoice.neverShrink(hits, l), p.id)
            }
            state = prefs.health.filter { prefs.isOn($0.key) }
            return
        }
        if site.isEmpty, !named.isEmpty {
            let q = SiteQuery(title: query, performers: named.map(\.name))
            let l = await SitesNet.searchAll(q, sites: prefs.enabled, onSite: { state[$0] = $1 }, onPartial: { add($0, replace: true, growing: true) })
            if !Task.isCancelled { add(l, replace: true); SitePlayQueue.offer(q, l) }
            return
        }
        let sites = site.isEmpty ? prefs.enabled : prefs.enabled.filter { $0.id == site }
        await withTaskGroup(of: (String, [SiteHit]).self) { g in
            for d in sites { g.addTask { (d.id, await SitesNet.guarded(d, seconds: 20) { try await SitesNet.search(d, text) }.hits) } }
            for await (id, l) in g where !Task.isCancelled {
                state[id] = prefs.health[id]
                add(l)
                if id == site { more = l.count >= 15 && (SiteCatalog.def(id)?.pages ?? 1) > 1 }
            }
        }
    }
    private func next() async {
        guard let d = SiteCatalog.def(site) else { return }
        busy = true; page += 1
        let n = page, text = SiteSearchRules.text(query), had = hits.count
        let l = await SitesNet.guarded(d, seconds: 20) { try await SitesNet.search(d, text, page: n) }.hits
        busy = false
        add(l)
        more = hits.count > had && page < d.pages
    }
    private func take(_ l: [SiteHit], _ pid: String) { hits = l; for h in l { who[h.page] = [pid] }; SitePlayQueue.note(l) }
    /// نتايج حرة: اللي فيها ممثلة من المكتبة مو مؤكد عمرها تنشال.
    private func add(_ l: [SiteHit], replace: Bool = false, growing: Bool = false) {
        let lib = Dictionary((model.performers + model.unverified).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard let m = matcher else { return }
        var out = replace ? [] : hits, pages = Set(out.map(\.page))
        for h in l where !HitRules.offTopic(h.title) && pages.insert(h.page).inserted {
            guard let ids = SiteSearchRules.who(h, library: lib, matcher: m) else { continue }
            who[h.page] = ids
            out.append(h)
        }
        hits = growing ? SiteChoice.neverShrink(hits, out) : out
        SitePlayQueue.note(l)
    }
}

// MARK: إدارة المواقع

struct SitesSettingsView: View {
    @State private var prefs = SitesPrefs.shared
    @State private var user = UserSites.shared
    @State private var text = ""
    @State private var said = ""
    @State private var list: [SiteDef] = []
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Group {
                add
                testing
                SwiftUI.Section {
                    Toggle("١٠ دقايق وفوق بس", isOn: Binding(get: { prefs.fullOnly }, set: { prefs.fullOnly = $0 }))
                    Toggle("لمحة صامتة من الفيديو على البطاقة", isOn: Binding(get: { prefs.peek }, set: { prefs.peek = $0 }))
                    Toggle("جهّز لي الجديد لحالك على الواي فاي", isOn: Binding(get: { prefs.prepare }, set: { prefs.prepare = $0 }))
                    Toggle("شغّل بمشغّل الآيفون", isOn: Binding(get: { prefs.preferNative }, set: { prefs.preferNative = $0 }))
                } header: { Text("الخيارات") } footer: { Text("مشغّل الآيفون أوضح وبدون إعلانات. لو قفلته تنفتح صفحة الموقع نفسها.") }
                sites
            }.listRowBackground(Theme.surface)
        }
        .navigationTitle("إدارة المواقع").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
        .themedScreen()
        .onAppear { list = prefs.ordered }
        .onChange(of: user.sites) { list = prefs.ordered }
    }

    private var add: some View {
        SwiftUI.Section {
            HStack(spacing: Space.s) {
                TextField("example.com", text: $text).focused($typing).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done).onSubmit(send).environment(\.layoutDirection, .leftToRight)
                Button("أضف", action: send).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty).tint(Theme.gold)
            }
            if !said.isEmpty { Text(said).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
        } header: { Text("أضف موقع") } footer: { Text("الصق رابط أي موقع فيديو (أو كم رابط). أعرف كيف ينبحث فيه، وأجربه، ولو ضبط أشغّله لك.") }
    }
    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        text = ""; typing = false; Haptic.tap()
        if SiteFollows.parse(t) != nil, let m = AppModel.shared {
            said = "هذي قناة، أتابعها لك الحين"
            Task { await SiteFollows.shared.add(t, m); said = SiteFollows.shared.said }
        } else { said = user.add(t) }
    }

    private var testing: some View {
        SwiftUI.Section {
            let on = user.check?.running == true
            Button { if on { user.stopCheck() } else { user.checkAll() } } label: { Label(on ? "وقّف الفحص" : "افحص المواقع", systemImage: on ? "stop.circle" : "checkmark.circle") }.tint(Theme.gold)
            if let c = user.check {
                if c.running { ProgressView(value: Double(c.done), total: Double(max(1, c.total))).tint(Theme.gold) }
                Text((c.running ? "فحصت \(c.done) من \(c.total)" : "خلص الفحص: \(c.done) من \(c.total)") + "، اشتغل \(c.ok)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
        } footer: { Text("يجرّب كل المواقع ومعها دفعة جاهزة، ويشغّل اللي يرد. ياخذ كم دقيقة.") }
    }

    private var sites: some View {
        SwiftUI.Section {
            HStack(spacing: Space.s) {
                Chip(text: "الكل") { prefs.select(Dictionary(uniqueKeysWithValues: list.map { ($0.id, true) })) }
                Chip(text: "الأساسية") { prefs.select(Dictionary(uniqueKeysWithValues: list.map { ($0.id, SiteCatalog.basic.contains($0.id)) })) }
                Chip(text: "ولا واحد") { prefs.select(Dictionary(uniqueKeysWithValues: list.map { ($0.id, false) })) }
                Spacer()
            }.moveDisabled(true).deleteDisabled(true)
            ForEach(list) { s in row(s) }
                .onMove { list.move(fromOffsets: $0, toOffset: $1); prefs.setOrder(list.map(\.id)) }
                .onDelete { idx in for i in idx where list[i].id.hasPrefix("u.") { user.remove(String(list[i].id.dropFirst(2))) } }
            ForEach(user.sites.filter { $0.def == nil }) { u in pending(u) }
                .onDelete { idx in let l = user.sites.filter { $0.def == nil }; for i in idx { user.remove(l[i].host) } }
        } header: { Text("المواقع (\(prefs.enabled.count) شغّالة)") } footer: { Text("«تعديل» يرتبها: الأعلى ينسأل ويتقدّم أول. بدون ترتيب منك، اللي يشتغل أحسن عندك أول. اسحب المضاف لليسار عشان تحذفه.") }
    }

    private func row(_ s: SiteDef) -> some View {
        Toggle(isOn: Binding(get: { prefs.isOn(s.id) }, set: { prefs.set(s.id, on: $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text(s.name).font(Theme.font(TextSize.body, .medium))
                    if s.official { Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(Theme.gold).accessibilityLabel("واجهة رسمية") }
                    if SiteCatalog.dead.contains(s.id) { TagBadge(text: "سكّر", tint: Theme.muted) } else if s.id.hasPrefix("u.") { TagBadge(text: "مضاف", tint: Theme.muted) } else if SiteCatalog.isOptional(s.id) { TagBadge(text: "تجريبي", tint: Theme.muted) }
                }
                Text(detail(s)).font(Theme.font(TextSize.small)).foregroundStyle(prefs.health[s.id]?.failed == true ? Theme.rose : Theme.muted)
            }
        }
        .disabled(SiteCatalog.dead.contains(s.id))
        .deleteDisabled(!s.id.hasPrefix("u."))
    }
    private func detail(_ s: SiteDef) -> String {
        var l: [String] = []
        if let r = prefs.health[s.id] { l.append(r.state == .ok ? "\(prefs.metCount(s.id)) عمل بهالجلسة" : r.label) }
        if let m = prefs.stats[s.id], m.attempts > 0 {
            l.append("نجح \(100 * m.starts / m.attempts)٪ من \(m.attempts)")
            if m.starts > 0 { l.append("يبدأ خلال \(String(format: "%.1f", Double(m.mean) / 1000)) ث") }
        } else { l.append("ما شغّلت منه للحين") }
        return l.joined(separator: "، ")
    }
    /// مضاف ما يشتغل للحين: وضعه وإعادة فحصه.
    private func pending(_ u: UserSite) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(u.host).font(Theme.font(TextSize.body, .medium)).environment(\.layoutDirection, .leftToRight)
                Text(user.testing.contains(u.host) ? "أفحصه…" : u.paused ? "موقوف مؤقتًا، أجربه كل يوم" : u.test.label).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if user.testing.contains(u.host) { ProgressView() } else { Button("أعد الفحص") { user.test(u.host) }.font(Theme.font(TextSize.note, .semibold)).tint(Theme.gold) }
        }
    }
}
