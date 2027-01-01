import SwiftUI
import Charts
import FavCore

// أدوات الصفحات (docs/DESIGN-V3.md): صبغة الصفحة من صورتها، القوائم والأقسام بدون صناديق، شريط الأرقام، الترتيب، والصورة الكبيرة.

// MARK: - صبغة الصفحة («يتغير مع الصورة»)

/// ألوان صفحة وحدة مأخوذة من صورتها: نفس غمق الأشكال الثانية، والصبغة من الصورة.
struct PageColors: Equatable, Sendable {
    let bg: Color, surface: Color
    init(hue: Double, saturation: Double) {
        let s = min(0.72, 0.3 + saturation)
        bg = Color(hue: hue, saturation: s, brightness: 0.075)
        surface = Color(hue: hue, saturation: s * 0.85, brightness: 0.14)
    }
}

extension EnvironmentValues {
    /// nil = ألوان الشكل المختار.
    @Entry var pageTint: PageColors? = nil
}

enum PageTintCache {
    nonisolated(unsafe) private static var memo: [String: PageColors] = [:]
    private static let lock = NSLock()

    static func cached(_ ref: String) -> PageColors? { lock.lock(); defer { lock.unlock() }; return memo[ref] }

    static func colors(_ ref: String, store: Store) async -> PageColors? {
        if let hit = cached(ref) { return hit }
        guard let image = await ImageLoader.load(ref, px: 160, store: store, priority: .low)?.cgImage else { return nil }
        let out = await Task.detached(priority: .utility) { average(image) }.value
        guard let out else { return nil }
        lock.withLock { memo[ref] = out }
        return out
    }

    /// متوسط درجة اللون موزون بقوة اللون وإضاءته: الرمادي والأسود ما يغيّرون شي.
    static func average(_ image: CGImage) -> PageColors? {
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = px.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        var x = 0.0, y = 0.0, weight = 0.0, sat = 0.0
        for i in 0..<(n * n) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
            guard hi > 0.05, d > 0.01 else { continue }
            var h: Double
            if hi == r { h = (g - b) / d } else if hi == g { h = 2 + (b - r) / d } else { h = 4 + (r - g) / d }
            h *= .pi / 3
            let w = d
            x += cos(h) * w; y += sin(h) * w; weight += w; sat += d / hi * w
        }
        guard weight > 0.5 else { return PageColors(hue: 0, saturation: 0) }
        var hue = atan2(y, x) / (2 * .pi)
        if hue < 0 { hue += 1 }
        return PageColors(hue: hue, saturation: sat / weight)
    }
}

private struct PageTint: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let ref: String
    @State private var tint: PageColors?

    func body(content: Content) -> some View {
        let on = Theme.palette.id == "picture"
        content
            .environment(\.pageTint, on ? tint : nil)
            .background(((on ? tint?.bg : nil) ?? Theme.bg).ignoresSafeArea())
            .task(id: ref) {
                guard on, !ref.isEmpty else { return }
                if let hit = PageTintCache.cached(ref) { tint = hit; return }
                guard let got = await PageTintCache.colors(ref, store: model.store), !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) { tint = got }
            }
    }
}

private struct ThemedScreen: ViewModifier {
    @Environment(\.pageTint) private var tint
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollContentBackground(.hidden).background((tint?.bg ?? Theme.bg).ignoresSafeArea())
    }
}

extension View {
    /// خلفية الصفحة، وتاخذ درجة صورتها [ref] مع شكل «يتغير مع الصورة».
    func pageTint(_ ref: String) -> some View { modifier(PageTint(ref: ref)) }
    /// خلفية موحّدة لكل الشاشات: القوائم بلا خلفية النظام الرمادية، ولون التطبيق خلفها — فلا تختلف شاشة عن أخرى.
    func themedScreen() -> some View { modifier(ThemedScreen()) }
}

