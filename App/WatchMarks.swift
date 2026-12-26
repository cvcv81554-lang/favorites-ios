import SwiftUI
import FavCore

// «لحظاتي» و«كم مرة»: مخزنين صغار في القاعدة (kv: watch_moments، plays)، يدخلون النسخ الاحتياطية ويتزامنون مع التلفزيون (tv/SYNC.md v4).

@MainActor @Observable final class MomentStore {
    static let shared = MomentStore()
    private(set) var data = Moments()
    /// يزيد مع كل تغيير (المزامنة تعرف منه إن فيه جديد).
    private(set) var rev = 0
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var watcher: NSObjectProtocol?

    private init() {
        read()
        watcher = NotificationCenter.default.addObserver(forName: Store.didRestore, object: nil, queue: .main) { _ in
            Task { @MainActor in let s = MomentStore.shared; s.ready = false; s.read(); s.rev += 1 }
        }
    }
    private func read() {
        guard !ready, let s = AppModel.shared?.store else { return }
        data = Moments(store: s.kv("watch_moments")); ready = true
    }
    private func edit(remote: Bool = false, _ f: (inout Moments) -> Bool) -> Bool {
        read()
        guard ready, let s = AppModel.shared?.store else { return false }
        var d = data
        guard f(&d) else { return false }
        do { try s.setKV("watch_moments", d.store) } catch { AppModel.shared?.toast = "ما انحفظت اللحظة، جرّب مرة ثانية"; return false }
        data = d; rev += 1
        if !remote { TVLiveNote.post() }
        return true
    }
    @discardableResult func add(_ item: WatchItem, _ t: Double, label: String = "") -> Bool {
        guard let i = toJSON(item) else { return false }
        return edit { $0.add(item.key, item: i, at: t, label: label, now: nowMs()) }
    }
    func remove(_ key: String, _ t: Double) { _ = edit { $0.remove(key, at: t, now: nowMs()) } }
    func rename(_ key: String, _ s: Int, _ label: String) { _ = edit { $0.rename(key, at: s, label, now: nowMs()); return true } }
    func merge(_ o: Moments) { _ = edit(remote: true) { $0.merge(o) } }

    struct Row: Identifiable { let item: WatchItem; let seconds: [Int]; var id: String { item.key } }
    /// بوابة +18: فيديو ممثلته مو مؤكدة ما ينعرض.
    func rows(_ m: AppModel) -> [Row] {
        if let c = made, c.rev == rev, c.lib == m.revision { return c.rows }
        let blocked = Set(m.unverified.map(\.id))
        let l = data.shown.compactMap { e -> Row? in
            guard var it = fromJSON(e.entry.item, WatchItem.self), !it.performerIds.contains(where: blocked.contains),
                  !e.key.hasPrefix("site:") || SiteGate.allows(it.title) else { return nil }
            it.key = e.key
            return Row(item: it, seconds: e.entry.seconds)
        }
        made = (rev, m.revision, l)
        return l
    }
    @ObservationIgnored private var made: (rev: Int, lib: Int, rows: [Row])?
}

@MainActor @Observable final class PlayStore {
    static let shared = PlayStore()
    private(set) var data = Plays()
    private(set) var rev = 0
    /// صفحة موقع ⇒ العمل اللي هي (شغّله من بطاقة عرفناها): المرة تنكتب على العمل.
    @ObservationIgnored private var works: [String: String] = [:]
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var watcher: NSObjectProtocol?

    private init() {
        read()
        watcher = NotificationCenter.default.addObserver(forName: Store.didRestore, object: nil, queue: .main) { _ in
            Task { @MainActor in let s = PlayStore.shared; s.ready = false; s.read(); s.rev += 1 }
        }
    }
    private func read() {
        guard !ready, let s = AppModel.shared?.store else { return }
        data = Plays(store: s.kv("plays")); ready = true
    }
    @discardableResult private func edit(remote: Bool = false, _ f: (inout Plays) -> Bool) -> Bool {
        read()
        guard ready, let s = AppModel.shared?.store else { return false }
        var d = data
        guard f(&d), (try? s.setKV("plays", d.store)) != nil else { return false }
        data = d; rev += 1
        if !remote { TVLiveNote.post() }
        return true
    }

    func link(_ page: String, _ workKey: String?) { if let workKey { if works.count > 500 { works = [:] }; works[page] = workKey } }
    func linked(_ page: String) -> String? { works[page] }
    func key(page: String) -> String { works[page] ?? "site:" + page }
    func key(_ item: WatchItem) -> String { item.key.hasPrefix("site:") ? key(page: String(item.key.dropFirst(5))) : item.workKey ?? WatchLink.work(item)?.key ?? item.key }

