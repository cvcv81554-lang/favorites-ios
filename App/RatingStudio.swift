import SwiftUI
import AVKit
import WebKit
import FavCore

// صفحة التقييم (نظام التقييم 2.0): المعايير الـ16 وحدة ورا وحدة، فوق كل معيار معرضه، وتحته النجوم والملاحظة.
// كل تغيير ينحفظ لحاله (AppModel.applyRating)، والجلسة ترجع لنفس المعيار لو طلعت.

struct RatingStudioView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pid: String
    /// جلسة «معيار واحد»: نعرض هذا المعيار بس.
    var only: String? = nil
    /// بعد الملخص (الجلسات تنتقل للممثلة اللي بعدها).
    var onFinish: (() -> Void)? = nil

    @State private var idx = 0
    @State private var start: RatingEntry?
    @State private var reveal: Set<String> = []
    @State private var ratedNow: Set<String> = []
    @State private var noteKey: String?
    @State private var noteText = ""
    @State private var showSummary = false
    @State private var showReview = false
    @State private var appeared = false
    @State private var conf = RatingConfidence(score: 0, reasons: [])
    private var engine: RatingMediaEngine { RatingMediaEngine.shared }

    var settings: RatingSettings { engine.settings(model) }
    var steps: [String] {
        if let only { return [only] }
        return settings.bodyDetails ? ratingCriteriaOrder : ratingCriteriaOrder.filter { !isBodyDetail($0) }
    }

    var body: some View {
        Group {
            if let p = model.performer(pid), !p.isMinor {
                if showSummary { summary(p) } else { page(p) }
            } else {
                EmptyStateView(icon: "person.crop.circle.badge.exclamationmark", title: "ما لقيت الممثلة", message: "")
            }
        }
        .background(Theme.bg)
        .navigationTitle("تقييم الممثلة")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !appeared, let p = model.performer(pid) else { return }
            appeared = true
            engine.beginSession(pid, model: model)
            start = p.ratingSnapshot()
            if only == nil, let k = model.store.kv("rt_resume")?[pid]?.string, let i = steps.firstIndex(of: k) { idx = i }
        }
        .sheet(isPresented: $showReview) { if let p = model.performer(pid) { MediaReviewSheet(p: p).environment(model) } }
        .task(id: model.revision) { if let p = model.performer(pid) { conf = await model.ratingConfidenceAsync(p) } }
    }

    // MARK: الصفحة

    func page(_ p: Performer) -> some View {
        let k = steps[min(idx, steps.count - 1)]
        return ScrollView {
            VStack(spacing: Space.xl) {
                header(p)
                stepDots(p)
                VStack(alignment: .leading, spacing: 2) {
                    Text(criterionLabel(k)).font(Theme.display(28)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    Text("المعيار \(idx + 1) من \(steps.count)" + (isBodyDetail(k) ? "، من تفاصيل الجسم" : "")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                CriterionGalleryView(p: p, criterion: k, next: idx + 1 < steps.count ? steps[idx + 1] : nil, among: steps, showReview: $showReview)
                    .id(p.id + "|" + k)
                ratingCard(p, k)
                navRow(p, k)
            }
            .padding(.horizontal, Space.page).padding(.bottom, Space.section)
        }
        .gesture(DragGesture(minimumDistance: 40).onEnded { v in
            // سحب أفقي بين المعايير (من خارج المعرض). RTL: السحب لليسار = التالي
            guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            if v.translation.width < 0 { go(p, +1) } else { go(p, -1) }
        })
    }

    func header(_ p: Performer) -> some View {
        let done = p.ratedCriteriaCount, total = settings.bodyDetails ? 16 : 8
        let pct = Int((Double(min(done, total)) / Double(total) * 100).rounded())
        return Block {
            HStack(spacing: 12) {
                Avatar(p: p, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(Theme.display(TextSize.title)).lineLimit(1)
                    if settings.hidePrevious && !reveal.contains("__all") && ratedNow.isEmpty {
                        Button { reveal.insert("__all") } label: { Text("أظهر تقييمها الحالي").font(Theme.font(TextSize.note)) }.buttonStyle(.borderless)
                    } else {
                        HStack(spacing: 6) { Stars(value: p.rating, size: 14); Text(p.rating > 0 ? p.rating.formatted() : "بدون").font(Theme.font(13, .semibold)) }
                    }
                }
                Spacer()
            }
            ProgressView(value: Double(pct) / 100).tint(Theme.gold).accessibilityLabel("اكتمال التقييم").accessibilityValue("\(pct)٪")
            HStack {
                Text("اكتمل \(pct)٪").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                Spacer()
                if settings.showConfidence { ConfidenceChip(conf: conf) }
            }
        }
    }

    func stepDots(_ p: Performer) -> some View {
        ScrollViewReader { sp in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.l) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, k in
                        let v = criterionValue(p, k) > 0 || (k == "body" && !p.bodyValues.isEmpty)
                        Button { withAnimation(.snappy) { idx = i }; saveResume(k) } label: {
                            HStack(spacing: 4) {
                                if v { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.ok).accessibilityLabel("مقيّم") }
                                Text(criterionLabel(k)).font(Theme.font(14, i == idx ? .semibold : .regular)).foregroundStyle(i == idx ? Theme.text : Theme.muted)
                            }
                            .frame(minHeight: 38)
                            .overlay(alignment: .bottom) { Capsule().fill(Theme.gold).frame(height: 2.5).opacity(i == idx ? 1 : 0) }
                            .contentShape(Rectangle().inset(by: -4))
                        }.buttonStyle(.plain).id(i)
                    }
                }.padding(.horizontal, 2)
            }
            .onChange(of: idx) { _, i in withAnimation { sp.scrollTo(i, anchor: .center) } }
        }
    }

    func ratingCard(_ p: Performer, _ k: String) -> some View {
        let derivedBody = k == "body" && !p.bodyValues.isEmpty
        let saved = derivedBody ? (p.criteriaValues["body"] ?? 0) : criterionValue(p, k)
        let hasOld = (start.map { criterionOf($0, k) } ?? 0) > 0
        let hidden = settings.hidePrevious && hasOld && !ratedNow.contains(k) && !reveal.contains(k) && !reveal.contains("__all")
        let shown = hidden ? 0 : saved
        return Block {
            HStack {
                Text("تقييمك").font(Theme.display(TextSize.title))
                Spacer()
                if hidden {
                    Button("أظهر التقييم السابق") { reveal.insert(k) }.font(Theme.font(TextSize.note)).buttonStyle(.borderless)
                } else if hasOld, let old = start.map({ criterionOf($0, k) }), old != saved {
                    Text("كان \(old.formatted())").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }
            HStack {
                Spacer()
                if derivedBody {
                    VStack(spacing: 4) {
                        Stars(value: saved, size: 30)
                        Text("متوسط تفاصيل الجسم: \(saved.formatted()) من 5").font(Theme.font(13)).foregroundStyle(Theme.muted)
                    }
                } else {
                    BigStarPicker(value: shown) { v in setValue(p, k, v) }
                }
                Spacer()
            }
            if !derivedBody { Text(shown > 0 ? "\(shown.formatted()) من 5" : "بدون تقييم").font(Theme.font(TextSize.body)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity) }
            if k == "body" && settings.bodyDetails, only == nil, let i = steps.firstIndex(of: "face") {
                Button { withAnimation { idx = i }; saveResume("face") } label: {
                    Label("تفاصيل تقييم الجسم", systemImage: "figure.stand").frame(maxWidth: .infinity)
                }.buttonStyle(.quiet)
            }
            HStack {
                Button { noteKey = k; noteText = p.criterionNotes[k] ?? "" } label: {
                    Label(p.criterionNotes[k].map { $0.isEmpty ? "إضافة ملاحظة" : "ملاحظتك: " + $0 } ?? "إضافة ملاحظة", systemImage: "note.text").font(Theme.font(TextSize.note)).lineLimit(1)
                }.buttonStyle(.borderless)
                Spacer()
                if saved > 0 && !derivedBody { Button("امسح", role: .destructive) { setValue(p, k, 0) }.font(Theme.font(TextSize.note)).buttonStyle(.borderless) }
            }
        }
        .alert("ملاحظة على \(criterionLabel(k))", isPresented: Binding(get: { noteKey == k }, set: { if !$0 { noteKey = nil } })) {
            TextField("ملاحظتك", text: $noteText)
            Button("حفظ") { saveNote(p, k, noteText); noteKey = nil }
            Button("إلغاء", role: .cancel) { noteKey = nil }
        }
    }

    func navRow(_ p: Performer, _ k: String) -> some View {
        HStack(spacing: 10) {
            Button { go(p, -1) } label: { Text("السابق").frame(maxWidth: .infinity) }.buttonStyle(.quiet).disabled(idx == 0)
            Button { go(p, +1) } label: { Text("تخطّي").frame(maxWidth: .infinity) }.buttonStyle(.quiet)
            Button { go(p, +1) } label: { Text(idx + 1 >= steps.count ? "الملخص" : "التالي").frame(maxWidth: .infinity) }
                .buttonStyle(.primary)
        }.font(Theme.font(TextSize.body, .semibold))
    }

    // MARK: الملخص

    func summary(_ p: Performer) -> some View {
        let s = start ?? RatingEntry(t: 0, source: .base, rating: 0)
        let changed = steps.filter { criterionOf(s, $0) != criterionValue(p, $0) && !($0 == "body" && !p.bodyValues.isEmpty && criterionOf(s, $0) == (p.criteriaValues["body"] ?? 0)) }
        return ScrollView {
            VStack(spacing: Space.section) {
                Block("الملخص") {
                    HStack(spacing: 20) {
                        VStack { Text("قبل").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted); Stars(value: s.rating, size: 16); Text(s.rating > 0 ? s.rating.formatted() : "—").font(Theme.font(TextSize.body, .semibold)) }
                        Image(systemName: "arrow.left").foregroundStyle(Theme.muted)
                        VStack { Text("الحين").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted); Stars(value: p.rating, size: 16); Text(p.rating > 0 ? p.rating.formatted() : "—").font(Theme.font(TextSize.body, .semibold)) }
                    }.frame(maxWidth: .infinity)
                    if p.ratingIsManual, let m = p.criteriaMean { Text("التقييم العام يدوي، ومتوسط معاييرها \(m.formatted())").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                    ConfidenceChip(conf: conf)
                }
                Block {
                    SectionHeader(title: changed.isEmpty ? "ما تغيّر شي" : "اللي تغيّر (\(changed.count))")
                    ForEach(changed, id: \.self) { k in
                        HStack {
                            Text(criterionLabel(k)).font(Theme.font(13.5))
                            Spacer()
                            Text("\(fmt(criterionOf(s, k))) ← \(fmt(criterionValue(p, k)))").font(Theme.font(13, .semibold)).environment(\.layoutDirection, .leftToRight)
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button { showSummary = false; idx = 0 } label: { Text("راجع المعايير").frame(maxWidth: .infinity) }.buttonStyle(.quiet)
                    Button {
                        model.clearResume(pid)
                        if let onFinish { onFinish() } else { dismiss() }
                    } label: { Text(onFinish == nil ? "تم" : "التالية").frame(maxWidth: .infinity) }.buttonStyle(.primary)
                }.font(Theme.font(TextSize.body, .semibold))
                if model.performer(pid)?.ratingHistory.count ?? 0 > 1 {
                    Button("تراجع عن آخر تعديل") { if model.undoLastRating(pid) { Haptic.tap() } }.font(Theme.font(13)).buttonStyle(.borderless)
                }
            }.padding(Space.page)
        }
    }

    func fmt(_ v: Double) -> String { v > 0 ? v.formatted() : "—" }

    // MARK: الأفعال

    func criterionOf(_ e: RatingEntry, _ k: String) -> Double { e.criteria[k] ?? e.body[k] ?? 0 }

    func setValue(_ p: Performer, _ k: String, _ v: Double) {
        let src: RatingSource = onFinish != nil ? .session : .detail
        if isBodyDetail(k) {
            var b = p.bodyValues; b[k] = v > 0 ? v : nil
            model.applyRating(p, RatingChange(body: b), source: src)
        } else {
            var c = p.criteriaValues; c[k] = v > 0 ? v : nil
            model.applyRating(p, RatingChange(criteria: c), source: src)
        }
        ratedNow.insert(k)
        if v > 0 { Haptic.success() }
        if v > 0, settings.autoNext {
            Task { try? await Task.sleep(nanoseconds: 450_000_000); if let cur = model.performer(pid), steps[safe: idx] == k { go(cur, +1) } }
        }
    }

    func saveNote(_ p: Performer, _ k: String, _ t: String) {
        var n = p.criterionNotes; n[k] = t
        model.applyRating(p, RatingChange(notes: n), source: onFinish != nil ? .session : .detail)
    }

    func go(_ p: Performer, _ d: Int) {
        let n = idx + d
        if n >= steps.count { withAnimation { showSummary = true }; return }
        guard n >= 0 else { return }
        withAnimation(.snappy) { idx = n }
        saveResume(steps[n])
    }

    func saveResume(_ k: String) {
        guard only == nil else { return }
        var o = model.store.kv("rt_resume")?.object ?? [:]
        o[pid] = .string(k)
        if o.count > 200 { o = Dictionary(uniqueKeysWithValues: o.filter { $0.key != pid }.prefix(199).map { ($0.key, $0.value) } + [(pid, .string(k))]) }
        try? model.store.setKV("rt_resume", .object(o))
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension AppModel {
    func clearResume(_ pid: String) {
        guard var o = store.kv("rt_resume")?.object, o[pid] != nil else { return }
        o[pid] = nil; try? store.setKV("rt_resume", .object(o))
    }
    /// كل المقارنات المحفوظة.
    var ratingComparisons: [Comparison] { comparisons(store.kv("rt_cmp")) }
    /// نفسها بالخلفية (للصفحات اللي تتحدث كثير).
    func ratingConfidenceAsync(_ p: Performer) async -> RatingConfidence {
        let cmp = ratingComparisons, ps = performers, ws = works
        return await Task.detached(priority: .userInitiated) {
            let mine = ws.filter { g in g.who.contains { $0.id == p.id } }
            let n = cmp.filter { $0.a == p.id || $0.b == p.id }.count
            let contra = n >= 3 ? contradictions(cmp, ratings: Dictionary(ps.map { ($0.id, $0.rating) }, uniquingKeysWith: { a, _ in a }))[p.id] != nil : false
            return ratingConfidenceScore(p, works: mine, comparisons: n, contradiction: contra)
        }.value
    }
    /// درجة الثقة لممثلة (مع المقارنات والتناقض).
    func ratingConfidence(_ p: Performer) -> RatingConfidence {
        let cmp = ratingComparisons
        let n = cmp.filter { $0.a == p.id || $0.b == p.id }.count
        let contra = n >= 3 ? contradictions(cmp, ratings: Dictionary(performers.map { ($0.id, $0.rating) }, uniquingKeysWith: { a, _ in a }))[p.id] != nil : false
        return ratingConfidenceScore(p, works: works, comparisons: n, contradiction: contra)
    }
}

/// شارة الثقة مع شرح الأسباب لما تضغط.
struct ConfidenceChip: View {
    let conf: RatingConfidence
    @State private var open = false
    var color: Color { conf.score >= 75 ? Theme.ok : conf.score >= 50 ? Theme.gold : Theme.rose }
    var body: some View {
        Button { open.toggle() } label: {
            TagBadge(text: "الثقة \(conf.score)%، \(conf.level)", icon: "info.circle", tint: color)
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 8) {
                Text("ليش الثقة \(conf.score)%؟").font(Theme.display(17))
                if conf.reasons.isEmpty { Text("تقييمك كامل وحديث ومتسق.").font(Theme.font(13)) }
                ForEach(conf.reasons, id: \.self) { r in Label(r, systemImage: "circle.fill").font(Theme.font(13)).labelStyle(DotLabel()) }
                Text("الثقة ما تغيّر نجومها، بس توضح كم تقييمك مبني على بيانات.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            .padding(Space.page).frame(minWidth: 260).presentationCompactAdaptation(.popover)
        }
    }
}

struct DotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) { Circle().frame(width: 5, height: 5).foregroundStyle(Theme.muted); configuration.title }
    }
}

/// نجوم كبيرة بأنصاف (ضغط على نص النجمة = نص).
struct BigStarPicker: View {
    let value: Double; let onChange: (Double) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: value - Double(i) >= 1 ? "star.fill" : value - Double(i) >= 0.5 ? "star.leadinghalf.filled" : "star")
                    .font(.system(size: 38)).foregroundStyle(Theme.gold)
                    .contentTransition(.symbolEffect(.replace)).animation(.snappy, value: value)
                    .overlay(HStack(spacing: 0) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { Haptic.select(); onChange(Double(i) + 0.5) }
                        Color.clear.contentShape(Rectangle()).onTapGesture { Haptic.select(); onChange(Double(i) + 1) }
                    })
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel("التقييم \(value.formatted()) من 5")
        .accessibilityAdjustableAction { d in
            switch d { case .increment: onChange(min(5, value + 0.5)); case .decrement: onChange(max(0, value - 0.5)); @unknown default: break }
        }
    }
}

