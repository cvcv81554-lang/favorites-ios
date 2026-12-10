import SwiftUI
import AVKit
import VLCKitSPM
import FavCore

// مشغّل «المشاهدة» (VLC — كل الصيغ): تتبع التقدم، تبديل الرابط تلقائيًا لو ما اشتغل أو كان «يتجهز على الديبريد»،
// إيماءات (ضغطتين للتقديم، سحب للصوت والإضاءة)، سرعة، تعبئة الشاشة، قفل، مؤقت نوم، تخطي المقدمة، لحظاتك،
// وعند النهاية: «شاهدته» + تقييم + التالي.

struct PlayItem: Identifiable {
    let url: String
    let title: String
    var headers: [String: String] = [:]
    var start: Double = 0
    var watch: WatchItem? = nil
    var native = false
    var addon = ""
    /// روابط بديلة (بالترتيب) لو هذا ما اشتغل.
    var alts: [AddonStream] = []
    /// هاش التورنت (للتشغيل المباشر عن طريق الريل ديبريد) واسم الملف.
    var hash = ""
    var filename = ""
    var id: String { url.isEmpty ? hash : url }

    init(url: String, title: String, headers: [String: String] = [:], start: Double = 0, watch: WatchItem? = nil, native: Bool = false, addon: String = "", alts: [AddonStream] = [], hash: String = "", filename: String = "") {
        self.url = url; self.title = title; self.headers = headers; self.start = start; self.watch = watch; self.native = native
        self.addon = addon; self.alts = alts; self.hash = hash; self.filename = filename
    }
    init(_ s: AddonStream, title: String, start: Double, watch: WatchItem?, alts: [AddonStream]) {
        self.init(url: s.url, title: title, headers: s.headers, start: start, watch: watch, addon: s.addon, alts: alts,
                  hash: torrentHash(infoHash: s.infoHash, url: s.url) ?? "", filename: s.filename)
    }
}

/// يقدر يشتغل؟ رابط مباشر، أو تورنت والريل ديبريد متصل.
@MainActor func canPlay(_ s: AddonStream) -> Bool {
    s.playable || (RealDebrid.shared.enabled && torrentHash(infoHash: s.infoHash, url: s.url) != nil)
}

