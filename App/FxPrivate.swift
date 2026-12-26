import SwiftUI
import UIKit
import FavCore

// «خلّصت عليها»: علامته الخاصة على الأعمال (FavCore/Fx.swift). القائمة والأرقام ورا قفل التطبيق كل مرة تنفتح، وما تطلع في الويدجت ولا التنبيهات
// ولا الصور اللي تنشارك ولا السجل، والتلفزيون ما ياخذها إلا لو شغّلها هناك (docs/RATING-WORKS.md).

@MainActor @Observable final class FxStore {
    static let shared = FxStore()
    private(set) var data = FxMarks()
    private(set) var rev = 0
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var watcher: NSObjectProtocol?

    private init() {
        read()
        watcher = NotificationCenter.default.addObserver(forName: Store.didRestore, object: nil, queue: .main) { _ in
            Task { @MainActor in let s = FxStore.shared; s.ready = false; s.read(); s.rev += 1 }
        }
    }
    private func read() {
        guard !ready, let s = AppModel.shared?.store else { return }
        data = FxMarks(s.kv("fx")); ready = true
    }
    @discardableResult private func edit(remote: Bool = false, _ f: (inout FxMarks) -> Void) -> Bool {
        read()
        guard ready, let s = AppModel.shared?.store else { return false }
        var d = data
        f(&d)
        if d == data { return false }
        do { try s.setKV("fx", d.json) } catch { AppModel.shared?.toast = "ما انحفظ، جرّب مرة ثانية"; return false }
        data = d; rev += 1
        if !remote { TVLiveNote.post() }
        return true
    }

    /// استعملها ولو مرة: قبلها ما ينعرض لها قسم ولا فلتر ولا رقم.
    var used: Bool { data.used }
    /// الصفحة الخاصة: علامة، أو «كم يثيرك».
    var shown: Bool { data.used || TakeStore.shared.data.all.values.contains { $0[Takes.Field.heat].map { !$0.v.isEmpty } ?? false } }
    /// مفتاح العنوان ممكن يكون لعمل ثاني بنفس الاسم: ما ناخذ علامته.
    static func keys(_ g: FavCore.WorkGroup, _ m: AppModel) -> [String] {
        fxKeys(g, linked: m.siteLinked[g.key] ?? []).filter { k in k == g.key || m.work(k).map { $0.key == g.key } ?? true }
    }
    func times(_ keys: [String]) -> [Int64] { data.times(keys) }
    /// وقتها، أو nil = انحسبت قبل شوي.
    func add(_ keys: [String], wo: String, spot: PlaySpot? = nil) -> Int64? {
        guard let k = keys.first else { return nil }
        let now = nowMs(), t = FxMarks.when(old: wo, had: times(keys), now: now)
        guard edit({ _ = $0.add(k, t, also: keys, now: now) }) else { return nil }
        if let s = spot, s.sec > 0 {
            TakeStore.shared.edit { d in
                d.set(keys, Takes.Field.spot(t), "\(s.sec)|\(s.key)", now: now)
                if s.minutes > 0 { d.set(keys, Takes.Field.minutes(t), "\(s.minutes)", now: now) }
            }
        }
        return t
    }
    func remove(_ keys: [String], _ t: Int64) {
        edit { _ = $0.remove(keys, t, now: nowMs()) }
        TakeStore.shared.edit { d in for f in [Takes.Field.spot(t), Takes.Field.minutes(t)] { d.set(keys, f, "", now: nowMs()) } }
    }
    func move(_ keys: [String], from t: Int64, wo: String) -> Int64 {
        let now = nowMs(), new = FxMarks.when(old: wo, had: times(keys).filter { $0 != t }, now: now)
        edit { $0.move(keys, from: t, to: new, now: now) }
        TakeStore.shared.edit { $0.move(keys, from: t, to: new, now: now) }
        return new
    }
    func copy(_ keys: [String], to k: String) { TakeStore.shared.edit { $0.copy(keys, to: k) }; edit { _ = $0.copy(keys.filter { $0 != k }, to: k, now: nowMs()) } }
    /// عمل اندمج في عمل: علاماته ورأيه معه. يرجّع التراجع.
    func adopt(_ keys: [String], to k: String) -> () -> Void {
        let takes = TakeStore.shared, before = takes.data.all[k] ?? [:]
        var l: [Int64] = []
        takes.edit { $0.copy(keys, to: k) }
        let after = takes.data.all[k] ?? [:]
        edit { l = $0.copy(keys, to: k, now: nowMs()) }
        return {
            for t in l { FxStore.shared.remove([k], t) }
            TakeStore.shared.edit { $0.putBack(k, before: before, after: after, now: nowMs()) }
        }
    }
    func merge(_ o: FxMarks) { edit(remote: true) { _ = $0.merge(o) } }
    /// التلفزيون يعرف مفتاح العمل الحالي بس: العلامات القديمة بمفتاح ثاني تنكتب به بعد.
    func settle(_ rows: [FxRow]) {
        TakeStore.shared.edit(remote: true) { t in for r in rows { t.copy(FxStore.keysOf(r), to: r.g.key) } }
        edit(remote: true) { d in for r in rows where d.times([r.g.key]) != r.times { _ = d.copy(FxStore.keysOf(r), to: r.g.key, now: nowMs()) } }
    }
    /// للتلفزيون.
    func wire(_ m: AppModel) async -> JSONValue {
        // مفتاح العمل يتغيّر مع المكتبة بعد، مو بس لمن تنضاف علامة
        let lib = m.revision
        if settled != rev || settledLib != lib { settle(await rows(m)); settled = rev; settledLib = lib }
        return data.json
    }
    @ObservationIgnored private var settled = -1
    @ObservationIgnored private var settledLib = -1
    nonisolated private static func keysOf(_ r: FxRow) -> [String] { fxKeys(r.g) }
    func rows(_ m: AppModel) async -> [FxRow] {
        let ws = m.allWorks, d = data, linked = m.siteLinked
        return await Task.detached(priority: .userInitiated) { fxRows(ws, d, linked: linked) }.value
    }
}

