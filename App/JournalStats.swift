import SwiftUI
import Charts
import FavCore

let arMonths = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]

/// «يومياتي»: ملخص الشهر، الأهداف والمراحل، وتقويم المشاهدة.
struct JournalView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = 0
    @State private var month = Calendar.current.dateComponents([.year, .month], from: Date())
    @State private var goal = 0
    @State private var editGoal = false
    @State private var goalText = ""

    var body: some View {
        VStack(spacing: 0) {
            WordTabs(selection: $tab, items: [(0, "ملخص الشهر"), (1, "الأهداف"), (2, "التقويم")]).padding(.horizontal, Space.page)
            ScrollView { VStack(alignment: .leading, spacing: Space.xl) { if tab == 0 { monthTab } else if tab == 1 { goalsTab } else { calendarTab } }.padding(Space.page) }
        }
        .background(Theme.bg).navigationTitle("يومياتي")
        .onAppear { goal = model.store.kv("watch_goal")?.int ?? 0 }
        .alert("هدف الشهر", isPresented: $editGoal) {
            TextField("عدد الأعمال (0 = بلا هدف)", text: $goalText).keyboardType(.numberPad)
            Button("حفظ") { goal = min(999, max(0, Int(goalText) ?? 0)); try? model.store.setKV("watch_goal", .int(Int64(goal))) }
            Button("إلغاء", role: .cancel) {}
        }
    }

    @ViewBuilder var monthTab: some View {
        let y = month.year!, m = month.month!, ws = model.allWorks, ps = model.performers
        Computed(key: "\(model.revision)|\(y)-\(m)") { monthReview(ws, ps, year: y, month: m) } content: { monthBody($0, y, m) }
    }
    func monthBody(_ r: MonthReview, _ y: Int, _ m: Int) -> some View {
        let now = Calendar.current.dateComponents([.year, .month], from: Date())
        return VStack(alignment: .leading, spacing: Space.xl) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("الشهر اللي قبل")
                Spacer(); Text("\(arMonths[m - 1]) \(String(y))").font(Theme.display(TextSize.title)); Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.disabled(y == now.year && m == now.month).accessibilityLabel("الشهر اللي بعد")
            }
            BigNumber(value: "\(r.watched)", text: Self.monthLine(r))
            StatStrip([("\(r.activeDays)", "يوم مشاهدة"), ("\(r.added)", "أضفت"), (r.rated == 0 ? "—" : String(format: "%.1f", r.avgRating), "متوسطك")])
            if goal > 0 && y == now.year && m == now.month { goalBar(r.watched) }
            if !r.topPerformers.isEmpty {
                Block("أكثر من شفت") {
                    ForEach(Array(r.topPerformers.enumerated()), id: \.element.0.id) { i, x in NavigationLink(value: Route.performer(x.0.id)) { RankRow(rank: i + 1, p: x.0, value: "\(x.1) عمل") }.buttonStyle(PressScale()) }
                }
            }
            if !r.firstTime.isEmpty { SectionHeader(title: "أول مرة تشوفهن"); FlowLayout { ForEach(r.firstTime) { p in NavigationLink(value: Route.performer(p.id)) { Text(p.name).font(Theme.font(13)).padding(.horizontal, 14).frame(minHeight: 38).background(Theme.glass, in: Capsule()) }.buttonStyle(.plain) } } }
            if !r.topStudios.isEmpty { SectionHeader(title: "الاستوديوهات"); ForEach(r.topStudios, id: \.0) { s in BarRow(label: s.0, value: Double(s.1), max: Double(r.topStudios[0].1), text: "\(s.1)") } }
            if !r.topTags.isEmpty { SectionHeader(title: "الطابع الغالب"); FlowLayout { ForEach(r.topTags, id: \.0) { t in Text("#\(t.0)  \(t.1)").font(Theme.font(TextSize.note)).padding(.horizontal, 14).frame(minHeight: 38).background(Theme.glass, in: Capsule()) } } }
            if r.bestDayCount > 1 { Text("أنشط يوم \(workDateLabel(r.bestDay))، \(r.bestDayCount) أعمال").font(Theme.font(13)).foregroundStyle(Theme.muted) }
        }
    }
    static func monthLine(_ r: MonthReview) -> String {
        if r.watched == 0 { return "ما سجّلت مشاهدة هالشهر" }
        let web = StatsView.sitesLine(r.sites)
        if r.delta == 0 { return "عمل شفته، مثل الشهر اللي قبله" + web }
        return "عمل شفته، " + (r.delta > 0 ? "أكثر" : "أقل") + " من الشهر اللي قبله بـ\(abs(r.delta))" + web
    }
    func shift(_ d: Int) { var m = month.month! + d, y = month.year!; if m < 1 { m = 12; y -= 1 }; if m > 12 { m = 1; y += 1 }; month = DateComponents(year: y, month: m) }
    func goalBar(_ cur: Int) -> some View {
        VStack(alignment: .leading) { Text(cur >= goal ? "حققت هدف الشهر (\(cur)/\(goal))" : "هدف الشهر: \(cur) من \(goal)").font(Theme.font(TextSize.body, .semibold)); ProgressView(value: min(1, Double(cur) / Double(goal))).tint(Theme.gold) }
    }

    struct Goals { let total, cur: Int; let streak: (best: Int, current: Int); let rows: [(p: Performer, seen: Int, total: Int)] }
    @ViewBuilder var goalsTab: some View {
        let ws = model.allWorks, ps = model.performers
        Computed(key: model.revision) { () -> Goals in
            let seen = ws.filter(\.seen), now = Calendar.current.dateComponents([.year, .month], from: Date())
            return Goals(total: seen.count, cur: monthReview(ws, ps, year: now.year!, month: now.month!).watched, streak: streaks(seen.map(\.wd)),
                         rows: Array(performerMilestones(ws, ps).prefix(40)))
        } content: { goalsBody($0) }
    }
    func goalsBody(_ g: Goals) -> some View {
        let total = g.total, cur = g.cur, st = g.streak
        let ms = nextMilestone(total)
        return VStack(alignment: .leading, spacing: Space.xl) {
            Block {
                SectionHeader("هدف الشهر") { Button { goalText = goal > 0 ? "\(goal)" : ""; editGoal = true } label: { MoreLabel(text: goal > 0 ? "غيّره" : "حدّد هدف", icon: "pencil") } }
                if goal > 0 { goalBar(cur) } else { Text("حدّد عدد الأعمال التي تريد مشاهدتها كل شهر.").font(Theme.font(13)).foregroundStyle(Theme.muted) }
            }
            Block("المرحلة التالية") {
                Text("شفت \(total)، وباقي \(ms.next - total) على \(ms.next)").font(Theme.font(13)).foregroundStyle(Theme.muted)
                ProgressView(value: Double(total - ms.prev) / Double(ms.next - ms.prev)).tint(Theme.gold)
                Text("سلسلتك الحالية: \(st.current) يوم، الأطول: \(st.best) يوم").font(Theme.font(13)).foregroundStyle(Theme.muted)
            }
            SectionHeader(title: "إكمال أعمال مفضلاتك")
            ForEach(g.rows, id: \.p.id) { m in
                NavigationLink(value: Route.performer(m.p.id)) {
                    HStack(spacing: 14) { Avatar(p: m.p, size: 52); VStack(alignment: .leading, spacing: 6) { Text(m.p.name).font(Theme.font(TextSize.body, .semibold)); ProgressView(value: Double(m.seen) / Double(m.total)).tint(Theme.gold) }; Text(m.seen == m.total ? "كلها \(m.total)" : "\(m.seen) من \(m.total)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                }.buttonStyle(.plain)
            }
        }
    }

    var calendarTab: some View {
        let weeks = 26
        let hm = watchHeatmap(model.allWorks, days: weeks * 7)
        let maxV = max(1, hm.values.max() ?? 1)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: 6 - (cal.component(.weekday, from: today) % 7), to: today)!
        let start = cal.date(byAdding: .day, value: -(weeks * 7 - 1), to: end)!
        return VStack(alignment: .leading, spacing: 10) {
            Text("\(hm.values.reduce(0, +)) عملًا في آخر ستة أشهر، \(hm.count) يوم مشاهدة").font(Theme.font(TextSize.body, .semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(0..<weeks, id: \.self) { w in
                        VStack(spacing: 3) {
                            ForEach(0..<7, id: \.self) { d in
                                let day = cal.date(byAdding: .day, value: w * 7 + d, to: start)!
                                let v = hm[todayStr(day)] ?? 0
                                RoundedRectangle(cornerRadius: 3).fill(day > today ? Color.clear : v == 0 ? Theme.surface : Theme.gold.opacity(0.3 + 0.7 * Double(v) / Double(maxV))).frame(width: 14, height: 14)
                            }
                        }
                    }
                }.environment(\.layoutDirection, .leftToRight)
            }.defaultScrollAnchor(.trailing)
        }
    }
}

/// الإحصائيات وملخص السنة.
struct StatsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = Calendar.current.component(.year, from: Date())
    struct Data: Sendable { let seen, minutes: Int; let byMonth: [Int]; let hof: (performers: [Performer], works: [FavCore.WorkGroup], studios: [(String, Double, Int)]); let cc, ages: [String: Int]; let ratings: [Double: Int]; let favs: Int; let avg: Double; let top: [(p: Performer, minutes: Int)]; var sites = 0; var sites = 0 }
    nonisolated static func data(_ ps: [Performer], _ ws: [FavCore.WorkGroup], _ year: Int) -> Data {
        let seenYear = ws.filter { $0.seen && $0.wd.hasPrefix("\(year)") }
        var byMonth = [Int](repeating: 0, count: 12); for g in seenYear { if let m = Int(g.wd.dropFirst(5).prefix(2)), (1...12).contains(m) { byMonth[m - 1] += 1 } }
        let hof = hallOfFame(ps, ws, year: year)
        var cc: [String: Int] = [:]; for p in ps where !p.country.isEmpty { cc[p.country.uppercased(), default: 0] += 1 }
        var ages: [String: Int] = ["18–24": 0, "25–29": 0, "30–34": 0, "35–39": 0, "40+": 0]
        for p in ps { guard let a = p.age else { continue }; ages[a < 25 ? "18–24" : a < 30 ? "25–29" : a < 35 ? "30–34" : a < 40 ? "35–39" : "40+", default: 0] += 1 }
        let minutes = seenYear.reduce(0) { $0 + ($1.du > 0 ? $1.du : 30) }
        let rated = ps.map(\.rating).filter { $0 > 0 }
        var mins: [String: Int] = [:]; for g in seenYear { for p in g.who where !p.isMinor { mins[p.id, default: 0] += g.du > 0 ? g.du : 30 } }
        let byId = Dictionary(ps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let top = mins.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(5).compactMap { m in byId[m.key].map { (p: $0, minutes: m.value) } }
        return Data(seen: seenYear.count, minutes: minutes, byMonth: byMonth, hof: hof, cc: cc, ages: ages, ratings: Dictionary(rated.map { ($0, 1) }, uniquingKeysWith: +),
                    favs: ps.filter(\.fav).count, avg: rated.isEmpty ? 0 : rated.reduce(0, +) / Double(rated.count), top: top, sites: seenYear.filter(\.fromSite).count)
    }
    var body: some View {
        let ps = model.performers, ws = model.allWorks, y = year
        Computed(key: "\(model.tasteRevision)|\(y)") { Self.data(ps, ws, y) } content: { page($0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg).navigationTitle("سنتك")
    }
    func page(_ d: Data) -> some View {
        let hof = d.hof, cc = d.cc, ages = d.ages, byMonth = d.byMonth
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                VStack(alignment: .leading, spacing: Space.l) {
                    HStack(spacing: Space.s) {
                        yearMenu
                        NavigationLink(value: Route.section("yearstory")) { LinkChip(text: "شفها كقصة", icon: "play.rectangle.on.rectangle") }.buttonStyle(PressScale())
                    }
                    BigNumber(value: "\(d.minutes / 60)", text: Self.yearLine(d))
                    monthChart(byMonth)
                }
                if !d.top.isEmpty {
                    Block("أكثر من شفت") {
                        ForEach(Array(d.top.enumerated()), id: \.element.p.id) { i, x in
                            NavigationLink(value: Route.performer(x.p.id)) { RankRow(rank: i + 1, p: x.p, value: x.minutes >= 60 ? "\(x.minutes / 60) ساعة" : "\(x.minutes) دقيقة") }.buttonStyle(PressScale())
                        }
                    }
                }
                if !hof.performers.isEmpty {
                    Shelf(title: "الأعلى عندك من إضافات \(String(year))") { EmptyView() } items: {
                        ForEach(hof.performers.prefix(10)) { p in NavigationLink(value: Route.performer(p.id)) { PerformerTile(p: p, width: 120) }.buttonStyle(PressScale()) }
                    }.padding(.horizontal, -Space.page)
                }
                if !hof.works.isEmpty { Block("أعمال السنة") { ForEach(hof.works.prefix(5)) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.buttonStyle(.plain) } } }
                if !hof.studios.isEmpty { Block("استوديوهات السنة") { ForEach(hof.studios, id: \.0) { s in BarRow(label: s.0, value: s.1, max: 5, text: String(format: "%.1f", s.1)) } } }
                Block("مكتبتك") {
                    StatStrip([("\(model.performers.count)", "ممثلة"), ("\(d.favs)", "مفضلة"), (String(format: "%.1f", d.avg), "متوسط التقييم")])
                }
                Block("البلدان") {
                    ForEach(cc.sorted { $0.value > $1.value }.prefix(8), id: \.key) { e in BarRow(label: countryNameAr(e.key), value: Double(e.value), max: Double(cc.values.max() ?? 1), text: "\(e.value)") }
                }
                Block("الأعمار") {
                    ForEach(["18–24", "25–29", "30–34", "35–39", "40+"], id: \.self) { k in BarRow(label: k, value: Double(ages[k] ?? 0), max: Double(max(1, ages.values.max() ?? 1)), text: "\(ages[k] ?? 0)") }
                }
                Block("توزيع تقييماتك") {
                    Chart(Array(stride(from: 0.5, through: 5.0, by: 0.5)), id: \.self) { r in BarMark(x: .value("التقييم", r.formatted()), y: .value("العدد", d.ratings[r] ?? 0)).foregroundStyle(Theme.wine).cornerRadius(3) }.quietChart().frame(height: 150)
                }
            }.padding(Space.page)
        }
    }

    private var yearMenu: some View {
        Menu {
            Picker("السنة", selection: $year) { ForEach((2015...Calendar.current.component(.year, from: Date())).reversed(), id: \.self) { Text(String($0)).tag($0) } }
        } label: { MenuChip(text: String(year)) }
    }
    static func yearLine(_ d: Data) -> String {
        guard d.seen > 0, let best = d.byMonth.indices.max(by: { d.byMonth[$0] < d.byMonth[$1] }) else { return "ما سجّلت مشاهدة هالسنة" }
        return "ساعة مشاهدة في \(d.seen) عمل، وأكثر شهر عندك \(arMonths[best])" + sitesLine(d.sites)
    }
    /// «منها ٣ من المواقع» لو فيه.
    static func sitesLine(_ n: Int) -> String { n > 0 ? "، منها \(n) من المواقع" : "" }
    /// أعمدة الشهور من يناير لديسمبر، والأعلى بلون التمييز.
    func monthChart(_ byMonth: [Int]) -> some View {
        let top = max(1, byMonth.max() ?? 1), best = byMonth.firstIndex(of: top)
        return VStack(spacing: Space.s) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<12, id: \.self) { m in
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(m == best ? Theme.gold : Theme.wine)
                        .frame(height: max(4, 130 * Double(byMonth[m]) / Double(top))).frame(maxWidth: .infinity)
                        .accessibilityLabel("\(arMonths[m]): \(byMonth[m])")
                }
            }.frame(height: 130, alignment: .bottom)
            HStack { Text("يناير"); Spacer(); Text("ديسمبر") }.font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).accessibilityHidden(true)
        }
    }
}

/// رقم واحد كبير للصفحة وتحته جملته.
struct BigNumber: View {
    let value: String, text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(Theme.display(84)).foregroundStyle(Theme.gold).lineLimit(1).minimumScaleFactor(0.4)
            Text(text).font(Theme.font(17)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}