func fmtTime(_ s: Double) -> String { let t = Int(max(0, s)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }
func fmtLeft(_ s: Double) -> String { let m = Int(s / 60); return m >= 60 ? "باقي \(m / 60) س \(m % 60) د" : "باقي \(max(1, m)) د" }

/// يبني عنصر تشغيل من أفضل رابط، والباقي بدائل.
@MainActor func playItem(_ item: WatchItem, _ streams: [AddonStream], from: Double) -> PlayItem? {
    let ok = streams.filter(canPlay)
    guard let first = ok.first else { return nil }
    return PlayItem(first, title: item.title, start: from, watch: item, alts: Array(ok.dropFirst().prefix(10)))
}

/// يتأكد إن الرابط فيه العمل فعلًا قبل التشغيل: بعض الإضافات لمن يكون التورنت مو جاهز على الديبريد
/// ترجع فيديو قصير «Caching on your debrid» بدل العمل — نعرفه من حجمه الصغير.
enum StreamProbe {
    enum Result { case ok(String), notReady, http(Int), unknown }
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30; c.timeoutIntervalForResource = 40
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"]
        return URLSession(configuration: c)
    }()
    /// [unknown] = ما قدرنا نتأكد (مهلة/شبكة) — نخلي VLC يجربه بنفسه بدل ما نرفضه.
    static func check(_ url: String, headers: [String: String]) async -> Result {
        guard !url.hasPrefix("file:"), let u = URL(string: url) else { return .ok(url) }
        let t0 = Date()
        let r: Result = await withTaskGroup(of: Result?.self) { g in
            g.addTask { await run(u, url, headers) }
            g.addTask { try? await Task.sleep(nanoseconds: 12_000_000_000); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first ?? .unknown
        }
        DiagLog.shared.info("Watch probe \(u.host ?? "?") → \(r) \(Int(Date().timeIntervalSince(t0) * 1000))ms")
        return r
    }
    private static func run(_ u: URL, _ url: String, _ headers: [String: String]) async -> Result {
        var r = URLRequest(url: u)
        r.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        // نقرأ الرؤوس بس (لو السيرفر تجاهل Range ما ننزل الملف كامل)
        guard let res = try? await session.bytes(for: r) else { return .unknown }
        res.0.task.cancel()
        guard let h = res.1 as? HTTPURLResponse else { return .unknown }
        let final = h.url?.absoluteString ?? url
        if h.statusCode >= 400 { return .http(h.statusCode) }
        var total: Int64 = 0
        if let cr = h.value(forHTTPHeaderField: "Content-Range"), let n = cr.split(separator: "/").last.flatMap({ Int64($0) }) { total = n }
        else if h.statusCode == 200, h.expectedContentLength > 0 { total = h.expectedContentLength }
        let low = final.lowercased()
        if low.contains("caching") || low.contains("placeholder") || low.contains("not_cached") || low.contains("notcached") { return .notReady }
        let type = (h.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if type.contains("text/html") || type.contains("json") { return total > 0 && total < 2_000_000 ? .http(415) : .unknown }
        // عمل كامل أكبر بكثير من 40MB؛ الأصغر = شاشة الانتظار
        if total > 0 && total < 40_000_000 { return .notReady }
        return .ok(final)
    }
}

// MARK: المتحكم

@MainActor @Observable final class VLCController: NSObject {
    let player = VLCMediaPlayer()
    var time: Double = 0
    var length: Double = 0
    var playing = false
    var buffering = true
    var failed = false
    var ended = false
    var audio: [(Int32, String)] = []
    var subs: [(Int32, String)] = []
    var rate: Float = 1
    var fill = false
    var loadedAt = Date()
    @ObservationIgnored weak var view: UIView?
    @ObservationIgnored private var timer: Timer?

    /// نافذة صغيرة (PiP) — VLCKit 4.
    var pip: (any VLCPictureInPictureWindowControlling)?
    var pipActive = false
    @ObservationIgnored lazy var pipMedia = PiPMedia(self)

    func attach(_ v: UIView) { view = v; player.drawable = v }

    func load(_ item: PlayItem, from: Double) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        time = 0; length = 0; failed = false; ended = false; buffering = true; audio = []; subs = []
        loadedAt = Date()
        guard let u = URL(string: item.url) else { failed = true; return }
        guard let media = VLCMedia(url: u) else { failed = true; return }
        media.addOption(":network-caching=3000")
        if let ua = item.headers["User-Agent"] ?? item.headers["user-agent"] { media.addOption(":http-user-agent=\(ua)") }
        if let rf = item.headers["Referer"] ?? item.headers["referer"] { media.addOption(":http-referrer=\(rf)") }
        if let v = view { player.drawable = v }
        player.media = media
        player.play()
        if rate != 1 { player.rate = rate }
        if from > 10 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.player.time = VLCTime(int: Int32(from * 1000)) } }
        if timer == nil { timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } } }
    }
    func tick() {
        time = Double(player.time.intValue) / 1000
        length = Double(player.media?.length.intValue ?? 0) / 1000
        playing = player.isPlaying
        buffering = player.state == .opening
        if player.state == .error { failed = true }
        if player.state == .stopped && length > 60 && time > length - 8 { ended = true }
        if audio.isEmpty { let t = player.audioTracks; if t.count > 1 { audio = t.enumerated().map { (Int32($0.offset), $0.element.trackName) } } }
        if subs.isEmpty { let t = player.textTracks; if !t.isEmpty { subs = t.enumerated().map { (Int32($0.offset), $0.element.trackName) } } }
        if fill { applyScale() }
    }
    /// فيديو قصير جدًا لعمل كامل = شاشة «Caching on your debrid» من الإضافة.
    var looksLikePlaceholder: Bool { length > 0 && length < 90 && time > 0.5 }
    /// كم ثانية ننتظر قبل ما نعتبر الرابط معلّق (الروابط اللي ما تأكدنا منها تاخذ وقت أطول).
    var patience: Double = 20
    var stalled: Bool { time < 0.5 && Date().timeIntervalSince(loadedAt) > patience && !failed }

    func toggle() { player.isPlaying ? player.pause() : player.play() }
    func seek(_ s: Double) { player.time = VLCTime(int: Int32(max(0, min(s, length > 0 ? length - 1 : s)) * 1000)) }
    func setRate(_ r: Float) { rate = r; player.rate = r }
    func setFill(_ on: Bool) { fill = on; if !on { player.scaleFactor = 0 } else { applyScale() } }
    private func applyScale() {
        guard let v = view else { return }
        let vs = player.videoSize
        guard vs.width > 0, vs.height > 0, v.bounds.width > 0 else { return }
        let sc = v.window?.screen.scale ?? 3
        let f = Float(max(v.bounds.width * sc / vs.width, v.bounds.height * sc / vs.height))
        if abs(player.scaleFactor - f) > 0.01 { player.scaleFactor = f }
    }
    var volume: Int32 {
        get { player.audio?.volume ?? 100 }
        set { player.audio?.volume = max(0, min(200, newValue)) }
    }
    /// إغلاق فوري: إيقاف VLC قد يأخذ ثواني، فنسويه في الخلفية.
    func stop() {
        timer?.invalidate(); timer = nil
        let p = player
        p.drawable = nil
        DispatchQueue.global(qos: .userInitiated).async { p.stop() }
    }
}