// MARK: - معرض المعيار

struct CriterionGalleryView: View {
    @Environment(AppModel.self) private var model
    let p: Performer
    let criterion: String
    let next: String?
    /// معايير الصفحة كلها (صورها تتوزع بينها).
    let among: [String]
    @Binding var showReview: Bool

    @State private var page = 0
    @State private var tab = 0
    @State private var paused = false
    @State private var viewed: Set<String> = []
    @State private var full: Int?
    @State private var info: GalleryPick?
    /// الصورة المعروضة (تبقى نفسها لو تغيّر ترتيب المعرض)، وهل نعرضها كاملة بدل التقريب على منطقة المعيار.
    @State private var current: String?
    @State private var whole = false
    private var engine: RatingMediaEngine { RatingMediaEngine.shared }

    var body: some View {
        let st = engine.settings(model)
        let g = engine.gallery(p, criterion: criterion, among: among, model: model)
        let photos = g.photos, videos = g.videos
        VStack(spacing: 8) {
            if !videos.isEmpty {
                WordTabs(selection: $tab, items: [(0, "الصور (\(photos.count))"), (1, "المقاطع (\(videos.count))")])
            }
            if tab == 1 && !videos.isEmpty {
                VideoPane(videos: videos, settings: st)
            } else if photos.isEmpty {
                ZStack {
                    RoundedRectangle(cornerRadius: Radius.m).fill(Theme.surface)
                    VStack(spacing: 8) {
                        if g.pendingAnalysis > 0 || engine.collecting.contains(p.id) { ProgressView(); Text("أجمع الصور وأفحص اللي يناسب «\(criterionLabel(criterion))»…").font(Theme.font(13)) }
                        else { Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30)).foregroundStyle(Theme.muted); Text("ما لقيت صور تناسب هذا المعيار").font(Theme.font(13)) }
                        Text("تقدر تقيّمه بدون صور").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                }.frame(height: 220)
            } else {
                photoPager(photos, st)
                controls(photos, st)
            }
            if engine.sourcesUnreachable(p) {
                Label("ما قدرت أوصل لـ StashDB وThePornDB (غالبًا محجوبة بدون VPN). أعرض صور مكتبتك المحفوظة بس، وأرجع أحاول بعد شوي.", systemImage: "wifi.exclamationmark")
                    .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
            let note = galleryNote(g, settings: st)
            if !note.isEmpty { Text(note).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading) }
            if !g.review.isEmpty {
                Button { showReview = true } label: { Label("مراجع تحتاج مراجعة (\(g.review.count))", systemImage: "questionmark.square.dashed").font(Theme.font(TextSize.note)) }.buttonStyle(.borderless).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: photos.map(\.id) + videos.map(\.id), initial: true) { _, ids in
            engine.hold(p.id, criterion: criterion, ids)
            let l = photos.map(\.id)
            if let c = current, let i = l.firstIndex(of: c) { if i != page { page = i } } else if page >= l.count { page = 0 }
            look(photos)
        }
        .onChange(of: page) { _, _ in look(photos) }
        .task(id: "\(p.id)|\(criterion)|\(engine.netEpoch)") {
            // المصادر تتجمع بالخلفية؛ صور مكتبتك تنفحص بدون ما نستنى النت (بدون VPN ممكن المصادر تتأخر لين تفشل)
            let prep = Task { await engine.prepare(p, model: model) }
            if engine.needsFlags(p.id) { await engine.refreshFlags(p, model: model) }
            await engine.analyze(p, criterion: criterion, model: model)
            await prep.value
            await engine.analyze(p, criterion: criterion, model: model)
            // أول صورتين من المعيار اللي بعده جاهزة قبل ما توصله
            if st.prefetch, let next, !Task.isCancelled, let cur = model.performer(p.id) {
                for x in engine.gallery(cur, criterion: next, among: among, model: model).photos.prefix(2) { _ = await ImageLoader.load(x.item.url, px: 1500, store: model.store, priority: .low) }
            }
            // مصدر فشل: نعيد المحاولة وأنت على الصفحة (كل مصدر له مهلته)
            while !Task.isCancelled, engine.needsRetry(p) {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { return }
                await engine.prepare(p, model: model)
                await engine.analyze(p, criterion: criterion, model: model)
            }
        }
        .onDisappear { engine.markSeen(Array(viewed), pid: p.id, model: model) }
        .fullScreenCover(item: Binding(get: { full.map { FullIdx(i: $0) } }, set: { full = $0?.i })) { f in
            RatingPhotoViewer(photos: photos, start: f.i).environment(model)
        }
        .sheet(item: $info) { x in MediaInfoSheet(pick: x).presentationDetents([.medium]) }
    }