// MARK: - القفل

/// محتوى خاص: يطلب قفل التطبيق (لو عنده) كل ما انفتح وكل ما رجع من الخلفية، ومغطّى في مبدّل التطبيقات حتى لو الغطاء مقفّل.
struct FxGate<Content: View>: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    /// ظاهرة الحين، وراح التطبيق للخلفية من آخر سؤال.
    @State private var shown = false
    @State private var left = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        let pv = model.privacy
        Group {
            if open || !pv.hasPin { content() }
            else { PinEntry(bio: ask) { open = true } }
        }
        .onAppear { pv.held += 1; shown = true; ask() }
        .onDisappear { pv.held -= 1; shown = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in open = false; left = true }
        // التطبيق انقفل ورجع فتحه: هذا يكفي، ما نسأله مرتين
        .onChange(of: pv.locked) { was, now in if was && !now { open = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // نافذة Face ID نفسها توقف التطبيق وترجّعه: لو ألغاها ما نفتحها مرة ثانية، يكتب الرمز
            guard left else { return }
            left = false
            Task { try? await Task.sleep(nanoseconds: 400_000_000); if shown, !pv.locked { ask() } }
        }
    }
    private func ask() { if !open, !model.privacy.locked { model.privacy.biometric { open = true } } }
}

@MainActor enum FxSheet {
    /// يطلب القفل لو عنده، ثم يسوي [then].
    static func unlock(_ m: AppModel, _ then: @escaping () -> Void) {
        guard m.privacy.hasPin else { then(); return }
        SheetHost.present(m, detents: [.large()]) { close in FxGate { Color.clear.onAppear { close(); then() } } }
    }
    static func times(_ g: FavCore.WorkGroup, _ m: AppModel) { SheetHost.present(m, detents: [.medium(), .large()]) { close in FxGate { FxTimes(key: g.key, close: close) } } }
}

// MARK: - على صفحة العمل

