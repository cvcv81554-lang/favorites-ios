import SwiftUI
import MapKit
import FavCore

// الأرقام القياسية، خريطة النشاط، العمل الجاي، «وين صارت؟»، استوديو الشهر، البدايات، الألقاب، السلسلة والتحدي، الاستثناءات، خريطة الدول.

// MARK: الأرقام القياسية

struct RecordsView: View {
    @Environment(AppModel.self) private var model
    @State private var recs: [LibraryRecord]?
    var body: some View {
        ThemedList {
            if let recs {
                if recs.isEmpty { Text("أضف أعمالًا لممثلاتك لتظهر الأرقام").foregroundStyle(Theme.muted) }
                ForEach(recs) { r in
                    let row = HStack(spacing: 12) {
                        Image(systemName: r.icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.gold)
                            .frame(width: 40, height: 40).background(Theme.gold.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title).font(Theme.font(12.5)).foregroundStyle(Theme.muted)
                            Text(r.p?.name ?? "—").font(Theme.font(16, .bold))
                            Text(r.value).font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.gold)
                        }
                        Spacer()
                        if let p = r.p { Avatar(p: p, size: 46) }
                    }
                    if let p = r.p { NavigationLink(value: Route.performer(p.id)) { row } } else { row }
                }
            } else { LoadingRows(count: 5).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .navigationTitle("الأرقام القياسية")
        .task { let lib = model.performers, ws = model.works; recs = await Task.detached { libraryRecords(lib, groups: ws) }.value }
    }
}

// MARK: خريطة النشاط

struct ActivityHeatmap: View {
    let p: Performer
    @State private var grid: [(year: Int, months: [Int])] = []
    var body: some View {
        Card {
            Text("خريطة نشاطها").font(Theme.font(15, .semibold))
            if grid.isEmpty { Text("لا تواريخ كافية").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            else {
                let mx = max(1, grid.flatMap(\.months).max() ?? 1)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(grid.suffix(14), id: \.year) { row in
                        HStack(spacing: 3) {
                            Text(String(row.year)).font(Theme.font(10)).foregroundStyle(Theme.muted).frame(width: 34, alignment: .leading)
                            ForEach(0..<12, id: \.self) { m in
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(row.months[m] == 0 ? Theme.line.opacity(0.6) : Theme.gold.opacity(0.25 + 0.75 * Double(row.months[m]) / Double(mx)))
                                    .frame(height: 14)
                            }
                        }
                    }
                    HStack { Spacer().frame(width: 37); Text("ينا").font(Theme.font(9)); Spacer(); Text("يون").font(Theme.font(9)); Spacer(); Text("ديس").font(Theme.font(9)) }.foregroundStyle(Theme.muted)
                }.environment(\.layoutDirection, .leftToRight)
            }
        }
        .task(id: p.id + "\(p.works.count)") { let pp = p; grid = await Task.detached { activityGrid(pp) }.value }
    }
}

// MARK: بطاقة «العمل الجاي» و«وين صارت؟» والألقاب (في «نظرة»)