/// ذوبان الصورة في الصفحة: غامق خفيف تحت شريط الحالة، وشفاف في الوسط، ثم لون الصفحة بالتدريج.
struct HeroFade: View {
    @Environment(\.pageTint) private var tint
    var from: CGFloat = 0.46
    var body: some View {
        let bg = tint?.bg ?? Theme.bg
        let rest = 1 - from
        LinearGradient(stops: [
            .init(color: .black.opacity(0.38), location: 0), .init(color: .clear, location: 0.2), .init(color: bg.opacity(0), location: from),
            .init(color: bg.opacity(0.35), location: from + rest * 0.3), .init(color: bg.opacity(0.78), location: from + rest * 0.6),
            .init(color: bg.opacity(0.96), location: from + rest * 0.85), .init(color: bg, location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension Array where Element == String {
    /// حقائق في سطر يقرأ من اليمين حتى لو أولها اسم لاتيني: كل حقيقة معزولة، فالأرقام والأسماء ما تتبدّل أماكنها.
    func facts(_ separator: String = "، ") -> String {
        let l = filter { !$0.isEmpty }
        guard l.count > 1 else { return l.first ?? "" }
        return "\u{200F}" + l.map { "\u{2068}\($0)\u{2069}" }.joined(separator: separator)
    }
}

/// حالة فارغة داخل قائمة: أيقونة هادية وسطر أو سطرين، بدل سطر رمادي ضايع.
struct EmptyNote: View {
    let icon: String, title: String; var message = ""
    var body: some View { EmptyStateText(icon: icon, title: title, message: message).frame(maxWidth: .infinity).padding(.vertical, 56) }
}

/// اسم كبير على ذوبان الصورة: سطر واحد إذا كفّى، وإلا أصغر شوي، وبعدها سطرين.
struct HeroName: View {
    let text: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            name(42).lineLimit(1); name(36).lineLimit(1); name(31).lineLimit(1)
            name(36).lineLimit(2).minimumScaleFactor(0.6)
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 8).accessibilityAddTraits(.isHeader)
    }
    private func name(_ size: CGFloat) -> Text { Text(text).font(Theme.display(size)) }
}

// MARK: - القوائم والأقسام

/// قائمة محتوى: صفوفها على الصفحة مباشرة بدون صناديق ولا خطوط.
struct ThemedList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        List {
            Group { content }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 9, leading: Space.page, bottom: 9, trailing: Space.page))
        }
        .listStyle(.grouped)
        .navigationLinkIndicatorVisibility(.hidden)
        .listSectionSpacing(.custom(Space.xl))
        .scrollContentBackground(.hidden)
        .contentMargins(.top, Space.s, for: .scrollContent)
        .environment(\.defaultMinListHeaderHeight, 0)
    }
}

/// قائمة إعدادات أو نموذج: مجموعات بلون السطح.
struct FormList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { List { Group { content }.listRowBackground(Theme.surface).listRowSeparatorTint(Theme.line) } }
}

/// عنوان قسم داخل [ThemedList]، بحجم عناوين الأقسام في بقية الصفحات.
struct ListHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.display(TextSize.title)).foregroundStyle(Theme.text).textCase(nil)
            .padding(.top, Space.s).padding(.bottom, Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PageSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View { Section { content } header: { ListHeader(title) } }
}

/// قسم على الصفحة: عنوانه ومحتواه، بدون بطاقة.
struct Block<Content: View>: View {
    let title: String?
    let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let title { SectionHeader(title: title) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// تبويبات بالكلمات بدل شريط النظام الرمادي. تبدأ من نفس حافة المحتوى اللي هي داخله.
struct WordTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let items: [(Value, String)]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(items, id: \.0) { item in
                    Chip(text: item.1, on: selection == item.0) { selection = item.0 }
                }
            }.padding(.vertical, 5)
        }
        .scrollClipDisabled()
    }
}

/// سطر «اسم — قيمة» في قائمة معلومات.
struct FactRow: View {
    let label: String, value: String
    var body: some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                Text(label).foregroundStyle(Theme.muted)
                Spacer(minLength: Space.s)
                Text(value).foregroundStyle(Theme.text).multilineTextAlignment(.trailing)
            }
            .font(Theme.font(TextSize.body)).frame(minHeight: 30)
            .accessibilityElement(children: .combine)
        }
    }
}

