import Foundation
import Network
import CFNetwork
import UIKit
import UserNotifications
import FavCore

/// مراقبة الشبكة: حين يتغير الاتصال (واي فاي ↔ جوال، أو تشغيل/إيقاف VPN من تطبيق تختاره أنت)
/// تُمسح علامات «محجوب» فتُعاد تجربة المصادر تلقائيًا. التطبيق نفسه لا يتجاوز أي حماية ولا يشغّل VPN.
final class NetworkWatch: @unchecked Sendable {
    static let shared = NetworkWatch()
    private let monitor = NWPathMonitor()
    private var lastSig = ""
    private var started = false
    /// يُستدعى على الخيط الرئيسي عند تغيّر الشبكة (لا عند أول قراءة).
    var onChange: (() -> Void)?

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let ifs = path.availableInterfaces.map { "\($0.type)-\($0.name)" }.sorted().joined(separator: ",")
            let sig = "\(path.status == .satisfied)|\(ifs)|\(NetworkWatch.vpnActive())"
            DispatchQueue.main.async {
                guard let self else { return }
                let changed = !self.lastSig.isEmpty && sig != self.lastSig
                self.lastSig = sig
                if changed { TPDB.retryAfterNetworkChange(); self.onChange?() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "favorites.netwatch"))
    }

    /// هل يعمل VPN على الجهاز؟ (قراءة إعدادات النظام فقط — لا صلاحيات خاصة.)
    static func vpnActive() -> Bool {
        guard let dict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scoped = dict["__SCOPED__"] as? [String: Any] else { return false }
        return scoped.keys.contains { k in ["tap", "tun", "ppp", "ipsec", "utun"].contains { k.hasPrefix($0) } }
    }
}

/// السماح بالدوران مؤقتًا (لمشغل الفيديو بملء الشاشة فقط) — بقية التطبيق عمودي.
final class AppDelegate: NSObject, UIApplicationDelegate {
    nonisolated(unsafe) static var mask: UIInterfaceOrientationMask = .portrait
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { AppDelegate.mask }
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        DiagLog.shared.start()   // سجل الأداء والأعطال (على الجهاز فقط)
        UNUserNotificationCenter.current().delegate = AlertCenter.shared   // قبل ما ينتهي الإطلاق: الضغط على تنبيه يفتح التطبيق من الصفر
        TVActivityCenter.shared.start()
        PhotoSearch.register()
        _ = DataSaver.monitor
        Store.sideFiles = ["site_data": WatchFiles.dir.appendingPathComponent("site_data.json"), "user_sites": WatchFiles.dir.appendingPathComponent("user_sites.json")]
        return true
    }
    /// اختصارات أيقونة التطبيق: عند التشغيل من اختصار، وعند الضغط والتطبيق شغّال (QuickSceneDelegate).
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let u = options.urlContexts.first?.url { Task { @MainActor in LinkInbox.shared.take(u) } }
        if let t = options.shortcutItem?.type { Task { @MainActor in QuickLaunch.shared.pending = t } }
        let c = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        c.delegateClass = QuickSceneDelegate.self
        return c
    }
    /// تحميلات «المشاهدة» تكمل في الخلفية؛ iOS يصحّي التطبيق لمن تخلص.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        WatchDownloads.backgroundDone = completionHandler
        Task { @MainActor in _ = WatchDownloads.shared }
    }
}

enum Orientation {
    @MainActor static func allow(_ m: UIInterfaceOrientationMask) {
        AppDelegate.mask = m
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        if m == .portrait { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in } }
    }
}
