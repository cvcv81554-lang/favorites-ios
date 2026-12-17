import SwiftUI
import FavCore

// «يومك»: كتل الرئيسية القابلة للترتيب والإخفاء، والشاشات الجديدة: الخلطات، الثنائيات المتمنّاة، سباق السنة، خمّن مين، السلاسل.

enum HomeBlock: String, CaseIterable, Identifiable {
    case continueWatch, memories, challenge, fresh, returned, upcoming, missed, mixes, studioMonth, dreams, news, suggestions, because, myTop, insight, recent, topRated, birthdays, toRate, added
    var id: String { rawValue }
    var title: String {
        switch self {
        case .continueWatch: return "أكمل المشاهدة"
        case .memories: return "ذكريات وأحداث"
        case .challenge: return "تحدّي الأسبوع والسلسلة"
        case .studioMonth: return "استوديو الشهر"
        case .fresh: return "الجديد لمفضلاتك"
        case .returned: return "رجعوا بعد غياب"
        case .upcoming: return "إصدارات قادمة"
        case .missed: return "أعمال فاتتك"
        case .mixes: return "خلطات الأسبوع"
        case .dreams: return "ثنائي تتمناه"
        case .news: return "آخر الأخبار"
        case .suggestions: return "مقترحات لك"
        case .because: return "لأنك تحب…"
        case .myTop: return "ترتيبي"
        case .insight: return "من ذكاء المفضلة"
        case .recent: return "تابعت مؤخرًا"
        case .topRated: return "الأعلى تقييمًا"
        case .birthdays: return "أعياد ميلاد قريبة"
        case .toRate: return "بانتظار تقييمك"
        case .added: return "أُضيفت حديثًا"
        }
    }
    /// الترتيب الافتراضي حسب الأهمية: تكمل، الجديد، القادم، ما فاتك، ثم المناسبات والمقترحات، والباقي تحت.
    static let curated: [HomeBlock] = [
        .continueWatch, .fresh, .upcoming, .missed, .returned, .memories, .birthdays, .suggestions, .added,
        .news, .because, .mixes, .studioMonth, .recent, .topRated, .dreams, .myTop, .challenge, .insight, .toRate,
    ]
    /// مطفأة افتراضيًا حتى تبقى الرئيسية نظيفة — تقدر تشغّلها من «رتّب الرئيسية».
    static let quietByDefault: Set<HomeBlock> = [.recent, .topRated, .dreams, .myTop, .challenge, .insight, .toRate]

    /// المخفية: المحفوظة، وإذا ما رتّبت الرئيسية قبل (المفتاح غير موجود) فالافتراضية الهادئة.
    static func hidden(_ raw: String) -> Set<HomeBlock> {
        if raw.isEmpty && UserDefaults.standard.object(forKey: "home_hidden") == nil { return quietByDefault }
        return Set(raw.split(separator: ",").compactMap { HomeBlock(rawValue: String($0)) })
    }

    /// الترتيب المحفوظ، وما أُضيف لاحقًا يلحق بآخره (بترتيب الأهمية).
    static func ordered(_ raw: String) -> [HomeBlock] {
        let saved = raw.split(separator: ",").compactMap { HomeBlock(rawValue: String($0)) }
        let rest = curated.filter { !saved.contains($0) } + allCases.filter { !saved.contains($0) && !curated.contains($0) }
        // «أكمل المشاهدة» الجديدة تظهر أول الرئيسية حتى لو عندك ترتيب محفوظ
        return (rest.contains(.continueWatch) ? [.continueWatch] : []) + saved + rest.filter { $0 != .continueWatch }
    }
}

struct HomeLayoutEditor: View {
    @Binding var orderRaw: String
    @Binding var hiddenRaw: String
    @Environment(\.dismiss) private var dismiss
    @State private var order: [HomeBlock] = []
    @State private var hidden: Set<HomeBlock> = []
    var body: some View {
        NavigationStack {
            List {
                Section { Text("اسحب لترتيب أقسام الرئيسية، وأطفئ ما لا تريده. الأقسام الفارغة تختفي وحدها.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                ForEach(order) { b in
                    Toggle(b.title, isOn: Binding(get: { !hidden.contains(b) }, set: { on in if on { hidden.remove(b) } else { hidden.insert(b) } }))
                }.onMove { order.move(fromOffsets: $0, toOffset: $1) }
                Section { Button("الترتيب الافتراضي") { order = HomeBlock.curated; hidden = HomeBlock.quietByDefault } }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("رتّب الرئيسية").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { save(); dismiss() } } }
            .onAppear {
                order = HomeBlock.ordered(orderRaw)
                hidden = HomeBlock.hidden(hiddenRaw)
            }
        }
    }
    func save() { orderRaw = order.map(\.rawValue).joined(separator: ","); hiddenRaw = hidden.map(\.rawValue).sorted().joined(separator: ",") }
}