struct VLCSurface: UIViewRepresentable {
    let c: VLCController
    func makeUIView(context: Context) -> UIView {
        let v = PiPDrawableView(); v.backgroundColor = .black; v.owner = c
        Task { @MainActor in c.attach(v) }
        return v
    }
    func updateUIView(_ v: UIView, context: Context) {}
}

// MARK: الشاشة

struct VLCPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let play: PlayItem
    @State private var cur: PlayItem?
    @State private var c = VLCController()
    @State private var controls = true
    @State private var scrub: Double?
    @State private var hide: Task<Void, Never>?
    @State private var finished = false
    @State private var rating = false
    @State private var stars = 0
    @State private var tags: Set<String> = []
    @State private var next: WatchItem?
    @State private var countdown = 0
    @State private var toast = ""
    @State private var allFailed = false
    @State private var caching = false
    @State private var playedOK = false
    @State private var locked = false
    @State private var flash = ""
    @State private var gestureStart: Double?
    @State private var sleepAt: Date?
    @State private var stopAtEnd = false
    @State private var tried = 0
    @State private var secsSince = 0.0
    @State private var checking = false
    @State private var retryIn = 0
    @State private var retries = 0
    @State private var rdWait: PlayItem?
    @State private var rdProgress = 0.0
    @State private var rdSpeed: Int64 = 0
    @State private var rdPoll = 0
    @State private var blocked = 0
    @State private var reasons: [String: Int] = [:]
    @State private var lastResort = false
    @State private var playingHash = ""
    @State private var identified = false
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1
    let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var item: PlayItem { cur ?? play }
    var w: WatchItem? { item.watch }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCSurface(c: c).ignoresSafeArea().scaleEffect(zoom).clipped()
            if !locked && !rating { gestureLayer }
            if (c.buffering || caching || checking) && !c.failed && !rating && !allFailed && rdWait == nil {
                VStack(spacing: 10) {
                    ProgressView().tint(.white).scaleEffect(1.4)
                    if checking { Text(caching ? "الرابط مو جاهز على الديبريد — أجرب غيره (\(tried + 1))…" : "أتأكد إن الرابط جاهز…").font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.8)) }
                }.allowsHitTesting(false)
            }
            if allFailed && !rating && rdWait == nil { failCard }
            if rdWait != nil && !rating && !playedOK { rdCard }
            if controls && !rating && !allFailed && !locked { overlay.transition(.opacity) }
            if locked { lockOverlay }
            if !flash.isEmpty { Text(flash).font(Theme.font(15, .bold)).padding(.horizontal, 16).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark).allowsHitTesting(false) }
            if !toast.isEmpty { VStack { Text(toast).font(Theme.font(12.5, .semibold)).padding(.horizontal, 14).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark).padding(.top, 60); Spacer() }.allowsHitTesting(false) }
            if rating { rateCard.transition(.scale(scale: 0.95).combined(with: .opacity)) }
        }
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            Orientation.allow(.allButUpsideDown); autoHide()
            if let w, WatchHistory.shared.entry(w.key)?.done == true { WatchHistory.shared.markDone(w, false) }
            Task { try? await Task.sleep(nanoseconds: 150_000_000); await begin(item) }
        }
        .onReceive(ticker) { _ in tick() }
        .onChange(of: c.ended) { _, e in if e { ended() } }
        .onDisappear {
            save(); WatchStats.shared.flush(model); WatchHistory.shared.exportProgress(model)
            c.stop(); Orientation.allow(.portrait)
        }
    }

    // MARK: المنطق

    func tick() {
        if c.playing && !rating { secsSince += 1; if secsSince >= 5 { if let w { WatchStats.shared.tick(w, secs: secsSince, model) }; secsSince = 0; save() } }
        if c.time > 3, !playedOK {
            playedOK = true; caching = false; rdWait = nil
            AddonHealth.shared.play(item.addon, ok: true)
            if !playingHash.isEmpty { RealDebrid.shared.markPlayed(playingHash) }
            identify()
        }
        if let wait = rdWait, !playedOK { rdPoll += 1; if rdPoll % 5 == 0 { Task { await pollRD(wait) } } }
        if !playedOK, !checking, !allFailed, item.watch != nil, c.failed || c.stalled || c.looksLikePlaceholder { failover(placeholder: c.looksLikePlaceholder) }
        if allFailed, retryIn > 0 { retryIn -= 1; if retryIn == 0 { Task { await refetch() } } }
        checkFinish()
        if let s = sleepAt, Date() >= s { sleepAt = nil; c.player.pause(); show("مؤقت النوم: وقّفت التشغيل") }
        if rating, countdown > 0 { countdown -= 1; if countdown == 0, let next { Task { await playNext(next) } } }
    }

    /// يجرب الرابط ثم البدائل بالترتيب حتى يلقى رابط فيه العمل فعلًا.
    /// مثل Nuvio: لو الريل ديبريد متصل والرابط تورنت، نسأل الريل ديبريد مباشرة —
    /// الجاهز يشتغل فورًا من الديبريد، واللي ينزّل نخليه ينزل ونعرض النسبة.
    func begin(_ start: PlayItem) async {
        var p = start
        checking = true; allFailed = false; rdWait = nil; blocked = 0; reasons = [:]
        defer { checking = false }
        var waiting: PlayItem?
        var firstUntested: PlayItem?
        for _ in 0..<10 {
            var tryAddon = !p.url.isEmpty
            if RealDebrid.shared.enabled, !p.url.hasPrefix("file:"), !p.hash.isEmpty {
                let r = await RealDebrid.shared.resolve(hash: p.hash, filenameHint: p.filename, item: p.watch, keepIfDownloading: waiting == nil)
                switch r {
                case .ready(let u, _, _):
                    playingHash = p.hash
                    // لو فيه تورنت ثاني كان ينتظر وما احتجناه، نشيله
                    if let wt = waiting, wt.hash != p.hash { Task { await RealDebrid.shared.delete(wt.hash) } }
                    launch(p, url: u)
                    return
                case .downloading(_, let prog, let speed, _):
                    caching = true; tryAddon = false
                    if waiting == nil { waiting = p; rdProgress = prog; rdSpeed = speed }
                case .blocked:
                    blocked += 1; tryAddon = false; reasons["محجوب من الريل ديبريد", default: 0] += 1
                case .failed(let why):
                    DiagLog.shared.info("Watch RD: \(why)")   // نجرب رابط الإضافة نفسه
                }
            }
            if tryAddon {
                let r = await StreamProbe.check(p.url, headers: p.headers)
                switch r {
                case .ok(let final): playingHash = ""; launch(p, url: final); return
                case .unknown:
                    // ما قدرنا نتأكد — نخلي VLC يفتحه بنفسه ونصبر عليه أكثر
                    playingHash = ""; launch(p, url: p.url, patience: 60); return
                case .notReady: caching = true; AddonHealth.shared.play(p.addon, ok: false); reasons["مو جاهز على الديبريد", default: 0] += 1
                case .http(let code):
                    AddonHealth.shared.play(p.addon, ok: false); reasons["خطأ \(code)", default: 0] += 1
                    if firstUntested == nil { firstUntested = p }
                }
            }
            guard !p.alts.isEmpty else { break }
            var alts = p.alts
            let n = alts.removeFirst()
            tried += 1
            p = PlayItem(n, title: p.title, start: p.start, watch: p.watch, alts: alts)
        }
        cur = p
        c.player.stop()
        if let waiting {
            // ما فيه رابط جاهز — العمل ينزل على الديبريد الحين، ويشتغل لحاله لمن يخلص
            rdWait = waiting; rdPoll = 0
            return
        }
        // آخر محاولة: نخلي VLC يفتح أول رابط مباشرة (يمكن الفحص غلط)
        if let ft = firstUntested, !lastResort {
            lastResort = true
            show("آخر محاولة: أفتح الرابط مباشرة")
            launch(ft, url: ft.url, patience: 45)
            return
        }
        allFailed = true
        if caching, retries < 5 { retryIn = 60 }
    }

    /// يشغّل الرابط (مع الوسيط المحلي لو الرابط يحتاج بيانات خاصة).
    func launch(_ p: PlayItem, url: String, patience: Double = 20) {
        cur = p; playedOK = false; identified = false
        c.patience = patience
        DiagLog.shared.info("Watch play \(URL(string: url)?.host ?? "?") patience=\(Int(patience))")
        var u = url
        if LocalProxy.needed(p.headers), let px = LocalProxy.shared.url(for: url, headers: p.headers) { u = px }
        c.load(PlayItem(url: u, title: p.title, headers: p.headers, start: p.start, watch: p.watch, addon: p.addon, alts: p.alts, hash: p.hash, filename: p.filename), from: p.start)
    }

    /// يتابع تنزيل الديبريد؛ أول ما يجهز يشتغل.
    func pollRD(_ wait: PlayItem) async {
        let r = await RealDebrid.shared.resolve(hash: wait.hash, filenameHint: wait.filename, item: wait.watch)
        switch r {
        case .ready(let u, _, _):
            playingHash = wait.hash; rdWait = nil; caching = false
            show("جهز على الديبريد ✓")
            launch(wait, url: u)
        case .downloading(_, let prog, let speed, _):
            rdProgress = prog; rdSpeed = speed
        case .blocked, .failed:
            rdWait = nil; allFailed = true
        }
    }

    /// بعد ما يشتغل: بصمة الملف ← StashDB، أو المطابقة بالمدة — عشان يرتبط بمكتبتك بدقة.
    func identify() {
        guard !identified, let w = item.watch else { return }
        identified = true
        let url = c.player.media?.url?.absoluteString ?? item.url
        let headers = item.headers
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if let m = await Fingerprint.identify(w, url: url, headers: headers, model) {
                let enriched = await Fingerprint.enrich(w, m, model)
                if var p = cur { p.watch = enriched; cur = p }
                if !m.unknown.isEmpty { show("فيه \(m.unknown.count) ممثلة بالعمل مو في مكتبتك") }
                return
            }
            if let g = Fingerprint.byDuration(w, seconds: c.length) {
                for meta in w.metas { await WatchIndex.shared.setFix(meta.id, model) { $0.work = g.key } }
                if var p = cur, var pw = p.watch { pw.workKey = g.key; pw.title = g.t; p.watch = pw; cur = p }
            }
        }
    }

    /// فشل أثناء التشغيل (انقطع/علّق) ⇒ الرابط اللي بعده.
    func failover(placeholder: Bool) {
        AddonHealth.shared.play(item.addon, ok: false)
        if placeholder { caching = true }
        var alts = item.alts
        guard !alts.isEmpty else { c.player.stop(); allFailed = true; if caching, retries < 5 { retryIn = 60 }; return }
        let n = alts.removeFirst()
        tried += 1
        show(placeholder ? "مو جاهز على الديبريد — جرّبت رابط ثاني" : "الرابط ما اشتغل — جرّبت رابط ثاني")
        let p = PlayItem(n, title: item.title, start: item.start, watch: item.watch, alts: alts)
        Task { await begin(p) }
    }

    func retryLater() { retryIn = 0; Task { await refetch() } }

    /// يجيب الروابط من جديد (بعد ما يكون الديبريد نزّل) ويعيد المحاولة.
    func refetch() async {
        guard let w else { return }
        retries += 1; allFailed = false; caching = false; tried = 0
        let s = await WatchFeed.shared.streams(w, AddonStore.shared, force: true)
        if let p = playItem(w, s, from: item.start) { await begin(p) } else { allFailed = true }
    }

    func save() {
        guard let w, !finished, c.time > 5, playedOK, !c.looksLikePlaceholder else { return }
        WatchHistory.shared.progress(w, pos: c.time, len: c.length, stream: item)
    }

    /// وصلت 90% (أو انتهى) ⇒ «شاهدته» في المكتبة مرة وحدة.
    func checkFinish(force: Bool = false) {
        guard let w, !finished, playedOK else { return }
        if force || (c.length > 120 && c.time / c.length >= 0.9) {
            finished = true
            WatchHistory.shared.markDone(w)
            WatchLink.markSeen(w, model)
            WatchStats.shared.finished(w, model)
            WatchQueue.shared.remove(w.key)
            next = pickNext(after: w)
        }
    }
    func ended() {
        guard playedOK else { return }
        checkFinish(force: true)
        if w != nil { openRate() }
    }
    func openRate() {
        c.player.pause()
        stars = WatchLink.work(w!)?.r ?? 0
        if next != nil, WatchPrefs.autoNext, !stopAtEnd { countdown = 12 }
        withAnimation(.spring(duration: 0.35)) { rating = true }
    }
    func close() {
        if finished && w != nil && !rating { openRate() } else { dismiss() }
    }

    func pickNext(after w: WatchItem) -> WatchItem? {
        if let q = WatchQueue.shared.next(after: w.key), q.key != w.key { return q }
        let pool = WatchFeed.shared.items + WatchScan.shared.fresh
        let idx = WatchIndex.shared
        return pool.first { it in
            it.key != w.key && !Set(it.performerIds).isDisjoint(with: w.performerIds)
                && idx.work(it.workKey)?.seen != true && WatchHistory.shared.entry(it.key)?.done != true
        }
    }

    func playNext(_ n: WatchItem) async {
        countdown = 0
        show("أجهّز «\(n.title)»…")
        let s = await WatchFeed.shared.streams(n, AddonStore.shared)
        guard let p = playItem(n, s, from: WatchHistory.shared.entry(n.key).map { $0.done ? 0 : $0.pos } ?? 0) else { show("ما لقيت رابط للتالي"); return }
        withAnimation { rating = false }
        finished = false; playedOK = false; caching = false; allFailed = false; tags = []; stars = 0; next = nil
        tried = 0; retries = 0
        await begin(p)
    }

    func show(_ t: String) {
        withAnimation { toast = t }
        Task { try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation { if toast == t { toast = "" } } }
    }
    func flashMsg(_ t: String) {
        flash = t
        Task { try? await Task.sleep(nanoseconds: 700_000_000); if flash == t { flash = "" } }
    }

    var skipKey: String { norm(w?.studio ?? "") }
    var skipTo: Double { model.store.kv("watch_skip")?[skipKey]?.number ?? 45 }

    // MARK: الإيماءات

    var gestureLayer: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                zone(right: false, geo.size)
                zone(right: true, geo.size)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .ignoresSafeArea()
        .simultaneousGesture(MagnificationGesture()
            .onChanged { v in zoom = max(1, min(3, zoomBase * v)) }
            .onEnded { _ in if zoom < 1.05 { withAnimation { zoom = 1 } }; zoomBase = zoom; if zoom > 1 { flashMsg("تكبير \(String(format: "%.1f", zoom))×") } })
    }
    func zone(right: Bool, _ size: CGSize) -> some View {
        Color.clear.contentShape(Rectangle())
            .gesture(TapGesture(count: 2).onEnded {
                c.seek(c.time + (right ? 10 : -10)); flashMsg(right ? "+10 ث" : "−10 ث"); Haptic.soft()
            }.exclusively(before: TapGesture().onEnded { withAnimation { controls.toggle() }; autoHide() }))
            .simultaneousGesture(DragGesture(minimumDistance: 24).onChanged { v in
                guard abs(v.translation.height) > abs(v.translation.width) else { return }
                let d = -v.translation.height / max(1, size.height)
                if right {
                    if gestureStart == nil { gestureStart = Double(c.volume) }
                    let nv = Int32((gestureStart ?? 100) + d * 200)
                    c.volume = nv; flash = "🔊 \(Int(max(0, min(200, nv)) / 2))%"
                } else {
                    if gestureStart == nil { gestureStart = Double(UIScreen.main.brightness) }
                    let b = max(0, min(1, (gestureStart ?? 0.5) + d))
                    UIScreen.main.brightness = CGFloat(b); flash = "☀︎ \(Int(b * 100))%"
                }
            }.onEnded { _ in gestureStart = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { flash = "" } })
    }

    // MARK: الواجهات

    var overlay: some View {
        VStack {
            HStack(spacing: 10) {
                circleBtn("xmark") { close() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(Theme.font(14, .semibold)).lineLimit(1)
                    if tried > 0 { Text("رابط بديل \(tried)").font(Theme.font(10.5)).foregroundStyle(.white.opacity(0.6)) }
                }
                Spacer()
                if let w { circleBtn("mappin.and.ellipse") { WatchMoments.add(w, c.time, model); Haptic.success(); show("حفظت لحظة عند \(fmtTime(c.time))") } }
                circleBtn(c.fill ? "rectangle.compress.vertical" : "rectangle.expand.vertical") { c.setFill(!c.fill); autoHide() }
                if let pip = c.pip { circleBtn("pip.enter") { pip.startPictureInPicture() } }
                AirPlayButton().frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
                circleBtn("lock") { withAnimation { locked = true; controls = false } }
                Menu {
                    Section("السرعة") { ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in Button { c.setRate(Float(r)) } label: { if Float(r) == c.rate { Label(r == 1 ? "عادي" : "\(r.formatted())×", systemImage: "checkmark") } else { Text(r == 1 ? "عادي" : "\(r.formatted())×") } } } }
                    Section("مؤقت النوم") {
                        ForEach([15, 30, 60], id: \.self) { m in Button("بعد \(m) دقيقة") { sleepAt = Date().addingTimeInterval(Double(m) * 60); show("بيتوقف بعد \(m) دقيقة") } }
                        Button("نهاية هذا العمل") { stopAtEnd = true; show("بيتوقف لمن يخلص العمل") }
                        if sleepAt != nil || stopAtEnd { Button("إلغاء المؤقت", role: .destructive) { sleepAt = nil; stopAtEnd = false } }
                    }
                    if !c.audio.isEmpty { Section("الصوت") { ForEach(c.audio, id: \.0) { a in Button(a.1) { let t = c.player.audioTracks; if Int(a.0) < t.count { t[Int(a.0)].isSelectedExclusively = true } } } } }
                    if !c.subs.isEmpty { Section("الترجمة") { Button("بدون ترجمة") { c.player.deselectAllTextTracks() }; ForEach(c.subs, id: \.0) { s in Button(s.1) { let t = c.player.textTracks; if Int(s.0) < t.count { t[Int(s.0)].isSelectedExclusively = true } } } } }
                } label: { Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
            }.padding(.horizontal).padding(.top, 8).foregroundStyle(.white)
            Spacer()
            HStack(spacing: 46) {
                Button { c.seek(c.time - 10); autoHide() } label: { Image(systemName: "gobackward.10").font(.system(size: 26)) }
                Button { c.toggle(); autoHide() } label: { Image(systemName: c.playing ? "pause.fill" : "play.fill").font(.system(size: 38)).frame(width: 74, height: 74).background(.ultraThinMaterial, in: Circle()) }
                Button { c.seek(c.time + 10); autoHide() } label: { Image(systemName: "goforward.10").font(.system(size: 26)) }
            }.foregroundStyle(.white).environment(\.layoutDirection, .leftToRight)
            Spacer()
            HStack {
                if w != nil, c.time < skipTo - 3, c.time < 150, playedOK {
                    Text("تخطي المقدمة").font(Theme.font(13, .semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark)
                        .onTapGesture { c.seek(skipTo); autoHide() }
                        .onLongPressGesture {
                            guard !skipKey.isEmpty else { return }
                            var o = model.store.kv("watch_skip")?.object ?? [:]; o[skipKey] = .double(c.time.rounded())
                            try? model.store.setKV("watch_skip", .object(o)); Haptic.success(); show("المقدمة لهذا الاستديو تنتهي عند \(fmtTime(c.time))")
                        }
                }
                Spacer()
            }.padding(.horizontal, 18).foregroundStyle(.white)
            VStack(spacing: 4) {
                Slider(value: Binding(get: { scrub ?? c.time }, set: { scrub = $0 }), in: 0...max(1, c.length)) { on in if !on, let s = scrub { c.seek(s); scrub = nil; autoHide() } }
                    .tint(Theme.gold)
                HStack { Text(fmtTime(scrub ?? c.time)); Spacer(); Text(c.length > 0 ? "-" + fmtTime(c.length - (scrub ?? c.time)) : "") }.font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.8))
            }.environment(\.layoutDirection, .leftToRight).padding(.horizontal, 18).padding(.bottom, 14)
        }
        .background(LinearGradient(colors: [.black.opacity(0.65), .clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }

    func circleBtn(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
    }

    var lockOverlay: some View {
        VStack {
            Spacer()
            Button { withAnimation { locked = false; controls = true }; autoHide() } label: {
                Label("فك القفل", systemImage: "lock.open").font(Theme.font(13, .semibold)).padding(.horizontal, 16).padding(.vertical, 10).background(.ultraThinMaterial, in: Capsule())
            }.foregroundStyle(.white).environment(\.colorScheme, .dark).padding(.bottom, 40)
        }
    }

    var rdCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.and.arrow.down").font(.system(size: 34)).foregroundStyle(Theme.gold)
            Text("الديبريد ينزّل العمل الحين").font(Theme.font(16, .bold))
            ProgressView(value: rdProgress / 100).tint(Theme.gold).environment(\.layoutDirection, .leftToRight).frame(width: 220)
            Text("\(Int(rdProgress))%" + (rdSpeed > 0 ? " · \(ByteCountFormatter.string(fromByteCount: rdSpeed, countStyle: .file))/ث" : "")).font(Theme.font(13, .semibold)).foregroundStyle(.white.opacity(0.85))
            Text("ما لقيت رابط جاهز، فأرسلته للريل ديبريد. أول ما يخلص يشتغل هنا لحاله — ولو طلعت أنبهك لمن يجهز.").font(Theme.font(12)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            if blocked > 0 { Text("\(blocked) رابط محجوب من الريل ديبريد (فلتر الأسماء)").font(Theme.font(11)).foregroundStyle(Theme.copper) }
            HStack(spacing: 10) {
                Button("رجوع (يكمل التنزيل)") { dismiss() }.buttonStyle(.borderedProminent).tint(Theme.gold).foregroundStyle(.black)
                Button("روابط ثانية") { rdWait = nil; retryLater() }.buttonStyle(.bordered).tint(.white)
            }
        }
        .foregroundStyle(.white).padding(24).frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22)).environment(\.colorScheme, .dark)
    }

    var failCard: some View {
        VStack(spacing: 12) {
            Image(systemName: caching ? "hourglass" : "exclamationmark.triangle").font(.system(size: 34)).foregroundStyle(Theme.gold)
            Text(caching ? "العمل يتجهز على الديبريد" : blocked > 0 ? "الريل ديبريد حاجب الملف" : "تعذّر تشغيل الروابط").font(Theme.font(16, .bold))
            Text(caching ? "جرّبت \(tried + 1) رابط وكلها مو جاهزة. الإضافة أرسلتها للريل ديبريد عشان ينزّلها — عادة ياخذ دقيقة لين كم دقيقة." : "جرّبت \(tried + 1) رابط وما اشتغل منها شي — جرّب بعد شوي أو اختر رابط ثاني.")
                .font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            if !reasons.isEmpty { Text(reasons.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }.joined(separator: " · ")).font(Theme.font(11.5, .semibold)).foregroundStyle(Theme.copper).multilineTextAlignment(.center) }
            if retryIn > 0 { Text("بعيد المحاولة تلقائيًا بعد \(retryIn) ث (محاولة \(retries + 1) من 5)").font(Theme.font(12, .semibold)).foregroundStyle(Theme.gold) }
            HStack(spacing: 10) {
                Button { retryLater() } label: { Label("جرّب الحين", systemImage: "arrow.clockwise") }.buttonStyle(.borderedProminent).tint(Theme.gold).foregroundStyle(.black)
                Button("رجوع") { dismiss() }.buttonStyle(.bordered).tint(.white)
            }
        }
        .foregroundStyle(.white).padding(24).frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22)).environment(\.colorScheme, .dark)
    }

    static let tagChoices = ["أداء", "كيمياء", "تصوير", "إثارة", "قصة", "إضاءة"]
    var rateCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 38)).foregroundStyle(Theme.ok)
            Text("خلصته! انسجّل «شاهدته» في مكتبتك").font(Theme.font(15, .bold)).multilineTextAlignment(.center)
            Text(item.title).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(2).multilineTextAlignment(.center)
            RateStars(value: stars, set: { v in
                stars = v; countdown = 0
                if let w { WatchLink.rate(w, model, v) }
                Haptic.success()
            }, size: 32)
            FlowChips(items: Self.tagChoices, selected: tags) { t in
                countdown = 0
                if tags.contains(t) { tags.remove(t) } else { tags.insert(t) }
                if let w { WatchLink.tags(w, model, Array(tags)) }
            }
            if let next {
                Divider().overlay(.white.opacity(0.2))
                HStack(spacing: 10) {
                    PhotoView(ref: next.poster, trusted: true).frame(width: 72, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(countdown > 0 ? "التالي بعد \(countdown)" : "التالي").font(Theme.font(11)).foregroundStyle(Theme.gold)
                        Text(next.title).font(Theme.font(12.5, .semibold)).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Button { Task { await playNext(next) } } label: { Label("شغّل التالي", systemImage: "forward.end.fill") }.buttonStyle(.borderedProminent).tint(Theme.gold).foregroundStyle(.black)
                    Button("إغلاق") { dismiss() }.buttonStyle(.bordered).tint(.white)
                }
            } else {
                Button("تم") { dismiss() }.buttonStyle(.borderedProminent).tint(Theme.gold).foregroundStyle(.black)
            }
        }
        .foregroundStyle(.white).padding(24).frame(maxWidth: 360)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        .environment(\.colorScheme, .dark)
    }

    func autoHide() { hide?.cancel(); hide = Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if !Task.isCancelled, c.playing { withAnimation { controls = false } } } }
}

