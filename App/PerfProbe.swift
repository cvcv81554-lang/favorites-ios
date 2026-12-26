import SwiftUI
import QuartzCore

/// قياس الأداء من داخل التطبيق (وضع الاختبار ‎-UITestDemo فقط): زمن فتح ملف الممثلة من اللمس حتى أول إطار،
/// وتقطيع التمرير (إطارات متأخرة) عبر CADisplayLink. النتيجة تُقرأ من عنصر مخفي في اختبار الواجهة.
@Observable
final class PerfProbe {
    static let shared = PerfProbe()
    var text = ""
    @ObservationIgnored private var marks: [String: CFTimeInterval] = [:]
    @ObservationIgnored private var results: [String: [Int]] = [:]
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var last: CFTimeInterval = 0
    @ObservationIgnored private var hitchMs: Double = 0
    @ObservationIgnored private var frames = 0
    @ObservationIgnored private var since: CFTimeInterval = 0

    // MARK: قياس بدون لمس (الاختبار الآلي يقرأ الشاشة كلها على خيط الواجهة فيلوّث الرقم)
    @ObservationIgnored private var driver: CADisplayLink?
    @ObservationIgnored private var observer: CFRunLoopObserver?
    @ObservationIgnored private var woke: CFTimeInterval = 0
    @ObservationIgnored private var busy: Double = 0
    @ObservationIgnored private var worst: Double = 0
    @ObservationIgnored private var runs = 0

