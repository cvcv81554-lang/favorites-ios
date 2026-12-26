import SwiftUI
import FavCore

// «سنتك قصة»: صفحات كاملة تضغط عليها، من نفس أرقام «الإحصائيات وملخص السنة» (StatsView.data) وزيادات FavCore/YearStory.swift.

struct YearStoryData: Sendable {
    let year: Int
    let stats: StatsView.Data
    let extras: YearExtras
    enum Page: Int, CaseIterable, Identifiable { case open, time, performers, studio, repeated, discovery, months, badges; var id: Int { rawValue } }
    /// الصفحات اللي فيها شي.
    var pages: [Page] {
        Page.allCases.filter {
            switch $0 {
            case .open, .time, .months: true
            case .performers: !extras.performers.isEmpty
            case .studio: extras.studio != nil
            case .repeated: !extras.repeated.isEmpty
            case .discovery: extras.discovery != nil
            case .badges: !extras.badges.isEmpty
            }
        }
    }
    static func make(_ ps: [Performer], _ ws: [FavCore.WorkGroup], _ plays: Plays, _ year: Int, linked: [String: [String]] = [:]) -> YearStoryData {
        YearStoryData(year: year, stats: StatsView.data(ps, ws, year), extras: yearExtras(ws, plays: plays, year: year, linked: linked))
    }
}

/// كل السنوات اللي فيها مشاهدة، وكل وحدة تفتح قصتها.
struct YearStoriesView: View {
    @Environment(AppModel.self) private var model
    @State private var open: Year?
    struct Year: Identifiable { let id: Int }
    var body: some View {
        let ws = model.allWorks
        Computed(key: model.tasteRevision) { storyYears(ws) } content: { years in
            if years.isEmpty { EmptyStateView(icon: "sparkles.rectangle.stack", title: "ما فيه سنة نحكيها للحين", message: "علّم أعمالك «شاهدته» بتاريخها، وتطلع لك قصة كل سنة هنا.") }
            else {
                ThemedList {
                    ForEach(years, id: \.self) { y in
                        Button { Haptic.tap(); open = Year(id: y) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                                Text(String(y)).font(Theme.display(38)).foregroundStyle(Theme.text)
                                Text("سنتك قصة").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                                Spacer()
                                Image(systemName: "play.fill").foregroundStyle(Theme.text).accessibilityHidden(true)
                            }.frame(minHeight: 56).contentShape(Rectangle()).accessibilityElement(children: .ignore).accessibilityLabel("قصة سنة \(String(y))")
                        }.buttonStyle(.plain).accessibilityIdentifier("story.\(y)")
                    }
                    NavigationLink(value: Route.stats) { Label("الأرقام بالتفصيل", systemImage: "chart.bar") }
                }
            }
        }
        .themedScreen()
        .navigationTitle("سنتك قصة").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $open) { YearStoryPlayer(year: $0.id) }
    }
}

