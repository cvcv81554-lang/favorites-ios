import SwiftUI
import AVFoundation
import FavCore

// شاشات المقاطع v5: «العمل كامل»، صفحة اللمحة واللحظة داخل الخلاصة، «جلسة»، «خلاصة الأسبوع»، ورف مقاطع صفحة العمل.

// MARK: «العمل كامل»

/// وش يفتح ويشتغل فوق المقاطع.
enum FullTarget: Identifiable, Hashable {
    case site(SitePlayItem, at: Double?), item(WatchItem, at: Double?), work(String), performer(String)
    var id: String {
        switch self { case .site(let s, _): "s:" + s.page; case .item(let i, _): "i:" + i.key; case .work(let k): "w:" + k; case .performer(let p): "p:" + p }
    }
    static func moment(_ m: MomentReel) -> FullTarget {
        let t = Double(m.clip.second)
        return m.item.key.hasPrefix("site:") ? .site(SitePlayItem(page: String(m.item.key.dropFirst(5)), title: m.item.title, thumb: m.item.poster), at: t) : .item(m.item, at: t)
    }
}

struct FullTargetView: View {
    @Environment(\.dismiss) private var dismiss
    let target: FullTarget
    var body: some View {
        switch target {
        case .site(let s, let at): SitePlayerView(item: s, startAt: at)
        case .item(let i, let at): page { WatchItemView(item: i, autoplay: at == nil, startAt: at) }
        case .work(let k): page { WorkSheetView(key: k) }
        case .performer(let p): page { PerformerScreen(id: p) }
        }
    }
    private func page<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        NavigationStack { v().themedScreen().toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }.routes() }
    }
}

struct FullFound: Identifiable, Sendable {
    enum What: Sendable { case work(String), site(SiteHit, [String]) }
    let id: String, title: String, note: String, thumb: String, what: What
}

/// يدوّر على العمل اللي منه المقطع: مكتبته أول، ثم بحث واحد في مواقعه.
@MainActor enum FullWork {
    enum Answer { case sure(FullFound), near([FullFound]) }
    private static var looks: [String: UInt64] = [:]

