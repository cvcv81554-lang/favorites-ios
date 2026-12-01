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
        let ev = calendarEvents(year: y, month: m, works: model.works, lib: model.performers)
        let cal = Calendar(identifier: .gregorian)
        let first = cal.date(from: DateComponents(year: y, month: m, day: 1))!
        let days = cal.range(of: .day, in: .month, for: first)!.count
        let lead = (cal.component(.weekday, from: first) + 0) % 7   // السبت أول الأسبوع
        let today = todayStr()
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Button { shift(-1) } label: { Image(systemName: "chevron.right") }
                    Spacer(); Text("\(arMonths[m - 1]) \(String(y))").font(Theme.font(19, .semibold)); Spacer()
                    Button { shift(1) } label: { Image(systemName: "chevron.left") }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                    ForEach(["سبت", "أحد", "اثنين", "ثلاثاء", "أربعاء", "خميس", "جمعة"], id: \.self) { Text($0).font(Theme.font(12)).foregroundStyle(Theme.muted) }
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
                            .background(selected == key ? Theme.surface : .clear, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected == key ? Theme.line : .clear))
                        }.buttonStyle(.plain)
                    }
                }
                HStack(spacing: 14) {
                    Label { Text("إصدار") } icon: { Circle().fill(Theme.gold).frame(width: 7, height: 7) }
                    Label { Text("عيد ميلاد") } icon: { Circle().fill(Theme.rose).frame(width: 7, height: 7) }
                    Spacer()
                    Text("\(ev.values.reduce(0) { $0 + $1.count }) حدث هذا الشهر").foregroundStyle(Theme.muted)
                }.font(Theme.font(12))
                let list = selected.flatMap { ev[$0] } ?? ev.keys.sorted().flatMap { ev[$0] ?? [] }
                VStack(alignment: .leading, spacing: 10) {
                    Text(selected.map { "يوم \(Int($0.suffix(2)) ?? 0)" } ?? "كل أحداث الشهر").font(Theme.font(16, .semibold))
                    if list.isEmpty { Text("لا شيء").foregroundStyle(Theme.muted) }
                    ForEach(list) { e in eventRow(e) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(16)
        }
        .background(Theme.bg).navigationTitle("التقويم")
    }
    @ViewBuilder func eventRow(_ e: CalendarEvent) -> some View {
        let p = e.performerIds.first.flatMap { model.performer($0) }
        let row = HStack(spacing: 10) {
            if let p { Avatar(p: p, size: 40) }
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(Theme.font(14, .medium)).lineLimit(1)
                Text((e.kind == .release ? "إصدار · " : "عيد ميلاد · ") + String(e.day.suffix(5))).font(Theme.font(12)).foregroundStyle(Theme.muted)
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
        let all = pairings(model.works).filter { !favOnly || ($0.a.fav || $0.a.rating >= 4) && ($0.b.fav || $0.b.rating >= 4) }
        let l = byRating ? all.filter { $0.avgRating != nil }.sorted { ($0.avgRating ?? 0) > ($1.avgRating ?? 0) } : all
        List {
            Section {
                Picker("", selection: $byRating) { Text("الأكثر معًا").tag(false); Text("الأعلى تقييمًا").tag(true) }.pickerStyle(.segmented)
                Toggle("بين مفضلاتي فقط", isOn: $favOnly)
            }
            ForEach(l.prefix(100)) { p in
                NavigationLink { FilteredWorksView(title: "\(p.a.name) و\(p.b.name)", filter: { g in p.works.contains(g.key) }) } label: {
                    HStack(spacing: 10) {
                        HStack(spacing: -12) { Avatar(p: p.a, size: 46); Avatar(p: p.b, size: 46).overlay(Circle().stroke(Theme.bg, lineWidth: 2)) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(p.a.name) و\(p.b.name)").font(Theme.font(14, .medium)).lineLimit(1)
                            Text("\(p.count) عمل معًا · شاهدت \(p.seen)" + (p.avgRating.map { String(format: " · تقييمك %.1f", $0) } ?? "")).font(Theme.font(12)).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            if l.isEmpty { Text("لا ثنائيات بعد — تظهر حين تجمع أعمال مفضلاتك من المصادر").foregroundStyle(Theme.muted) }
        }
        .navigationTitle("الثنائيات")
    }
}

// MARK: - البلدان

/// مكتبتك حسب البلد: عدد كل بلد، ومتوسط تقييمك، واضغط البلد لممثلاته.
struct CountriesView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let groups = byCountry(model.performers)
        let maxN = groups.first?.performers.count ?? 1
        List(groups.indices, id: \.self) { i in
            let g = groups[i]
            NavigationLink {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(g.performers) { p in NavigationLink(value: Route.performer(p.id)) { PerformerCard(p: p, compact: true) }.buttonStyle(.plain) }
                    }.padding(12)
                }.background(Theme.bg).navigationTitle(countryName(g.code))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(countryName(g.code)).font(Theme.font(15, .medium))
                        Spacer()
                        let rated = g.performers.filter { $0.rating > 0 }
                        if !rated.isEmpty { Text(String(format: "%.1f★", rated.map(\.rating).reduce(0, +) / Double(rated.count))).font(Theme.font(12)).foregroundStyle(Theme.muted) }
                        Text("\(g.performers.count)").font(Theme.font(14, .semibold))
                    }
                    GeometryReader { geo in Capsule().fill(Theme.gold.opacity(0.7)).frame(width: max(6, geo.size.width * Double(g.performers.count) / Double(maxN)), height: 4) }.frame(height: 4)
                }
            }
        }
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
        let groups = cohorts(model.performers, feats: model.feats)
        let missing = model.performers.filter { careerStart($0, feats: model.feats[$0.id]) == nil }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if missing > 0 { Text("\(missing) ممثلة بلا سنة بداية موثّقة — حدّث بياناتها من المصدرين").font(Theme.font(12)).foregroundStyle(Theme.muted).padding(.horizontal, 16) }
                ForEach(groups.indices, id: \.self) { i in
                    let g = groups[i]
                    PerformerShelf(title: "دفعة \(String(g.year)) · \(g.performers.count)", items: g.performers)
                }
            }.padding(.vertical, 12)
        }
        .background(Theme.bg).navigationTitle("الدفعات")
    }
}
