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

/// زر دائري فوق الصور. [label] لقارئ الشاشة.
struct GlassButton: View {
    let icon: String
    var tint: Color = .white
    var label: String = ""
    let action: () -> Void
    var body: some View {
        Button { Haptic.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
        }.buttonStyle(PressScale()).accessibilityLabel(label)
    }
}

// MARK: - البطاقات
// صورة بنسبة ثابتة والنص تحتها (ما فيه نص فوق الصور إلا الغلاف الكبير).
// الشارات فوق الصورة اثنتان كحد أقصى، بأماكن ثابتة: القلب فوق يسار، الحالة فوق يمين، المدة تحت يسار، التقييم تحت يمين.

/// إطار صورة: ممثلة 2:3 أو عمل 16:9.
struct CardImage<Photo: View>: View {
    var ratio: CGFloat = 2 / 3
    var width: CGFloat? = nil
    @ViewBuilder var photo: Photo
    var body: some View {
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .frame(width: width, height: width.map { $0 / ratio })
            .overlay { photo }
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .contentShape(Rectangle())   // اللمس داخل حدود البطاقة فقط
    }
}

/// نص صغير فوق صورة: ظل ناعم بدل مربع. الأيقونة لحالها (قلب، شفته) داخل دائرة خفيفة.
struct ImageBadge: View {
    var text: String? = nil
    var icon: String? = nil
    var tint: Color = .white
    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
            if let text { Text(text).font(Theme.font(TextSize.small, .semibold)).lineLimit(1) }
        }
        .foregroundStyle(tint)
        .shadow(color: .black.opacity(text == nil ? 0 : 0.9), radius: 3)
        .shadow(color: .black.opacity(text == nil ? 0 : 0.5), radius: 1)
        .frame(minWidth: 26, minHeight: 26)
        .background(.black.opacity(text == nil ? 0.42 : 0), in: Circle())
        .padding(.horizontal, text == nil ? 6 : 9).padding(.vertical, text == nil ? 6 : 4)
    }
}

/// شارة نص ملوّنة خارج الصور (ثقة، متاح، جديد عليها…).
struct TagBadge: View {
    let text: String
    var icon: String? = nil
    var tint: Color = Theme.gold
    var body: some View {
        HStack(spacing: Space.xs) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
            Text(text).font(Theme.font(TextSize.small, .semibold)).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, Space.s).padding(.vertical, 2)
        .background(tint.opacity(0.16), in: Capsule())
    }
}

/// بطاقة الممثلة الوحيدة: صورة 2:3، القلب والتقييم فوقها، والاسم وسطر واحد تحتها (بنفس الارتفاع دائمًا فتبقى الصفوف مستوية).
struct PerformerTile: View {
    let p: Performer
    var width: CGFloat? = nil
    var caption: String? = nil
    /// تمرّ على صورها.
    var live = false
    var compact = false
    var status: CareerStatus? = nil
    var unseen = 0

    private var line: String {
        caption ?? [p.age.map { "\($0) سنة" } ?? "", p.country].filter { !$0.isEmpty }.joined(separator: "  ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardImage(width: width) {
                if live { LivePortrait(p: p) } else { PhotoView(ref: p.cover) }
            }
            .overlay(alignment: .topTrailing) { if p.fav { ImageBadge(icon: "heart.fill", tint: Theme.rose) } }
            .overlay(alignment: .bottomLeading) { if p.rating > 0 { ImageBadge(text: p.rating.formatted(), icon: "star.fill", tint: Theme.gold) } }
            .zoomSource(p.id)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name).font(Theme.font(compact ? 13 : TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                HStack(spacing: 5) {
                    if let status, let c = StatusDot.color(status) { Circle().fill(c).frame(width: 7, height: 7) }
                    Text(line.isEmpty ? " " : line).lineLimit(1)
                    if unseen > 0 {
                        Spacer(minLength: 2)
                        HStack(spacing: 2) { Image(systemName: "eye.slash").font(.system(size: 10)); Text("\(unseen)") }.fixedSize()
                    }
                }.font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .performerMenu(p)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([p.name, line, status?.label ?? "", p.rating > 0 ? "التقييم \(p.rating.formatted()) من 5" : "", unseen > 0 ? "\(unseen) ما شفتها" : "", p.fav ? "مفضلة" : ""].filter { !$0.isEmpty }.joined(separator: "، "))
    }
}

/// اسم قديم لـ`PerformerTile` (الرفوف). [height] ما عاد يُستخدم: النسبة ثابتة 2:3.
struct PosterCard: View {
    let p: Performer
    var width: CGFloat? = 132
    var height: CGFloat? = nil
    var caption: String? = nil
    var rotate = false
    var body: some View { PerformerTile(p: p, width: width, caption: caption, live: rotate) }
}

/// اسم قديم لـ`PerformerTile` (رف أفقي).
struct MiniPerformer: View {
    let p: Performer; var caption: String? = nil
    var body: some View { PerformerTile(p: p, width: 132, caption: caption) }
}

/// اسم قديم لـ`PerformerTile` (شبكة المكتبة).
struct PerformerCard: View {
    let p: Performer
    var rotate = false
    var compact = false
    var status: CareerStatus? = nil
    var unseen = 0
    var body: some View { PerformerTile(p: p, live: rotate, compact: compact, status: status, unseen: unseen) }
}

/// بطاقة العمل: صورة 16:9، وتحتها العنوان والممثلات والتاريخ وسبب الظهور.
struct WorkCard: View {
    let g: FavCore.WorkGroup
    var caption: String = ""
    var width: CGFloat = 232
    /// المدة تنزل للسطر إذا الصورة عليها تقييم وعلامة مشاهدة (شارتان كحد أقصى).
    private var durationOnImage: Bool { g.du > 0 && !(g.seen && g.stars > 0) }
    private var meta: String {
        [g.who.prefix(2).map(\.name).joined(separator: "، "), String(g.date.prefix(10)), g.du > 0 && !durationOnImage ? "\(g.du) د" : ""].filter { !$0.isEmpty }.joined(separator: "  ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardImage(ratio: 16 / 9, width: width) { PhotoView(ref: g.p, whole: true) }
                .overlay(alignment: .topLeading) { if g.seen { ImageBadge(icon: "checkmark", tint: Theme.ok) } }
                .overlay(alignment: .bottomTrailing) { if durationOnImage { ImageBadge(text: "\(g.du) د") } }
                .overlay(alignment: .bottomLeading) { if g.stars > 0 { ImageBadge(text: g.stars.formatted(), icon: "star.fill", tint: Theme.gold) } }
            VStack(alignment: .leading, spacing: 1) {
                Text(g.t.isEmpty ? "بدون عنوان" : g.t).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(meta).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
                if !caption.isEmpty { Text(caption).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1) }
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .workMenu(g)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([g.t, meta, durationOnImage ? "\(g.du) دقيقة" : "", g.stars > 0 ? "التقييم \(g.stars.formatted()) من 5" : "", g.seen ? "شاهدته" : "", caption].filter { !$0.isEmpty }.joined(separator: "، "))
    }
}

/// ملصق فيلم (2:3).
struct MovieTile: View {
    let m: MovieItem
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardImage(width: 110) { PhotoView(ref: m.poster) }
            Text(m.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
            Text(String(m.date.prefix(4))).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
        }.frame(width: 110, alignment: .leading)
    }
}
