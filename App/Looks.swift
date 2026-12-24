import SwiftUI
import FavCore

// «شكلها عبر السنين»: صورها المؤرخة وأغلفة أعمالها، سنة سنة، وعمرها وقتها. القواعد في FavCore/Looks.swift.

/// اختيار الممثلة: اللي لها سنتين وأكثر من أعمالها، مفضلاته أول.
struct LooksView: View {
    @Environment(AppModel.self) private var model
    @State private var q = ""
    struct Row: Identifiable, Sendable { let p: Performer; let from: Int, to: Int; var id: String { p.id } }
    var body: some View {
        let ps = model.performers, ws = model.works, nq = norm(q)
        Computed(key: model.tasteRevision) { Self.rows(ps, ws) } content: { rows in
            let l = nq.isEmpty ? rows : rows.filter { norm($0.p.name).contains(nq) || norm($0.p.aliases).contains(nq) }
            if rows.isEmpty { EmptyStateView(icon: "clock.arrow.circlepath", title: "ما فيه صور بتواريخ مؤكدة", message: "نحتاج تاريخ ميلادها كامل، وأعمال أو صور لها بتاريخ كامل. حدّث بياناتها من المصدرين.") }
            else {
                ThemedList {
                    ForEach(l.prefix(200)) { r in
                        NavigationLink { LookTimelineView(id: r.p.id).themedScreen() } label: {
                            HStack(spacing: 14) {
                                Avatar(p: r.p, size: 52)
                                Text(r.p.name).font(Theme.font(TextSize.body, .semibold))
                                Spacer()
                                Text("\(String(r.from))–\(String(r.to))").font(Theme.display(16)).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }.searchable(text: $q, prompt: "اسم الممثلة")
            }
        }
        .themedScreen()
        .navigationTitle("شكلها عبر السنين").navigationBarTitleDisplayMode(.inline)
    }
    nonisolated static func rows(_ ps: [Performer], _ ws: [FavCore.WorkGroup]) -> [Row] {
        var by: [String: [FavCore.WorkGroup]] = [:]
        for g in ws where !g.p.isEmpty { for p in g.who { by[p.id, default: []].append(g) } }
        return ps.compactMap { p in
            let y = lookYears(p, works: by[p.id] ?? [], media: [], perYear: 1)
            guard y.count >= 2, let a = y.first, let b = y.last else { return nil }
            return Row(p: p, from: a.year, to: b.year)
        }.sorted { a, b in
            if a.p.fav != b.p.fav { return a.p.fav }
            return a.p.rating != b.p.rating ? a.p.rating > b.p.rating : a.p.name < b.p.name
        }
    }
}

struct LookTimelineView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    @State private var media = RatingMediaEngine.shared
    @State private var years: [LookYear] = []
    @State private var ready = false
    @State private var at = 0.0
    @State private var shot = 0
    @State private var viewing: LookShot?

    var body: some View {
        if let p = model.performer(id) {
            Group {
                if years.count >= 2 { timeline(p) }
                else if !ready { RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Theme.surface).padding(Space.page).accessibilityLabel("أجهّز صورها") }
                else { few(p) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .pageTint(p.cover)
            .navigationTitle(p.name).navigationBarTitleDisplayMode(.inline)
            .task(id: "\(model.tasteRevision)|\(media.revision)") { await build(p) }
            .task { await media.prepare(p, model: model) }
            .fullScreenCover(item: $viewing) { s in
                ZStack(alignment: .topLeading) {
                    Color.black.ignoresSafeArea()
                    PhotoView(ref: s.url, fit: true).ignoresSafeArea()
                    GlassButton(icon: "xmark", label: "إغلاق") { viewing = nil }.padding(Space.l)
                }
            }
        } else { EmptyStateView(icon: "person.slash", title: "غير موجودة", message: "") }
    }

    private func build(_ p: Performer) async {
        let works = model.works, items = media.items(p), old = years.indices.contains(Int(at.rounded())) ? years[Int(at.rounded())].year : nil
        let l = await Task.detached(priority: .userInitiated) { lookYears(p, works: works.filter { g in g.who.contains { $0.id == p.id } }, media: items) }.value
        if Task.isCancelled { return }
        years = l; ready = true
        at = Double(old.flatMap { y in l.firstIndex { $0.year == y } } ?? 0)   // وصلت صور جديدة: يبقى على نفس السنة
        shot = 0
    }

    private func few(_ p: Performer) -> some View {
        let full = p.birth.count == 10
        return EmptyStateView(icon: "clock.arrow.circlepath", title: "صورها المؤكدة قليلة",
                              message: full ? "نحتاج صور أو أغلفة أعمال من سنتين مختلفة على الأقل، بتاريخ كامل. اللي تاريخه ناقص ما نخمّن سنته."
                                            : "تاريخ ميلادها ناقص، فما نقدر نحسب عمرها وقت كل صورة.",
                              actionTitle: p.stashIds.isEmpty && p.pdbIds.isEmpty ? nil : "حدّث بياناتها") { Task { model.toast = await model.refreshFromSources(p) } }
    }

    private func timeline(_ p: Performer) -> some View {
        let i = min(years.count - 1, max(0, Int(at.rounded()))), y = years[i], s = y.shots[min(shot, y.shots.count - 1)]
        return VStack(spacing: Space.l) {
            PhotoView(ref: s.url, smart: s.work == nil, whole: s.work != nil)
                .id(s.url).transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { viewing = s }
                .accessibilityLabel("صورتها سنة \(y.year)، عمرها \(s.age)").accessibilityAddTraits(.isButton)
            VStack(spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(y.year)).font(Theme.display(44)).monospacedDigit().contentTransition(.numericText())
                    Spacer()
                    Text("عمرها \(s.age)").font(Theme.display(TextSize.title)).foregroundStyle(Theme.text)
                }
                HStack {
                    Text(s.work == nil ? "صورة من \(s.title)" : "غلاف «\(s.title)»، تاريخ الصدور").lineLimit(1)
                    Spacer()
                    Text(workDateLabel(s.date))
                }.font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            if y.shots.count > 1 { strip(y) }
            slider(i)
        }
        .padding(.horizontal, Space.page).padding(.vertical, Space.m)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: s.url)
    }
    private func strip(_ y: LookYear) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: Space.s) {
                ForEach(Array(y.shots.enumerated()), id: \.element.id) { k, s in
                    Button { shot = k; Haptic.select() } label: {
                        CardImage(ratio: s.work == nil ? 2 / 3 : 16 / 9, width: s.work == nil ? 48 : 112) { PhotoView(ref: s.url) }
                            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).stroke(k == shot ? Theme.gold : .clear, lineWidth: 2))
                    }.buttonStyle(PressScale()).accessibilityLabel("صورة \(k + 1) من \(y.shots.count)").accessibilityAddTraits(k == shot ? .isSelected : [])
                }
            }
        }.frame(height: 76)
    }
    private func slider(_ i: Int) -> some View {
        VStack(spacing: Space.xs) {
            Slider(value: $at, in: 0...Double(years.count - 1), step: 1).tint(Theme.gold)
                .accessibilityLabel("السنة").accessibilityValue("\(years[i].year)")
            HStack { Text(String(years.first?.year ?? 0)); Spacer(); Text(String(years.last?.year ?? 0)) }.font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
        }
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: i) { _, _ in shot = 0; Haptic.select() }
    }
}