/// بطاقة هادية في الرئيسية من 20 ديسمبر لين 15 يناير. تنشال لو سكّرها.
struct YearStoryEntry: View {
    @Environment(AppModel.self) private var model
    @AppStorage("story_hidden") private var hidden = 0
    @State private var open = false
    var body: some View {
        let year = storySeason() ?? 0
        Group {
            if year > 0, hidden != year, model.allWorks.contains(where: { $0.seen && $0.wd.hasPrefix("\(year)-") }) {
                HStack(spacing: Space.m) {
                    Button { Haptic.tap(); open = true } label: {
                        HStack(spacing: Space.m) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("سنتك \(String(year)) صارت قصة").font(Theme.display(TextSize.title)).foregroundStyle(Theme.text)
                                Text("ساعاتك، وأكثر من شفت لها، واللي كررته").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(Theme.text).accessibilityHidden(true)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("home.story")
                    Button { withAnimation { hidden = year } } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel("إخفاء")
                }
                .padding(.leading, Space.page).padding(.trailing, Space.s)
            }
        }
        .fullScreenCover(isPresented: $open) { YearStoryPlayer(year: year) }
    }
}

struct YearStoryPlayer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let year: Int
    @State private var data: YearStoryData?
    @State private var at = 0
    @State private var sharing = false

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            if let data {
                let pages = data.pages, page = pages[min(at, pages.count - 1)]
                backdrop(data, page)
                StoryPage(data: data, page: page, still: reduceMotion).id(page).transition(move)
                HStack(spacing: 0) { side(-1, pages.count); side(1, pages.count) }.padding(.vertical, 90)
                chrome(pages.count)
            } else { Text(String(year)).font(Theme.display(96)).foregroundStyle(Theme.muted.opacity(0.4)).frame(maxHeight: .infinity) }
        }
        .foregroundStyle(Theme.text)
        .statusBarHidden()
        .task {
            let ps = model.performers, ws = model.allWorks, plays = PlayStore.shared.data, y = year, linked = model.siteLinked
            data = await Task.detached(priority: .userInitiated) { YearStoryData.make(ps, ws, plays, y, linked: linked) }.value
        }
        .sheet(isPresented: $sharing) { if let data { StoryShare(data: data, page: data.pages[min(at, data.pages.count - 1)]) } }
        .accessibilityAction(.escape) { dismiss() }
    }

    private var move: AnyTransition { reduceMotion ? AnyTransition.opacity : AnyTransition.asymmetric(insertion: AnyTransition.opacity.combined(with: AnyTransition.offset(y: 24)), removal: AnyTransition.opacity) }

    private func go(_ by: Int, _ n: Int) {
        let to = at + by
        guard to >= 0 else { return }
        if to >= n { dismiss(); return }
        Haptic.select()
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.35)) { at = to }
    }
    /// الواجهة من اليمين: يسار الشاشة للي بعد.
    private func side(_ by: Int, _ n: Int) -> some View {
        Color.clear.contentShape(Rectangle()).onTapGesture { go(by, n) }
            .accessibilityElement().accessibilityLabel(by > 0 ? "اللي بعده" : "اللي قبله").accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(by > 0 ? "story.next" : "story.back")
    }
    private func chrome(_ n: Int) -> some View {
        VStack(spacing: Space.m) {
            HStack(spacing: Space.xs) { ForEach(0..<n, id: \.self) { i in Capsule().fill(i <= at ? Theme.text : Theme.text.opacity(0.25)).frame(height: 3) } }
                .accessibilityElement().accessibilityLabel("صفحة \(at + 1) من \(n)")
            HStack {
                GlassButton(icon: "xmark", label: "إغلاق") { dismiss() }
                Spacer()
                GlassButton(icon: "square.and.arrow.up", label: "احفظ الصفحة كصورة") { sharing = true }
            }
        }.padding(.horizontal, Space.page).padding(.top, Space.s)
    }
    /// صورة صاحبة الصفحة خلفها، خفيفة ومموّهة.
    @ViewBuilder private func backdrop(_ d: YearStoryData, _ page: YearStoryData.Page) -> some View {
        let p = page == .discovery ? d.extras.discovery?.p : page == .open || page == .performers ? d.extras.performers.first?.p : nil
        if let p, !p.cover.isEmpty {
            PhotoView(ref: p.cover, smart: true).ignoresSafeArea().blur(radius: page == .discovery ? 6 : 26).opacity(0.4)
                .overlay(LinearGradient(colors: [Theme.bg.opacity(0.3), Theme.bg], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// صفحة وحدة. [names] = false: بدون أسماء ولا عناوين ولا صور (الصورة اللي تنحفظ).
struct StoryPage: View {
    let data: YearStoryData
    let page: YearStoryData.Page
    var still = false
    var names = true
    /// للتصدير: PhotoView يحمّل بعدين فما يطلع في الصورة.
    var pictures = true
    @State private var shown = false

    private var on: Bool { shown || still }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Spacer(minLength: 0)
            content
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28).padding(.vertical, 110)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onAppear { withAnimation(still ? nil : .easeOut(duration: 0.7)) { shown = true } }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        let s = data.stats, x = data.extras
        switch page {
        case .open:
            Text("سنتك").font(Theme.display(TextSize.title)).foregroundStyle(Theme.muted)
            Text(String(data.year)).font(Theme.display(110)).foregroundStyle(Theme.gold).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text("\(count(s.seen, "عمل")) في \(count(x.activeDays, "يوم")). خلنا نشوفها.").font(Theme.font(TextSize.title)).foregroundStyle(Theme.muted)
        case .time:
            title("وقتك في المشاهدة")
            big("\(on ? s.minutes / 60 : 0)", "ساعة")
            Text(s.minutes >= 1440 ? "يعني \(count(s.minutes / 1440, "يوم")) ورا بعض، بين \(count(s.seen, "عمل"))." : "بين \(count(s.seen, "عمل")).").font(Theme.font(TextSize.title)).foregroundStyle(Theme.muted)
            if x.bestDayCount > 1 { note("أكثر يوم: \(workDateLabel(x.bestDay))، شفت فيه \(count(x.bestDayCount, "عمل"))") }
        case .performers:
            title("أكثر من شفت لهن")
            ForEach(Array(x.performers.enumerated()), id: \.element.p.id) { i, r in
                HStack(spacing: Space.m) {
                    Text("\(i + 1)").font(Theme.display(i == 0 ? 34 : 22)).foregroundStyle(i == 0 ? Theme.gold : Theme.muted).frame(width: 34)
                    if names && pictures { Avatar(p: r.p, size: i == 0 ? 64 : 44) }
                    Text(names ? r.p.name : "ممثلة \(i + 1)").font(Theme.font(i == 0 ? TextSize.title : TextSize.body, .semibold)).lineLimit(1)
                    Spacer()
                    Text(count(r.count, "عمل")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }.opacity(on ? 1 : 0).offset(x: on ? 0 : 24).animation(still ? nil : .easeOut(duration: 0.4).delay(Double(i) * 0.08), value: on)
            }
        case .studio:
            title("استوديو سنتك")
            Text(names ? x.studio?.name ?? "" : "استوديو واحد").font(Theme.display(48)).minimumScaleFactor(0.5).lineLimit(2)
            Text("\(count(x.studio?.count ?? 0, "عمل")) منه").font(Theme.font(TextSize.title)).foregroundStyle(Theme.muted)
        case .repeated:
            title("اللي ما تمل منه")
            ForEach(Array(x.repeated.enumerated()), id: \.element.id) { i, r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(repeatedTitle(r, i)).font(Theme.display(i == 0 ? 30 : 18)).lineLimit(2)
                    Text(r.history.label).font(Theme.font(TextSize.note)).foregroundStyle(i == 0 ? Theme.gold : Theme.muted)
                }
            }
        case .discovery:
            title("اكتشاف السنة")
            Text(names ? x.discovery?.p.name ?? "" : "اسم جديد").font(Theme.display(48)).minimumScaleFactor(0.5).lineLimit(2)
            Text("أول مرة تشوف لها كانت هالسنة، ووصلت \(count(x.discovery?.count ?? 0, "عمل")).").font(Theme.font(TextSize.title)).foregroundStyle(Theme.muted)
        case .months:
            title("شهر بشهر")
            months(s.byMonth)
            if let top = s.byMonth.max(), top > 0, let i = s.byMonth.firstIndex(of: top) { note("\(arMonths[i]) كان أكثر شهر: \(count(top, "عمل"))") }
        case .badges:
            title("أوسمتك")
            ForEach(x.badges) { b in Label(b.title, systemImage: b.icon).font(Theme.font(TextSize.title, .semibold)).labelStyle(BadgeLine()) }
        }
    }

    private func repeatedTitle(_ r: Repeated, _ i: Int) -> String {
        guard names else { return "عمل \(i + 1)" }
        if case .work(let g) = r.kind { return g.t }
        return "فيديو من المواقع"
    }
    private func title(_ t: String) -> some View { Text(t).font(Theme.display(TextSize.title)).foregroundStyle(Theme.muted) }
    private func note(_ t: String) -> some View { Text(t).font(Theme.font(TextSize.body)).foregroundStyle(Theme.muted) }
    private func big(_ n: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(n).font(Theme.display(110)).foregroundStyle(Theme.gold).monospacedDigit().contentTransition(.numericText()).minimumScaleFactor(0.5).lineLimit(1)
            Text(unit).font(Theme.font(TextSize.display, .semibold)).foregroundStyle(Theme.muted)
        }
    }
    private func months(_ m: [Int]) -> some View {
        let top = max(1, m.max() ?? 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<12, id: \.self) { i in
                VStack(spacing: Space.xs) {
                    if m[i] > 0 { Text("\(m[i])").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                    RoundedRectangle(cornerRadius: 4).fill(m[i] == top ? Theme.gold : Theme.text.opacity(0.22)).frame(height: on ? max(4, 200 * CGFloat(m[i]) / CGFloat(top)) : 4)
                    Text("\(i + 1)").font(Theme.font(12)).foregroundStyle(Theme.muted)
                }.frame(maxWidth: .infinity)
            }
        }.frame(height: 250, alignment: .bottom)
    }
    /// «3 أعمال»، «يومين».
    private func count(_ n: Int, _ what: String) -> String {
        let two = what == "عمل" ? "عملين" : "يومين", few = what == "عمل" ? "أعمال" : "أيام", one = what == "عمل" ? "عمل واحد" : "يوم واحد"
        return n == 1 ? one : n == 2 ? two : (3...10).contains(n) ? "\(n) \(few)" : "\(n) \(what)"
    }
}

private struct BadgeLine: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View { HStack(spacing: Space.m) { c.icon.foregroundStyle(Theme.muted).frame(width: 34); c.title } }
}