    static func find(_ r: Reel, _ st: ReelsState, _ m: AppModel) async -> Answer {
        if r.isWork, let g = m.work(r.g.key) { return .sure(face(g)) }
        let ids = Set(r.g.who.map(\.id)), names = r.g.who.map(\.name)
        var clip = st.facts(r)
        let works = m.allWorks.filter { g in !g.isUpcoming() && g.who.contains { ids.contains($0.id) } }
        let byKey = Dictionary(works.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var v = await judge(clip, works.map { ClipMatch.Target($0) }, names)
        // الصورة دليل ثاني: صور أقرب الأعمال لوقت المقطع بس
        if case .near(let l) = v {
            if clip.hash == nil { clip.hash = await look(r.g.p, m) }
            if clip.hash != nil {
                let pics = await posters(near: clip.ts, works, first: l, m)
                v = await judge(clip, works.map { ClipMatch.Target($0, hash: pics[$0.key]) }, names)
            }
        }
        if case .sure(let k) = v, let g = byKey[k] { return .sure(face(g)) }
        var near: [FullFound] = []
        if case .near(let l) = v { near = l.compactMap { byKey[$0].map(face) } }
        switch await sites(clip, names, m) {
        case .sure(let f): return .sure(f)
        case .near(let l): return .near(Array((near.prefix(l.isEmpty ? 3 : 2) + l).prefix(3)))
        }
    }

    private static func judge(_ c: ClipFacts, _ t: [ClipMatch.Target], _ names: [String]) async -> ClipMatch.Verdict {
        await Task.detached(priority: .userInitiated) { ClipMatch.judge(c, t, names: names) }.value
    }
    nonisolated private static func face(_ g: FavCore.WorkGroup) -> FullFound {
        FullFound(id: g.key, title: g.t, note: [g.site?.siteName ?? g.s, workDateLabel(g), g.du > 0 ? "\(g.du) د" : ""].facts(), thumb: g.p, what: .work(g.key))
    }

    /// نفس بوابة نتايج البحث الحر: وحدة عمرها مو مؤكد = النتيجة تنشال.
    private static func sites(_ clip: ClipFacts, _ names: [String], _ m: AppModel) async -> Answer {
        let title = ClipText.query(clip.text, names: names), prefs = SitesPrefs.shared
        guard !title.isEmpty, !DemoData.enabled, !prefs.enabled.isEmpty, !clip.who.isEmpty, clip.who.allSatisfy({ m.performer($0)?.isMinor == false }) else { return .near([]) }
        await SiteStore.shared.load()
        let hits = await SitesQuery.search(SiteQuery(title: title, performers: Array(names.prefix(1)))), library = m.performers + m.unverified, marks = SiteStore.shared.marks
        let (v, found) = await Task.detached(priority: .userInitiated) { () -> (ClipMatch.Verdict, [String: (SiteHit, [String])]) in
            let gate = SiteStranger(library)
            var by: [String: (SiteHit, [String])] = [:], targets: [ClipMatch.Target] = []
            for h in hits where HitRules.full(h.durSec, 0) && !HitRules.mix(h.title) && !marks.hidden.contains(h.page) {
                guard let who = gate.who(h), !who.contains(where: { marks.notHer.contains($0 + "|" + h.page) }) else { continue }
                by[h.page] = (h, who); targets.append(ClipMatch.Target(h, who: who))
            }
            return (ClipMatch.judge(clip, targets, names: names), by)
        }.value
        func face(_ k: String) -> FullFound? {
            found[k].map { h, who in FullFound(id: k, title: HitRules.display(h.title), note: [h.siteName, "\(h.durSec / 60) د"].facts(), thumb: h.thumb, what: .site(h, who)) }
        }
        switch v {
        case .sure(let k): return face(k).map { .sure($0) } ?? .near([])
        case .near(let l): return .near(l.compactMap { face($0) })
        }
    }

    /// وين يشتغل: إضافاته، صفحة موقعه، أحسن نتيجة أكيدة من المواقع، وإلا صفحة العمل.
    static func open(_ f: FullFound, _ m: AppModel) async -> FullTarget {
        switch f.what {
        case .site(let h, let who):
            SitePlayQueue.note([h]); SitePlayQueue.setWho(h.page, who)
            return .site(SitePlayItem(page: h.page, title: HitRules.display(h.title), thumb: h.thumb), at: nil)
        case .work(let k):
            guard let g = m.work(k) else { return .work(k) }
            if let s = g.site { return .site(SitePlayItem(page: s.page, title: g.t, thumb: g.p), at: nil) }
            if let a = WatchAvail.shared.map[k] { return .item(a.item, at: nil) }
            guard !DemoData.enabled, !SitesPrefs.shared.enabled.isEmpty, let q = SitesQuery.forWork(g) else { return .work(k) }
            guard let h = SiteNews.pick(await SitesQuery.search(q), work: g, stats: SitesPrefs.shared.stats) else { return .work(k) }
            SitePlayQueue.setWho(h.page, g.who.map(\.id))
            return .site(SitePlayItem(page: h.page, title: g.t, thumb: g.p.isEmpty ? h.thumb : g.p), at: nil)
        }
    }

    // MARK: بصمات الصور

    private static func posters(near ts: Double, _ works: [FavCore.WorkGroup], first: [String], _ m: AppModel) async -> [String: UInt64] {
        let day = ts > 0 ? todayStr(Date(timeIntervalSince1970: ts)) : todayStr()
        let have = works.filter { !$0.p.isEmpty }
        // أقرب ثمانية بالتاريخ (نص مرتب)، ومعها اللي تشبهه بالكلام
        let before = have.filter { $0.d <= day }.sorted { $0.d > $1.d }.prefix(6), after = have.filter { $0.d > day }.sorted { $0.d < $1.d }.prefix(3)
        let pick = have.filter { first.contains($0.key) } + before + after
        var out: [String: UInt64] = [:]
        await withTaskGroup(of: (String, UInt64?).self) { g in
            for w in pick { g.addTask { (w.key, await look(w.p, m)) } }
            for await (k, h) in g { if let h { out[k] = h } }
        }
        return out
    }
    private static func look(_ ref: String, _ m: AppModel) async -> UInt64? {
        if let h = looks[ref] { return h }
        let local = ref.hasPrefix("file:") && !ref.hasPrefix("file://"), dir = m.store.photosDir
        guard !ref.isEmpty, let u = local ? dir.appendingPathComponent(String(ref.dropFirst(5))) : URL(string: ref), DemoWall.allows(u, demo: DemoData.enabled) else { return nil }
        let h = await Task.detached(priority: .utility) { () -> UInt64? in
            let data: Data?
            if u.isFileURL { data = try? Data(contentsOf: u) } else {
                let got = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 6))
                data = got.flatMap { ($0.1 as? HTTPURLResponse).map { $0.statusCode < 400 } == true ? $0.0 : nil }
            }
            return data.flatMap { UIImage(data: $0) }.flatMap(dHash)
        }.value
        if let h { if looks.count > 600 { looks = [:] }; looks[ref] = h }
        return h
    }
}

