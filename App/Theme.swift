import SwiftUI
import ImageIO
import CoreText
import Vision
import Nuke
import FavCore

/// شكل كامل للتطبيق (نفس أشكال التلفزيون ومعرّفاتها — القيم في docs/DESIGN-V3.md).
struct Palette: Equatable, Sendable {
    let id: String, name: String
    let bg: Int, surface: Int, surface2: Int, wine: Int, accent: Int, muted: Int
    static let all: [Palette] = [
        Palette(id: "wine", name: "خمري", bg: 0x13070D, surface: 0x210E17, surface2: 0x331722, wine: 0x5E1B2E, accent: 0xDDB673, muted: 0xB5A3A9),
        Palette(id: "black", name: "أسود كامل", bg: 0x000000, surface: 0x141012, surface2: 0x241C20, wine: 0x43202C, accent: 0xDDB673, muted: 0xB0A5A9),
        Palette(id: "night", name: "ليلي", bg: 0x080D18, surface: 0x121A2B, surface2: 0x1E2A42, wine: 0x24406F, accent: 0x9BBDF0, muted: 0xA5AFC2),
        Palette(id: "emerald", name: "زمردي", bg: 0x06120E, surface: 0x0E211A, surface2: 0x193529, wine: 0x1D5240, accent: 0x86CFA9, muted: 0xA4B7AE),
        Palette(id: "picture", name: "يتغير مع الصورة", bg: 0x13070D, surface: 0x210E17, surface2: 0x331722, wine: 0x5E1B2E, accent: 0xDDB673, muted: 0xB5A3A9),
    ]
}