/// شرائح اختيار متعددة تلتف على أكثر من سطر.
struct FlowChips: View {
    let items: [String]
    let selected: Set<String>
    let tap: (String) -> Void
    var body: some View {
        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
        VStack(spacing: 8) {
            ForEach(rows, id: \.self) { r in
                HStack(spacing: 8) {
                    ForEach(r, id: \.self) { t in
                        let on = selected.contains(t)
                        Text(t).font(Theme.font(12, .semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                            .background(on ? Theme.gold : Color.white.opacity(0.12), in: Capsule())
                            .foregroundStyle(on ? .black : .white)
                            .onTapGesture { tap(t) }
                    }
                }
            }
        }
    }
}

struct RateStars: View {
    let value: Int
    let set: (Int) -> Void
    var size: CGFloat = 22
    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { i in
                Button { set(i) } label: { Image(systemName: i <= value ? "star.fill" : "star").font(.system(size: size)).foregroundStyle(Theme.gold) }.buttonStyle(.plain)
            }
        }.environment(\.layoutDirection, .leftToRight)
    }
}


/// زر AirPlay (لعرض الشاشة على التلفزيون).
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white; v.activeTintColor = UIColor(Theme.gold)
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}


// MARK: النافذة الصغيرة (VLCKit 4)