struct FullWorkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let reel: Reel
    let st: ReelsState
    let play: (FullTarget) -> Void
    @State private var answer: [FullFound]?
    @State private var opening = ""
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("العمل كامل").font(Theme.display(TextSize.title)).accessibilityAddTraits(.isHeader)
            if !opening.isEmpty { wait("لقيته، أجهّزه لك: \(opening)") }
            else if let l = answer {
                if l.isEmpty {
                    Text("ما لقيت العمل اللي منه هالمقطع. يمكن وصف المقطع ما يقول شي عنه.").font(Theme.font(TextSize.body)).foregroundStyle(Theme.muted)
                    if let p = reel.g.who.first, model.performer(p.id) != nil {
                        Button { play(.performer(p.id)) } label: { PrimaryLabel(text: "أعمال \(p.name)") }.buttonStyle(PressScale())
                    }
                } else {
                    Text("مو متأكد أي واحد. هذي أقرب شي له:").font(Theme.font(TextSize.body)).foregroundStyle(Theme.muted)
                    ForEach(l) { f in Button { Task { await go(f) } } label: { row(f) }.buttonStyle(PressScale()).accessibilityIdentifier("whole.near") }
                }
            } else { wait("أدوّر في مكتبتك، وبعدها في مواقعك…") }
            Spacer(minLength: 0)
        }
        .padding(Space.page).padding(.top, Space.m).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg.ignoresSafeArea())
        .task {
            switch await FullWork.find(reel, st, model) {
            case .sure(let f): if !Task.isCancelled { await go(f) }
            case .near(let l): if !Task.isCancelled { answer = l }
            }
        }
    }
    private func go(_ f: FullFound) async {
        opening = f.title.isEmpty ? "العمل" : f.title
        let t = await FullWork.open(f, model)
        if !Task.isCancelled { play(t) }
    }
    private func wait(_ t: String) -> some View {
        HStack(spacing: Space.m) { ProgressView(); Text(t).font(Theme.font(TextSize.body)).foregroundStyle(Theme.muted).lineLimit(2) }
    }
    private func row(_ f: FullFound) -> some View {
        HStack(spacing: 14) {
            CardImage(ratio: 16 / 9, width: 132) { PhotoView(ref: f.thumb, trusted: true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(f.title.isEmpty ? "بدون عنوان" : f.title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                Text(f.note).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
}

extension ReelsState {
    @MainActor func canFindWhole(_ r: Reel) -> Bool { r.lane == .accounts || r.isWork }
}

// MARK: صفحة اللمحة داخل الخلاصة

/// نفس «لمحات»: ثواني صامتة من الفيديو وأزرارها. ما فيه مشغّل إلا للظاهر واللي بعده.
struct GlimpsePage: View {
    @Environment(AppModel.self) private var model
    let item: GlimpseRules.Item
    let active: Bool, warm: Bool, clean: Bool, session: Bool
    let onEnd: () -> Void, onMenu: () -> Void, onWhole: () -> Void, onSimilar: () -> Void, onNope: () -> Void
    @State private var store = SiteStore.shared
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            GlimpseLook(hit: item.hit, on: active, near: active || warm)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle()).onTapGesture(perform: onWhole).onLongPressGesture(perform: onMenu)
                .accessibilityLabel(HitRules.display(item.hit.title)).accessibilityHint("يشغّله كامل").accessibilityAddTraits(.isButton)
            if !clean {
                GlimpseBar(item: item, names: item.who.compactMap { model.performer($0)?.name }, saved: store.marks.savedPages.contains(item.hit.page),
                           play: onWhole, save: { store.toggleSaved(item.hit, who: item.who) }, like: onSimilar, no: onNope)
            }
        }
        .task(id: active) {
            guard active else { return }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            GlimpseFeed.shared.met(item)
            guard session else { return }
            try? await Task.sleep(nanoseconds: 11_000_000_000)
            if !Task.isCancelled { onEnd() }
        }
    }
}

// MARK: «من لحظاتك»

extension ReelPage {
    func momentOverlay(_ mo: MomentReel) -> some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("من لحظاتك", systemImage: "mappin.and.ellipse").font(Theme.font(12.5, .semibold)).foregroundStyle(.white.opacity(0.85))
                    HStack { ForEach(g.who.prefix(3)) { p in Button("@\(p.name)") { onFocus("pf", p.id, p.name) }.font(Theme.display(19)) } }
                    Text(g.t).font(Theme.font(13.5)).lineLimit(2)
                    Text([mo.clip.label, "من \(fmtTime(Double(mo.clip.second)))"].facts()).font(Theme.font(12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    Button { onOpen(.moment(mo)) } label: {
                        Label("كمّل من هنا", systemImage: "play.fill").font(Theme.font(13, .semibold)).padding(.horizontal, 12).frame(minHeight: 34).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark)
                    }.buttonStyle(PressScale())
                }.foregroundStyle(.white)
                Spacer()
                VStack(spacing: 12) {
                    side(liked ? "heart.fill" : "heart", liked ? Theme.rose : .white, "إعجاب") { toggleLike() }
                    if TVSync.shared.canPlayOnTV { TVPlayButton(style: .side, send: { await TVSync.shared.playItemOnTV(mo.item, at: Double(mo.clip.second)) }, onSent: { hold() }) }
                    side("hand.thumbsdown", .white, "مو مهتم") { nope() }
                    side("moon.fill", .white, "تعتيم") { dark() }
                    side("ellipsis", .white, "") { onMenu() }
                }
            }
            .padding(.horizontal, Space.page).padding(.bottom, 54)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
        }
    }
}