extension View {
    /// حقل كتابة داخل صفحة محتوى: سطح هادي بارتفاع اللمس.
    func fieldFace() -> some View { padding(.horizontal, Space.l).frame(minHeight: 46).background(Theme.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
}

// MARK: - الأزرار

/// الزر الأساسي: فاتح بنص داكن، واحد في الشاشة.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        configuration.label
            .font(Theme.font(small ? 13 : 16, .semibold)).foregroundStyle(Theme.onPrimary).tint(Theme.onPrimary)
            .padding(.horizontal, small ? 14 : 22).frame(minHeight: small ? 36 : 48)
            .background(Theme.primary, in: Capsule())
            .contentShape(Rectangle().inset(by: small ? -4 : 0))
            .opacity(enabled ? configuration.isPressed ? 0.8 : 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// زر هادي: كبسولة شفافة بلا حد.
struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        configuration.label
            .font(Theme.font(small ? 13 : 15, .semibold)).foregroundStyle(configuration.role == .destructive ? Theme.rose : Theme.text)
            .padding(.horizontal, small ? 14 : 18).frame(minHeight: small ? 36 : 48)
            .background(Theme.glass, in: Capsule())
            .contentShape(Rectangle().inset(by: small ? -4 : 0))
            .opacity(enabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle { static var primary: PrimaryButtonStyle { PrimaryButtonStyle() } }
extension ButtonStyle where Self == QuietButtonStyle { static var quiet: QuietButtonStyle { QuietButtonStyle() } }

/// مفتاح التشغيل بلون التمييز (الروابط والأيقونات تبقى بلون النص).
struct AccentToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Toggle(configuration).toggleStyle(.switch).tint(Theme.gold) }
}

/// زر هادي بنفس ارتفاع الأساسي (محتوى NavigationLink).
struct QuietLabel: View {
    let text: String; var icon: String? = nil
    var body: some View {
        HStack(spacing: Space.s) { if let icon { Image(systemName: icon).accessibilityHidden(true) }; Text(text).lineLimit(1) }
            .font(Theme.font(16, .semibold)).foregroundStyle(Theme.text)
            .padding(.horizontal, 20).frame(minHeight: 48).background(Theme.glass, in: Capsule())
    }
}

// MARK: - الأرقام والترتيب

/// شريط أرقام: الرقم كبير ووصفه تحته، من الحافة للحافة وبدون صناديق.
struct StatStrip: View {
    struct Item: Identifiable { let value: String, label: String; var id: String { label } }
    let items: [Item]
    init(_ items: [(String, String)]) { self.items = items.map { Item(value: $0.0, label: $0.1) } }
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(items) { i in
                if i.id != items.first?.id { Spacer(minLength: Space.m) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(i.value).font(Theme.display(24)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.5)
                    Text(i.label).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// صف في ترتيب: رقم كبير، صورة دائرية، الاسم، والقيمة في الطرف.
struct RankRow: View {
    let rank: Int, p: Performer, value: String
    var body: some View {
        HStack(spacing: 14) {
            Text("\(rank)").font(Theme.display(24)).monospacedDigit().foregroundStyle(rank == 1 ? Theme.gold : Theme.muted.opacity(0.7))
                .frame(minWidth: 30, alignment: .leading).fixedSize()
            Avatar(p: p, size: 52)
            Text(p.name).font(Theme.font(16, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: Space.s)
            Text(value).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .frame(minHeight: 60).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// رف ترتيب: ثلاثة صفوف بأرقام كبيرة، والباقي في «الكل».
struct RankShelf: View {
    let title: String; let items: [Performer]
    /// «ترتيبي»: يتعدل من مكانه (ضغطة مطوّلة)، و«عدّل» يفتح صفحته.
    var editable = false
    let value: (Performer) -> String
    @Environment(AppModel.self) private var model
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionHeader(title) {
                    if editable { NavigationLink(value: Route.topList) { MoreLabel(text: "عدّل") } }
                    else if items.count > 3 { NavigationLink { PerformerGridPage(title: title, items: items, caption: { value($0) }).themedScreen() } label: { MoreLabel() } }
                }
                ForEach(Array(items.prefix(3).enumerated()), id: \.element.id) { i, p in
                    NavigationLink(value: Route.performer(p.id)) { RankRow(rank: i + 1, p: p, value: value(p)) }
                        .buttonStyle(PressScale()).accessibilityIdentifier("shelf.performer")
                        .contextMenu { if editable { RankMenu(id: p.id) } }
                }
            }.padding(.horizontal, Space.page)
        }
    }
}

/// تحريكها في «ترتيبي» أو إزالتها منه.
struct RankMenu: View {
    @Environment(AppModel.self) private var model
    let id: String
    var changed: () -> Void = {}
    var body: some View {
        let ids = model.rankIds, i = ids.firstIndex(of: id) ?? 0
        if i > 0 {
            Button("خلها الأولى", systemImage: "arrow.up.to.line") { move(0) }
            Button("ارفعها", systemImage: "arrow.up") { move(i - 1) }
        }
        if i < ids.count - 1 {
            Button("نزّلها", systemImage: "arrow.down") { move(i + 1) }
            Button("خلها الأخيرة", systemImage: "arrow.down.to.line") { move(ids.count - 1) }
        }
        Button("احذفها من ترتيبي", systemImage: "trash", role: .destructive) { model.setRank(ids.filter { $0 != id }); Haptic.tap(); changed() }
    }
    private func move(_ to: Int) { model.moveRank(id, to: to); Haptic.tap(); changed() }
}

/// رف وجوه دائرية: للّي تهم فيه المناسبة أكثر من الصورة.
struct RoundShelf: View {
    let title: String; let items: [Performer]; var caption: (Performer) -> String? = { _ in nil }
    var body: some View {
        if !items.isEmpty {
            Shelf(title: title) {
                if items.count > 20 { NavigationLink { PerformerGridPage(title: title, items: items, caption: caption).themedScreen() } label: { MoreLabel(text: "الكل (\(items.count))") } }
            } items: {
                ForEach(items.prefix(20)) { p in
                    NavigationLink(value: Route.performer(p.id)) { RoundPerformer(p: p, caption: caption(p)) }
                        .buttonStyle(PressScale()).accessibilityIdentifier("shelf.performer")
                }
            }
        }
    }
}

struct RoundPerformer: View {
    let p: Performer; var caption: String? = nil; var size: CGFloat = 84
    var body: some View {
        VStack(spacing: 5) {
            Avatar(p: p, size: size)
            Text(p.name).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.78)
            if let caption { Text(caption).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.center) }
        }
        .frame(width: size + 14).contentShape(Rectangle()).performerMenu(p)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - الأعمال

/// عمل واحد كبير: العنوان على صورته.
struct FeatureWork: View {
    let g: FavCore.WorkGroup
    var note = ""
    var body: some View {
        CardImage(ratio: 16 / 10) { PhotoView(ref: g.p, smart: true) }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.55), location: 0.72), .init(color: .black.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)).allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(g.t.isEmpty ? "بدون عنوان" : g.t).font(Theme.display(22)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                    Text([note, g.who.prefix(2).map(\.name).joined(separator: "، ")].facts("  "))
                        .font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.85)).lineLimit(2).multilineTextAlignment(.leading)
                }.padding(Space.l)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

/// عمل قادم: اليوم بخط كبير، ثم العنوان.
struct DateWorkRow: View {
    let g: FavCore.WorkGroup; let when: String
    var body: some View {
        HStack(spacing: 14) {
            CardImage(ratio: 16 / 9, width: 112) { PhotoView(ref: g.p, whole: true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(when).font(Theme.display(16)).foregroundStyle(Theme.text).lineLimit(1)
                Text(g.t.isEmpty ? "بدون عنوان" : g.t).font(Theme.font(TextSize.body)).foregroundStyle(Theme.text).lineLimit(1)
                Text(g.who.prefix(2).map(\.name).joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle()).workMenu(g)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - الرسوم

extension View {
    /// محاور هادية: بلا خطوط شبكة، والأرقام بخط التطبيق ولون الملاحظات.
    func quietChart() -> some View {
        self.chartXAxis { AxisMarks { _ in AxisValueLabel().font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) } }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Theme.line.opacity(0.6))
                AxisValueLabel().font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
            } }
    }
}
