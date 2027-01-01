import SwiftUI
import UIKit
import WebKit
import UIKit.UIGestureRecognizerSubclass
import FavCore

/// التطبيق قدّام؟ (من أي مكان على الخيط الرئيسي)
@MainActor enum UIState { static var active: Bool { UIApplication.shared.applicationState == .active } }

/// فيه فيديو شغّال؟ التجهيز وفحص المواقع ما يزاحمونه.
@MainActor final class PlayerActivity {
    static let shared = PlayerActivity()
    private var open = 0
    var playing: Bool { open > 0 || Blackout.shared.on }
    func enter() { open += 1 }
    func leave() { open = max(0, open - 1); if open == 0 { QuickExits.shared.closed() } }
}
extension View {
    /// شاشة فيديو: وهي مفتوحة ما يتجهز شي من المواقع بالخلفية.
    func playerScreen() -> some View { onAppear { PlayerActivity.shared.enter() }.onDisappear { PlayerActivity.shared.leave() } }
}

/// متى لمس الشاشة آخر مرة: مستمع ما ياخذ اللمسة ولا يأخرها.
@MainActor final class TouchClock: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private(set) static var last = Date()
    private static weak var window: UIWindow?
    static func watch() {
        guard window == nil, let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let g = TouchClock(target: nil, action: nil)
        g.cancelsTouchesInView = false; g.delaysTouchesBegan = false; g.delaysTouchesEnded = false
        g.delegate = g
        w.addGestureRecognizer(g)
        window = w
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { Self.last = Date(); state = .failed }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
}

extension NetworkWatch {
    /// استخدم الـVPN مع المواقع قبل: بدونه ما ندخلها لحالنا.
    static var everUsedVPN: Bool {
        get { UserDefaults.standard.bool(forKey: "sites_vpn") }
        set { UserDefaults.standard.set(newValue, forKey: "sites_vpn") }
    }
}

/// يجهّز «من المواقع» لحاله: كل نتايج كل مفضلة مرة في اليوم، وأعمال مكتبته اللي بدون رابط («لقيت لك»).
/// على الواي فاي، والتطبيق مفتوح وما لمسه من دقيقة ونص، وكم دقيقة في الخلفية لمن يسمح iOS. ما يزاحم فيديو. نفس tv/.../sites/SitePrep.kt.
@MainActor final class SitePrep {
    static let shared = SitePrep()
    private var started = false
    private init() {}