    func look(_ photos: [GalleryPick]) {
        current = photos[safe: page]?.id
        if let current { viewed.insert(current) }
    }

    struct FullIdx: Identifiable { let i: Int; var id: Int { i } }

    func photoPager(_ photos: [GalleryPick], _ st: RatingSettings) -> some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $page) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { i, x in
                    Group {
                        if abs(i - page) > 1 { Color.black }
                        else if let box = x.focus, !whole { RegionPhoto(ref: x.item.url, box: box) }
                        else { PhotoView(ref: x.item.url, fit: true, trusted: true).background(Color.black) }
                    }
                    .tag(i)
                    .onTapGesture { full = i }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 440)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .animation(.easeInOut(duration: 0.35), value: page)
            HStack(spacing: 8) {
                if photos[safe: page]?.pinned == true { Image(systemName: "pin.fill").foregroundStyle(Theme.muted) }
                if st.showSource, let x = photos[safe: page] { Text(x.item.date.isEmpty ? x.item.sourceLabel : x.item.sourceLabel + "، " + String(x.item.date.prefix(7))).lineLimit(1) }
                Spacer()
                Text("\(min(page + 1, photos.count))/\(photos.count)").environment(\.layoutDirection, .leftToRight)
                if photos[safe: page]?.focus != nil {
                    Button { withAnimation(.snappy) { whole.toggle() } } label: { Text(whole ? "قرّب" : "كاملة") }.buttonStyle(.plain)
                        .accessibilityLabel(whole ? "قرّب على \(criterionLabel(criterion))" : "اعرض الصورة كاملة")
                }
                if st.slideSeconds > 0 {
                    Button { paused.toggle() } label: { Image(systemName: paused ? "play.fill" : "pause.fill") }.buttonStyle(.plain)
                }
            }
            .font(Theme.font(12, .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.45), in: Capsule()).padding(10)
        }
        .task(id: "\(page)|\(paused)|\(photos.count)|\(st.slideSeconds)") {
            guard st.slideSeconds > 0, !paused, photos.count > 1 else { return }
            // الصورة اللي بعدها تتحمّل قبل ما نخفي الحالية
            if let nx = photos[safe: (page + 1) % photos.count] { _ = await ImageLoader.load(nx.item.url, px: 1500, store: model.store, priority: .low) }
            try? await Task.sleep(nanoseconds: UInt64(st.slideSeconds * 1_000_000_000))
            if Task.isCancelled { return }
            page = (page + 1) % photos.count
        }
    }

    func controls(_ photos: [GalleryPick], _ st: RatingSettings) -> some View {
        let cur = photos[safe: page]
        return HStack(spacing: 8) {
            Button {
                engine.markSeen(photos.map(\.item.id), pid: p.id, model: model)
                current = nil; page = 0; Haptic.tap()
                if !engine.reshuffle(p, criterion: criterion, among: among, model: model) { model.toast = "ما فيه صور غيرها تناسب هذا المعيار" }
            } label: { Label("غيّر الصور", systemImage: "arrow.triangle.2.circlepath") }
            if let cur {
                if cur.pinned {
                    Button { engine.unpin(cur.item, criterion: criterion, p, model: model) } label: { Label("ألغِ التثبيت", systemImage: "pin.slash") }
                } else {
                    Button { engine.pin(cur.item, criterion: criterion, p, model: model); Haptic.success() } label: { Label("ثبّت", systemImage: "pin") }
                }
                Menu {
                    ForEach(MediaFeedbackKind.allCases, id: \.self) { k in
                        Button(k.label, role: k == .notHer || k == .never ? .destructive : nil) {
                            let ids = engine.exclude(cur.item, k, criterion: criterion, p, model: model)
                            model.flash("انستبعدت: \(k.label)") { engine.restore(ids, p, model: model) }
                        }
                    }
                } label: { Label("استبعد", systemImage: "eye.slash") }
                Button { info = cur } label: { Image(systemName: "info.circle") }
            }
            Spacer()
            Menu {
                Button("حدّث المعرض من المصادر") { Task { await engine.prepare(p, model: model, force: true); await engine.refreshFlags(p, model: model); await engine.analyze(p, criterion: criterion, model: model) } }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .font(Theme.font(TextSize.note)).labelStyle(.titleAndIcon).buttonStyle(.quiet).controlSize(.small)
    }
}

/// الصورة مقرّبة على منطقة المعيار (والمنطقة كاملة داخل الإطار).
struct RegionPhoto: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let ref: String; let box: MediaBox
    @State private var img: UIImage?
    @State private var failed = false
    var body: some View {
        GeometryReader { geo in
            if let img {
                let w = Double(img.size.width), h = Double(img.size.height)
                // 1.2 نقطة لكل بكسل كحد: أكثر من كذا تتشوش
                let c = cropPlacement(imageW: w, imageH: h, frameW: Double(geo.size.width), frameH: Double(geo.size.height), box: box, maxScale: 1.2 * Double(img.scale))
                Image(uiImage: img).resizable()
                    .frame(width: CGFloat(w * c.scale), height: CGFloat(h * c.scale))
                    .offset(x: CGFloat(c.x), y: CGFloat(c.y))
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
                    .environment(\.layoutDirection, .leftToRight)
            } else {
                ZStack {
                    if failed { Image(systemName: "photo").font(.system(size: 26)).foregroundStyle(Theme.muted) } else { ProgressView() }
                }.frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .background(Color.black)
        .contentShape(Rectangle())
        .task(id: "\(ref)|\(phase == .active)") {
            guard img == nil else { return }
            failed = false
            let got = await ImageLoader.load(ref, px: 1500, store: model.store)
            if Task.isCancelled { return }
            img = got; failed = got == nil
        }
    }
}

/// عارض صور المعرض: ملء الشاشة، تكبير بإصبعين، والحجم الأصلي.
struct RatingPhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let photos: [GalleryPick]; let start: Int
    @State private var i = 0
    @State private var scale: CGFloat = 1
    @State private var whole = true
    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $i) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { k, x in
                    Group { if abs(k - i) <= 1 { PhotoView(ref: x.item.url, fit: whole, trusted: true) } else { Color.black } }
                        .scaleEffect(scale)
                        .gesture(MagnificationGesture().onChanged { scale = max(1, min(5, $0)) }.onEnded { _ in if scale < 1.1 { withAnimation { scale = 1 } } })
                        .onTapGesture(count: 2) { withAnimation { scale = scale > 1 ? 1 : 2.5 } }
                        .tag(k)
                }
            }.tabViewStyle(.page(indexDisplayMode: .never))
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").padding(12).background(.ultraThinMaterial, in: Circle()) }
                Spacer()
                VStack(spacing: 2) {
                    Text("\(min(i + 1, photos.count))/\(photos.count)").font(Theme.font(13, .semibold))
                    if let x = photos[safe: i] { Text(x.item.origin.isEmpty ? x.item.sourceLabel : x.item.origin).font(Theme.font(TextSize.note)).lineLimit(1) }
                }.foregroundStyle(.white)
                Spacer()
                Button { whole.toggle(); scale = 1 } label: { Image(systemName: whole ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left").padding(12).background(.ultraThinMaterial, in: Circle()) }
            }.padding()
        }
        .onAppear { i = start }
        .onChange(of: i) { _, _ in scale = 1 }
    }
}

