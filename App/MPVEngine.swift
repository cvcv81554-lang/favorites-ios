import SwiftUI
import AVFoundation
import Metal
import Libmpv

// محرك التشغيل: mpv (نفس محرك Nuvio وIINA) بدل VLC — أثبت مع روابط الديبريد، ويشغّل MKV/HEVC/10-bit،
// ويعرف بدقة متى يحمّل فعلًا (paused-for-cache) فما تبقى الدائرة وهو يشتغل.
// كل استدعاءات mpv على طابور واحد خاص؛ الواجهة تستقبل الأحداث على الخيط الرئيسي.

final class MPVMetalLayer: CAMetalLayer {
    // MoltenVK يغيّر خصائص الطبقة من خيط الرسم؛ تغييرها خارج الخيط الرئيسي يسبب كراش — ننقلها للرئيسي (مثل Nuvio).
    private func onMain(_ f: @escaping () -> Void) { if Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) } }
    // ونتجاهل مقاس 1x1 المؤقت عشان ما يرمش الفيديو.
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            guard newValue.width > 1 && newValue.height > 1 else { return }
            if !Thread.isMainThread && super.drawableSize == newValue { return }
            onMain { super.drawableSize = newValue }
        }
    }
    override var pixelFormat: MTLPixelFormat {
        get { super.pixelFormat }
        set { if !Thread.isMainThread && super.pixelFormat == newValue { return }; onMain { super.pixelFormat = newValue } }
    }
    override var colorspace: CGColorSpace? {
        get { super.colorspace }
        set { if !Thread.isMainThread && super.colorspace == newValue { return }; onMain { super.colorspace = newValue } }
    }
    override var framebufferOnly: Bool {
        get { super.framebufferOnly }
        set { if !Thread.isMainThread && super.framebufferOnly == newValue { return }; onMain { super.framebufferOnly = newValue } }
    }
    override var maximumDrawableCount: Int {
        get { super.maximumDrawableCount }
        set { if !Thread.isMainThread && super.maximumDrawableCount == newValue { return }; onMain { super.maximumDrawableCount = newValue } }
    }
    override var edrMetadata: CAEDRMetadata? {
        get { super.edrMetadata }
        set { onMain { super.edrMetadata = newValue } }
    }
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set { if !Thread.isMainThread && super.wantsExtendedDynamicRangeContent == newValue { return }; onMain { super.wantsExtendedDynamicRangeContent = newValue } }
    }
}

final class MPVCore: @unchecked Sendable {
    enum Event {
        case startFile
        case fileLoaded
        case restart
        case ended(eof: Bool, error: Bool, stopped: Bool)
        case double(String, Double?)
        case flag(String, Bool)
        case tracks(String)
    }
    static let defaultUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
    let layer = MPVMetalLayer()
    private var mpv: OpaquePointer?
    private let queue = DispatchQueue(label: "favorites.mpv", qos: .userInitiated)
    var onEvent: ((Event) -> Void)?

