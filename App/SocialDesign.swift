import SwiftUI
import FavCore

// تصميم «مقاطع الحسابات»: شارات المنصات، الأرقام المختصرة، الوقت النسبي، ومكوّنات التبويب.

extension SocialPlatform {
    /// علامة نصية بسيطة بلون المنصة (لا شعارات).
    var mark: String {
        switch self {
        case .x: return "𝕏"
        case .ig: return "IG"
        case .rg: return "RG"
        case .bsky: return "BS"
        }
    }
    var brand: AnyShapeStyle {
        switch self {
        case .x: return AnyShapeStyle(Color(white: 0.08))
        case .ig: return AnyShapeStyle(LinearGradient(colors: [Color(red: 0.51, green: 0.23, blue: 0.81), Color(red: 0.89, green: 0.19, blue: 0.42), Color(red: 0.98, green: 0.62, blue: 0.22)],
                                                      startPoint: .topTrailing, endPoint: .bottomLeading))
        case .rg: return AnyShapeStyle(Color(red: 0.86, green: 0.13, blue: 0.25))
        case .bsky: return AnyShapeStyle(Color(red: 0.07, green: 0.52, blue: 0.99))
        }
    }
    var tint: Color {
        switch self {
        case .x: return .white
        case .ig: return Color(red: 0.93, green: 0.35, blue: 0.45)
        case .rg: return Color(red: 0.95, green: 0.3, blue: 0.38)
        case .bsky: return Color(red: 0.35, green: 0.68, blue: 1)
        }
    }
}

struct PlatformBadge: View {
    let p: SocialPlatform
    var size: CGFloat = 22
    var body: some View {
        Text(p.mark)
            .font(.system(size: size * (p == .x ? 0.58 : 0.42), weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(p.brand, in: Circle())
            .overlay(Circle().stroke(.white.opacity(p == .x ? 0.35 : 0.15), lineWidth: 1))
    }
}

/// 950 · 3.2K · 1.4M
func compactNum(_ n: Int) -> String {
    switch n {
    case ..<1000: return "\(n)"
    case ..<1_000_000: let v = Double(n) / 1000; return v < 10 ? String(format: "%.1fK", v) : "\(Int(v))K"
    default: let v = Double(n) / 1_000_000; return v < 10 ? String(format: "%.1fM", v) : "\(Int(v))M"
    }
}

/// «الآن» · «قبل 5 د» · «قبل 3 س» · «قبل يومين» · «قبل 4 أسابيع»
func agoText(_ ts: Double, now: Double = Date().timeIntervalSince1970) -> String {
    guard ts > 0 else { return "" }
    let s = max(0, now - ts)
    switch s {
    case ..<60: return "الآن"
    case ..<3600: return "قبل \(Int(s / 60)) د"
    case ..<86400: return "قبل \(Int(s / 3600)) س"
    case ..<(2 * 86400): return "أمس"
    case ..<(7 * 86400): return "قبل \(Int(s / 86400)) أيام"
    case ..<(60 * 86400): return "قبل \(Int(s / (7 * 86400))) أسابيع"
    default: return "قبل \(Int(s / (30 * 86400))) أشهر"
    }
}

/// شريط المنصات أعلى تبويب «الحسابات» — تبديل سريع بدل الذهاب للإعدادات.
struct SocialPlatformChips: View {
    let selected: String
    let onPick: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("all", nil, "الكل")
                ForEach(SocialPlatform.allCases) { p in chip(p.rawValue, p, p.name) }
            }.padding(.horizontal, 12)
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
    func chip(_ id: String, _ p: SocialPlatform?, _ title: String) -> some View {
        let on = selected == id
        return Button { Haptic.tap(); onPick(id) } label: {
            HStack(spacing: 6) {
                if let p { PlatformBadge(p: p, size: 18) }
                Text(title).font(Theme.font(13, on ? .bold : .medium))
            }
            .padding(.leading, p == nil ? 12 : 5).padding(.trailing, 12).padding(.vertical, 5)
            .foregroundStyle(on ? .black : .white)
            .background { if on { Capsule().fill(.white) } else { Capsule().fill(.ultraThinMaterial) } }
            .overlay(Capsule().stroke(.white.opacity(on ? 0 : 0.15)))
        }.buttonStyle(.plain)
    }
}

/// حالة فارغة لتبويب «الحسابات»: حالة كل منصة + جلب الآن + الإعدادات.
struct SocialEmptyState: View {
    let msg: String
    let status: [SocialPlatform: Bool]
    let loading: Bool
    let onFetch: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "person.2.wave.2.fill").font(.system(size: 44)).foregroundStyle(.white.opacity(0.85))
            Text("مقاطع حساباتك").font(Theme.font(20, .bold)).foregroundStyle(.white)
            Text(msg).font(Theme.font(13.5)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding(.horizontal, 30)
            VStack(spacing: 0) {
                ForEach(SocialPlatform.allCases) { p in
                    HStack(spacing: 10) {
                        PlatformBadge(p: p, size: 26)
                        Text(p.name).font(Theme.font(14.5, .semibold)).foregroundStyle(.white)
                        Spacer()
                        let ok = status[p] ?? false
                        Text(ok ? "جاهز" : (p == .bsky ? "العام فقط" : "سجّل الدخول"))
                            .font(Theme.font(12, .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background((ok ? Theme.ok : Color.white).opacity(0.15), in: Capsule())
                            .foregroundStyle(ok ? Theme.ok : .white.opacity(0.75))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    if p != SocialPlatform.allCases.last { Divider().overlay(.white.opacity(0.08)).padding(.leading, 50) }
                }
            }
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 24)
            HStack(spacing: 10) {
                Button(action: onFetch) {
                    HStack { if loading { ProgressView().tint(.black) }; Text(loading ? "جارٍ الجلب…" : "جلب الآن") }
                        .font(Theme.font(15, .bold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(.white, in: Capsule()).foregroundStyle(.black)
                }.disabled(loading)
                NavigationLink(value: Route.social) {
                    Image(systemName: "gearshape.fill").font(.system(size: 17)).frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle()).foregroundStyle(.white)
                }
            }.padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