struct MediaInfoSheet: View {
    let pick: GalleryPick
    var body: some View {
        ThemedList {
            PageSection("المصدر") {
                Text(pick.item.origin.isEmpty ? pick.item.sourceLabel : pick.item.origin)
                if !pick.item.date.isEmpty { LabeledContent("التاريخ", value: pick.item.date) }
                if !pick.item.title.isEmpty { LabeledContent("العنوان", value: pick.item.title) }
                if !pick.item.types.isEmpty { LabeledContent("تصنيف المصدر", value: pick.item.types.joined(separator: "، ")) }
                if pick.pinned { Label("مثبتة في هذا المعيار", systemImage: "pin.fill") }
            }
            if let a = pick.analysis {
                PageSection("تحليل الجهاز (ترتيب وجودة بس)") {
                    LabeledContent("الإطار", value: ["face": "وجه", "half": "نص جسم", "full": "جسم كامل", "none": "—"][a.frame] ?? a.frame)
                    LabeledContent("الوجوه", value: "\(a.faces)")
                    if a.view != "-" { LabeledContent("اتجاه الجسم", value: ["front": "أمامي", "side": "جانبي", "back": "خلفي"][a.view] ?? a.view) }
                    if a.yaw != "-" { LabeledContent("زاوية الوجه", value: ["F": "أمامي", "T": "ثلاثة أرباع", "P": "جانبي"][a.yaw] ?? a.yaw) }
                    LabeledContent("الدقة", value: "\(a.w)×\(a.h)")
                    LabeledContent("الوضوح", value: a.blurry ? "مغبّشة" : "واضحة")
                    LabeledContent("الإضاءة", value: a.dark ? "معتمة" : a.blownOut ? "قوية زيادة" : "مناسبة")
                }
            }
        }
    }
}

