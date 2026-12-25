import SwiftUI
import FavCore

// MARK: - التقويم

/// تقويم شهري: إصدارات من تتابعهن وأعياد ميلادهن — نقطة لكل حدث، واضغط اليوم لتفاصيله.
struct CalendarView: View {
    @Environment(AppModel.self) private var model
    @State private var ym = Calendar.current.dateComponents([.year, .month], from: Date())
    @State private var selected: String?
    var body: some View {
        let y = ym.year!, m = ym.month!
        let ws = model.works, ps = model.performers
        Computed(key: "\(model.tasteRevision)|\(y)-\(m)") { calendarEvents(year: y, month: m, works: ws, lib: ps) } content: { monthView(y, m, $0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg).navigationTitle("التقويم")
    }
    func monthView(_ y: Int, _ m: Int, _ ev: [String: [CalendarEvent]]) -> some View {
        let cal = Calendar(identifier: .gregorian)
        let first = cal.date(from: DateComponents(year: y, month: m, day: 1))!
        let days = cal.range(of: .day, in: .month, for: first)!.count
        let lead = (cal.component(.weekday, from: first) + 0) % 7   // السبت أول الأسبوع
        let today = todayStr()
        return ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Button { shift(-1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("الشهر اللي قبل")
                    Spacer(); Text("\(arMonths[m - 1]) \(String(y))").font(Theme.display(19)); Spacer()
                    Button { shift(1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("الشهر اللي بعد")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                    ForEach(["سبت", "أحد", "اثنين", "ثلاثاء", "أربعاء", "خميس", "جمعة"], id: \.self) { Text($0).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                    ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 48) }
                    ForEach(1...days, id: \.self) { d in
                        let key = String(format: "%04d-%02d-%02d", y, m, d)
                        let e = ev[key] ?? []
                        Button { selected = key } label: {
                            VStack(spacing: 4) {
                                Text("\(d)").font(Theme.font(15, key == today ? .semibold : .regular)).foregroundStyle(key == today ? Theme.gold : .primary)
                                HStack(spacing: 3) {
                                    if e.contains(where: { $0.kind == .release }) { Circle().fill(Theme.gold).frame(width: 6, height: 6) }
                                    if e.contains(where: { $0.kind == .birthday }) { Circle().fill(Theme.rose).frame(width: 6, height: 6) }
                                }.frame(height: 6)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(selected == key ? Theme.wine : .clear, in: RoundedRectangle(cornerRadius: Radius.m))
                        }.buttonStyle(.plain)
                    }
                }
                HStack(spacing: 14) {
                    Label { Text("إصدار") } icon: { Circle().fill(Theme.gold).frame(width: 7, height: 7) }
                    Label { Text("عيد ميلاد") } icon: { Circle().fill(Theme.rose).frame(width: 7, height: 7) }
                    Spacer()
                    Text("\(ev.values.reduce(0) { $0 + $1.count }) حدث هذا الشهر").foregroundStyle(Theme.muted)
                }.font(Theme.font(TextSize.note))
                let list = selected.flatMap { ev[$0] } ?? ev.keys.sorted().flatMap { ev[$0] ?? [] }
                VStack(alignment: .leading, spacing: Space.l) {
                    Text(selected.map { "يوم \(Int($0.suffix(2)) ?? 0)" } ?? "كل أحداث الشهر").font(Theme.display(TextSize.title))
                    if list.isEmpty { Text("لا شيء").foregroundStyle(Theme.muted) }
                    ForEach(list) { e in eventRow(e) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(Space.page)
        }
    }
    @ViewBuilder func eventRow(_ e: CalendarEvent) -> some View {
        let p = e.performerIds.first.flatMap { model.performer($0) }
        let row = HStack(spacing: 10) {
            if let p { Avatar(p: p, size: 48) }
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(Theme.font(14, .medium)).lineLimit(1)
                Text((e.kind == .release ? "إصدار، " : "عيد ميلاد، ") + String(e.day.suffix(5))).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            Spacer()
        }
        if let k = e.workKey { NavigationLink(value: Route.work(k)) { row }.buttonStyle(.plain) }
        else if let p { NavigationLink(value: Route.performer(p.id)) { row }.buttonStyle(.plain) }
    }
    func shift(_ d: Int) { var m = ym.month! + d, y = ym.year!; if m < 1 { m = 12; y -= 1 }; if m > 12 { m = 1; y += 1 }; ym = DateComponents(year: y, month: m); selected = nil }
}

// MARK: - الثنائيات

/// ثنائيات من مكتبتك ظهرتا معًا: الأكثر أعمالًا، والأعلى تقييمًا عندك.
struct PairingsView: View {
    @Environment(AppModel.self) private var model
    @State private var byRating = false
    @State private var favOnly = true
    var body: some View {
        let ws = model.works
        Computed(key: model.tasteRevision) { pairings(ws) } content: { list($0) }
            .navigationTitle("الثنائيات")
    }
    func list(_ pairs: [Pairing]) -> some View {
        let all = pairs.filter { !favOnly || ($0.a.fav || $0.a.rating >= 4) && ($0.b.fav || $0.b.rating >= 4) }
        let l = byRating ? all.filter { $0.avgRating != nil }.sorted { ($0.avgRating ?? 0) > ($1.avgRating ?? 0) } : all
        return ThemedList {
            Section {
                WordTabs(selection: $byRating, items: [(false, "الأكثر معًا"), (true, "الأعلى تقييمًا")])
                Toggle("بين مفضلاتي فقط", isOn: $favOnly)
            }
            ForEach(l.prefix(100)) { p in
                NavigationLink { FilteredWorksView(title: "\(p.a.name) و\(p.b.name)", filter: { g in p.works.contains(g.key) }) } label: {
                    HStack(spacing: 10) {
                        HStack(spacing: -12) { Avatar(p: p.a, size: 60); Avatar(p: p.b, size: 60) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(p.a.name)\n\(p.b.name)").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                            Text("\(p.count) عمل معًا، شاهدت \(p.seen)" + (p.avgRating.map { String(format: "، تقييمك %.1f", $0) } ?? "")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            if l.isEmpty { Text("لا ثنائيات بعد — تظهر حين تجمع أعمال مفضلاتك من المصادر").foregroundStyle(Theme.muted) }
        }
    }
}

// MARK: - البلدان

/// مكتبتك حسب البلد: عدد كل بلد، ومتوسط تقييمك، واضغط البلد لممثلاته.
struct CountriesView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let groups = byCountry(model.performers)
        let maxN = groups.first?.performers.count ?? 1
        ThemedList { ForEach(groups.indices, id: \.self) { i in
            let g = groups[i]
            NavigationLink {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(g.performers) { p in NavigationLink(value: Route.performer(p.id)) { PerformerCard(p: p, compact: true) }.buttonStyle(.plain) }
                    }.padding(Space.page)
                }.background(Theme.bg).navigationTitle(countryName(g.code))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(countryName(g.code)).font(Theme.font(16, .semibold)).foregroundStyle(Theme.text)
                        Spacer()
                        let rated = g.performers.filter { $0.rating > 0 }
                        if !rated.isEmpty { Text(String(format: "%.1f★", rated.map(\.rating).reduce(0, +) / Double(rated.count))).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                        Text("\(g.performers.count)").font(Theme.display(17)).foregroundStyle(Theme.text)
                    }
                    GeometryReader { geo in RoundedRectangle(cornerRadius: 3).fill(Theme.wine).frame(width: max(6, geo.size.width * Double(g.performers.count) / Double(maxN)), height: 8) }.frame(height: 8)
                }
            }
        } }
        .navigationTitle("البلدان")
    }
    func countryName(_ code: String) -> String {
        code == "?" ? "غير محدد" : (Locale(identifier: "ar").localizedString(forRegionCode: code) ?? code)
    }
}

// MARK: - الدفعات

/// مكتبتك حسب سنة بداية المسيرة — من بدأت معًا في السنة نفسها.
struct CohortsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ps = model.performers, feats = model.feats
        Computed(key: model.tasteRevision) { (cohorts(ps, feats: feats), ps.filter { careerStart($0, feats: feats[$0.id]) == nil }.count) } content: { r in shelves(r.0, r.1) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg).navigationTitle("الدفعات")
    }
    func shelves(_ groups: [(year: Int, performers: [Performer])], _ missing: Int) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if missing > 0 { Text("\(missing) ممثلة بلا سنة بداية موثّقة — حدّث بياناتها من المصدرين").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).padding(.horizontal, Space.page) }
                ForEach(groups.indices, id: \.self) { i in
                    let g = groups[i]
                    PerformerShelf(title: "دفعة \(String(g.year))، \(g.performers.count)", items: g.performers)
                }
            }.padding(.vertical, 12)
        }
    }
}
