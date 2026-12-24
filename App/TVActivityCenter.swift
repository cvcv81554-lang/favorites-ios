import ActivityKit
import SwiftUI
import FavCore

/// النشاط المباشر للي يشتغل على التلفزيون. يبدأ والتطبيق مفتوح بس (شرط iOS)، ويتحدث مع كل رد من التلفزيون،
/// وينتهي لحاله لما يوقف التلفزيون أو يصير الخبر قديم. kv: tv_activity {on, title}.
@MainActor final class TVActivityCenter {
    static let shared = TVActivityCenter()
    /// بعد كذا بلا خبر نقول «كان يشتغل».
    private static let staleAfter: TimeInterval = 15 * 60
    private var busy = false, again = false

    static func on(_ s: Store) -> Bool { s.kv("tv_activity")?["on"]?.bool ?? true }
    static func showsTitle(_ s: Store) -> Bool { s.kv("tv_activity")?["title"]?.bool ?? false }
    static func set(_ s: Store, _ k: String, _ v: Bool) { var o = s.kv("tv_activity")?.object ?? [:]; o[k] = .bool(v); try? s.setKV("tv_activity", .object(o)); shared.follow() }

    func start() { TVActivityActions.run = { a in await TVActivityCenter.shared.act(a) } }

    /// يطابق النشاط مع «يشتغل على التلفزيون». نداء ثاني أثناء العمل يندمج.
    func follow() {
        guard !DemoData.enabled else { return }
        if busy { again = true; return }
        busy = true
        Task { await sync(); busy = false; if again { again = false; follow() } }
    }

    private func sync() async {
        guard let store = AppModel.shared?.store else { return }
        let running = Activity<TVActivityAttributes>.activities
        guard Self.on(store), let np = TVSync.shared.tvNowPlaying, let tv = TVSync.shared.nowPlayingPair else { for a in running { await a.end(nil, dismissalPolicy: .immediate) }; return }
        var s = TVActivityAttributes.ContentState()
        s.title = Self.showsTitle(store) ? String(np.item.title.prefix(80)) : ""
        s.playing = np.playing; s.blackout = np.blackout; s.pos = np.pos; s.len = np.len; s.at = TVSync.shared.nowPlayingReceived
        let content = ActivityContent(state: s, staleDate: Date().addingTimeInterval(Self.staleAfter))
        let mine = running.first { $0.attributes.itemKey == np.item.key && $0.attributes.tvId == tv.id && ($0.activityState == .active || $0.activityState == .stale) }
        for a in running where a.id != mine?.id { await a.end(nil, dismissalPolicy: .immediate) }
        if let mine { await mine.update(content); return }
        guard np.playing, UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let can = TVSync.shared.feats[tv.id]?.contains("remote") == true
        _ = try? Activity.request(attributes: TVActivityAttributes(tvId: tv.id, tvName: tv.name, itemKey: np.item.key, canBlackout: can, canLock: can && TVSync.shared.canLock(tv)), content: content)
    }

    /// خلص وقته والتطبيق كان مقفل: ينشال أول ما نشتغل (فتح أو مهمة خلفية).
    func endStale() async {
        for a in Activity<TVActivityAttributes>.activities where a.activityState == .stale || (a.content.staleDate ?? .distantFuture) < Date() { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// زر من شاشة القفل. ممكن التطبيق صحى من الصفر، فنأخذ التلفزيون والعمل من النشاط نفسه.
    private func act(_ a: TVActivityAction) async {
        guard let live = Activity<TVActivityAttributes>.activities.first, let tv = TVSync.shared.pairs.first(where: { $0.id == live.attributes.tvId }) else { return }
        let ok: Bool
        switch a {
        case .pause, .resume: ok = await TVSync.shared.control(tv, live.attributes.itemKey, play: a == .resume)
        case .blackout, .light: ok = await TVSync.shared.remote(.blackout(a == .blackout), to: tv) == nil
        case .lock: ok = await TVSync.shared.remote(.lock, to: tv) == nil
        }
        var s = live.content.state
        let pos = livePosition(pos: s.pos, len: s.len, playing: s.playing, receivedAt: s.at)
        guard ok else {
            // التلفزيون ما رد: ما ندّعي إنه وقف. نعلّم إن اللي نعرفه صار قديم.
            await live.update(ActivityContent(state: s, staleDate: Date()))
            return
        }
        s.pos = pos; s.at = Date()
        switch a {
        case .pause: s.playing = false
        case .resume: s.playing = true
        case .blackout, .lock: s.blackout = true; s.playing = false   // التعتيم يوقف التشغيل
        case .light: s.blackout = false
        }
        await live.update(ActivityContent(state: s, staleDate: Date().addingTimeInterval(Self.staleAfter)))
        TVSync.shared.adjustNowPlaying { $0.playing = s.playing; $0.blackout = s.blackout }
    }
}