    /// شافه فعلًا (المشغّلات تنادي مرة لكل مشاهدة).
    func watched(_ key: String) { guard !WatchPrefs.incognito else { return }; edit { $0.add(key, at: nowMs()) } }
    func again(_ key: String) -> Bool { edit { $0.add(key, at: nowMs()) } }
    func merge(_ o: Plays) { edit(remote: true) { $0.merge(o) } }
    /// يشيل المرة من أي مفتاح انكتبت عليه.
    func remove(_ keys: [String], at t: Int64, _ m: AppModel) {
        let hit = keys.filter { data.times[$0]?.contains(t) == true }
        guard !hit.isEmpty else { return }
        edit { d in for k in hit { d.remove(k, at: t) }; return true }
        m.flash("شلت المرة") { PlayStore.shared.edit { d in for k in hit { d.restore(k, at: t) }; return true } }
    }

    func history(_ g: FavCore.WorkGroup) -> PlayHistory { PlayHistory(data.of(playKeys(g) + (AppModel.shared?.siteLinked[g.key] ?? []).map(SiteWorks.key)), seen: g.seen, day: g.wd, old: g.wo) }
    /// فيديو موقع: مراته، ومرات العمل لو عرفناه.
    func history(page: String, work: FavCore.WorkGroup?) -> PlayHistory {
        let g = work ?? AppModel.shared?.work(SiteWorks.key(page))
        return PlayHistory(data.of(Array(Set(["site:" + page] + (g.map(playKeys) ?? [])))), seen: g?.seen ?? SiteStore.shared.marks.seen.contains(page), day: g?.wd ?? "", old: g?.wo ?? "")
    }
}

// MARK: - على شريط الوقت

