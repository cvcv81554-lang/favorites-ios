import SwiftUI
import ImageIO
import CoreText
import FavCore

/// هوية «المفضلة»: داكن، ذهبي ونحاسي، ولمسات خمرية. خط IBM Plex Sans Arabic (ترخيص OFL — مضمّن).
enum Theme {
    static let bg = Color(red: 0.071, green: 0.071, blue: 0.078)
    static let surface = Color(red: 0.118, green: 0.118, blue: 0.126)
    static let line = Color.white.opacity(0.08)
    /// لون التمييز الوحيد — يختاره المستخدم من «المظهر» (الاسم «gold» باقٍ للتوافق مع بقية الكود).
    static var gold: Color { (accents.first { $0.id == UserDefaults.standard.string(forKey: "accent") } ?? accents[0]).color }
    struct Accent { let id: String; let name: String; let color: Color }
    static let accents: [Accent] = [
        Accent(id: "gold", name: "ذهبي", color: Color(red: 0.85, green: 0.71, blue: 0.47)),
        Accent(id: "wine", name: "خمري", color: Color(red: 0.80, green: 0.36, blue: 0.42)),
        Accent(id: "silver", name: "فضي", color: Color(red: 0.78, green: 0.80, blue: 0.84)),
        Accent(id: "emerald", name: "زمردي", color: Color(red: 0.42, green: 0.74, blue: 0.60)),
        Accent(id: "sky", name: "سماوي", color: Color(red: 0.50, green: 0.70, blue: 0.90)),
    ]
    static let copper = Color(red: 0.78, green: 0.52, blue: 0.36)
    static let burgundy = Color(red: 0.45, green: 0.12, blue: 0.20)
    static let rose = Color(red: 0.88, green: 0.36, blue: 0.48)
    static let muted = Color.white.opacity(0.55)
    static let ok = Color(red: 0.45, green: 0.78, blue: 0.55)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        let px = max(size, 12)   // العربي لا يُقرأ أصغر من ذلك
        switch weight {
        case .bold, .heavy, .black, .semibold: name = "IBMPlexSansArabic-SemiBold"
        case .medium: name = "IBMPlexSansArabic-Medium"
        default: name = "IBMPlexSansArabic-Regular"
        }
        return .custom(name, size: px)
    }

    static func registerFonts() {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

/// بطاقة بخلفية السطح وحد رفيع.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
    }
}

/// نجوم التقييم (أنصاف).
struct Stars: View {
    let value: Double
    var size: CGFloat = 12
    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { i in
                let v = value - Double(i)
                Image(systemName: v >= 1 ? "star.fill" : v >= 0.5 ? "star.leadinghalf.filled" : "star")
                    .font(.system(size: size)).foregroundStyle(Theme.gold)
            }
        }
    }
}

/// صورة من مرجع محلي (file:) أو رابط https — تملأ إطارها بلا تشويه.
/// الروابط تُحمَّل تلقائيًا فقط من مضيفات المصادر الرسمية؛ غيرها (قد يأتي من ملف مستورد) لا يُطلب إلا بضغطك —
/// حتى لا يكشف ملفٌ اتصالك لموقع مجهول.
struct PhotoView: View {
    @Environment(AppModel.self) private var model
    let ref: String
    /// true = تُعرض الصورة كاملة (للعارض)، false = تملأ الإطار.
    var fit = false
    @State private var allowedRef: String?
    @State private var local: UIImage?   // الموافقة مرتبطة بالرابط نفسه فقط

    static let trustedHosts = ["theporndb.net", "metadataapi.net", "stashdb.org", "wikimedia.org", "wikipedia.org"]
    static func isTrusted(_ u: URL) -> Bool {
        guard let h = u.host?.lowercased() else { return false }
        return trustedHosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    var body: some View {
        Group {
            if ref.hasPrefix("file:") {
                if let img = local {
                    if fit { Image(uiImage: img).resizable().scaledToFit() } else { Image(uiImage: img).resizable().scaledToFill() }
                } else { placeholder.task(id: ref) { local = await LocalImages.load(model.store.photoURL(ref), max: fit ? 2400 : 900) } }
            } else if ref.hasPrefix("https://"), let u = URL(string: ref) {
                if Self.isTrusted(u) || allowedRef == ref {
                    AsyncImage(url: u) { phase in
                        if let img = phase.image { if fit { img.resizable().scaledToFit() } else { img.resizable().scaledToFill() } } else if phase.error != nil { placeholder } else { ZStack { placeholder; ProgressView() } }
                    }
                } else {
                    ZStack {
                        placeholder
                        Button { allowedRef = ref } label: {
                            Label("تحميل الصورة من \(u.host ?? "")", systemImage: "arrow.down.circle").font(Theme.font(11))
                        }.buttonStyle(.bordered).padding(6)
                    }
                }
            } else { placeholder }
        }
        .clipped()
    }
    private var placeholder: some View {
        ZStack { Theme.surface; Image(systemName: "person.crop.rectangle").font(.system(size: 26)).foregroundStyle(Theme.muted) }
    }
}

/// حالة فارغة واضحة.
struct EmptyStateView: View {
    let icon: String, title: String, message: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.gold)
            Text(title).font(Theme.font(19, .bold))
            Text(message).font(Theme.font(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// صور الجهاز مصغّرة (ImageIO) خارج خيط الواجهة، مع ذاكرة — فلا يعلق التمرير ولا فتح الملفات.
enum LocalImages {
    nonisolated(unsafe) static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 120 << 20; return c }()
    static func load(_ url: URL?, max: Int) async -> UIImage? {
        guard let url else { return nil }
        let key = "\(url.path)#\(max)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                       kCGImageSourceThumbnailMaxPixelSize: max] as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let img { cache.setObject(img, forKey: key, cost: Int(img.size.width * img.size.height * 4)) }
        return img
    }
}