// MARK: - المقاطع

struct VideoPane: View {
    let videos: [GalleryPick]
    let settings: RatingSettings
    @State private var i = 0
    var body: some View {
        VStack(spacing: 8) {
            if let v = videos[safe: i] {
                Group {
                    if v.item.kind == .youtube, let id = v.item.id.split(separator: ":").last.map(String.init) {
                        YouTubeEmbed(videoId: id, autoplay: settings.autoplay, muted: settings.muted)
                    } else if let u = URL(string: v.item.url) {
                        TrailerPlayer(url: u, autoplay: settings.autoplay, muted: settings.muted)
                    }
                }
                .id(v.id)   // مشغّل واحد بس، ويتبدّل مع المقطع
                .frame(height: 260).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)).background(Color.black, in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text(v.item.title.isEmpty ? v.item.sourceLabel : v.item.title).font(Theme.font(13, .semibold)).lineLimit(2)
                    Text([v.item.origin, v.item.duration > 0 ? durationText(v.item.duration) : "", v.item.date].filter { !$0.isEmpty }.joined(separator: "، "))
                        .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Button { i = max(0, i - 1) } label: { Label("السابق", systemImage: "chevron.right") }.disabled(i == 0)
                    Spacer()
                    Text("\(i + 1)/\(videos.count)").font(Theme.font(TextSize.note)).environment(\.layoutDirection, .leftToRight)
                    Spacer()
                    Button { i = min(videos.count - 1, i + 1) } label: { Label("التالي", systemImage: "chevron.left") }.disabled(i + 1 >= videos.count)
                }.buttonStyle(.quiet).controlSize(.small).font(Theme.font(TextSize.note))
            }
        }
        .onChange(of: videos.map(\.id)) { _, l in if i >= l.count { i = 0 } }
    }
    func durationText(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
}