struct PerformerPulseCard: View {
    @Environment(AppModel.self) private var model
    let p: Performer
    var body: some View {
        let titles = model.derived.today.titles[p.id] ?? []
        let st = model.derived.today.status[p.id]
        let nr = nextRelease(p)
        let lastPost = st?.key == "stopped" ? lastSocialPost(p) : nil   // يفك مقاطعها المحفوظة: بس لما نحتاجه
        if !titles.isEmpty || nr != nil || (st?.key == "stopped" && lastPost != nil) {
            Card {
                if !titles.isEmpty {
                    FlowLayout { ForEach(titles, id: \.self) { t in Label(t, systemImage: "crown.fill").font(Theme.font(12, .bold)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.gold.opacity(0.18), in: Capsule()).foregroundStyle(Theme.gold) } }
                }
                if let nr {
                    Label(nr.upcoming ? "عندها عمل قادم \(dayString(nr.expectedDay))" :
                          nr.overdue ? "متأخر عن عادتها: كانت تنزل كل \(nr.gapDays) يوم تقريبًا، والمتوقع كان \(dayString(nr.expectedDay))" :
                          "العمل الجاي متوقع حوالي \(dayString(nr.expectedDay)) (كل \(nr.gapDays) يوم تقريبًا)",
                          systemImage: nr.overdue ? "clock.badge.exclamationmark" : "calendar.badge.clock")
                        .font(Theme.font(13)).foregroundStyle(nr.overdue ? Theme.rose : .primary)
                }
                if st?.key == "stopped", let lp = lastPost {
                    Label("وين صارت؟ متوقفة عن الأعمال، لكن آخر منشور لها \(agoText(lp.0)) على \(lp.1)", systemImage: "questionmark.bubble")
                        .font(Theme.font(13)).foregroundStyle(Theme.gold)
                }
            }
        }
    }
    func lastSocialPost(_ p: Performer) -> (Double, String)? {
        let clips = (model.store.kv("social_cache")?[p.id]?.array ?? []).compactMap(SocialClip.init)
        return clips.max { $0.ts < $1.ts }.map { ($0.ts, $0.platform.name) }
    }
}

// MARK: استوديو الشهر

struct StudioMonthView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [StudioMonth]?
    var body: some View {
        ThemedList {
            Section { Text("أنشط الاستوديوهات في آخر 30 يومًا بين ممثلات مكتبتك — مفضلاتك أولًا.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            if let items {
                if items.isEmpty { Text("لا إصدارات في آخر 30 يومًا").foregroundStyle(Theme.muted) }
                ForEach(Array(items.prefix(20).enumerated()), id: \.1.id) { i, s in
                    Section {
                        NavigationLink(value: Route.studio(s.name)) {
                            HStack { Text("\(i + 1)").font(Theme.font(18, .bold)).foregroundStyle(i == 0 ? Theme.gold : Theme.muted).frame(width: 26); Text(s.name).font(Theme.font(15.5, .bold)); Spacer(); Text("\(s.works.count) عمل · \(s.favs) لمفضلاتك").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                        }
                        ForEach(s.works.prefix(3), id: \.key) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } }
                    }
                }
            } else { LoadingRows(count: 5).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .navigationTitle("استوديو الشهر")
        .task { let ws = model.works; items = await Task.detached { studiosOfMonth(ws) }.value }
    }
}

// MARK: البدايات

struct DebutsView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [Debut]?
    @State private var sort = 0
    var body: some View {
        ScrollView {
            Picker("", selection: $sort) { Text("الأحدث").tag(0); Text("الأقدم").tag(1); Text("الأصغر عمرًا").tag(2) }.pickerStyle(.segmented).padding(.horizontal, 16)
            if let items {
                let l = sort == 0 ? items : sort == 1 ? Array(items.reversed()) : items.sorted { ($0.age ?? 99) < ($1.age ?? 99) }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 14) {
                    ForEach(l) { d in
                        NavigationLink(value: Route.work(d.g.key)) {
                            VStack(alignment: .leading, spacing: 4) {
                                PhotoView(ref: d.g.p, whole: true).frame(height: 100).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(alignment: .bottomLeading) { Avatar(p: d.p, size: 34).padding(6) }
                                Text(d.p.name).font(Theme.font(13.5, .bold)).lineLimit(1)
                                Text([String(d.g.date.prefix(4)), d.age.map { "بعمر \($0)" } ?? "", d.g.s].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            } else { LoadingRows(count: 4) }
        }
        .background(Theme.bg)
        .navigationTitle("البدايات")
        .task { let ws = model.works; items = await Task.detached { debuts(ws) }.value }
    }
}

// MARK: السلسلة والتحدي (كتلة في الرئيسية)

struct ChallengeCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let t = model.derived.today
        if !t.challenges.isEmpty || t.streak.current > 0 {
            Card {
                HStack {
                    Label("تحدّي الأسبوع", systemImage: "flag.checkered").font(Theme.font(15, .bold))
                    Spacer()
                    if t.streak.current > 0 { Label("\(t.streak.current) يوم متتالي", systemImage: "flame.fill").font(Theme.font(12.5, .bold)).foregroundStyle(.orange) }
                }
                ForEach(t.challenges) { c in
                    HStack(spacing: 10) {
                        Image(systemName: c.complete ? "checkmark.circle.fill" : c.icon).foregroundStyle(c.complete ? Theme.ok : Theme.muted).frame(width: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.title).font(Theme.font(13.5, c.complete ? .regular : .semibold)).strikethrough(c.complete)
                            ProgressView(value: Double(min(c.done, c.goal)), total: Double(c.goal)).tint(c.complete ? Theme.ok : Theme.gold)
                        }
                        Text("\(min(c.done, c.goal))/\(c.goal)").font(Theme.font(12)).foregroundStyle(Theme.muted)
                    }
                }
                if t.streak.best > 1 { Text("أطول سلسلة لك: \(t.streak.best) أيام").font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
            }.padding(.horizontal, 16)
        }
    }
}

// MARK: استثناءاتك

struct ExceptionsSection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let prof = model.derived.profile
        let ex: [(Performer, Double)] = prof.sufficient ? model.performers.filter { !$0.isMinor && $0.rating >= 4 }.compactMap { p in
            guard let f = model.feats[p.id] else { return nil }
            let m = tasteMatch(similarity(prof, f))
            return m < 0.35 ? (p, m) : nil
        }.sorted { $0.1 < $1.1 } : []
        if !ex.isEmpty {
            Section {
                ForEach(ex.prefix(10), id: \.0.id) { e in
                    NavigationLink(value: Route.performer(e.0.id)) {
                        HStack { Avatar(p: e.0, size: 36); VStack(alignment: .leading) { Text(e.0.name).font(Theme.font(14, .semibold)); Text("قيّمتها \(Int(e.0.rating))★ مع أنها \(Int(e.1 * 100))٪ فقط من ذوقك المعتاد").font(Theme.font(11.5)).foregroundStyle(Theme.muted) } }
                    }
                }
            } header: { Text("استثناءاتك") } footer: { Text("ممثلات أحببتهن رغم أنهن بعيدات عن شكلك المفضل — غالبًا شدّك فيهن الأداء أو الاستوديو أو الشريكات.").font(Theme.font(11)) }
        }
    }
}

