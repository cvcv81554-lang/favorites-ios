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
        text = parts.joined(separator: " | ")
    }
}

/// عنصر مخفي للقراءة من الاختبار + زر إعادة الضبط.
struct PerfOverlay: View {
    var body: some View {
        VStack(spacing: 0) {
            Text(PerfProbe.shared.text.isEmpty ? "-" : PerfProbe.shared.text).font(.system(size: 2)).opacity(0.02).accessibilityIdentifier("perf.label")
            Button(" ") { PerfProbe.shared.resetHitches() }.font(.system(size: 2)).opacity(0.02).accessibilityIdentifier("perf.reset")
            Button(" ") { PerfProbe.shared.publish() }.font(.system(size: 2)).opacity(0.02).accessibilityIdentifier("perf.publish")
        }.frame(width: 4, height: 12).allowsHitTesting(true)
    }
}

final class LinkTarget: NSObject {
    let fn: (CADisplayLink) -> Void
    init(_ fn: @escaping (CADisplayLink) -> Void) { self.fn = fn }
    @objc func tick(_ l: CADisplayLink) { fn(l) }
}