/// الصفحة كصورة: الأسماء مخفية إلا لو طلبها، والصور ما تطلع أبدًا.
private struct StoryShare: View {
    @Environment(\.dismiss) private var dismiss
    let data: YearStoryData
    let page: YearStoryData.Page
    @State private var names = false
    @State private var image: UIImage?
    var body: some View {
        NavigationStack {
            VStack(spacing: Space.l) {
                if let image { Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)).accessibilityLabel("معاينة الصورة") } else { RoundedRectangle(cornerRadius: Radius.l, style: .continuous).fill(Theme.surface).aspectRatio(390 / 693, contentMode: .fit) }
                Toggle("أظهر الأسماء والعناوين", isOn: $names).toggleStyle(AccentToggleStyle())
                Text("صور الممثلات ما تطلع في الصورة.").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                if let image { ShareLink(item: Image(uiImage: image), preview: SharePreview("سنتي \(String(data.year))", image: Image(uiImage: image))) { PrimaryLabel(text: "احفظ أو شارك", icon: "square.and.arrow.up") } }
            }
            .padding(Space.page).themedScreen()
            .navigationTitle("صورة الصفحة").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
            .task(id: names) { render() }
        }
    }
    private func render() {
        let v = StoryPage(data: data, page: page, still: true, names: names, pictures: false)
            .frame(width: 390, height: 693).background(Theme.bg).foregroundStyle(Theme.text)
            .overlay(alignment: .bottom) { Text("المفضلة").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).padding(.bottom, 28).opacity(names ? 1 : 0) }
            .environment(\.layoutDirection, .rightToLeft).environment(\.locale, Locale(identifier: "ar")).environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: v); r.scale = 3
        image = r.uiImage
    }
}