    func loop(_ m: AppModel) async {
        guard !started, !DemoData.enabled else { return }
        started = true
        await SiteStore.shared.load()
        await SiteNewsStore.shared.load()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            TouchClock.watch()
            guard free else { continue }
            let work = Task { await step(m) }
            while !work.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if !free { work.cancel() }
                if stepDone { break }
            }
            _ = await work.value
        }
    }

    private var stepDone = false
    private var free: Bool {
        UIState.active && Date().timeIntervalSince(TouchClock.last) > 90 && !PlayerActivity.shared.playing && allowed
    }
    /// الشبكة والبطارية والطريق للمواقع.
    var allowed: Bool {
        SitesPrefs.shared.prepare && !DataSaver.expensive && !ProcessInfo.processInfo.isLowPowerModeEnabled && (!NetworkWatch.everUsedVPN || NetworkWatch.vpnActive())
    }

    /// شي واحد يتجهز، اللي انتظر أكثر أول. false = كل شي جديد.
    @discardableResult func step(_ m: AppModel) async -> Bool {
        stepDone = false
        defer { stepDone = true }
        if await SiteFollows.shared.look(m, max: 1) { return true }
        if await SiteRescue.shared.step(m) { return true }
        if await SiteUpgrader.shared.step(m) { return true }
        let store = SiteNewsStore.shared
        let favs = m.performers.filter { ($0.fav || $0.rating >= 4) && !$0.isMinor }
        let ready = Set(WatchAvail.shared.map.keys), works = m.works, news = store.news
        let next = await Task.detached(priority: .utility) { news.next(favs: favs, works: works, ready: ready, now: nowMs()) }.value
        switch next {
        case .performer(let p)?:
            guard let s = SiteFeed.Setup(p.name, depth: .deep, model: m) else { store.update { $0.prep[p.id] = nowMs() }; return true }
            let hits = await SiteFeed.hits(s, depth: .deep)
            if Task.isCancelled { return true }
            let hers = Self.works(p, m)
            store.update { $0.prepared(p.id, hits, now: nowMs(), works: hers) }
            return true
        case .work(let w)?:
            guard let q = SitesQuery.forWork(w) else { store.update { $0.triedWork(w.key, nil, who: [], now: nowMs()) }; return true }
            let hits = await SitesNet.searchAll(q, sites: SitesPrefs.shared.enabled)
            if Task.isCancelled { return true }
            let best = SiteNews.pick(hits, work: w, stats: SitesPrefs.shared.stats)
            store.update { $0.triedWork(w.key, best, who: w.who.map(\.id), now: nowMs()) }
            return true
        case nil: return false
        }
    }

    private static func works(_ p: Performer, _ m: AppModel) -> [String: FavCore.WorkGroup] {
        Dictionary(m.works.filter { g in g.who.contains { $0.id == p.id } }.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// داخل مهمة iOS الخلفية: لين [seconds] أو يخلص الشغل.
    func background(seconds: Double) async {
        guard let m = AppModel.shared, allowed, !DemoData.enabled else { return }
        await SiteStore.shared.load()
        await SiteNewsStore.shared.load()
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !Task.isCancelled, !UIState.active {
            let left = end.timeIntervalSinceNow
            guard ((try? await withTimeout(left) { await SitePrep.shared.step(m) }) ?? nil) == true else { break }
        }
    }

    /// النظرة اليومية على مفضلاته (اسمين وأول صفحة) وهو في «المشاهدة» بس مو في تبويب يسأل المواقع.
    func daily(_ m: AppModel) async {
        guard allowed else { return }
        let store = SiteNewsStore.shared
        await SiteStore.shared.load(); await store.load()
        await SiteFollows.shared.look(m, max: 6)
        for p in store.news.due(m.performers.filter { ($0.fav || $0.rating >= 4) && !$0.isMinor }, now: nowMs()) {
            if Task.isCancelled || PlayerActivity.shared.playing { return }
            guard let s = SiteFeed.Setup(p.name, depth: .row, model: m) else { continue }
            let hits = await SiteFeed.hits(s, depth: .row)
            if Task.isCancelled { return }
            let hers = Self.works(p, m)
            store.update { if hits.isEmpty { $0.nothing(p.id, now: nowMs()) } else { $0.step(p.id, hits, now: nowMs(), works: hers) } }
        }
    }
}

// MARK: «تعتيم»

/// يوقف الفيديو والشاشة كلها تصير سودا والإضاءة تنزل، بدون ما تطلع من الفيديو. أي لمسة ترجّع كل شي كما كان.
/// نافذة فوق التطبيق كله: تشتغل لكل مشغّل والمقاطع وصفحة الموقع.
@MainActor @Observable final class Blackout {
    static let shared = Blackout()
    private(set) var on = false
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var back: () -> Void = {}
    /// صفحات فيها مشغّل (صفحة الموقع، المقاطع المضمّنة): توقف وترجع كما كانت.
    @ObservationIgnored private let pages = NSHashTable<WKWebView>.weakObjects()
    @ObservationIgnored private var light: CGFloat?
    @ObservationIgnored private var sleep: Task<Void, Never>?
    @ObservationIgnored private var watchers: [NSObjectProtocol] = []
    private init() {}

    private final class Cover: UIViewController {
        var tap: () -> Void = {}
        override var prefersStatusBarHidden: Bool { true }
        override var prefersHomeIndicatorAutoHidden: Bool { true }
        override var supportedInterfaceOrientations: UIInterfaceOrientationMask { AppDelegate.mask }
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            view.isAccessibilityElement = true
            view.accessibilityLabel = "الشاشة معتّمة. المس مرتين عشان ترجع"
            view.accessibilityTraits = .button
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { tap() }
    }

    func cover(_ w: WKWebView) { pages.add(w) }

    /// [pause] يوقف الفيديو، و[resume] ينادى لمن ترجع الصورة (شغّله لو كان شغّال).
    func show(pause: () -> Void = {}, resume: @escaping () -> Void = {}) {
        guard !on, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        pause()
        for w in pages.allObjects { w.setAllMediaPlaybackSuspended(true) {} }
        back = resume; on = true
        let w = UIWindow(windowScene: scene), c = Cover()
        c.tap = { [weak self] in self?.hide() }
        w.rootViewController = c
        w.windowLevel = .alert + 1
        w.isHidden = false
        window = w
        dim()
        UIApplication.shared.isIdleTimerDisabled = true
        // ساعة وهي سودا: نخلي الجوال ينام
        sleep = Task { try? await Task.sleep(nanoseconds: 3_600_000_000_000); if !Task.isCancelled { UIApplication.shared.isIdleTimerDisabled = false } }
        let n = NotificationCenter.default
        // إضاءة الجوال ترجع لو طلع من التطبيق
        watchers = [n.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Blackout.shared.undim() } },
                    n.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Blackout.shared.dim() } }]
    }
    private func dim() { guard on, light == nil else { return }; light = UIScreen.main.brightness; UIScreen.main.brightness = 0 }
    private func undim() { if let l = light { UIScreen.main.brightness = l }; light = nil }

    func hide() {
        guard on else { return }
        on = false
        undim()
        sleep?.cancel(); sleep = nil
        UIApplication.shared.isIdleTimerDisabled = false
        watchers.forEach { NotificationCenter.default.removeObserver($0) }; watchers = []
        window?.isHidden = true; window = nil
        for w in pages.allObjects { w.setAllMediaPlaybackSuspended(false) {} }
        let b = back; back = {}
        b()
    }
}

/// زر «تعتيم» بشكل أزرار المشغّلات.
struct BlackoutButton: View {
    var pause: () -> Void = {}
    var resume: () -> Void = {}
    var body: some View {
        Button { Blackout.shared.show(pause: pause, resume: resume) } label: {
            Image(systemName: "moon.fill").font(.system(size: 15)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
        }.accessibilityLabel("تعتيم")
    }
}