    /// يحرّك أكبر قائمة رأسية ظاهرة بسرعة [speed] نقطة/ثانية لمدة ٦ ثواني (صفر = سكون)، ويسجّل الإطارات المتأخرة
    /// ووقت انشغال خيط الواجهة الفعلي. يترك علامة في ‎/tmp فيأخذ CI عيّنة ‎`sample` من التطبيق في نفس اللحظة.
    @MainActor func measure(_ name: String, speed: CGFloat) {
        guard driver == nil else { return }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var best: UIScrollView?
        func walk(_ v: UIView) {
            if v.isHidden || v.alpha < 0.01 { return }
            if let s = v as? UIScrollView, s.window != nil, s.contentSize.height > s.bounds.height + 200, s.bounds.height > (best?.bounds.height ?? 200) { best = s }
            v.subviews.forEach(walk)
        }
        windows.forEach(walk)
        runs += 1
        FileManager.default.createFile(atPath: "/tmp/favprobe-\(runs)\(name)", contents: Data())
        if observer == nil {
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [weak self] _, a in
                guard let self else { return }
                let now = CACurrentMediaTime()
                if a == .afterWaiting { self.woke = now } else if self.woke > 0 { let d = now - self.woke; self.busy += d; self.worst = max(self.worst, d); self.woke = 0 }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }
        resetHitches(); busy = 0; worst = 0
        let begin = CACurrentMediaTime()
        var down: CGFloat = 1, prev = begin
        let target = LinkTarget { [weak self] _ in
            guard let self else { return }
            let now = CACurrentMediaTime(), dt = min(now - prev, 0.1); prev = now
            if speed > 0, let s = best {
                let top = -s.adjustedContentInset.top, end = max(top, s.contentSize.height - s.bounds.height + s.adjustedContentInset.bottom)
                var y = s.contentOffset.y + down * speed * dt
                if y >= end { y = end; down = -1 } else if y <= top { y = top; down = 1 }
                s.contentOffset.y = y
            }
            if now - begin >= 6 {
                self.driver?.invalidate(); self.driver = nil
                let secs = now - begin
                self.notes.append(String(format: "%@: hitch=%.0f busy=%.0f ms/s worst=%.0f ms frames=%d%@", name, self.hitchMs / secs, self.busy * 1000 / secs, self.worst * 1000, self.frames, best == nil ? " (no list)" : ""))
                self.publish()
            }
        }
        let l = CADisplayLink(target: target, selector: #selector(LinkTarget.tick(_:))); l.add(to: .main, forMode: .common); driver = l
    }
    @ObservationIgnored private var notes: [String] = []

    func start(_ k: String) { marks[k] = CACurrentMediaTime() }
    func stop(_ k: String, as name: String) {
        guard let t = marks[k] else { return }
        results[name, default: []].append(Int((CACurrentMediaTime() - t) * 1000))
        publish()
    }
    func stopOnce(_ k: String, as name: String) { stop(k, as: name); marks[k] = nil }

    /// يبدأ عدّ الإطارات المتأخرة من الآن.
    func resetHitches() {
        hitchMs = 0; frames = 0; since = CACurrentMediaTime(); last = 0
        if link == nil {
            let t = LinkTarget { [weak self] l in self?.tick(l) }
            let l = CADisplayLink(target: t, selector: #selector(LinkTarget.tick(_:))); l.add(to: .main, forMode: .common); link = l
        }
        publish()
    }
    private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        if last > 0 {
            let expected = l.targetTimestamp - l.timestamp
            let dt = now - last
            if expected > 0 && dt > expected * 1.5 { hitchMs += (dt - expected) * 1000 }
            frames += 1
        }
        last = now
    }
    func publish() {
        var parts = results.sorted { $0.key < $1.key }.map { k, v in "\(k)=\(v.map(String.init).joined(separator: ","))" }
        if since > 0 {
            let secs = max(0.001, CACurrentMediaTime() - since)
            parts.append(String(format: "hitch_ms=%.0f hitch_ratio_ms_per_s=%.1f frames=%d", hitchMs, hitchMs / secs, frames))
        }
        text = (notes + parts).joined(separator: " | ")
    }
}

/// شريط صغير (وضع الاختبار فقط) يقرأه اختبار الواجهة: النتائج + زرا إعادة الضبط والنشر.
struct PerfOverlay: View {
    var body: some View {
        HStack(spacing: 4) {
            Button { PerfProbe.shared.resetHitches() } label: { Text("R").frame(width: 44, height: 30).background(Color.gray.opacity(0.4)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityIdentifier("perf.reset")
            Button { PerfProbe.shared.publish() } label: { Text("P").frame(width: 44, height: 30).background(Color.gray.opacity(0.4)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityIdentifier("perf.publish")
            Button { PerfProbe.shared.measure("scroll", speed: 1500) } label: { Text("S").frame(width: 30, height: 30).background(Color.gray.opacity(0.4)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityIdentifier("perf.auto")
            Button { PerfProbe.shared.measure("idle", speed: 0) } label: { Text("I").frame(width: 30, height: 30).background(Color.gray.opacity(0.4)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityIdentifier("perf.idle")
            Text(PerfProbe.shared.text.isEmpty ? "-" : PerfProbe.shared.text).lineLimit(1).accessibilityIdentifier("perf.label").task { HangCatcher.start() }
        }
        .font(.system(size: 9, design: .monospaced)).foregroundStyle(.white)
        .padding(.horizontal, 6).frame(height: 34).background(.black, in: Capsule())
        .environment(\.layoutDirection, .leftToRight)
    }
}

final class LinkTarget: NSObject {
    let fn: (CADisplayLink) -> Void
    init(_ fn: @escaping (CADisplayLink) -> Void) { self.fn = fn }
    @objc func tick(_ l: CADisplayLink) { fn(l) }
}

/// Side branch only. A beat every 0.2 s from the main thread; silent for 2 s = its stack is written four times a second.
/// /tmp/favgap-<variant>: every silence and how long it was. /tmp/favstack-<variant>-<n>.txt: the looks.
enum HangCatcher {
    nonisolated(unsafe) static var main: pthread_t?
    nonisolated(unsafe) static var fd: Int32 = -1
    nonisolated(unsafe) static var last: CFTimeInterval = 0
    static func arg(_ k: String) -> String? { let a = ProcessInfo.processInfo.arguments; return a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
    static func on(_ k: String) -> Bool { ProcessInfo.processInfo.arguments.contains(k) }
    static func start() {
        guard main == nil, let name = arg("-hangName") else { return }
        main = pthread_self(); last = CACurrentMediaTime()
        RunLoop.main.add(Timer(timeInterval: 0.2, repeats: true) { _ in last = CACurrentMediaTime() }, forMode: .common)
        signal(SIGUSR2) { _ in
            guard HangCatcher.fd >= 0 else { return }
            withUnsafeTemporaryAllocation(of: UnsafeMutableRawPointer?.self, capacity: 400) { b in
                let n = backtrace(b.baseAddress!, 400)
                backtrace_symbols_fd(b.baseAddress!, n, HangCatcher.fd)
            }
        }
        Thread.detachNewThread {
            var k = 0, from: CFTimeInterval = 0
            func say(_ s: String) {
                let f = open("/tmp/favgap-\(name)", O_CREAT | O_WRONLY | O_APPEND, 0o644)
                _ = s.withCString { write(f, $0, strlen($0)) }; close(f)
            }
            say("start\n")
            while true {
                usleep(250_000)
                let gap = CACurrentMediaTime() - last
                if gap > 2, let m = main {
                    if from == 0 { from = last }
                    if k < 60 {
                        k += 1
                        fd = open("/tmp/favstack-\(name)-\(k).txt", O_CREAT | O_WRONLY | O_TRUNC, 0o644)
                        pthread_kill(m, SIGUSR2); usleep(150_000)
                        let f = fd; fd = -1; close(f)
                    }
                    if gap > 60 { say("DEAD\n"); exit(9) }
                } else if from > 0 { say(String(format: "gap %.1f\n", last - from)); from = 0 }
            }
        }
    }
}
