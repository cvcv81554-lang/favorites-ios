import SwiftUI
import FavCore

// MARK: - انتقال «التكبير» من البطاقة إلى صفحة الممثلة (iOS 18+، ولا شيء على 17)

extension EnvironmentValues {
    @Entry var zoomNS: Namespace.ID? = nil
}

/// جذر كل تبويب: يوفّر مساحة أسماء مشتركة لانتقال الصور.
struct ZoomRoot<Content: View>: View {
    @Namespace private var ns
    @ViewBuilder var content: Content
    var body: some View { content.environment(\.zoomNS, ns) }
}

private struct ZoomSource: ViewModifier {
    @Environment(\.zoomNS) private var ns
    let id: String
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let ns { content.matchedTransitionSource(id: id, in: ns) } else { content }
    }
}

private struct ZoomDest: ViewModifier {
    @Environment(\.zoomNS) private var ns
    let id: String
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let ns { content.navigationTransition(.zoom(sourceID: id, in: ns)) } else { content }
    }
}

extension View {
    func zoomSource(_ id: String) -> some View { modifier(ZoomSource(id: id)) }
    func zoomDest(_ id: String) -> some View { modifier(ZoomDest(id: id)) }
}

/// اهتزاز خفيف للتأكيد (تقييم، مفضلة، سحب).
enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
}

/// زر دائري زجاجي فوق الصور.
struct GlassButton: View {
    let icon: String
    var tint: Color = .white
    let action: () -> Void
    var body: some View {
        Button { Haptic.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 42, height: 42).background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.15)))
        }.buttonStyle(PressScale())
    }
}

/// بطاقة ممثلة بصورة كاملة واسمها فوقها (للرفوف والشبكة).
struct PosterCard: View {
    let p: Performer
    var width: CGFloat? = 132
    var height: CGFloat = 190
    var caption: String? = nil
    var rotate = false
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PhotoView(ref: p.cover, rotation: rotate ? p.photos : [])
            LinearGradient(colors: [.clear, .black.opacity(0.15), .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.name).font(Theme.font(14, .bold)).foregroundStyle(.white).lineLimit(1)
                if let caption { Text(caption).font(Theme.font(11)).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                else if p.rating > 0 { Stars(value: p.rating, size: 9) }
            }.padding(10)
        }
        .frame(width: width, height: height)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
        .performerMenu(p)
        .overlay(alignment: .topLeading) {   // القلب في الزاوية الثانية — ما يغطي حالة المسيرة والعدد
            if p.fav { Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(Theme.rose).padding(6).background(.black.opacity(0.45), in: Circle()).padding(7).accessibilityLabel("مفضلة") }
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
        .zoomSource(p.id)
    }
}