/// ألوان التطبيق وخطوطه. الصور هي البطل: خلفية داكنة، ولون تمييز واحد. IBM Plex Sans Arabic للنص وAlexandria للأسماء والعناوين (ترخيص OFL — مضمّنة).
enum Theme {
    /// الشكل المختار. في الذاكرة: ينقرا مئات المرات في كل رسم. يتغيّر من «المظهر» والشاشات تنرسم من جديد (FavoritesApp).
    nonisolated(unsafe) private(set) static var palette = savedPalette()
    private static func savedPalette() -> Palette { Palette.all.first { $0.id == UserDefaults.standard.string(forKey: "palette") } ?? Palette.all[0] }
    /// خلفية شاشة الإطلاق (Assets/LaunchBackground) تبقى خمرية.
    nonisolated(unsafe) private(set) static var bg = hex(savedPalette().bg)
    nonisolated(unsafe) private(set) static var surface = hex(savedPalette().surface)
    nonisolated(unsafe) private(set) static var surface2 = hex(savedPalette().surface2)
    /// خلفية المختار (تعبئة).
    nonisolated(unsafe) private(set) static var wine = hex(savedPalette().wine)
    nonisolated(unsafe) private(set) static var muted = hex(savedPalette().muted)
    /// لون التمييز: لون الشكل، أو اللي اختاره من «المظهر» (الاسم «gold» باقٍ للتوافق مع بقية الكود).
    nonisolated(unsafe) private(set) static var gold: Color = savedAccent()
    private static func savedAccent() -> Color { accents.first { $0.id == UserDefaults.standard.string(forKey: "accent") }?.color ?? hex(savedPalette().accent) }
    /// بعد تغيير الشكل أو اللون من «المظهر».
    static func reloadAccent() {
        palette = savedPalette()
        bg = hex(palette.bg); surface = hex(palette.surface); surface2 = hex(palette.surface2); wine = hex(palette.wine); muted = hex(palette.muted)
        gold = savedAccent()
    }
    static let line = Color.white.opacity(0.10)
    static let text = hex(0xF7F0F1)
    /// زر أو حقل هادي فوق الخلفية أو صورة.
    static let glass = Color.white.opacity(0.12)
    /// الزر الأساسي: فاتح بنص داكن في كل الأشكال.
    static let primary = hex(0xF7F0F1)
    static let onPrimary = hex(0x1A0A11)
    /// لون النص فوق [wine].
    static var onWine: Color { text }
    static func hex(_ v: Int) -> Color { Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    struct Accent { let id: String; let name: String; let color: Color }
    static let accents: [Accent] = [
        Accent(id: "gold", name: "ذهبي", color: hex(0xDDB673)),
        Accent(id: "wine", name: "خمري", color: Color(red: 0.80, green: 0.36, blue: 0.42)),
        Accent(id: "silver", name: "فضي", color: Color(red: 0.78, green: 0.80, blue: 0.84)),
        Accent(id: "emerald", name: "زمردي", color: Color(red: 0.42, green: 0.74, blue: 0.60)),
        Accent(id: "sky", name: "سماوي", color: Color(red: 0.50, green: 0.70, blue: 0.90)),
    ]
    static let copper = Color(red: 0.78, green: 0.52, blue: 0.36)
    static let rose = hex(0xE8627F)        // المفضلة
    static let ok = hex(0x62C48F)          // شاهدته / جاهز

    /// الأسماء والعناوين والأرقام الكبيرة. يكبر مع حجم الخط في إعدادات الآيفون.
    static func display(_ size: CGFloat) -> Font {
        .custom("Alexandria-SemiBold", size: size, relativeTo: size >= 28 ? .largeTitle : size >= 19 ? .title3 : .headline)
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        let px = max(size, 12)   // العربي لا يُقرأ أصغر من ذلك
        switch weight {
        case .bold, .heavy, .black, .semibold: name = "IBMPlexSansArabic-SemiBold"
        case .medium: name = "IBMPlexSansArabic-Medium"
        default: name = "IBMPlexSansArabic-Regular"
        }
        // يكبر ويصغر مع حجم الخط في إعدادات الآيفون (نفس الحجم بالضبط على الإعداد الافتراضي)
        let style: Font.TextStyle = px >= 28 ? .largeTitle : px >= 22 ? .title2 : px >= 19 ? .title3 : px >= 16 ? .headline : px >= 14 ? .subheadline : px >= 12.5 ? .footnote : .caption
        return .custom(name, size: px, relativeTo: style)
    }

    static func registerFonts() {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

/// المسافات (docs/DESIGN.md).
enum Space {
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
    /// حافة الصفحة، والمسافة بين الأقسام.
    static let page: CGFloat = 20, section: CGFloat = 34
}

/// استدارة الزوايا.
enum Radius {
    static let s: CGFloat = 8, m: CGFloat = 10, l: CGFloat = 20
}

/// أحجام الخط: عنوان كبير، عنوان قسم، عنوان بطاقة، نص ثانوي، ملاحظة.
enum TextSize {
    static let display: CGFloat = 32, title: CGFloat = 20, body: CGFloat = 15, note: CGFloat = 13, small: CGFloat = 12
}

/// مجموعة تحتاج خلفية تفصلها (نموذج، إعداد، تنبيه). المحتوى العادي ينحط على الصفحة مباشرة بدون بطاقة.
struct Card<Content: View>: View {
    @Environment(\.pageTint) private var tint
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) { content }
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint?.surface ?? Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("التقييم \(value.formatted()) من 5")
    }
}

/// صورة من مرجع محلي (file:) أو رابط https — تملأ إطارها بلا تشويه.
/// الروابط تُحمَّل تلقائيًا فقط من مضيفات المصادر الرسمية؛ غيرها (قد يأتي من ملف مستورد) لا يُطلب إلا بضغطك —
/// حتى لا يكشف ملفٌ اتصالك لموقع مجهول.
/// الأداء: كل صورة تُصغَّر لحجم مكانها على الشاشة (لا تُفك بحجمها الأصلي)، خارج خيط الواجهة، مع ذاكرة في الرام وعلى القرص.
/// [smart]: القص حول الوجه (Vision على الجهاز) بدل المنتصف — للأغلفة الكبيرة.
struct PhotoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    let ref: String
    /// true = تُعرض الصورة كاملة (للعارض)، false = تملأ الإطار.
    var fit = false
    var smart = false
    /// دائرة وجه: الوجه في وسطها وكبير، حتى لو الصورة لجسمها كامل.
    var face = false
    /// الصورة كاملة داخل الإطار (بلا قص) فوق خلفية ممّوهة منها — لصور الأعمال (لقطات المشاهد بنسب مختلفة).
    var whole = false
    /// مصدر اخترته أنت (مثل أغلفة إضافات المشاهدة) — يُحمَّل تلقائيًا بلا زر.
    var trusted = false
    var rotation: [String] = []
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var allowedRef: String?
    @State private var img: UIImage?
    @State private var loadedKey = ""
    @State private var failed = false
    @State private var focus: UnitPoint?
    @State private var spot: FaceSpot?