// MARK: «جلسة»

/// من مين أو من أي وسم تبدأ الجلسة: اللي له مقاطع الحين، الأكثر أول.
struct ClipSessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let st: ReelsState
    let start: (String, String, String) -> Void
    @State private var who: [(id: String, name: String, n: Int)] = []
    @State private var tags: [(id: String, n: Int)] = []
    var body: some View {
        NavigationStack {
            ThemedList {
                Text("تختار ممثلة أو وسم، وتمشي المقاطع لحالها بدون ما تلمس الجوال.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                if who.isEmpty && tags.isEmpty { EmptyNote(icon: "play.square.stack", title: "ما فيه مقاطع تكفي جلسة") }
                if !who.isEmpty {
                    PageSection("ممثلة") {
                        ForEach(who, id: \.id) { x in
                            Button { dismiss(); start("pf", x.id, x.name) } label: {
                                HStack(spacing: Space.m) {
                                    if let p = model.performer(x.id) { Avatar(p: p, size: 40) }
                                    Text(x.name).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text)
                                    Spacer(); Text("\(x.n)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("session.who")
                        }
                    }
                }
                if !tags.isEmpty {
                    PageSection("وسم") {
                        FlowLayout(spacing: Space.s) {
                            ForEach(tags, id: \.id) { t in Button { dismiss(); start("tg", t.id, SiteTags.title(t.id)) } label: { LinkChip(text: SiteTags.title(t.id), icon: "number") }.buttonStyle(PressScale()) }
                        }
                    }
                }
            }
            .navigationTitle("جلسة").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
        }
        .task {
            let l = st.visible.filter { !$0.full }.map { (st.facts($0), $0.g.who.map(\.name)) }
            let r = await Task.detached(priority: .userInitiated) { () -> ([String: Int], [(id: String, n: Int)]) in
                var n: [String: Int] = [:]
                for (f, _) in l { for w in f.who { n[w, default: 0] += 1 } }
                return (n, SiteTags.counts(l.map { ClipText.known($0.0, names: $0.1) }).filter { $0.n >= 3 })
            }.value
            tags = Array(r.1.prefix(16))
            who = r.0.compactMap { id, n in model.performer(id).map { (id: id, name: $0.name, n: n) } }.sorted { $0.n != $1.n ? $0.n > $1.n : $0.name < $1.name }.prefix(20).filter { $0.n >= 2 }
        }
    }
}

// MARK: «خلاصة الأسبوع»

struct DigestCard: View {
    let count: Int, seconds: Double
    let play: () -> Void, close: () -> Void
    var body: some View {
        HStack(spacing: Space.m) {
            Button { Haptic.tap(); play() } label: {
                HStack(spacing: Space.m) {
                    Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.black).frame(width: 36, height: 36).background(.white, in: Circle()).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("خلاصة الأسبوع").font(Theme.font(TextSize.body, .semibold))
                        Text(["\(count) \(count < 11 ? "مقاطع فاتتك" : "مقطع فاتك") من ممثلاتك", minutes].facts()).font(Theme.font(12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(PressScale()).accessibilityIdentifier("reels.digest")
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 44, height: 44) }.accessibilityLabel("أخف الخلاصة")
        }
        .foregroundStyle(.white).padding(.leading, Space.m).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)).environment(\.colorScheme, .dark)
    }
    private var minutes: String {
        let n = Int((seconds / 60).rounded())
        return n < 2 ? "دقيقة" : n == 2 ? "دقيقتين" : "\(n) دقايق"
    }
}

// MARK: صفحة العمل: مقاطع حول صدوره

struct ClipsAroundShelf: View {
    @Environment(AppModel.self) private var model
    let g: FavCore.WorkGroup
    private struct Tile: Identifiable, Sendable { let id, url, poster, title, note: String }
    @State private var tiles: [Tile] = []
    @State private var play: Tile?
    var body: some View {
        // `Group` فاضي ما يشغّل ‎.task‎: عنصر بلا ارتفاع لين توصل
        VStack(spacing: 0) {
            if !tiles.isEmpty {
                Shelf(title: "مقاطع حول صدوره") { EmptyView() } items: {
                    ForEach(tiles) { t in
                        Button { play = t } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                CardImage(ratio: 3 / 4, width: 132) { PhotoView(ref: t.poster) }
                                    .overlay(alignment: .bottomLeading) { Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white).padding(8).shadow(radius: 3).accessibilityHidden(true) }
                                Text(t.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                Text(t.note).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
                            }.frame(width: 132, alignment: .leading)
                        }.buttonStyle(PressScale()).accessibilityIdentifier("work.clip")
                    }
                }.padding(.horizontal, -Space.page).padding(.top, Space.section)
            }
        }
        .task(id: "\(g.key)|\(model.revision)") { tiles = await load() }
        .fullScreenCover(item: $play) { t in FullVideoView(url: t.url, title: t.title) }
    }

    private func load() async -> [Tile] {
        let ids = Set(g.who.filter { model.performer($0.id) != nil }.map(\.id)), names = g.who.map(\.name), work = ClipMatch.Target(g), sig = model.reelSig
        guard !ids.isEmpty else { return [] }
        let store = model.store, cfg = SocialCfg(store.kv("social_cfg")), works = model.works, mine = g.key, now = Date().timeIntervalSince1970
        let hosts = store.kv("reel_hosts")?.object ?? [:], ignored = Set(ids.filter { model.ignored.has(Ignored.performer($0)) })
        return await Task.detached(priority: .utility) { () -> [Tile] in
            var facts: [ClipFacts] = [], by: [String: Tile] = [:]
            if cfg.on {
                let cache = store.kv("social_cache")?.object ?? [:], hash = store.kv("social_hash")?.object ?? [:]
                let saved = Dictionary(SocialSaved.all(store).map { ($0.0.key, $0.1.absoluteString) }, uniquingKeysWith: { a, _ in a })
                var cands: [SocialCandidate] = []
                for id in ids { for v in cache[id]?.array ?? [] {
                    guard let c = SocialClip(v), cfg.enabled(c.platform), !socialMuted(c, words: cfg.muted), saved[c.key] != nil || (clipAlive(c, now: now) && hostUsable(hosts, c.video)) else { continue }
                    cands.append(SocialCandidate(clip: c, whoId: id, inLibrary: true))
                } }
                let looks = hash.compactMapValues { $0.string.flatMap { UInt64($0, radix: 16) } }
                for c in dedupeSocial(cands, hashes: looks) {
                    facts.append(ClipFacts(c.clip, who: [c.whoId], hash: looks[c.clip.key]))
                    by[c.clip.key] = Tile(id: c.clip.key, url: saved[c.clip.key] ?? c.clip.video, poster: c.clip.poster, title: "@\(c.clip.handle)", note: [c.clip.platform.name, agoText(c.clip.ts)].facts())
                }
            }
            for w in works where w.key != mine && !w.tr.isEmpty && hostUsable(hosts, w.tr) && w.who.contains(where: { ids.contains($0.id) }) {
                facts.append(ClipFacts(key: w.key, text: "", who: w.who.map(\.id), ts: noon(w.d)))
                by[w.key] = Tile(id: w.key, url: w.tr, poster: w.p, title: w.t, note: ["إعلان", w.s].facts())
            }
            let ok = facts.filter { ClipGate.allows($0, sig: sig, words: [], ignored: ignored) }
            return ClipsAround.shelf(work, ok, names: names).compactMap { by[$0] }
        }.value
    }
}
/// ظهر اليوم بتوقيت عالمي؛ 0 لو التاريخ مو كامل.
private func noon(_ d: String) -> Double {
    d.count == 10 ? ISO8601DateFormatter().date(from: d + "T12:00:00Z")?.timeIntervalSince1970 ?? 0 : 0
}