/// معاينة عمل (AVPlayer) — تنوقف أول ما تطلع من الصفحة.
struct TrailerPlayer: View {
    let url: URL; let autoplay: Bool; let muted: Bool
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                let p = AVPlayer(url: url); p.isMuted = muted
                player = p
                if autoplay { p.play() }
            }
            .onDisappear { player?.pause(); player?.replaceCurrentItem(with: nil); player = nil }
    }
}

/// مشغّل يوتيوب الرسمي (تضمين) داخل التطبيق.
struct YouTubeEmbed: UIViewRepresentable {
    let videoId: String; let autoplay: Bool; let muted: Bool
    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = autoplay ? [] : .all
        let w = WKWebView(frame: .zero, configuration: c)
        w.isOpaque = false; w.backgroundColor = .black; w.scrollView.isScrollEnabled = false
        let q = "playsinline=1&rel=0&modestbranding=1" + (autoplay ? "&autoplay=1" : "") + (muted ? "&mute=1" : "")
        if let u = URL(string: "https://www.youtube-nocookie.com/embed/\(videoId)?\(q)") {
            var r = URLRequest(url: u)
            // يوتيوب يطلب من التطبيقات تعرّف نفسها، وبدونها يطلع «خطأ 153» بدل المقطع
            r.setValue("https://" + (Bundle.main.bundleIdentifier ?? "app").lowercased(), forHTTPHeaderField: "Referer")
            w.load(r)
        }
        return w
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: ()) { uiView.stopLoading(); uiView.loadHTMLString("", baseURL: nil) }
}