    static let trustedHosts = ["theporndb.net", "metadataapi.net", "stashdb.org", "ytimg.com", "wikimedia.org", "wikipedia.org", "twimg.com", "cdninstagram.com", "fbcdn.net", "redgifs.com", "bsky.app"]
    static func isTrusted(_ u: URL) -> Bool {
        guard let h = u.host?.lowercased() else { return false }
        return trustedHosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    var body: some View {
        GeometryReader { geo in
            let px = ImageLoader.bucket(max(geo.size.width, geo.size.height) * scale * (face ? 2 : 1), fit: fit)
            let key = "\(ref)#\(px)"
            Group {
                if let img {
                    ZStack {
                        picture(img, size: geo.size).id(loadedKey).transition(.opacity)
                    }
                } else if ref.hasPrefix("https://"), let u = URL(string: ref), !(trusted || Self.isTrusted(u) || allowedRef == ref) {
                    ZStack {
                        placeholder
                        Button { allowedRef = ref } label: {
                            Label("تحميل الصورة من \(u.host ?? "")", systemImage: "arrow.down.circle").font(Theme.font(11))
                        }.buttonStyle(.bordered).padding(6)
                    }
                } else {
                    if !failed && (ref.hasPrefix("https://") || ref.hasPrefix("file:")) { Theme.surface } else { placeholder }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // الصورة العريضة تتمدد خارج الإطار: القص يخفيها بس منطقة اللمس كانت تبقى وتغطي الكرت اللي جنبه
            .contentShape(Rectangle())
            .task(id: [key, allowedRef ?? "", scenePhase == .active ? "on" : "off"] + rotation) {
                await load(key: key, px: px)
                guard rotation.count > 1, scenePhase == .active else { return }
                var cursor = 0
                while !Task.isCancelled {
                    cursor = (cursor + 1) % rotation.count
                    let next = rotation[cursor]
                    let deadline = ContinuousClock.now.advanced(by: .seconds(1))
                    let local = next.hasPrefix("file:")
                    let safe = next.hasPrefix("https://") && URL(string: next).map(Self.isTrusted) == true
                    let frame = (local || safe) ? await ImageLoader.load(next, px: px, store: model.store, priority: .low) : nil
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard !Task.isCancelled else { return }
                    guard let frame else { continue }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) {
                        img = frame
                        loadedKey = "\(next)#\(px)"
                    }
                }
            }
        }
        .clipped()
    }

    @MainActor func load(key: String, px: CGFloat) async {
        if key == loadedKey, img != nil { return }
        // نفس العرض انعاد استخدامه لصورة ثانية (ممثلة ثانية): ما نخلي صورة القديمة ظاهرة لين تحمّل الجديدة أو تفشل
        if img != nil, let cut = loadedKey.lastIndex(of: "#") {
            let shown = String(loadedKey[..<cut])
            if shown != ref && !rotation.contains(shown) { img = nil; loadedKey = ""; focus = nil; spot = nil }
        }
        // ذاكرة فورية (بلا وميض)
        if let hit = ImageLoader.cached(ref, px: px, store: model.store) { img = hit; loadedKey = key; await detectFocus(hit); return }
        if ref.hasPrefix("https://"), let u = URL(string: ref), !(trusted || Self.isTrusted(u) || allowedRef == ref) { return }
        failed = false
        let got = await ImageLoader.load(ref, px: px, store: model.store)
        if Task.isCancelled { return }
        if let got { img = got; loadedKey = key; await detectFocus(got) } else if img == nil { failed = true }
    }

    @MainActor func detectFocus(_ image: UIImage) async {
        if face, spot == nil { spot = await FaceFocus.spot(ref, image); focus = spot.map { UnitPoint(x: $0.x, y: $0.y) }; return }
        guard smart || whole, !fit, focus == nil else { return }
        focus = await FaceFocus.focus(ref, image)
    }

    @ViewBuilder func picture(_ image: UIImage, size: CGSize) -> some View {
        if fit {
            Image(uiImage: image).resizable().scaledToFit().frame(width: size.width, height: size.height)
        } else {
            let lowRes = smart && image.size.height * image.scale < size.height * scale * 0.55
            // «كاملة» فقط حين تكون نسبتها قريبة من الإطار؛ ملصق طولي في إطار أفقي يملأ الإطار حول الوجه بدل شريط ضيق
            let ratio = (image.size.width / max(image.size.height, 1)) / max(size.width / max(size.height, 1), 0.01)
            let showWhole = whole && ratio > 0.6 && ratio < 1.7
            ZStack {
                if showWhole || lowRes {
                    // صورة صغيرة: لا تُكبَّر حتى تتشوش — تُعرض كاملة فوق خلفية ممّوهة منها
                    filled(image, size, .center).blur(radius: 24, opaque: true).opacity(lowRes ? 1 : 0.7)
                    Image(uiImage: image).resizable().scaledToFit()
                        .mask { if lowRes { Self.softEdges } else { Rectangle() } }   // الصورة الكبيرة تذوب في خلفيتها بدل حد قاطع
                        .frame(width: size.width, height: size.height)
                } else {
                    filled(image, size, focus ?? FaceFocus.defaultFocus(image, size), zoom: faceZoom(image, size))
                }
            }
        }
    }

    private static var softEdges: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22), .init(color: .black, location: 0.78), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
    }

