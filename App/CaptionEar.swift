import Foundation
import AVFoundation
import Libmpv

/// يقرا صوت جزء من فيديو (أي صيغة يعرفها المشغّل) لملف خام، أسرع من وقته. ما يلمس الصورة ولا صوت الجوال.
final class CaptionEar: @unchecked Sendable {
    let file: URL
    private let lock = NSLock()
    private var _stop = false, _done = false, _bad = false
    var done: Bool { lock.lock(); defer { lock.unlock() }; return _done }
    var bad: Bool { lock.lock(); defer { lock.unlock() }; return _bad }
    func stop() { lock.lock(); _stop = true; lock.unlock() }
    private var stopped: Bool { lock.lock(); defer { lock.unlock() }; return _stop }

    init(url: String, headers: [String: String], from: Double, seconds: Double, rate: Int, float: Bool) {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("ear-\(UUID().uuidString).pcm")
        let path = file.path
        Thread.detachNewThread { [self] in
            run(url, headers, from, seconds, rate, float, path)
        }
    }
    private func finish(bad: Bool) { lock.lock(); _bad = bad; _done = true; lock.unlock() }

    private func run(_ url: String, _ headers: [String: String], _ from: Double, _ seconds: Double, _ rate: Int, _ float: Bool, _ path: String) {
        guard let m = mpv_create() else { return finish(bad: true) }
        let hs = headers.filter { $0.key.lowercased() != "user-agent" }
            .map { "\($0.key): \($0.value.replacingOccurrences(of: ",", with: "\\,"))" }.joined(separator: ",")
        let ua = headers.first { $0.key.lowercased() == "user-agent" }?.value ?? MPVCore.defaultUA
        for (k, v) in [("config", "no"), ("vid", "no"), ("sid", "no"), ("audio-display", "no"), ("ao", "pcm"), ("ao-pcm-file", path), ("ao-pcm-waveheader", "no"),
                       ("audio-samplerate", "\(rate)"), ("audio-channels", "mono"), ("audio-format", float ? "float" : "s16"),
                       ("hls-bitrate", "min"),   // الصوت يكفي: أصغر نسخة
                       ("cache", "yes"), ("demuxer-max-bytes", "32MiB"), ("demuxer-max-back-bytes", "1MiB"), ("network-timeout", "30"),
                       ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5"),
                       ("start", String(format: "%.2f", max(0, from))), ("length", String(format: "%.2f", seconds)),
                       ("user-agent", ua), ("http-header-fields", hs)] {
            mpv_set_option_string(m, k, v)
        }
        mpv_request_log_messages(m, "no")
        guard mpv_initialize(m) >= 0 else { mpv_terminate_destroy(m); return finish(bad: true) }
        let args: [String] = ["loadfile", url, "replace"]
        var c: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
        mpv_command(m, &c)
        for p in c { free(UnsafeMutablePointer(mutating: p)) }
        var failed = false
        let started = Date()
        while !stopped {
            guard let e = mpv_wait_event(m, 0.25)?.pointee else { break }
            if e.event_id == MPV_EVENT_END_FILE {
                let end = e.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                failed = end.reason == MPV_END_FILE_REASON_ERROR
                break
            }
            if e.event_id == MPV_EVENT_SHUTDOWN { break }
            if Date().timeIntervalSince(started) > 600 { failed = true; break }
        }
        mpv_terminate_destroy(m)   // يكتب الباقي ويقفل الملف
        finish(bad: failed)
    }
    /// طول الفيديو بالثواني، بدون ما يشتغل. nil = ما انفتح.
    static func length(_ url: String, _ headers: [String: String]) async -> Double? {
        await withCheckedContinuation { done in
            Thread.detachNewThread {
                guard let m = mpv_create() else { return done.resume(returning: nil) }
                let hs = headers.filter { $0.key.lowercased() != "user-agent" }
                    .map { "\($0.key): \($0.value.replacingOccurrences(of: ",", with: "\\,"))" }.joined(separator: ",")
                let ua = headers.first { $0.key.lowercased() == "user-agent" }?.value ?? MPVCore.defaultUA
                for (k, v) in [("config", "no"), ("vid", "no"), ("sid", "no"), ("ao", "null"), ("pause", "yes"), ("hls-bitrate", "min"), ("network-timeout", "30"), ("user-agent", ua), ("http-header-fields", hs)] { mpv_set_option_string(m, k, v) }
                mpv_request_log_messages(m, "no")
                guard mpv_initialize(m) >= 0 else { mpv_terminate_destroy(m); return done.resume(returning: nil) }
                let args: [String] = ["loadfile", url, "replace"]
                var c: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
                mpv_command(m, &c)
                for p in c { free(UnsafeMutablePointer(mutating: p)) }
                var len = 0.0
                let start = Date()
                while Date().timeIntervalSince(start) < 45 {
                    guard let e = mpv_wait_event(m, 0.25)?.pointee else { break }
                    if e.event_id == MPV_EVENT_END_FILE || e.event_id == MPV_EVENT_SHUTDOWN { break }
                    mpv_get_property(m, "duration", MPV_FORMAT_DOUBLE, &len)
                    if len > 1 { break }
                }
                mpv_terminate_destroy(m)
                done.resume(returning: len > 1 ? len : nil)
            }
        }
    }
    deinit { stop(); try? FileManager.default.removeItem(at: file) }
}