/// سطر هادي تحت التقييم. بقفل: ما يقول شي عن هالعمل قبل ما يفتحه.
struct FxWorkLine: View {
    @Environment(AppModel.self) private var model
    @State private var store = FxStore.shared
    let g: FavCore.WorkGroup
    var body: some View {
        let pin = model.privacy.hasPin, n = pin ? 0 : store.times(FxStore.keys(g, model)).count
        if store.used, pin ? g.seen : n > 0 {
            Button { FxSheet.times(g, model) } label: {
                HStack {
                    Text("خلّصت عليه")
                    Spacer()
                    if pin { Image(systemName: "lock").foregroundStyle(Theme.muted).accessibilityLabel("مقفل") } else { Text(fxCount(n)).foregroundStyle(Theme.muted) }
                    Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("work.fx")
        }
    }
}

/// كل مرة وتاريخها، ويشيل أو يزيد.
private struct FxTimes: View {
    @Environment(AppModel.self) private var model
    @State private var store = FxStore.shared
    @State private var takes = TakeStore.shared
    @State private var playing: End?
    let key: String
    let close: () -> Void
    private struct End: Identifiable { let item: WatchItem, at: Double; var id: String { "\(item.key)|\(at)" } }
    /// النسخة اللي كانت شغّالة، وإلا اللي تنشغل لهالعمل الحين.
    private func play(_ g: FavCore.WorkGroup, _ s: (sec: Int, key: String)) {
        let at = Double(max(0, s.sec - 5)), who = g.who.map(\.id)
        if let page = SiteWorks.page(s.key) ?? g.site?.page {
            playing = End(item: WatchItem(key: SiteWorks.key(page), title: g.t, date: g.d, poster: g.p, performerIds: who, metas: [], workKey: nil, studio: g.s), at: at)
        } else if let it = WatchHistory.shared.entry(s.key)?.item ?? WatchAvail.shared.map[g.key]?.item { playing = End(item: it, at: at) }
        else { model.flash("ما عاد له رابط محفوظ. شغّله من صفحته") }
    }
    var body: some View {
        if let g = model.work(key) {
            let keys = FxStore.keys(g, model), l = store.times(keys)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack {
                        Text(l.isEmpty ? "ولا مرة" : "خلّصت عليه \(fxCount(l.count))").font(Theme.display(TextSize.title))
                        Spacer()
                        Button("تم", action: close).buttonStyle(.quiet).controlSize(.small)
                    }
                    Text(g.t).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2)
                    ForEach(l.reversed(), id: \.self) { t in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(fxDay(t))
                                let min = takes.data.minutes(keys, t)
                                if min > 0 { Text("بعد \(min) د من المشاهدة").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                            }
                            Spacer()
                            if let s = takes.data.spot(keys, t) {
                                Button { play(g, s) } label: { LinkChip(text: fmtTime(Double(s.sec)), icon: "play.fill") }.buttonStyle(PressScale()).accessibilityLabel("شغّل من لحظة النهاية")
                            }
                            Button { store.remove(keys, t); Haptic.tap() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                                .buttonStyle(.borderless).accessibilityLabel("احذف هذي المرة")
                        }
                    }
                    Button { if store.add(keys, wo: g.isOldWatch ? g.wo : "") == nil { model.flash("انحسبت قبل شوي") } else { Haptic.success() } } label: { Label("مرة ثانية", systemImage: "plus") }.buttonStyle(.quiet)
                }.padding(Space.xl)
            }
            .overlay(alignment: .bottom) { if let t = model.toast { ToastBar(text: t).id(t).padding(.bottom, Space.l) } }
            .fullScreenCover(item: $playing) { e in
                if e.item.key.hasPrefix("site:") { MomentPlayer(item: e.item, at: e.at) }
                else { NavigationStack { MomentPlayer(item: e.item, at: e.at).themedScreen().routes().toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { playing = nil } } } } }
            }
        }
    }
}

func fxDay(_ t: Int64) -> String {
    if t == FxMarks.undated { return "من زمان" }
    if !FxMarks.dated(t) { return String(t) }
    return Date(timeIntervalSince1970: Double(t) / 1000).formatted(date: .abbreviated, time: .shortened)
}

// MARK: - الصفحة

struct FxView: View {
    var body: some View { FxGate { FxList() }.frame(maxWidth: .infinity, maxHeight: .infinity).pageTitle("خلّصت عليها") }
}

