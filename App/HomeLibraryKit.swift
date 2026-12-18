import SwiftUI
import FavCore

// الرئيسية والمكتبة: الصور الحيّة (تتبدّل صور الممثلة بتلاشي ناعم) و«اختيار اليوم».

// MARK: - الصور الحيّة

extension EnvironmentValues {
    /// true وقت تمرير الشبكة: الصور الحيّة تثبت على آخر صورة لين يهدأ التمرير.
    @Entry var livePhotosPaused = false
}

extension View {
    /// يوقف الصور الحيّة داخل هذا التمرير ما دام يتحرك (iOS 18+؛ على 17 تكمل عادي).
    func pausesLivePhotosWhileScrolling() -> some View { modifier(LivePhotoScrollPause()) }
}

private struct LivePhotoScrollPause: ViewModifier {
    @State private var moving = false
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, phase in
                    let m = phase.isScrolling
                    if m != moving { moving = m }
                }
                .environment(\.livePhotosPaused, moving)
        } else {
            content
        }
    }
}

/// صورة ممثلة تمر على صورها (حتى 8) كل [interval] ثانية بتلاشي ناعم.
/// - الغلاف يُرسم عبر PhotoView (نفس القص حول الوجه، وزر السماح للمصادر غير الموثوقة).
/// - تشتغل بس وهي على الشاشة (الشبكة الكسولة تشيل البطاقات اللي برّا)، والتطبيق قدّام، وبدون «تقليل الحركة»،
///   وما دام التمرير هادي. الصورة الجاية تنفك قبل موعدها، فالتبديل ما ينتظر.
/// - كل بطاقة تمسك صورتين فقط (الظاهرة + الداخلة)، والباقي في ذاكرة Nuke المحدودة.
struct LivePortrait: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.livePhotosPaused) private var paused
    let p: Performer
    var enabled = true
    var interval: Double = 1.0
    var smart = false

    private struct Frame: Equatable {
        let ref: String
        let image: UIImage
        let focus: UnitPoint
        static func == (a: Frame, b: Frame) -> Bool { a.ref == b.ref }
    }
    private struct RunKey: Hashable { let id: String; let refs: [String]; let px: CGFloat; let running: Bool }

    @State private var back: Frame?
    @State private var front: Frame?
    @State private var cursor = 0

    /// صور الجهاز والمصادر الموثوقة فقط (غيرها يحتاج إذنك من PhotoView أول).
    private var refs: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for r in p.photos where out.count < 8 && seen.insert(r).inserted {
            if r.hasPrefix("file:") { out.append(r); continue }
            if r.hasPrefix("https://"), let u = URL(string: r), PhotoView.isTrusted(u) { out.append(r) }
        }
        return out
    }

    var body: some View {
        let list = refs
        let running = enabled && list.count > 1 && !reduceMotion && !paused && scenePhase == .active
        GeometryReader { geo in
            let px = ImageLoader.bucket(max(geo.size.width, geo.size.height) * scale, fit: false)
            ZStack {
                PhotoView(ref: p.cover, smart: smart)
                if let back { picture(back, geo.size).id(back.ref).transition(.identity) }
                if let front {
                    picture(front, geo.size).id(front.ref)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task(id: RunKey(id: p.id, refs: list, px: px, running: running)) {
                guard running else { return }
                await cycle(list, px: px)
            }
        }
        .clipped()
        .onChange(of: p.cover) { _, _ in reset() }
        .onChange(of: enabled) { _, on in if !on { reset() } }
        .onChange(of: reduceMotion) { _, on in if on { reset() } }
    }

    private func reset() { back = nil; front = nil; cursor = 0 }

    @MainActor private func cycle(_ list: [String], px: CGFloat) async {
        // تفاوت بسيط بين البطاقات حتى ما تتبدّل الشاشة كلها بنفس اللحظة
        let stagger = Double(abs(p.id.hashValue % 500)) / 1000
        var due = ContinuousClock.now.advanced(by: .milliseconds(Int((interval + stagger) * 1000)))
        while !Task.isCancelled {
            let i = (cursor + 1) % list.count
            let ref = list[i]
            var image = ImageLoader.cached(ref, px: px, store: model.store)
            if image == nil { image = await ImageLoader.load(ref, px: px, store: model.store, priority: .low) }
            var focus = UnitPoint(x: 0.5, y: 0.3)
            if let image, let f = await FaceFocus.focus(ref, image) { focus = f }
            do { try await Task.sleep(until: due, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            due = ContinuousClock.now.advanced(by: .milliseconds(Int(interval * 1000)))
            cursor = i
            guard let image else { continue }   // ما وصلت (أو انحذفت): نكمل للي بعدها
            let next = Frame(ref: ref, image: image, focus: focus)
            withAnimation(.easeInOut(duration: min(0.45, interval * 0.5))) {
                back = front
                front = next
            }
        }
    }

    /// تعبئة الإطار مع إبقاء الوجه في الوسط قدر الإمكان (نفس قص PhotoView).
    private func picture(_ f: Frame, _ size: CGSize) -> some View {
        let iw = max(f.image.size.width, 1), ih = max(f.image.size.height, 1)
        let s = max(size.width / iw, size.height / ih)
        let w = iw * s, h = ih * s
        let ox = min(0, max(size.width - w, size.width / 2 - f.focus.x * w))
        let oy = min(0, max(size.height - h, size.height / 2 - f.focus.y * h))
        return Image(uiImage: f.image).resizable().frame(width: w, height: h)
            .offset(x: ox, y: oy)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .environment(\.layoutDirection, .leftToRight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - اختيار اليوم

/// عمل واحد لليوم بسببه: من «للمشاهدة»، ثم الجديد لمفضلاتك، ثم ما فاتك من الأعلى تقييمًا.
/// ثابت طول اليوم، و«غيره» يقلب للي بعده. يكتب مفتاحه في [shown] حتى ما يتكرر في رفوف الرئيسية.
struct HomeSpotlight: View {
    @Environment(AppModel.self) private var model
    @Binding var shown: String?
    @State private var pool: [(g: FavCore.WorkGroup, why: String)] = []
    @State private var skip = 0

    var body: some View {
        Group {
            if !pool.isEmpty {
                let day = Int(Date().timeIntervalSince1970 / 86400)
                let it = pool[(day + skip) % pool.count]
                card(it.g, it.why)
                    .onAppear { shown = it.g.key }
                    .onChange(of: it.g.key) { _, k in shown = k }
            }
        }
        .task(id: model.revision) { await rebuild() }
        .onChange(of: model.derived.today.fresh.count) { _, _ in Task { await rebuild() } }
    }

    @MainActor private func rebuild() async {
        let works = model.works
        let fresh = model.derived.today.fresh.map { ($0.g, $0.why) }
        let missed = model.derived.today.missed.map { ($0.g, $0.why.first ?? "") }
        let built = await Task.detached(priority: .utility) { () -> [(g: FavCore.WorkGroup, why: String)] in
            func ok(_ g: FavCore.WorkGroup) -> Bool { !g.seen && !g.isUpcoming() && !g.who.isEmpty && !g.who.contains(where: \.isMinor) }
            var out: [(g: FavCore.WorkGroup, why: String)] = []
            var keys = Set<String>()
            func add(_ g: FavCore.WorkGroup, _ why: String) { if ok(g), keys.insert(g.key).inserted { out.append((g, why)) } }
            for g in works.filter({ $0.q && ok($0) }).sorted(by: { $0.date > $1.date }).prefix(5) { add(g, "من قائمة المشاهدة") }
            for f in fresh.prefix(5) { add(f.0, f.1.isEmpty ? "جديد لمفضلاتك" : "جديد · " + f.1) }
            for m in missed.prefix(5) { add(m.0, m.1.isEmpty ? "فاتك" : "فاتك · " + m.1) }
            return out
        }.value
        guard !Task.isCancelled else { return }
        let keep = shown
        pool = built
        if let keep, let i = built.firstIndex(where: { $0.g.key == keep }) {
            let day = Int(Date().timeIntervalSince1970 / 86400)
            skip = ((i - day) % max(1, built.count) + built.count) % max(1, built.count)
        }
        if built.isEmpty { shown = nil }
    }

    private func card(_ g: FavCore.WorkGroup, _ why: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("اختيار اليوم").font(Theme.font(19, .bold))
                Spacer()
                if pool.count > 1 {
                    Button { withAnimation(.snappy) { skip += 1 }; Haptic.select() } label: {
                        Label("غيره", systemImage: "shuffle").font(Theme.font(13, .semibold))
                    }.foregroundStyle(Theme.gold).accessibilityIdentifier("home.spotlight.next")
                }
            }
            NavigationLink(value: Route.work(g.key)) {
                ZStack(alignment: .bottomLeading) {
                    PhotoView(ref: g.p, whole: true)
                    LinearGradient(colors: [.clear, .black.opacity(0.2), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(why).font(Theme.font(11.5, .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Theme.gold, in: Capsule()).lineLimit(1)
                        Text(g.t.isEmpty ? "بدون عنوان" : g.t).font(Theme.font(17, .bold)).foregroundStyle(.white).lineLimit(2)
                        Text([g.who.prefix(2).map(\.name).joined(separator: "، "), g.s, String(g.date.prefix(10))].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Theme.font(12)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    }.padding(12)
                }
                .frame(height: 196).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .id(g.key).transition(.opacity)
            }
            .buttonStyle(PressScale())
            .workMenu(g)
        }
        .padding(.horizontal, 16)
    }
}