    /// تعبئة الإطار مع إبقاء نقطة [f] (الوجه) في الوسط قدر الإمكان، بلا تشويه.
    /// كم نقرّب عشان الوجه ياخذ أغلب الدائرة (بحد: ما تتشوش).
    private func faceZoom(_ image: UIImage, _ size: CGSize) -> CGFloat {
        guard face, let s = spot, s.h > 0 else { return 1 }
        let h = max(size.height, size.width * image.size.height / max(image.size.width, 1))   // طول الصورة بعد ما تملى الإطار
        return min(2.6, max(1, size.height * 0.62 / max(1, CGFloat(s.h) * h)))
    }
    func filled(_ image: UIImage, _ size: CGSize, _ f: UnitPoint, zoom: CGFloat = 1) -> some View {
        let iw = max(image.size.width, 1), ih = max(image.size.height, 1)
        let s = max(size.width / iw, size.height / ih) * zoom
        let w = iw * s, h = ih * s
        let ox = min(0, max(size.width - w, size.width / 2 - f.x * w))
        let oy = min(0, max(size.height - h, size.height / 2 - f.y * h))
        return Image(uiImage: image).resizable().frame(width: w, height: h)
            .offset(x: ox, y: oy)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .environment(\.layoutDirection, .leftToRight)
    }

    private var placeholder: some View {
        ZStack { Theme.surface; Image(systemName: "person.crop.rectangle").font(.system(size: 24, weight: .light)).foregroundStyle(Theme.muted.opacity(0.45)) }
    }
}

