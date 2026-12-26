import SwiftUI
import FavCore

// «خريطة اللي اشتغلوا مع بعض»: نقاط بصورهن وخطوط بعدد أعمالهن. التوزيع في FavCore/StarMap.swift برا خيط الواجهة، والرسم Canvas واحد.

struct StarMapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// خريطة ممثلة وحدة واللي حولها.
    var focus: String? = nil
    @State private var map: StarMap?
    @State private var pairs: [Pairing] = []
    @State private var minWorks = 1
    @State private var asList = false
    @State private var faces: [String: Image] = [:]
    @State private var scale: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var drag = CGSize.zero
    @State private var picked: Int?
    @State private var line: StarMap.Edge?

    private struct Key: Hashable { let rev: Int, min: Int }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Group {
                if let map {
                    if map.nodes.isEmpty { empty }
                    else if asList || voiceOver { list }
                    else { canvas(map).overlay(alignment: .bottom) { panel(map) } }
                } else { VStack(spacing: Space.m) { ProgressView(); Text("أرتّب الخريطة…").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }
        .themedScreen()
        .pageTitle(focus.flatMap { model.performer($0)?.name } ?? "خريطة الثنائيات").navigationBarTitleDisplayMode(.inline)
        .task(id: Key(rev: model.tasteRevision, min: minWorks)) { await build() }
        .task(id: map?.nodes.map(\.id)) { await loadFaces() }
    }

    private var bar: some View {
        ChipRow {
            Button { Haptic.select(); asList.toggle() } label: { MenuChip(text: asList ? "خريطة" : "قائمة", icon: asList ? "point.3.connected.trianglepath.dotted" : "list.bullet", chevron: false) }.buttonStyle(PressScale())
            Menu {
                Picker("كم عمل", selection: $minWorks) { ForEach([1, 2, 3, 5], id: \.self) { Text(Self.least($0)).tag($0) } }
            } label: { MenuChip(text: Self.least(minWorks), on: minWorks > 1) }
        }
    }
    private static func least(_ n: Int) -> String { n == 1 ? "أي عدد أعمال" : n == 2 ? "عملين وأكثر" : "\(n) أعمال وأكثر" }
    private var empty: some View {
        EmptyStateView(icon: "point.3.connected.trianglepath.dotted", title: "ما فيه أحد اشتغل مع بعض هنا", message: minWorks > 1 ? "جرّب حد أقل من الأعمال." : "تطلع لمن يكون في مكتبتك عمل فيه ممثلتين وأكثر.",
                       actionTitle: minWorks > 1 ? "اعرض الكل" : nil) { minWorks = 1 }
    }

    private func build() async {
        let works = model.works, n = minWorks, f = focus, old = map?.places ?? [:]
        let work = Task.detached(priority: .userInitiated) { () -> (StarMap, [Pairing])? in
            let all = pairings(works, minCount: n), m = StarMap(all, min: n, focus: f)
            guard let done = m.laidOut(start: old, cancelled: { Task.isCancelled }) else { return nil }
            return (done, f.map { id in all.filter { $0.a.id == id || $0.b.id == id } } ?? all)
        }
        guard let r = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() }), !Task.isCancelled else { return }
        picked = nil; line = nil
        withAnimation(reduceMotion || map == nil ? nil : .snappy) { map = r.0 }
        pairs = r.1
    }
    /// صور صغيرة تجي ورا بعض؛ الخريطة تنرسم قبلها بحروفهن.
    private func loadFaces() async {
        for n in map?.nodes ?? [] where faces[n.id] == nil {
            guard let p = model.performer(n.id), !p.cover.isEmpty else { continue }
            if p.cover.hasPrefix("https://"), !(URL(string: p.cover).map(PhotoView.isTrusted) ?? false) { continue }
            guard let img = await ImageLoader.load(p.cover, px: 160, store: model.store, priority: .low) else { continue }
            if Task.isCancelled { return }
            let f = await FaceFocus.focus(p.cover, img)
            faces[n.id] = Image(uiImage: Self.round(img, f ?? .center))
        }
    }
    /// دائرة حول الوجه بحجم النقطة: الرسم مع كل حركة ما يقص ولا يصغّر.
    private static func round(_ img: UIImage, _ f: UnitPoint) -> UIImage {
        let side: CGFloat = 48, s = side / max(1, min(img.size.width, img.size.height)), w = img.size.width * s, h = img.size.height * s
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).addClip()
            img.draw(in: CGRect(x: min(0, max(side - w, side / 2 - f.x * w)), y: min(0, max(side - h, side / 2 - f.y * h)), width: w, height: h))
        }
    }

    // MARK: الرسم

    /// مكان نقطة على الشاشة بعد التكبير والسحب.
    private func place(_ n: StarMap.Node, _ size: CGSize) -> CGPoint {
        let k = scale * pinch, side = min(size.width, size.height * 0.85) - 56
        return CGPoint(x: size.width / 2 + (CGFloat(n.x) - 0.5) * side * k + offset.width + drag.width,
                       y: size.height * 0.45 + (CGFloat(n.y) - 0.5) * min(side * 1.5, size.height * 0.72) * k + offset.height + drag.height)
    }
    /// كل ما زادت النقاط صغرت، عشان الخطوط تبان بينها.
    private func radius(_ n: StarMap.Node) -> CGFloat {
        let many = (map?.nodes.count ?? 0) > 35
        return (n.fav ? (many ? 13 : 17) : (many ? 10 : 13)) * min(1.8, max(0.8, (scale * pinch).squareRoot()))
    }

    private func canvas(_ m: StarMap) -> some View {
        GeometryReader { geo in
            let near: Set<Int>? = picked.map { i in Set(m.neighbours(i).map(\.node) + [i]) } ?? line.map { [$0.a, $0.b] }
            Canvas { ctx, size in draw(m, near, &ctx, size) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 6).onChanged { drag = $0.translation }.onEnded { v in offset.width += v.translation.width; offset.height += v.translation.height; drag = .zero })
                .simultaneousGesture(MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { _ in scale = min(5, max(0.6, scale * pinch)); pinch = 1 })
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { _ in withAnimation(reduceMotion ? nil : .snappy) { scale = 1; offset = .zero } })
                .simultaneousGesture(SpatialTapGesture().onEnded { tap($0.location, m, geo.size) })
        }
        .clipped().environment(\.layoutDirection, .leftToRight)
        .accessibilityElement().accessibilityLabel("خريطة فيها \(m.nodes.count) ممثلة و\(m.edges.count) ثنائي").accessibilityHint("زر «قائمة» فوق يعرضها كقائمة")
    }

    private func draw(_ m: StarMap, _ near: Set<Int>?, _ ctx: inout GraphicsContext, _ size: CGSize) {
        let spots = m.nodes.map { place($0, size) }
        for e in m.edges {
            let on = line.map { $0.id == e.id } ?? picked.map { $0 == e.a || $0 == e.b } ?? true
            var path = Path(); path.move(to: spots[e.a]); path.addLine(to: spots[e.b])
            let color = near == nil ? Theme.muted.opacity(0.35) : on ? Theme.gold : Theme.muted.opacity(0.1)
            ctx.stroke(path, with: .color(color), lineWidth: min(6, 1 + CGFloat(e.count - 1) * 0.8))
        }
        let names = scale * pinch > 1.3 || m.nodes.count <= 25
        for (i, n) in m.nodes.enumerated() {
            let c = spots[i], r = radius(n), box = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            guard box.intersects(CGRect(origin: .zero, size: size).insetBy(dx: -40, dy: -40)) else { continue }
            var g = ctx
            g.opacity = near.map { $0.contains(i) } ?? true ? 1 : 0.25
            g.fill(Path(ellipseIn: box), with: .color(Theme.surface2))
            if let img = faces[n.id] { g.draw(img, in: box) }
            else { g.draw(Text(String(n.name.prefix(1))).font(Theme.font(13, .bold)).foregroundStyle(Theme.text), at: c) }
            g.stroke(Path(ellipseIn: box), with: .color(i == picked ? Theme.gold : n.fav ? Theme.text.opacity(0.75) : .clear), lineWidth: i == picked ? 3 : n.fav ? 2 : 1)
            if names || near?.contains(i) == true {
                g.draw(Text(n.name).font(Theme.font(12, .semibold)).foregroundStyle(Theme.text), at: CGPoint(x: c.x, y: c.y + r + 9))
            }
        }
    }

    /// أقرب نقطة، وإلا أقرب خط، وإلا يلغي الاختيار.
    private func tap(_ at: CGPoint, _ m: StarMap, _ size: CGSize) {
        let spots = m.nodes.map { place($0, size) }
        let hit = spots.indices.map { ($0, hypot(spots[$0].x - at.x, spots[$0].y - at.y)) }.min { $0.1 < $1.1 }
        if let hit, hit.1 < max(24, radius(m.nodes[hit.0]) + 6) { Haptic.select(); picked = hit.0; line = nil; return }
        func far(_ e: StarMap.Edge) -> CGFloat {
            let a = spots[e.a], b = spots[e.b], dx = b.x - a.x, dy = b.y - a.y
            let t = min(1, max(0, ((at.x - a.x) * dx + (at.y - a.y) * dy) / max(1, dx * dx + dy * dy)))
            return hypot(a.x + t * dx - at.x, a.y + t * dy - at.y)
        }
        if let e = m.edges.map({ ($0, far($0)) }).min(by: { $0.1 < $1.1 }), e.1 < 14 { Haptic.select(); line = e.0; picked = nil } else { line = nil; picked = nil }
    }

    // MARK: تحت الخريطة

    @ViewBuilder private func panel(_ m: StarMap) -> some View {
        if let e = line { pairPanel(m.nodes[e.a], m.nodes[e.b], e) }
        else if let i = picked, m.nodes.indices.contains(i) { nodePanel(m, i) }
        else {
            Text(m.hidden > 0 ? "المفضلات والأكثر أعمال أول، وباقي \(m.hidden) ثنائي في القائمة" : "اضغط ممثلة أو خط، وقرّب بإصبعين")
                .font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).padding(Space.m).allowsHitTesting(false)
        }
    }
    private func nodePanel(_ m: StarMap, _ i: Int) -> some View {
        Card {
            NavigationLink(value: Route.performer(m.nodes[i].id)) {
                HStack { Text(m.nodes[i].name).font(Theme.display(22)).foregroundStyle(Theme.text).lineLimit(1); Spacer(); MoreLabel(text: "ملفها") }
            }.buttonStyle(.plain)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.s) {
                    ForEach(m.neighbours(i), id: \.node) { x in
                        Button { Haptic.select(); line = x.edge; picked = nil } label: { MenuChip(text: [m.nodes[x.node].name, "\(x.edge.count)"].facts("  "), chevron: false) }.buttonStyle(PressScale())
                    }
                }.padding(.vertical, 5)
            }
        }.padding(Space.m)
    }
    private func pairPanel(_ a: StarMap.Node, _ b: StarMap.Node, _ e: StarMap.Edge) -> some View {
        let ws = e.works.compactMap { model.work($0) }.sorted { $0.date > $1.date }
        return Card {
            HStack(spacing: Space.s) {
                NavigationLink(value: Route.performer(a.id)) { Text(a.name) }
                Text("و")
                NavigationLink(value: Route.performer(b.id)) { Text(b.name) }
                Spacer()
                Text("\(e.count)").foregroundStyle(Theme.gold)
            }.font(Theme.display(18)).lineLimit(1).tint(Theme.text)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Space.m) {
                    ForEach(ws) { g in NavigationLink(value: Route.work(g.key)) { WorkCard(g: g, width: 170) }.buttonStyle(PressScale()) }
                }
            }.frame(height: 160)
        }.padding(Space.m)
    }

    private var list: some View {
        ThemedList {
            ForEach(pairs.prefix(400)) { p in
                DisclosureGroup {
                    ForEach(p.works.compactMap { model.work($0) }) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } }
                    NavigationLink(value: Route.performer(p.a.id)) { Text("ملف \(p.a.name)") }
                    NavigationLink(value: Route.performer(p.b.id)) { Text("ملف \(p.b.name)") }
                } label: {
                    HStack(spacing: Space.s) {
                        HStack(spacing: -14) { Avatar(p: p.a, size: 48); Avatar(p: p.b, size: 48) }
                        Text("\(p.a.name)\n\(p.b.name)").font(Theme.font(TextSize.body, .semibold)).lineLimit(2)
                        Spacer()
                        Text("\(p.count)").font(Theme.display(20)).foregroundStyle(Theme.muted)
                    }.accessibilityElement(children: .ignore).accessibilityLabel("\(p.a.name) و\(p.b.name)، \(p.count) أعمال")
                }
            }
        }
    }
}
