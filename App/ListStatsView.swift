import SwiftUI
import Charts
import FavCore

/// إحصائيات أي قائمة: ممثلات أو أعمال. الحساب في FavCore/ListStats.swift خارج خيط الواجهة.
struct ListStatsView: View {
    @Environment(AppModel.self) private var model
    enum Source: @unchecked Sendable { case performers([Performer]), works([FavCore.WorkGroup]) }
    let title: String
    let source: Source
    private var people: Bool { if case .performers = source { return true }; return false }

    var body: some View {
        let all = model.works, src = source
        Computed(key: model.revision) { () -> FavCore.ListStats in
            switch src { case .performers(let p): listStats(p, works: all); case .works(let w): listStats(works: w) }
        } content: { content($0, people: people) }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ s: FavCore.ListStats, people: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: Space.s)], spacing: Space.s) {
                    StatTile(value: "\(s.count)", label: people ? "ممثلة" : "عمل")
                    StatTile(value: s.average > 0 ? String(format: "%.1f", s.average) : "—", label: "متوسط تقييمك", sub: "\(s.rated) مقيّمة")
                    if s.averageAge > 0 { StatTile(value: String(format: "%.0f", s.averageAge), label: people ? "متوسط العمر" : "العمر وقت العمل") }
                    if people { StatTile(value: "\(s.works)", label: "أعمالهن") }
                    StatTile(value: "\(s.unseen)", label: "ما شفتها", sub: "شفت \(s.seen)")
                    if s.minutes > 0 { StatTile(value: "\(s.minutes / 60)", label: "ساعة") }
                }
                bars("التقييمات", s.ratings)
                bars(people ? "الأعمار" : "أعمارهن وقت العمل", s.ages, note: people ? "" : "بالتواريخ الكاملة بس")
                if s.years.count > 1 {
                    Card {
                        Text("السنوات").font(Theme.font(TextSize.body, .semibold))
                        Chart(s.years.reversed()) { r in BarMark(x: .value("السنة", r.label), y: .value("الأعمال", r.n)).foregroundStyle(Theme.gold) }
                            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }.frame(height: 140)
                    }
                }
                bars("البلدان", s.countries); bars("الاستوديوهات", s.studios)
                if !s.tags.isEmpty {
                    Card {
                        Text("أكثر الوسوم").font(Theme.font(TextSize.body, .semibold))
                        FlowLayout { ForEach(s.tags) { t in NavigationLink(value: Route.tag(t.label)) { Text("#\(t.label) · \(t.n)").font(Theme.font(TextSize.small)).padding(.horizontal, Space.m).frame(minHeight: 32).background(Theme.surface2, in: Capsule()) }.buttonStyle(.plain) } }
                    }
                }
                if !s.bestPerformers.isEmpty { PerformerShelf(title: "الأعلى عندك", items: s.bestPerformers).padding(.horizontal, -Space.l) }
                if !s.bestWorks.isEmpty {
                    Shelf(title: "أعلى الأعمال") { EmptyView() } items: { ForEach(s.bestWorks) { g in NavigationLink(value: Route.work(g.key)) { WorkCard(g: g) }.buttonStyle(PressScale()) } }.padding(.horizontal, -Space.l)
                }
            }.padding(Space.l)
        }
    }

    @ViewBuilder private func bars(_ t: String, _ rows: [FavCore.ListStats.Row], note: String = "") -> some View {
        if !rows.isEmpty {
            let top = Double(rows.map(\.n).max() ?? 1)
            Card {
                Text(t).font(Theme.font(TextSize.body, .semibold))
                ForEach(rows) { r in BarRow(label: r.label, value: Double(r.n), max: top, text: "\(r.n)") }
                if !note.isEmpty { Text(note).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
            }
        }
    }
}

/// زر الإحصائيات في شريط أي قائمة.
extension View {
    func statsButton(_ title: String, _ source: @escaping () -> ListStatsView.Source) -> some View {
        toolbar { ToolbarItem(placement: .topBarTrailing) { NavigationLink { ListStatsView(title: title, source: source()) } label: { Image(systemName: "chart.pie") }.accessibilityLabel("إحصائيات القائمة") } }
    }
}

/// كل قوائمك: اختر وحدة وشف أرقامها.
struct ListStatsPicker: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ps = model.performers, ws = model.works
        let smart = (model.store.kv("smart_lists")?.array ?? []).compactMap { x in x["n"]?.string.map { ($0, x["r"]?.text ?? "") } }
        ThemedList {
            Section("المكتبة") {
                row("كل الممثلات", ps.count) { .performers(ps) }
                row("المفضلات", ps.filter(\.fav).count) { .performers(ps.filter(\.fav)) }
                row("اللي شفتها", ws.filter(\.seen).count) { .works(ws.filter(\.seen)) }
                row("للمشاهدة", ws.filter { $0.q && !$0.seen }.count) { .works(ws.filter { $0.q && !$0.seen }) }
            }
            if !model.lists.isEmpty {
                Section("قوائمي") { ForEach(model.lists, id: \.self) { l in let id = l["id"]?.string ?? "", m = ps.filter { $0.lists.contains(id) }; row(l["name"]?.text ?? id, m.count) { .performers(m) } } }
            }
            if !smart.isEmpty {
                Section("القوائم الذكية") { ForEach(smart.indices, id: \.self) { i in let m = smartMembers(smart[i].1); row(smart[i].0, m.count) { .performers(m) } } }
            }
            if !model.wlists.isEmpty {
                Section("قوائم الأعمال") { ForEach(model.wlists, id: \.self) { l in let id = l["id"]?.string ?? "", m = ws.filter { $0.ls.contains(id) }; row(l["name"]?.text ?? id, m.count) { .works(m) } } }
            }
        }
        .navigationTitle("إحصائيات أي قائمة")
    }
    private func smartMembers(_ rule: String) -> [Performer] { let q = parseQuery(rule); return nlSort(q, model.performers.filter { nlMatch(q, $0, model.feats[$0.id] ?? [:]) }) }
    private func row(_ t: String, _ n: Int, _ src: @escaping () -> ListStatsView.Source) -> some View {
        NavigationLink { ListStatsView(title: t, source: src()) } label: { HStack { Text(t); Spacer(); Text("\(n)").foregroundStyle(Theme.muted) } }.disabled(n == 0)
    }
}