/// بطاقة عمل عريضة لرفوف الرئيسية.
struct WorkCard: View {
    let g: FavCore.WorkGroup
    var caption: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PhotoView(ref: g.p, whole: true).frame(width: 232, height: 130).clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .topLeading) {
                    if g.seen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok).padding(6) }
                }
            Text(g.t).font(Theme.font(13.5, .semibold)).lineLimit(1)
            Text([g.who.prefix(2).map(\.name).joined(separator: "، "), String(g.date.prefix(10))].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(1)
            if !caption.isEmpty { Text(caption).font(Theme.font(11)).foregroundStyle(Theme.gold).lineLimit(1) }
        }.frame(width: 232, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .workMenu(g)
    }
}

// MARK: الخلطات

struct MixCard: View {
    let mix: WorkMix
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 0) { ForEach(mix.works.prefix(3), id: \.key) { g in PhotoView(ref: g.p).frame(width: 70, height: 150).clipped() } }
                .frame(width: 210, height: 150)
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: mix.icon).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.gold)
                Text(mix.title).font(Theme.font(15, .bold)).foregroundStyle(.white).lineLimit(1)
                Text("\(mix.works.count) عمل").font(Theme.font(11)).foregroundStyle(.white.opacity(0.75))
            }.padding(10)
        }
        .frame(width: 210, height: 150).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct MixView: View {
    let mix: WorkMix
    var body: some View {
        List {
            Section { Text(mix.subtitle + " · تتجدد كل أسبوع").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            ForEach(mix.works, id: \.key) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } }
        }.navigationTitle(mix.title)
    }
}

// MARK: ثنائيات تتمناها

struct DreamPairsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let t = model.derived.today
        List {
            if !t.dreamHits.isEmpty {
                Section("تحقّقت مؤخرًا") {
                    ForEach(t.dreamHits, id: \.1.key) { h in NavigationLink(value: Route.work(h.1.key)) { VStack(alignment: .leading) { Text("\(h.0.a.name) و\(h.0.b.name)").font(Theme.font(14, .bold)); WorkRow(g: h.1) } } }
                }
            }
            Section {
                Text("اثنتان من مفضلاتك لم تجتمعا في أي عمل، لكن بينهما استوديوهات مشتركة وفترة نشاط متداخلة. إذا صدر عمل يجمعهما يظهر لك في «يومك».").font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            ForEach(t.dreams) { d in
                HStack(spacing: 12) {
                    NavigationLink(value: Route.performer(d.a.id)) { Avatar(p: d.a, size: 48) }.buttonStyle(.plain)
                    NavigationLink(value: Route.performer(d.b.id)) { Avatar(p: d.b, size: 48) }.buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(d.a.name) و\(d.b.name)").font(Theme.font(14, .semibold)).lineLimit(2)
                        Text(d.why.joined(separator: " · ")).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
            }
        }.navigationTitle("ثنائيات تتمناها")
    }
}

// MARK: سباق السنة