// MARK: خريطة الدول

struct WorldMapView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: CountryCount?
    var body: some View {
        let cs = countryCounts(model.performers)
        let mx = Double(max(1, cs.first?.count ?? 1))
        ZStack(alignment: .bottom) {
            Map(initialPosition: .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 30, longitude: 10), span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 200)))) {
                ForEach(cs) { c in
                    Annotation(c.code, coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)) {
                        Button { picked = c } label: {
                            Text("\(c.count)").font(Theme.font(11, .bold)).foregroundStyle(.black)
                                .frame(width: 22 + 26 * sqrt(Double(c.count) / mx), height: 22 + 26 * sqrt(Double(c.count) / mx))
                                .background(Theme.gold.opacity(0.9), in: Circle()).overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1))
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted))
            if let c = picked {
                let ps = model.performers.filter { $0.country.uppercased() == c.code && !$0.isMinor }.sorted { ($0.fav ? 1 : 0, $0.rating) > ($1.fav ? 1 : 0, $1.rating) }
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("\(flag(c.code)) \(Locale(identifier: "ar").localizedString(forRegionCode: c.code) ?? c.code)").font(Theme.font(16, .bold)); Spacer(); Text("\(c.count) ممثلة").font(Theme.font(12)).foregroundStyle(Theme.muted); Button { picked = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) } }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) { ForEach(ps.prefix(30)) { p in NavigationLink(value: Route.performer(p.id)) { MiniPerformer(p: p) }.buttonStyle(.plain) } }
                    }
                }
                .padding(14).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18)).padding(12)
            }
        }
        .navigationTitle("خريطة مكتبتك").navigationBarTitleDisplayMode(.inline)
    }
    func flag(_ code: String) -> String { code.unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }.map(String.init).joined() }
}