// MARK: - مراجع تحتاج مراجعة

struct MediaReviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let p: Performer
    private var engine: RatingMediaEngine { RatingMediaEngine.shared }
    var body: some View {
        let _ = engine.revision
        let cur = model.performer(p.id) ?? p
        let fb = cur.mediaFeedback
        let st = engine.settings(model), subj = MediaSubject(cur)
        // حماية العمر تنطبق هنا بعد: اللي عمرها وقته ما يثبت إنه 18+ ما يطلع أصلًا
        let items: [MediaItem] = engine.items(cur).filter { m in
            guard !m.verified, !fb.confirmed.contains(m.id), fb.excluded[m.id] == nil else { return false }
            let r = hardReject(m, subj, fb, criterion: "", settings: st)
            return r == nil || r == .identity
        }
        NavigationStack {
            ThemedList {
                Section {
                    Text("مراجع ما قدرنا نتأكد إنها لها (مثلًا الاسم يطابق بس). حماية العمر تنطبق عليها بعد التأكيد.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
                ForEach(items) { m in
                    HStack(spacing: 12) {
                        PhotoView(ref: m.thumb.isEmpty ? m.url : m.thumb, trusted: true).frame(width: 70, height: 88).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(m.title.isEmpty ? m.sourceLabel : m.title).font(Theme.font(13)).lineLimit(2)
                            Text(m.origin).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
                            HStack {
                                Button("هذي لها") { engine.confirm(m.id, cur, model: model) }.buttonStyle(.quiet).tint(Theme.ok)
                                Button("مو لها") { engine.exclude(m, .notHer, criterion: "", cur, model: model) }.buttonStyle(.quiet).tint(Theme.rose)
                            }.controlSize(.small).font(Theme.font(TextSize.note))
                        }
                    }
                }
                if items.isEmpty { Text("ما فيه مراجع تحتاج مراجعة").foregroundStyle(Theme.muted) }
            }
            .navigationTitle("مراجع تحتاج مراجعة").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
    }
}