private struct FxList: View {
    @Environment(AppModel.self) private var model
    @State private var store = FxStore.shared
    @AppStorage("fx_order") private var orderRaw = FxSort.most.rawValue
    @State private var tab = 0
    @State private var rows: [FxRow]?
    @State private var takes: [TakeRow] = []
    @State private var strongOnly = false
    @State private var limit = 100
    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 1)
            WordTabs(selection: $tab, items: [(0, "القائمة"), (1, "الأرقام")]).padding(.horizontal, Space.page)
            if let rows {
                if rows.isEmpty { EmptyStateView(icon: "checkmark.circle", title: "ما فيه شي للحين", message: "لمن تقيّم عمل، اضغط «نعم» جنب «خلّصت عليه؟» ويطلع هنا.") }
                else if tab == 0 { list(rows) } else { numbers(rows) }
            } else { ScrollView { LoadingRows(count: 5) } }
        }
        .task(id: "\(model.revision)|\(store.rev)|\(TakeStore.shared.rev)") {
            let r = await store.rows(model), t = await TakeStore.shared.rows(model), d = TakeStore.shared.data
            if !Task.isCancelled { takes = t; rows = fxHeat(r, t, d) }
        }
    }
    private func list(_ all: [FxRow]) -> some View {
        let sort = FxSort(rawValue: orderRaw) ?? .most
        // «كم يثيرك» بدون علامة: يطلع في ترتيبه بس
        let kept = all.filter { r in
            if strongOnly { return r.heat >= 4 }
            return sort == .heat ? r.heat > 0 : !r.times.isEmpty
        }
        let l = fxSorted(kept, sort)
        return ThemedList {
            HStack {
                Text("\(l.count) عمل").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                Spacer()
                Button { Haptic.select(); strongOnly.toggle() } label: { MenuChip(text: "يثيرني 4 وفوق", on: strongOnly, chevron: false) }.buttonStyle(PressScale())
                Menu {
                    Picker("الترتيب", selection: $orderRaw) { ForEach(FxSort.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                } label: { MenuChip(text: (FxSort(rawValue: orderRaw) ?? .most).title, icon: "arrow.up.arrow.down") }
            }
            ForEach(l.prefix(limit)) { r in
                VStack(alignment: .leading, spacing: 2) {
                    NavigationLink(value: Route.work(r.g.key)) { WorkRow(g: r.g) }
                    Text(facts(r)).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }
            if l.count > limit { Color.clear.frame(height: 1).onAppear { limit += 100 } }
        }
    }
    private func facts(_ r: FxRow) -> String {
        var l: [String] = []
        if let t = r.times.last { l = [fxCount(r.times.count), "آخرها \(fxDay(t))"] }
        if r.heat > 0 { l.append("يثيرك \(r.heat.formatted()) من 5") }
        return l.facts()
    }
    private func numbers(_ rows: [FxRow]) -> some View {
        let ws = model.allWorks, l = takes, t = TakeStore.shared.data
        return ScrollView {
            Computed(key: "\(model.revision)|\(store.rev)|\(TakeStore.shared.rev)|\(rows.count)") { () -> FxFigures in
                let marked = rows.filter { !$0.times.isEmpty }
                var her: [String: String] = [:]
                for r in l { her[r.g.key] = t.her(r.keys) }
                let stats = fxStats(marked, seen: ws.filter(\.seen).count)
                return FxFigures(s: stats, minutes: fxMinutes(marked, l, t), strong: fxStrongest(ws, marked, her: her))
            } content: { FxNumbers(f: $0) }.padding(Space.page)
        }
    }
}

private struct FxFigures: Sendable { let s: FxStats; let minutes: (average: Int, least: Int, most: Int, count: Int)?; let strong: [FxStrong] }

private struct FxNumbers: View {
    @Environment(AppModel.self) private var model
    let f: FxFigures
    private var s: FxStats { f.s }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.section) {
            StatStrip([("\(s.total)", "مرة"), ("\(s.works)", "عمل"), ("\(s.month)", "هالشهر"), ("\(Int((s.share * 100).rounded()))٪", "من اللي شفته")])
            let top = s.months.map(\.count).max() ?? 0
            if top > 0 {
                Block("آخر سنة") {
                    HStack(alignment: .bottom, spacing: Space.xs) {
                        ForEach(s.months, id: \.key) { m in
                            VStack(spacing: 4) {
                                Text(m.count > 0 ? "\(m.count)" : " ").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                                RoundedRectangle(cornerRadius: 3).fill(m.count > 0 ? Theme.wine : Theme.glass).frame(height: max(4, 90 * CGFloat(m.count) / CGFloat(top)))
                                Text(String(m.key.suffix(2))).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                            }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel("\(m.key): \(m.count)")
                        }
                    }.frame(height: 130, alignment: .bottom)
                }
            }
            if let m = f.minutes, m.count >= 2 {
                Block("كم أخذ منك") {
                    StatStrip([("\(m.average) د", "المتوسط"), ("\(m.least) د", "الأقصر"), ("\(m.most) د", "الأطول")])
                    Text("دقايق المشاهدة الفعلية لين ضغطت، من \(m.count) مرات في المشغّل.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }
            strongest
            if !s.performers.isEmpty {
                Block("الأكثر عددًا") {
                    ForEach(Array(s.performers.enumerated()), id: \.element.p.id) { i, x in
                        NavigationLink(value: Route.performer(x.p.id)) { RankRow(rank: i + 1, p: x.p, value: fxCount(x.count)) }.buttonStyle(PressScale())
                    }
                }
            }
            bars("الوسوم", s.tags); bars("الاستديوهات", s.studios)
        }
    }
    /// العدد من اللي شافه، مو العدد لحاله.
    @ViewBuilder private var strongest: some View {
        let l = f.strong
        if !l.isEmpty {
            Block("الأقوى عليك") {
                ForEach(l.filter { $0.kind == .performer }.prefix(5)) { x in
                    if let p = model.performer(x.id) {
                        let rank = (l.firstIndex { $0.id == x.id } ?? 0) + 1   // الممثلات أول القائمة
                        NavigationLink(value: Route.performer(p.id)) { RankRow(rank: rank, p: p, value: "\(x.hits) من \(x.seen)") }.buttonStyle(PressScale())
                    }
                }
                ForEach(l.filter { $0.kind != .performer }.prefix(8), id: \.name) { x in BarRow(label: x.name, value: Double(x.hits), max: Double(x.seen), text: "\(x.hits) من \(x.seen)") }
            }
        }
    }
    @ViewBuilder private func bars(_ t: String, _ l: [(name: String, count: Int)]) -> some View {
        if let top = l.first?.count {
            Block(t) { ForEach(l, id: \.name) { x in BarRow(label: x.name, value: Double(x.count), max: Double(top), text: "\(x.count)") } }
        }
    }
}
