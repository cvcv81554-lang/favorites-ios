import SwiftUI
import FavCore

// «تغيّرات المصادر»: فروق بياناتك عن StashDB وThePornDB والمواقع. المنطق في FavCore/ChangeWatch.swift.

extension AppModel {
    /// حقول المقارنة من كل مصدر على حدة (الدمج في attr_cache يضيّع مين قال وش).
    func noteSourceFacts(_ l: [(id: String, source: String, facts: JSONObject)]) {
        guard !l.isEmpty else { return }
        var all = store.kv("src_facts")?.object ?? [:]
        for x in l { var o = all[x.id]?.object ?? [:]; o[x.source] = .object(sourceFacts(x.facts)); all[x.id] = .object(o) }
        try? store.setKV("src_facts", .object(all))
    }
    func noteWorkDiffs(_ l: [FieldDiff]) {
        guard !l.isEmpty else { return }
        let old = (store.kv("chg_work")?.array ?? []).compactMap(FieldDiff.init(json:)), new = mergeWorkDiffs(old, l)
        if new != old { try? store.setKV("chg_work", .array(new.map(\.json))) }
    }
    var ignoredDiffs: Set<String> { Set((store.kv("chg_ok")?.array ?? []).compactMap(\.string)) }
    func ignoreDiffs(_ ids: [String]) {
        let old = (store.kv("chg_ok")?.array ?? []).compactMap(\.string), have = Set(old)
        try? store.setKV("chg_ok", .array((old + ids.filter { !have.contains($0) }).suffix(4000).map { .string($0) }))
        revision += 1
    }

    /// كل الفروق الحين، خارج خيط الواجهة. [only]: ممثلة وحدة.
    @MainActor func sourceDiffs(only: String? = nil) async -> [FieldDiff] {
        let ps = only.map { id in performers.filter { $0.id == id } } ?? performers, store = store
        return await Task.detached(priority: .userInitiated) { () -> [FieldDiff] in
            let src = store.kv("src_facts")?.object ?? [:], cache = store.kv("attr_cache")?.object ?? [:], extra = store.kv("enrich")?.object ?? [:]
            let ok = Set((store.kv("chg_ok")?.array ?? []).compactMap(\.string))
            var out: [FieldDiff] = [], works: [String: JSONObject] = [:]
            let pending = (store.kv("chg_work")?.array ?? []).compactMap(FieldDiff.init(json:)), wanted = Set(pending.map(\.work)), ids = Set(ps.map(\.id))
            for p in ps {
                var l: [(name: String, facts: JSONObject)] = ["StashDB", "ThePornDB"].compactMap { n in src[p.id]?[n]?.object.map { (n, $0) } }
                for s in EnrichSource.allCases {
                    guard let o = extra[p.id]?["s"]?[s.rawValue], let raw = o["r"]?.object, var r = enrichRecord(s, url: o["u"]?.string ?? "", viaLink: o["l"]?.bool ?? false, raw: raw) else { continue }
                    if let f = raw["facts"]?.object { r.facts = f }
                    guard enrichAccepts(p, r) else { continue }
                    var f = r.facts; if !r.birth.isEmpty { f["birth_date"] = .string(r.birth) }
                    l.append((s.name, f))
                }
                if !l.isEmpty { out += performerDiffs(p, shown: applyOwn(AppModel.withExtra(cache[p.id]?["d"]?.object, extra[p.id]), p) ?? [:], sources: l, ignored: ok) }
                if !wanted.isEmpty { for w in p.works { let k = History.workId(w); if wanted.contains(k) { works[k] = w } } }
            }
            return out + liveWorkDiffs(pending.filter { ids.contains($0.pid) }, works: { works[$0] }, ignored: ok)
        }.value
    }