/// تحميل الصور: الروابط عبر Nuke (ذاكرة رام + قرص، دمج الطلبات المكررة، فك وتصغير خارج خيط الواجهة)،
/// وصور الجهاز عبر ImageIO. الحجم المطلوب يُقرَّب لدرجات ثابتة حتى لا يُعاد التحميل مع كل تغيّر صغير في الإطار.
enum ImageLoader {
    static let pipeline: ImagePipeline = {
        var c = ImagePipeline.Configuration.withDataCache(name: "com.favlib.images", sizeLimit: 600 << 20)
        c.imageCache = ImageCache(costLimit: 160 << 20, countLimit: 800)
        // صور ThePornDB/StashDB بطيئة على بعض الشبكات: مهلة أقصر (تفشل وتعيد بدل ما تعلّق)، اتصالات أكثر،
        // والصور الظاهرة لها أولوية على صور التبديل والتحميل المسبق (priority .low).
        let conf = DataLoader.defaultConfiguration
        conf.timeoutIntervalForRequest = 20
        conf.httpMaximumConnectionsPerHost = 8
        c.dataLoader = DataLoader(configuration: conf)
        c.dataLoadingQueue.maxConcurrentOperationCount = 10
        return ImagePipeline(configuration: c)
    }()

    static func bucket(_ px: CGFloat, fit: Bool) -> CGFloat {
        let steps: [CGFloat] = [160, 320, 640, 1000, 1500, 2400]
        let want = fit ? max(px, 1500) : max(px, 1)
        return steps.first { $0 >= want } ?? 2400
    }

    static func request(_ u: URL, px: CGFloat, priority: ImageRequest.Priority = .normal) -> ImageRequest {
        ImageRequest(url: u, processors: [ImageProcessors.Resize(size: CGSize(width: px, height: px), unit: .pixels, contentMode: .aspectFill, crop: false, upscale: false)], priority: priority)
    }

    static func cached(_ ref: String, px: CGFloat, store: Store) -> UIImage? {
        if ref.hasPrefix("file:") { return LocalImages.cached(store.photoURL(ref), max: Int(px)) }
        guard ref.hasPrefix("https://"), let u = URL(string: ref) else { return nil }
        return pipeline.cache.cachedImage(for: request(u, px: px), caches: [.memory])?.image
    }

    static func load(_ ref: String, px: CGFloat, store: Store, priority: ImageRequest.Priority = .high) async -> UIImage? {
        if ref.hasPrefix("file:") { return await LocalImages.load(store.photoURL(ref), max: Int(px)) }
        guard ref.hasPrefix("https://"), let u = URL(string: ref) else { return nil }
        if let img = try? await pipeline.image(for: request(u, px: px, priority: priority)) { return img }
        // محاولة ثانية واحدة للصور الظاهرة (شبكة متقطعة)
        guard priority != .low, !Task.isCancelled else { return nil }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard !Task.isCancelled else { return nil }
        return try? await pipeline.image(for: request(u, px: px, priority: priority))
    }
}

/// وين الوجه في صورة: وسطه وارتفاعه (0–1 من الصورة)، ونسبة عرض الصورة لطولها. ارتفاع 0 = ما فيها وجه واضح.
struct FaceSpot: Codable, Sendable { var x = 0.5, y = 0.3, h = 0.0, r = 0.0 }

/// موضع الوجه في الصورة (Vision على الجهاز، مرة واحدة لكل صورة، وينحفظ) — للقص حول الوجه بدل المنتصف.
enum FaceFocus {
    nonisolated(unsafe) private static var memo: [String: FaceSpot] = WatchFiles.read("faces.json", [String: FaceSpot].self) ?? [:]
    /// اللي يروح للتلفزيون: كما كان وقت فتح التطبيق، عشان ما تنرفع المكتبة مع كل وجه جديد.
    static let sent: [String: FaceSpot] = { lock.lock(); defer { lock.unlock() }; return memo }()
    private static let lock = NSLock()