final class PiPDrawableView: UIView, VLCPictureInPictureDrawable {
    weak var owner: VLCController?
    func mediaController() -> (any VLCPictureInPictureMediaControlling)! {
        MainActor.assumeIsolated { owner?.pipMedia }
    }
    func pictureInPictureReady() -> (((any VLCPictureInPictureWindowControlling)?) -> Void)! {
        { [weak self] ctrl in
            DispatchQueue.main.async {
                guard let o = self?.owner else { return }
                o.pip = ctrl
                ctrl?.stateChangeEventHandler = { started in DispatchQueue.main.async { o.pipActive = started } }
            }
        }
    }
}

final class PiPMedia: NSObject, VLCPictureInPictureMediaControlling {
    private weak var c: VLCController?
    private let player: VLCMediaPlayer
    @MainActor init(_ c: VLCController) { self.c = c; self.player = c.player }
    func play() { player.play() }
    func pause() { player.pause() }
    func seek(by offset: Int64, completion: (() -> Void)!) {
        let t = Int64(player.time.intValue) + offset
        player.time = VLCTime(int: Int32(max(0, t)))
        completion?()
    }
    func mediaLength() -> Int64 { Int64(player.media?.length.intValue ?? 0) }
    func mediaTime() -> Int64 { Int64(player.time.intValue) }
    func isMediaSeekable() -> Bool { true }
    func isMediaPlaying() -> Bool { player.isPlaying }
}