    /// يقبل قيمة المصدر (العمل عند كل ممثلاته). يرجع false لو البوابة أو الحفظ رفض.
    @MainActor func accept(_ d: FieldDiff) -> Bool {
        if d.work.isEmpty { return performer(d.pid).flatMap { acceptDiff(d, on: $0) }.map { save($0, by: .source) } ?? false }
        let out = performers.compactMap { p -> Performer? in
            guard p.raw["works"] != nil else { return nil }
            var ws = p.works, hit = false
            for i in ws.indices where History.workId(ws[i]) == d.work { acceptWorkDiff(d, &ws[i]); hit = true }
            return hit ? p.with(["works": .array(ws.map { .object($0) })]) : nil
        }
        return !out.isEmpty && save(out, by: .source)
    }
}

struct ChangeWatchView: View {
    @Environment(AppModel.self) private var model
    var performerId: String? = nil
    @State private var diffs: [FieldDiff]?
    @State private var limit = 40

    var body: some View {
        ThemedList {
            if let diffs {
                if diffs.isEmpty {
                    EmptyStateView(icon: "checkmark.circle", title: "بياناتك مثل المصادر", message: "كل ما حدّثنا أعمالك وبياناتها نقارن، واللي يختلف يطلع هنا.").listRowBackground(Color.clear)
                } else {
                    Section {
                        Text("\(diffs.count) فرق").font(Theme.font(TextSize.title, .bold))
                        if diffs.count > 1 { Button("تجاهلها كلها") { model.ignoreDiffs(diffs.map(\.id)); Haptic.tap() }.font(Theme.font(TextSize.note, .semibold)) }
                    } footer: { Text("اللي تتجاهله ما يرجع إلا إذا المصدر غيّر رأيه.").font(Theme.font(TextSize.small)) }
                }
                let groups = grouped(diffs)
                ForEach(groups.prefix(limit), id: \.id) { g in
                    Section {
                        ForEach(g.items) { row($0) }
                    } header: {
                        if let r = g.route { NavigationLink(value: r) { HStack { Text(g.title).lineLimit(1); Image(systemName: "chevron.forward").font(.system(size: 10)) } }.buttonStyle(.plain).foregroundStyle(Theme.gold) } else { Text(g.title) }
                    }
                }
                if groups.count > limit { Button("اعرض أكثر (\(groups.count - limit))") { limit += 40 }.listRowBackground(Color.clear) }
            } else { LoadingRows(count: 5, thumb: false).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .navigationTitle("تغيّرات المصادر")
        .task(id: model.revision) { let d = await model.sourceDiffs(only: performerId); if !Task.isCancelled { withAnimation(diffs == nil ? nil : .snappy) { diffs = d } } }
    }

    private struct Group_: Identifiable { let id: String; let title: String; let route: Route?; var items: [FieldDiff] }
    private func grouped(_ l: [FieldDiff]) -> [Group_] {
        var at: [String: Int] = [:], out: [Group_] = []
        for d in l {
            let k = d.work.isEmpty ? d.pid : d.work
            if let i = at[k] { out[i].items.append(d); continue }
            at[k] = out.count
            let route: Route? = d.work.isEmpty ? .performer(d.pid) : model.work(d.work).map { .work($0.key) }
            out.append(Group_(id: k, title: d.title.isEmpty ? "عمل" : d.title, route: route, items: [d]))
        }
        return out
    }

    private func row(_ d: FieldDiff) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(d.label).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            HStack(alignment: .top) {
                side("عندك", d.show(d.mine), Theme.text)
                Image(systemName: "arrow.backward").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 18).accessibilityHidden(true)
                side(d.sources.joined(separator: "، "), d.show(d.theirs), Theme.gold)
            }
            HStack(spacing: Space.xl) {
                Button("خذ قيمة المصدر") { if model.accept(d) { Haptic.success(); model.flash("تحدّثت — التراجع من «سجل التغييرات»") } else { Haptic.warn(); model.flash("ما انحفظت") } }
                Button("تجاهل") { model.ignoreDiffs([d.id]); Haptic.tap() }.foregroundStyle(Theme.muted)
            }.buttonStyle(.borderless).font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 36)
        }.padding(.vertical, Space.xs)
    }
    private func side(_ t: String, _ v: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1); Text(v).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(c).lineLimit(3) }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
