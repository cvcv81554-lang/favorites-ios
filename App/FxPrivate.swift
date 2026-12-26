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
    /// مفتاح العنوان ممكن يكون لعمل ثاني بنفس الاسم: ما ناخذ علامته.
    static func keys(_ g: FavCore.WorkGroup, _ m: AppModel) -> [String] {
        fxKeys(g, linked: m.siteLinked[g.key] ?? []).filter { k in k == g.key || m.work(k).map { $0.key == g.key } ?? true }
    }
    func times(_ keys: [String]) -> [Int64] { data.times(keys) }
    /// وقتها، أو nil = انحسبت قبل شوي.
    func add(_ keys: [String], wo: String) -> Int64? {
        guard let k = keys.first else { return nil }
        let now = nowMs(), t = FxMarks.when(old: wo, had: times(keys), now: now)
        return edit { _ = $0.add(k, t, also: keys, now: now) } ? t : nil
    }
    func remove(_ keys: [String], _ t: Int64) { edit { _ = $0.remove(keys, t, now: nowMs()) } }
    func move(_ keys: [String], from t: Int64, wo: String) -> Int64 {
        let now = nowMs(), new = FxMarks.when(old: wo, had: times(keys).filter { $0 != t }, now: now)
        edit { $0.move(keys, from: t, to: new, now: now) }
        return new
    }
    func copy(_ keys: [String], to k: String) { edit { _ = $0.copy(keys.filter { $0 != k }, to: k, now: nowMs()) } }
    /// عمل اندمج في عمل. يرجّع اللي انضاف، للتراجع.
    func adopt(_ keys: [String], to k: String) -> [Int64] { var l: [Int64] = []; edit { l = $0.copy(keys, to: k, now: nowMs()) }; return l }
    func merge(_ o: FxMarks) { edit(remote: true) { _ = $0.merge(o) } }
    /// التلفزيون يعرف مفتاح العمل الحالي بس: العلامات القديمة بمفتاح ثاني تنكتب به بعد.
    func settle(_ rows: [FxRow]) {
        edit(remote: true) { d in for r in rows where d.times([r.g.key]) != r.times { _ = d.copy(FxStore.keysOf(r), to: r.g.key, now: nowMs()) } }
    }
    /// للتلفزيون.
    func wire(_ m: AppModel) async -> JSONValue {
        if settled != rev { settle(await rows(m)); settled = rev }
        return data.json
    }
    @ObservationIgnored private var settled = -1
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
    @ViewBuilder let content: () -> Content
    var body: some View {
        let pv = model.privacy
        Group {
            if open || !pv.hasPin { content() }
            else { PinEntry(bio: ask) { open = true } }
        }
        .onAppear { pv.held += 1; ask() }
        .onDisappear { pv.held -= 1 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in open = false }
        // التطبيق انقفل ورجع فتحه: هذا يكفي، ما نسأله مرتين
        .onChange(of: pv.locked) { was, now in if was && !now { open = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { try? await Task.sleep(nanoseconds: 400_000_000); if !pv.locked { ask() } }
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
    let key: String
    let close: () -> Void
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
                            Text(fxDay(t))
                            Spacer()
                            Button { store.remove(keys, t); Haptic.tap() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                                .buttonStyle(.borderless).accessibilityLabel("احذف هذي المرة")
                        }
                    }
                    Button { if store.add(keys, wo: g.isOldWatch ? g.wo : "") == nil { model.flash("انحسبت قبل شوي") } else { Haptic.success() } } label: { Label("مرة ثانية", systemImage: "plus") }.buttonStyle(.quiet)
                }.padding(Space.xl)
            }
            .overlay(alignment: .bottom) { if let t = model.toast { ToastBar(text: t).id(t).padding(.bottom, Space.l) } }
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
        .task(id: "\(model.revision)|\(store.rev)") { let l = await store.rows(model); if !Task.isCancelled { rows = l } }
    }
    private func list(_ all: [FxRow]) -> some View {
        let l = fxSorted(all, FxSort(rawValue: orderRaw) ?? .most)
        return ThemedList {
            HStack {
                Text("\(l.count) عمل").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                Spacer()
                Menu {
                    Picker("الترتيب", selection: $orderRaw) { ForEach(FxSort.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                } label: { MenuChip(text: (FxSort(rawValue: orderRaw) ?? .most).title, icon: "arrow.up.arrow.down") }
            }
            ForEach(l.prefix(limit)) { r in
                VStack(alignment: .leading, spacing: 2) {
                    NavigationLink(value: Route.work(r.g.key)) { WorkRow(g: r.g) }
                    Text([fxCount(r.times.count), r.times.last.map { "آخرها \(fxDay($0))" } ?? ""].facts()).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }
            if l.count > limit { Color.clear.frame(height: 1).onAppear { limit += 100 } }
        }
    }
    private func numbers(_ rows: [FxRow]) -> some View {
        let seen = model.allWorks.filter(\.seen).count
        return ScrollView {
            Computed(key: "\(model.revision)|\(store.rev)|\(rows.count)") { fxStats(rows, seen: seen) } content: { FxNumbers(s: $0) }.padding(Space.page)
        }
    }
}

private struct FxNumbers: View {
    let s: FxStats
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
            if !s.performers.isEmpty {
                Block("مين") {
                    ForEach(Array(s.performers.enumerated()), id: \.element.p.id) { i, x in
                        NavigationLink(value: Route.performer(x.p.id)) { RankRow(rank: i + 1, p: x.p, value: fxCount(x.count)) }.buttonStyle(PressScale())
                    }
                }
            }
            bars("الوسوم", s.tags); bars("الاستديوهات", s.studios)
        }
    }
    @ViewBuilder private func bars(_ t: String, _ l: [(name: String, count: Int)]) -> some View {
        if let top = l.first?.count {
            Block(t) { ForEach(l, id: \.name) { x in BarRow(label: x.name, value: Double(x.count), max: Double(top), text: "\(x.count)") } }
        }
    }
}
