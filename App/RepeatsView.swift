import SwiftUI
import FavCore

// «يمكن مكرر»: ممثلات وأعمال غالبًا نفس الشي، بأسباب واضحة. الدمج بتأكيده، و«مو نفسها» تنحفظ. المنطق في FavCore/Repeats.swift.

struct RepeatsData: Sendable {
    var sure: [[Performer]] = []
    var people: [RepeatPair] = []
    var works: [RepeatPair] = []

    /// يمر على المكتبة كلها: خارج خيط الواجهة.
    static func compute(_ ps: [Performer], _ ws: [FavCore.WorkGroup], _ store: Store) -> RepeatsData {
        let no = Set((store.kv("rep_no")?.array ?? []).compactMap(\.string))
        let faces = (store.kv("face_prof")?.object ?? [:]).compactMapValues { $0.array?.compactMap { $0.number.map(Float.init) } }
        var d = RepeatsData()
        d.sure = duplicateGroups(ps)
        let already = d.sure.map { Set($0.map(\.id)) }
        d.people = repeatedPerformers(ps, works: ws, faces: faces, notSame: no).filter { p in !already.contains { $0.contains(p.a) && $0.contains(p.b) } }
        d.works = repeatedWorks(ws, library: ps, notSame: no)
        return d
    }
}

extension AppModel {
    func notSame(_ key: String) {
        let l = (store.kv("rep_no")?.array ?? []).compactMap(\.string).filter { $0 != key } + [key]
        try? store.setKV("rep_no", .array(l.suffix(3000).map { .string($0) }))
        revision += 1
    }
    /// يدمج عمل في عمل عند كل الممثلات، مع تراجع.
    @MainActor func joinWorks(_ a: FavCore.WorkGroup, _ b: FavCore.WorkGroup) {
        let ids = Set(a.refs.map(\.performerId) + b.refs.map(\.performerId))
        let lib = Dictionary(ids.compactMap { performer($0) }.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let hisB = FxStore.keys(b, self)
        guard let out = mergeWorkGroups(a, b, in: lib), save(out) else { flash("ما ينفع دمجهم: المصدر يقول إنهم عملين"); return }
        Haptic.success()
        let before = lib.values.map { ($0.id, $0.raw["works"] ?? .null) }, after = Dictionary(out.map { ($0.id, $0.raw["works"]) }, uniquingKeysWith: { x, _ in x })
        let marks = FxStore.shared.adopt(hisB, to: a.key)   // مفتاح العمل الثاني راح
        flash("اندمجوا في «\(a.t.prefix(40))»") { [weak self] in
            guard let self else { return }
            for t in marks { FxStore.shared.remove([a.key], t) }
            // تعدّلت أعمالها بعد الدمج؟ ما نمسح الأحدث
            self.save(before.compactMap { id, w in self.performer(id).flatMap { $0.raw["works"] == after[id] ?? nil ? $0.with(["works": w]) : nil } }, by: .undo)
        }
    }
}

struct RepeatPeopleSections: View {
    @Environment(AppModel.self) private var model
    let pairs: [RepeatPair]
    let merge: ([Performer]) -> Void
    var body: some View {
        ForEach(pairs) { r in
            if let a = model.performer(r.a), let b = model.performer(r.b) {
                Section {
                    HStack(alignment: .top, spacing: Space.m) { person(a); person(b) }
                    RepeatFooter(pair: r) { merge([a, b]) }
                }
            }
        }
    }
    private func person(_ p: Performer) -> some View {
        NavigationLink(value: Route.performer(p.id)) {
            VStack(spacing: Space.xs) {
                Avatar(p: p, size: 64)
                Text(p.name).font(Theme.font(TextSize.note, .semibold)).lineLimit(2).multilineTextAlignment(.center)
                Text([p.birth, "\(p.works.count) عمل"].facts()).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
}

struct RepeatWorksSections: View {
    @Environment(AppModel.self) private var model
    let pairs: [RepeatPair]
    @State private var confirm: RepeatPair?
    var body: some View {
        ForEach(pairs) { r in
            if let a = model.work(r.a), let b = model.work(r.b) {
                Section {
                    NavigationLink(value: Route.work(a.key)) { WorkRow(g: a, fullDate: true) }
                    NavigationLink(value: Route.work(b.key)) { WorkRow(g: b, fullDate: true) }
                    RepeatFooter(pair: r) { confirm = r }
                }
            }
        }
        .confirmationDialog("ندمج العملين؟", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("ادمج") { if let r = confirm, let a = model.work(r.a), let b = model.work(r.b) { model.joinWorks(a, b) }; confirm = nil }
        } message: { Text("مشاهدتك وتقييمك وملاحظتك تبقى، وتقدر تتراجع على طول.") }
    }
}

private struct RepeatFooter: View {
    @Environment(AppModel.self) private var model
    let pair: RepeatPair
    let merge: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(pair.why.joined(separator: "، ")).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
            HStack(spacing: Space.xl) {
                Button("ادمج", action: merge)
                Button("مو نفسها") { withAnimation { model.notSame(pair.id) }; Haptic.tap() }.foregroundStyle(Theme.muted)
            }.buttonStyle(.borderless).font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 36)
        }
    }
}