struct RaceView: View {
    @Environment(AppModel.self) private var model
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var rows: [RaceRow] = []
    var body: some View {
        let cy = Calendar.current.component(.year, from: Date())
        List {
            Section {
                Picker("السنة", selection: $year) { ForEach((cy - 5...cy).reversed(), id: \.self) { Text(String($0)).tag($0) } }.pickerStyle(.segmented)
                Text("مفضلاتك ومن تقيّمها 4★ فأكثر، بعدد أعمال السنة، والسهم مقارنة بالسنة التي قبلها.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }
            ForEach(Array(rows.enumerated()), id: \.1.id) { i, r in
                NavigationLink(value: Route.performer(r.p.id)) {
                    HStack(spacing: 12) {
                        Text("\(i + 1)").font(Theme.font(16, .bold)).foregroundStyle(i < 3 ? Theme.gold : Theme.muted).frame(width: 26)
                        Avatar(p: r.p, size: 40)
                        Text(r.p.name).font(Theme.font(14.5, .semibold)).lineLimit(1)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(r.now)").font(Theme.font(17, .bold))
                            if r.delta != 0 { Label("\(abs(r.delta))", systemImage: r.delta > 0 ? "arrow.up" : "arrow.down").font(Theme.font(11)).foregroundStyle(r.delta > 0 ? Theme.ok : Theme.rose) }
                        }
                    }
                }
            }
            if rows.isEmpty { Text("لا أعمال في هذه السنة").foregroundStyle(Theme.muted) }
        }
        .navigationTitle("سباق السنة")
        .task(id: year) { let lib = model.performers, y = year; rows = await Task.detached { yearRace(lib, year: y) }.value }
    }
}

// MARK: خمّن مين

struct GuessGameView: View {
    @Environment(AppModel.self) private var model
    @State private var round: GuessRound?
    @State private var picked: String?
    @State private var seed = UInt64(Date().timeIntervalSince1970)
    @State private var hard = true
    @AppStorage("guess_best") private var best = 0
    @AppStorage("guess_total") private var total = 0
    @AppStorage("guess_right") private var right = 0
    @State private var streak = 0
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    stat("\(streak)", "متتالية"); stat("\(best)", "أفضل سلسلة")
                    stat(total == 0 ? "—" : "\(right * 100 / max(1, total))٪", "دقتك")
                }
                if let r = round {
                    PhotoView(ref: r.photo, smart: true)
                        .frame(height: 380).frame(maxWidth: .infinity)
                        .blur(radius: hard && picked == nil ? 6 : 0)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .animation(.easeOut(duration: 0.3), value: picked)
                    ForEach(r.options) { o in
                        Button { answer(o, r) } label: {
                            HStack { Text(o.name).font(Theme.font(16, .semibold)); Spacer(); if picked != nil && o.id == r.answer.id { Image(systemName: "checkmark.circle.fill") } else if picked == o.id { Image(systemName: "xmark.circle.fill") } }
                                .padding(14).frame(maxWidth: .infinity)
                                .background(color(o, r), in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain).disabled(picked != nil)
                    }
                    if picked != nil {
                        HStack {
                            NavigationLink(value: Route.performer(r.answer.id)) { Label("ملفها", systemImage: "person.crop.rectangle") }.buttonStyle(.bordered)
                            Button { next() } label: { Label("التالي", systemImage: "arrow.left") }.buttonStyle(.borderedProminent).tint(Theme.gold)
                        }
                    }
                } else {
                    EmptyStateView(icon: "questionmark.circle", title: "تحتاج 4 ممثلات بصور", message: "أضف صورًا لممثلات مكتبتك لتلعب.")
                }
                Toggle("صعب (الصورة مموّهة حتى تجاوب)", isOn: $hard).font(Theme.font(13))
            }.padding(16)
        }
        .navigationTitle("خمّن مين")
        .onAppear { if round == nil { next() } }
    }
    func stat(_ v: String, _ l: String) -> some View { VStack { Text(v).font(Theme.font(20, .bold)).foregroundStyle(Theme.gold); Text(l).font(Theme.font(11)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity) }
    func color(_ o: Performer, _ r: GuessRound) -> Color {
        guard let p = picked else { return Theme.surface }
        if o.id == r.answer.id { return Theme.ok.opacity(0.35) }
        return o.id == p ? Theme.rose.opacity(0.35) : Theme.surface
    }
    func answer(_ o: Performer, _ r: GuessRound) {
        picked = o.id; total += 1
        if o.id == r.answer.id { right += 1; streak += 1; best = max(best, streak); Haptic.tap() } else { streak = 0 }
    }
    func next() { seed &+= 1; picked = nil; round = guessRound(model.performers, seed: seed) }
}

// MARK: السلاسل

struct SeriesListView: View {
    @Environment(AppModel.self) private var model
    var embedded = false
    var body: some View {
        let ss = model.derived.today.series
        List {
            Section { Text("أعمال لها أجزاء (Part 2، Vol 3، II…) من نفس الاستوديو، مجمّعة. الناقص يظهر بالرقم.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            if ss.isEmpty { Text("لا سلاسل في مكتبتك بعد").foregroundStyle(Theme.muted) }
            ForEach(ss) { s in
                NavigationLink { SeriesView(series: s).themedScreen() } label: {
                    HStack(spacing: 12) {
                        PhotoView(ref: s.parts.first?.g.p ?? "", whole: true).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(Theme.font(14.5, .semibold)).lineLimit(1)
                            Text("\(s.parts.count) أجزاء · شاهدت \(s.seenCount)" + (s.missing.isEmpty ? "" : " · ناقص \(s.missing.map(String.init).joined(separator: "، "))") + (s.studio.isEmpty ? "" : " · \(s.studio)"))
                                .font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(2)
                        }
                    }
                }
            }
        }.scrollContentBackground(.hidden).navigationTitle(embedded ? "الأعمال" : "السلاسل")
    }
}

struct SeriesView: View {
    let series: WorkSeries
    var body: some View {
        List {
            if !series.missing.isEmpty { Section { Label("ناقص من مكتبتك: الجزء " + series.missing.map(String.init).joined(separator: "، "), systemImage: "exclamationmark.triangle").font(Theme.font(13)).foregroundStyle(Theme.gold) } }
            ForEach(series.parts, id: \.n) { p in
                NavigationLink(value: Route.work(p.g.key)) { HStack(spacing: 10) { Text("\(p.n)").font(Theme.font(17, .bold)).foregroundStyle(Theme.gold).frame(width: 26); WorkRow(g: p.g) } }
            }
        }.navigationTitle(series.title)
    }
}