    init?() {
        guard let m = mpv_create() else { return nil }
        mpv = m
        layer.framebufferOnly = true
        layer.backgroundColor = UIColor.black.cgColor
        layer.contentsScale = UIScreen.main.nativeScale
        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(m, "wid", MPV_FORMAT_INT64, &wid)
        let lowMem = ProcessInfo.processInfo.physicalMemory < 4 * 1024 * 1024 * 1024
        for (k, v) in [("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk"),
                       ("hwdec", "videotoolbox"), ("hwdec-software-fallback", "300"),
                       ("video-rotate", "no"), ("keep-open", "yes"), ("config", "no"), ("audio-display", "no"),
                       ("subs-fallback", "yes"), ("sub-scale-with-window", "yes"),
                       ("volume-max", "200"),
                       // تخزين أكبر + انتظار ٤ ثواني من البيانات قبل الاستئناف: بدل ما يوقف ويكمل كل ثانية على شبكة بطيئة
                       ("cache", "yes"), ("cache-secs", "120"), ("network-timeout", "30"),
                       ("demuxer-max-bytes", lowMem ? "96MiB" : "256MiB"), ("demuxer-max-back-bytes", lowMem ? "24MiB" : "48MiB"),
                       ("demuxer-readahead-secs", "90"),
                       ("cache-pause-initial", "yes"), ("cache-pause-wait", "4"),
                       ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5"),
                       ("user-agent", MPVCore.defaultUA)] {
            mpv_set_option_string(m, k, v)
        }
        mpv_request_log_messages(m, "no")
        guard mpv_initialize(m) >= 0 else { mpv_terminate_destroy(m); mpv = nil; return nil }
        for (n, f) in [("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE), ("speed", MPV_FORMAT_DOUBLE),
                       ("pause", MPV_FORMAT_FLAG), ("paused-for-cache", MPV_FORMAT_FLAG), ("eof-reached", MPV_FORMAT_FLAG),
                       ("seeking", MPV_FORMAT_FLAG), ("track-list/count", MPV_FORMAT_INT64)] {
            mpv_observe_property(m, 0, n, f)
        }
        mpv_set_wakeup_callback(m, { ctx in
            Unmanaged<MPVCore>.fromOpaque(ctx!).takeUnretainedValue().readEvents()
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    func command(_ args: [String]) {
        queue.async { [self] in
            guard let mpv else { return }
            var c: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
            mpv_command(mpv, &c)
            for p in c { free(UnsafeMutablePointer(mutating: p)) }
        }
    }
    func set(_ name: String, _ value: String) {
        queue.async { [self] in if let mpv { mpv_set_property_string(mpv, name, value) } }
    }
    private func readEvents() {
        queue.async { [weak self] in
            while let self, let mpv = self.mpv, let e = mpv_wait_event(mpv, 0)?.pointee, e.event_id != MPV_EVENT_NONE {
                var out: Event?
                switch e.event_id {
                case MPV_EVENT_START_FILE: out = .startFile
                case MPV_EVENT_FILE_LOADED: out = .fileLoaded
                case MPV_EVENT_PLAYBACK_RESTART: out = .restart
                case MPV_EVENT_END_FILE:
                    let end = e.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    out = .ended(eof: end.reason == MPV_END_FILE_REASON_EOF, error: end.reason == MPV_END_FILE_REASON_ERROR,
                                 stopped: end.reason == MPV_END_FILE_REASON_STOP || end.reason == MPV_END_FILE_REASON_QUIT || end.reason == MPV_END_FILE_REASON_REDIRECT)
                case MPV_EVENT_PROPERTY_CHANGE:
                    let p = e.data.assumingMemoryBound(to: mpv_event_property.self).pointee
                    let name = String(cString: p.name)
                    switch p.format {
                    case MPV_FORMAT_DOUBLE: out = .double(name, p.data?.assumingMemoryBound(to: Double.self).pointee)
                    case MPV_FORMAT_FLAG: out = .flag(name, (p.data?.assumingMemoryBound(to: Int32.self).pointee ?? 0) != 0)
                    case MPV_FORMAT_INT64:
                        if name == "track-list/count", let c = mpv_get_property_string(mpv, "track-list") {
                            out = .tracks(String(cString: c)); mpv_free(c)
                        }
                    default: if name == "time-pos" || name == "duration" { out = .double(name, nil) }
                    }
                default: break
                }
                if let out { DispatchQueue.main.async { self.onEvent?(out) } }
            }
        }
    }

    /// يوقف ويحرر المشغّل في الخلفية (ينتظر mpv يخلص بدون ما يعلّق الواجهة).
    /// الطبقة تبقى حية لين يخلص (self ممسوك داخل الإغلاق) — تحريرها قبل كان سبب كراش VLC.
    func destroy() {
        onEvent = nil
        queue.async { [self] in
            guard let m = mpv else { return }
            mpv_set_wakeup_callback(m, nil, nil)
            mpv = nil
            mpv_terminate_destroy(m)
            withExtendedLifetime(layer) {}
        }
    }

    deinit {
        // أمان: لو انحذف بدون destroy، لا نخلي mpv يرسل أحداث لكائن محذوف.
        guard let m = mpv else { return }
        mpv_set_wakeup_callback(m, nil, nil)
        let l = layer
        DispatchQueue.global(qos: .utility).async { mpv_terminate_destroy(m); withExtendedLifetime(l) {} }
    }
}

/// واجهة المشغّل اللي تستخدمها شاشة التشغيل (نفس أسماء المحرك القديم).
@MainActor @Observable final class PlayerEngine {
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
    var patience: Double = 20
    var currentURL = ""
    private var loaded = false
    private var started = false
    private var firstT = -1.0
    private var paused = false
    private var cacheWait = false
    private var seeking = false
    @ObservationIgnored private var awaitingStart = false
    private var vol: Int32 = 100
    @ObservationIgnored private var _core: MPVCore?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// خفيف: SwiftUI ينشئ نسخ مؤقتة من @State مع كل رسم للشاشة الأم — mpv يُنشأ فقط عند أول استخدام فعلي.
    init() {}

    var core: MPVCore? {
        if let c = _core { return c }
        guard !closed, let c = MPVCore() else { return nil }
        _core = c
        c.onEvent = { [weak self] e in self?.handle(e) }
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?._core?.set("pause", "yes"); self?._core?.set("vid", "no") }
            },
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?._core?.set("vid", "auto") }
            },
        ]
        return c
    }

    var looksLikePlaceholder: Bool { loaded && length > 0 && length < 90 && time > 0.5 }
    var stalled: Bool { time < 0.5 && Date().timeIntervalSince(loadedAt) > patience && !failed }

    func load(_ item: PlayItem, from: Double) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard !closed else { return }
        guard let core else { failed = true; return }
        time = 0; length = 0; failed = false; ended = false; paused = false; buffering = true; loaded = false; started = false; firstT = -1; seeking = false; cacheWait = false; audio = []; subs = []
        loadedAt = Date(); currentURL = item.url
        // كل البيانات الخاصة اللي تطلبها الإضافة (mpv يرسلها كلها — ما نحتاج وسيط)
        let hs = item.headers.filter { $0.key.lowercased() != "user-agent" }
            .map { "\($0.key): \($0.value.replacingOccurrences(of: ",", with: "\\,"))" }.joined(separator: ",")
        core.set("http-header-fields", hs)
        core.set("user-agent", item.headers.first(where: { $0.key.lowercased() == "user-agent" })?.value ?? MPVCore.defaultUA)
        core.set("start", from > 1 ? String(format: "%.1f", from) : "none")
        core.set("pause", "no")
        if rate != 1 { core.set("speed", String(format: "%.2f", rate)) }
        awaitingStart = true
        core.command(["loadfile", item.url, "replace"])
    }

    private func handle(_ e: MPVCore.Event) {
        // بعد loadfile: أحداث الملف القديم (نهايته STOP وموضعه) توصل متأخرة — نتجاهلها لين يبدأ الجديد.
        // كانت تخلي الرابط الجديد يُحسب فاشل فينقفز للبديل ولو كان شغّال.
        if awaitingStart {
            if case .startFile = e { awaitingStart = false }
            return
        }
        switch e {
        case .startFile:
            break
        case .fileLoaded:
            loaded = true; _core?.set("start", "none")
        case .restart:
            started = true; seeking = false
        case .ended(let eof, let error, let stopped):
            if eof { ended = true }
            if error || (!loaded && !eof && !stopped) { failed = true }
        case .double("time-pos", let t?):
            guard t.isFinite else { break }
            if abs(t - time) >= 0.25 || t < time { time = t }   // أقل إعادة رسم
            if firstT < 0 { firstT = t } else if loaded && abs(t - firstT) > 0.3 { started = true }   // الوقت يتقدم فعلًا
        case .double("duration", let d?):
            if d.isFinite, d > 0, d != length { length = d }
        case .flag("pause", let p):
            paused = p
        case .flag("paused-for-cache", let w):
            cacheWait = w
        case .flag("seeking", let k):
            seeking = k
        case .flag("eof-reached", let e):
            ended = e
        case .tracks(let json):
            parseTracks(json)
        default: break
        }
        // الدائرة فقط قبل أول صورة، أو إذا mpv فعلًا ينتظر التحميل/التقديم — مو مع كل حالة.
        let pl = loaded && !paused && !cacheWait && !ended
        let b = !failed && !ended && (!started || cacheWait || seeking)
        if playing != pl { playing = pl }
        if buffering != b { buffering = b }
    }

    private func parseTracks(_ json: String) {
        guard let l = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return }
        func label(_ t: [String: Any], _ i: Int) -> String {
            [t["title"] as? String, t["lang"] as? String].compactMap { $0 }.facts().ifEmpty("مسار \(i)")
        }
        let a = l.filter { $0["type"] as? String == "audio" }
        let s = l.filter { $0["type"] as? String == "sub" }
        audio = a.count > 1 ? a.enumerated().map { (Int32($0.element["id"] as? Int ?? $0.offset + 1), label($0.element, $0.offset + 1)) } : []
        subs = s.enumerated().map { (Int32($0.element["id"] as? Int ?? $0.offset + 1), label($0.element, $0.offset + 1)) }
    }

    func play() { _core?.set("pause", "no") }
    func pause() { _core?.set("pause", "yes") }
    func toggle() { _core?.set("pause", paused ? "no" : "yes"); paused.toggle(); playing = loaded && !paused && !cacheWait }
    func seek(_ s: Double) {
        guard s.isFinite else { return }
        let t = max(0, length > 0 ? min(s, length - 1) : s)
        time = t
        _core?.command(["seek", String(format: "%.2f", t), "absolute"])
    }
    func setRate(_ r: Float) { rate = r; _core?.set("speed", String(format: "%.2f", r)) }
    /// السرعة وهو ضاغط على الفيديو.
    var fastRate: Float { rate >= 2 ? 3 : 2 }
    func boost(_ on: Bool) { _core?.set("speed", String(format: "%.2f", on ? fastRate : rate)) }
    func setFill(_ on: Bool) { fill = on; _core?.set("panscan", on ? "1.0" : "0.0") }
    func selectAudio(_ id: Int32) { _core?.set("aid", "\(id)") }
    func selectSub(_ id: Int32?) { _core?.set("sid", id.map { "\($0)" } ?? "no") }
    var volume: Int32 {
        get { vol }
        set { vol = max(0, min(200, newValue)); _core?.set("volume", "\(vol)") }
    }
    /// إيقاف الملف الحالي (المشغّل يبقى جاهز لملف ثاني).
    func halt() { _core?.command(["stop"]) }
    /// إغلاق نهائي (في الخلفية — فوري للواجهة). بعده ما يقبل تشغيل جديد.
    func stop() {
        closed = true
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        _core?.destroy()
        _core = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }

/// سطح الفيديو.
struct MPVSurface: UIViewRepresentable {
    let c: PlayerEngine
    final class Surface: UIView {
        var video: CALayer? { didSet { oldValue?.removeFromSuperlayer(); if let video { layer.addSublayer(video) } } }
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            video?.frame = bounds
            CATransaction.commit()
        }
    }
    func makeUIView(context: Context) -> Surface {
        let v = Surface(); v.backgroundColor = .black
        v.video = c.core?.layer
        return v
    }
    func updateUIView(_ v: Surface, context: Context) { if v.video == nil, let l = c.core?.layer { v.video = l } }
}