/// علامات اللحظات فوق شريط السحب (ما تاخذ اللمس).
struct MomentTicks: View {
    let seconds: [Int]
    let length: Double
    var body: some View {
        GeometryReader { g in
            // مقبض شريط iOS نصف قطره 14: أول الشريط وآخره للداخل
            let inset: CGFloat = 14, w = max(1, g.size.width - inset * 2)
            ForEach(length > 0 ? seconds.filter { Double($0) <= length } : [], id: \.self) { s in
                Capsule().fill(Theme.rose).frame(width: 3, height: 12).position(x: inset + w * CGFloat(Double(s) / length), y: g.size.height / 2)
            }
        }
        .environment(\.layoutDirection, .leftToRight).allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - «لحظاتي»

/// يفتح الفيديو من اللحظة: عنصر إضافة في صفحته، وفيديو موقع في مشغّله.
struct MomentPlayer: View {
    let item: WatchItem
    let at: Double
    var body: some View {
        if item.key.hasPrefix("site:") { SitePlayerView(item: SitePlayItem(page: String(item.key.dropFirst(5)), title: item.title, thumb: item.poster), startAt: at) }
        else { WatchItemView(item: item, startAt: at) }
    }
}

struct MomentsView: View {
    @Environment(AppModel.self) private var model
    /// داخل «محفوظاتي»: فلترها بدل بحثها.
    var filter: SavedFilter? = nil
    @State private var store = MomentStore.shared
    @State private var kind = 0
    @State private var q = ""
    @State private var naming: Naming?
    @State private var name = ""
    @State private var site: Start?
    @State private var addon: Start?
    struct Naming: Identifiable { let key: String, second: Int; var id: String { "\(key)|\(second)" } }
    struct Start: Identifiable, Hashable { let item: WatchItem, at: Double; var id: String { "\(item.key)|\(at)" } }

    private var rows: [MomentStore.Row] {
        let nq = norm(filter?.q ?? q)
        return store.rows(model).filter { r in
            let isSite = r.item.key.hasPrefix("site:")
            if kind == 1 && isSite || kind == 2 && !isSite { return false }
            if let w = filter?.who, !r.item.performerIds.contains(w) { return false }
            guard !nq.isEmpty else { return true }
            let names = r.item.performerIds.compactMap { model.performer($0)?.name }
            let labels = r.seconds.map { store.data.label(r.item.key, $0) }
            return ([r.item.title] + names + labels).contains { norm($0).contains(nq) }
        }
    }

    var body: some View {
        let l = rows
        Group {
            if store.data.count == 0 {
                EmptyStateView(icon: "mappin.and.ellipse", title: "ما حفظت لحظات للحين", message: "وأنت تتفرج، اضغط زر الدبوس فوق وتنحفظ اللحظة هنا. تشتغل في الإضافات والمواقع، وتوصل للتلفزيون.")
            } else if filter != nil { list(l) } else { list(l).searchable(text: $q, prompt: "عنوان، ممثلة، أو اسم اللحظة") }
        }
        .pageTitle("لحظاتي").navigationBarTitleDisplayMode(.inline)
        .themedScreen()
        .fullScreenCover(item: $site) { s in MomentPlayer(item: s.item, at: s.at) }
        .navigationDestination(item: $addon) { s in MomentPlayer(item: s.item, at: s.at).themedScreen() }
        .alert("سمّ اللحظة", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { n in
            TextField("مثل: البداية الحلوة", text: $name)
            Button("احفظ") { store.rename(n.key, n.second, name); Haptic.tap() }
            Button("إلغاء", role: .cancel) {}
        }
    }
    private func list(_ l: [MomentStore.Row]) -> some View {
        ThemedList {
            VStack(alignment: .leading, spacing: Space.s) {
                WordTabs(selection: $kind, items: [(0, "الكل"), (1, "الإضافات"), (2, "المواقع")])
                Text("\(store.data.count) لحظة. اضغط الوقت يشتغل منه، وطوّل عليه تسمّيه أو تحذفه.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            if l.isEmpty { EmptyNote(icon: "magnifyingglass", title: "ما فيه شي يطابق") }
            ForEach(l) { r in row(r) }
        }
    }

    private func row(_ r: MomentStore.Row) -> some View {
        let names = r.item.performerIds.compactMap { model.performer($0)?.name }.prefix(3).joined(separator: "، ")
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 14) {
                CardImage(ratio: 16 / 9, width: 132) { PhotoView(ref: r.item.poster, trusted: true) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.item.title.isEmpty ? "بدون عنوان" : r.item.title).font(Theme.font(TextSize.body, .semibold)).lineLimit(2)
                    let source = r.item.key.hasPrefix("site:") ? SiteCatalog.byHost(URL(string: String(r.item.key.dropFirst(5)))?.host ?? "")?.name ?? "موقع" : r.item.studio
                    Text([names, source].facts("  ")).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }.accessibilityElement(children: .combine)
            FlowLayout(spacing: Space.s) { ForEach(r.seconds, id: \.self) { s in chip(r.item, s) } }
        }.padding(.vertical, Space.xs)
    }

    private func chip(_ item: WatchItem, _ s: Int) -> some View {
        let label = store.data.label(item.key, s), time = fmtTime(Double(s))
        let text = label.isEmpty ? time : [time, label].facts("  ")
        return Button {
            let start = Start(item: item, at: Double(s))
            if item.key.hasPrefix("site:") { site = start } else { addon = start }
        } label: { MenuChip(text: text, icon: "play.fill", chevron: false) }
        .buttonStyle(.borderless)
        .contextMenu {
            Button { name = label; naming = Naming(key: item.key, second: s) } label: { Label(label.isEmpty ? "سمّها" : "غيّر الاسم", systemImage: "pencil") }
            if TVSync.shared.canPlayOnTV {
                Button { Task { TVPlay.report(await TVSync.shared.playItemOnTV(item, at: Double(s)), model) } } label: { Label("شغّلها على التلفزيون", systemImage: "tv") }
            }
            Button(role: .destructive) { store.remove(item.key, Double(s)); model.flash("انحذفت اللحظة") { store.add(item, Double(s), label: label) } } label: { Label("احذفها", systemImage: "trash") }
        }
        .accessibilityLabel(label.isEmpty ? "شغّل من \(time)" : "شغّل من \(time)، \(label)")
    }
}

// MARK: - «كم مرة»

/// سطر «شفته ٣ مرات» وتواريخها، وحذف الغلط. لصفحة العمل.
struct PlaysSection: View {
    @Environment(AppModel.self) private var model
    @State private var store = PlayStore.shared
    @State private var open = false
    let g: FavCore.WorkGroup
    var body: some View {
        let h = store.history(g)
        if h.count > 0 {
            Block {
                Button { withAnimation { open.toggle() } } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(h.label).font(Theme.display(TextSize.title)).foregroundStyle(Theme.text)
                        Spacer()
                        if let d = h.times.first { Text("آخرها \(workDateLabel(d.day))").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                        if !h.times.isEmpty { Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true) }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(h.times.isEmpty)
                if open { PlayTimes(history: h, keys: playKeys(g) + (model.siteLinked[g.key] ?? []).map(SiteWorks.key)) }
                Button { if store.again(g.key) { Haptic.success(); model.flash("انكتبت مرة جديدة") } else { model.flash("مسجّلة من قبل شوي") } } label: { Label("شفته مرة ثانية الحين", systemImage: "plus") }.buttonStyle(.quiet).controlSize(.small)
            }
        }
    }
}

/// تواريخ المشاهدة. المكتوبة في المكتبة بدون ساعة تتغيّر من «شاهدته».
struct PlayTimes: View {
    @Environment(AppModel.self) private var model
    let history: PlayHistory
    let keys: [String]
    var body: some View {
        ForEach(history.times) { t in
            HStack {
                Text(workDateLabel(t.day)).font(Theme.font(TextSize.note))
                Spacer()
                if t.at > 0 {
                    Text(Date(timeIntervalSince1970: Double(t.at) / 1000).formatted(date: .omitted, time: .shortened)).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                    Button { PlayStore.shared.remove(keys, at: t.at, model) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                        .buttonStyle(.borderless).accessibilityLabel("احذف هذي المرة")
                } else { Text("من «شاهدته»").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
            }
        }
    }
}

/// «أكثر شي تعيده».
struct MostPlayedView: View {
    @Environment(AppModel.self) private var model
    @State private var store = PlayStore.shared
    @State private var site: SitePlayItem?
    var body: some View {
        let ws = model.allWorks, plays = store.data, linked = model.siteLinked
        Computed(key: "\(model.revision)|\(store.rev)") { mostRepeated(ws, plays, linked: linked) } content: { list($0) }
            .themedScreen()
            .navigationTitle("أكثر شي تعيده").navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $site) { SitePlayerView(item: $0) }
    }
    @ViewBuilder private func list(_ l: [Repeated]) -> some View {
        let known = l.filter { x in if case .other(let k) = x.kind { return card(k) != nil }; return true }
        if known.isEmpty {
            EmptyStateView(icon: "repeat", title: "ما عدت شي للحين", message: "كل ما خلصت فيديو أو وصلت أغلبه ننكتب لك مرة، هنا وعلى التلفزيون. واللي تشوفه مرتين يطلع هنا.")
        } else {
            ThemedList {
                ForEach(known.prefix(200)) { x in
                    switch x.kind {
                    case .work(let g):
                        NavigationLink(value: Route.work(g.key)) { VStack(alignment: .leading, spacing: 2) { WorkRow(g: g); times(x.history) } }
                    case .other(let k):
                        if let c = card(k) { otherRow(c, x.history) }
                    }
                }
            }
        }
    }
    private func times(_ h: PlayHistory) -> some View {
        HStack(spacing: Space.s) {
            Text(h.label).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text)
            if let d = h.times.first { Text("آخرها \(workDateLabel(d.day))").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
        }.lineLimit(1)
    }
    @ViewBuilder private func otherRow(_ it: WatchItem, _ h: PlayHistory) -> some View {
        let face = HStack(spacing: 14) {
            CardImage(ratio: 16 / 9, width: 132) { PhotoView(ref: it.poster, trusted: true) }
            VStack(alignment: .leading, spacing: 3) { Text(it.title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(2); times(h) }
        }.contentShape(Rectangle())
        if it.key.hasPrefix("site:") { Button { site = SitePlayItem(page: String(it.key.dropFirst(5)), title: it.title, thumb: it.poster) } label: { face }.buttonStyle(.plain) }
        else { NavigationLink(value: Route.watchItem(it)) { face } }
    }
    /// الفيديو اللي مو من المكتبة: من سجل المشاهدة أو علامات المواقع. ما عرفناه (انمسح من السجل) ما ينعرض.
    private func card(_ key: String) -> WatchItem? {
        if let it = WatchHistory.shared.entry(key)?.item ?? store.itemOf(key) { return it.title.isEmpty || (key.hasPrefix("site:") && !SiteGate.allows(it.title)) ? nil : it }
        return nil
    }
}

extension PlayStore {
    /// فيديو موقع من سجل «انشغل فعلًا» أو المحفوظة.
    func itemOf(_ key: String) -> WatchItem? {
        guard key.hasPrefix("site:") else { return nil }
        let page = String(key.dropFirst(5)), m = SiteStore.shared.marks
        let kept = m.saved.first { $0.page == page }, p = m.played.first { $0.page == page }
        guard let title = kept?.title ?? p?.title else { return nil }
        return WatchItem(key: key, title: HitRules.display(title), date: "", poster: kept?.thumb ?? "", performerIds: [], metas: [])
    }
}