    static func known(_ ref: String) -> FaceSpot? { lock.lock(); defer { lock.unlock() }; return memo[ref] }
    static func spot(_ ref: String, _ image: UIImage) async -> FaceSpot? {
        if let hit = known(ref) { return hit }
        guard let cg = image.cgImage else { return nil }
        let out = await Task.detached(priority: .utility) { () -> FaceSpot in
            let req = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
            let r = Double(cg.width) / Double(max(cg.height, 1))
            guard let f = (req.results ?? []).max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) else { return FaceSpot(r: r) }
            let b = f.boundingBox   // إحداثيات Vision: الأصل أسفل اليسار
            return FaceSpot(x: b.midX, y: 1 - b.midY, h: b.height, r: r)
        }.value
        keep(ref, out)
        return out
    }
    private static func keep(_ ref: String, _ s: FaceSpot) {
        lock.lock()
        if memo.count > 6000 { memo.removeAll() }
        memo[ref] = s; let all = memo
        lock.unlock()
        WatchFiles.write("faces.json", all, delay: 5)
    }
    static func focus(_ ref: String, _ image: UIImage) async -> UnitPoint? { await spot(ref, image).map { UnitPoint(x: $0.x, y: $0.y) } }

    /// أغلفة ممثلاتك وحدة وحدة، بعد ما يهدى التطبيق.
    @MainActor static func sweep(_ m: AppModel) async {
        _ = sent
        guard !DemoData.enabled else { return }
        try? await Task.sleep(for: .seconds(120))
        for p in m.performers where !p.cover.isEmpty && known(p.cover) == nil {
            while UIApplication.shared.applicationState != .active || DataSaver.expensive { try? await Task.sleep(for: .seconds(20)) }
            let web = p.cover.hasPrefix("https://")
            if web, URL(string: p.cover).map(PhotoView.isTrusted) != true { continue }
            if let img = await ImageLoader.load(p.cover, px: 640, store: m.store, priority: .low) { _ = await spot(p.cover, img) }
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    /// بلا كشف: الصورة الطولية في إطار أعرض منها تُقص من الثلث العلوي (حيث الوجه غالبًا) لا من المنتصف.
    static func defaultFocus(_ image: UIImage, _ size: CGSize) -> UnitPoint {
        let ir = image.size.height / max(image.size.width, 1), fr = size.height / max(size.width, 1)
        return ir > fr * 1.05 ? UnitPoint(x: 0.5, y: 0.3) : .center
    }
}

/// حالة فارغة: السبب، وزر واحد يحلّه.
struct EmptyStateView: View {
    let icon: String, title: String, message: String
    /// زر يحل المشكلة مباشرة بدل ما تبقى الشاشة فاضية.
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: Space.m) {
            EmptyStateText(icon: icon, title: title, message: message)
            if let actionTitle, let action {
                Button { Haptic.tap(); action() } label: { PrimaryLabel(text: actionTitle) }
                    .buttonStyle(PressScale()).padding(.top, Space.xs)
            }
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// أيقونة وعنوان وسبب — الجزء المشترك بين كل الحالات الفارغة.
struct EmptyStateText: View {
    let icon: String, title: String, message: String
    var body: some View {
        VStack(spacing: Space.m) {
            Image(systemName: icon).font(.system(size: 38, weight: .light)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            Text(title).font(Theme.display(19)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            if !message.isEmpty { Text(message).font(Theme.font(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).lineSpacing(4) }
        }
    }
}

/// شكل الزر الأساسي (واحد في الشاشة).
struct PrimaryLabel: View {
    let text: String; var icon: String? = nil
    var body: some View {
        HStack(spacing: Space.s) { if let icon { Image(systemName: icon) }; Text(text).fixedSize() }
            .font(Theme.font(16, .semibold)).foregroundStyle(Theme.onPrimary)
            .padding(.horizontal, 22).frame(minHeight: 48).background(Theme.primary, in: Capsule())
    }
}

/// صور الجهاز مصغّرة (ImageIO) خارج خيط الواجهة، مع ذاكرة — فلا يعلق التمرير ولا فتح الملفات.
enum LocalImages {
    nonisolated(unsafe) static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 120 << 20; return c }()
    static func cached(_ url: URL?, max: Int) -> UIImage? {
        guard let url else { return nil }
        return cache.object(forKey: "\(url.path)#\(max)" as NSString)
    }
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
