import SwiftUI
import AVFoundation
import Speech
import CryptoKit
import FavCore
import EarKit
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

// «ترجمة عربية»: الجوال يسمع كلام الفيديو، يكتبه، ويترجمه، كله على الجهاز (iOS 26). الأسطر تنحفظ مع الفيديو.
// تخدم مشغّلي الجوال، والتلفزيون لو طلبها (TVCaptions تحت). الروابط والنصوص ما تنكتب في أي سجل.

struct CaptionSource: Equatable, Sendable {
    var key: String
    var url: String
    var headers: [String: String] = [:]
    var len: Double
    /// الاستديو أو الموقع: لغة الكلام تنحفظ له.
    var home = ""
}

/// ملف لكل فيديو، بجهازك بس.
enum CaptionFiles {
    static let dir: URL = {
        let d = WatchFiles.dir.appendingPathComponent("captions", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static func file(_ key: String) -> URL {
        dir.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".json")
    }
    static func read(_ key: String, len: Double) -> CaptionTrack? {
        guard let d = try? Data(contentsOf: file(key)), let t = try? JSONDecoder().decode(CaptionTrack.self, from: d), t.fits(key, len) else { return nil }
        return t
    }
    static func read(_ key: String) -> CaptionTrack? {
        guard let d = try? Data(contentsOf: file(key)), let t = try? JSONDecoder().decode(CaptionTrack.self, from: d), t.key == key else { return nil }
        return t
    }
    static func write(_ t: CaptionTrack) {
        let u = file(t.key)
        Task.detached(priority: .utility) {
            if let d = try? JSONEncoder().encode(t) { try? d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        }
    }
    static func remove(_ key: String) { try? FileManager.default.removeItem(at: file(key)) }
}

@MainActor @Observable final class CaptionCenter {
    static let shared = CaptionCenter()
    enum Owner { case player, tv, prep }
    enum Status: Equatable {
        case idle, language, model(Int?), listening, done
        case failed(String)
        var text: String {
            switch self {
            case .idle: return ""
            case .language: return "تنتظر تحميل اللغة العربية"
            case .model(let p): return p.map { $0 < 100 ? "تنزّل ملف السماع \($0)٪، مرة وحدة بس" : "تجهّز ملف السماع" } ?? "تنزّل ملف اللغة، مرة وحدة بس"
            case .listening: return "تسمع وتترجم"
            case .done: return "جاهزة لكل الفيديو"
            case .failed(let why): return why
            }
        }
    }

    private(set) var status: Status = .idle
    /// ينزّل أو يسمع: الشاشة لازم تبقى صاحية.
    var busy: Bool { switch status { case .model, .language, .listening: return true; default: return false } }
    private(set) var track: CaptionTrack?
    /// لغة نحتاج النظام يحمّلها، وأي شاشة تعرض السؤال.
    private(set) var needs: String?
    var hosts = 0
    private(set) var langs: [(id: String, name: String)] = []
    func loadLanguages() async { if langs.isEmpty { langs = await Self.languages() } }
    @ObservationIgnored private(set) var owner: Owner = .player
    @ObservationIgnored private var source: CaptionSource?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var at = 0.0
    @ObservationIgnored private var savedAt = Date.distantPast
    /// آخر جمل بلغتها: سياق للي بعدها.
    @ObservationIgnored private var said: [String] = []
    @ObservationIgnored private var tongues: [String: Any] = [:]

    var on = UserDefaults.standard.bool(forKey: "cap_on") {
        didSet { UserDefaults.standard.set(on, forKey: "cap_on"); if !on, owner == .player { stop() } }
    }
    var size = UserDefaults.standard.object(forKey: "cap_size") as? Int ?? 1 { didSet { UserDefaults.standard.set(size, forKey: "cap_size") } }
    /// ثواني: موجب = الأسطر تتأخر.
    var shift = 0.0
    static let english = "en-US"
    /// يعرف اللغة لحاله (25 لغة أوروبية).
    static let auto = "auto"
    func language(_ home: String) -> String { (UserDefaults.standard.dictionary(forKey: "cap_langs") as? [String: String])?[home] ?? Self.auto }
    func setLanguage(_ id: String, home: String) {
        var all = (UserDefaults.standard.dictionary(forKey: "cap_langs") as? [String: String]) ?? [:]
        all[home] = id == Self.auto ? nil : id
        UserDefaults.standard.set(all, forKey: "cap_langs")
        restart(clear: true)
    }

    /// المشغّل يناديها كل نبضة: تبدا لو ما بدت، وتلحقه لو قدّم.
    func tick(_ s: CaptionSource, at t: Double, owner o: Owner) {
        if o == .tv, owner == .player, job != nil { return }   // جواله أول
        if o == .prep, owner != .prep, source != nil { return }   // التجهيز آخر واحد
        if o == .player, !on { return }
        at = t; owner = o
        guard s.len > 30, !s.url.isEmpty else { return }
        if let old = source, old.key == s.key, abs(old.len - s.len) <= 3 {
            source?.url = s.url; source?.headers = s.headers
            return
        }
        stop()
        owner = o; at = t; source = s; shift = 0
        start()
    }
    /// ما أحد يستخدمه، أو التجهيز نفسه.
    func free(for key: String) -> Bool { source == nil || (owner == .prep && source?.key == key) }
    func using(_ key: String) -> Bool { source?.key == key }
    func leave(_ o: Owner) { if owner == o { stop() } }
    func again() { restart(clear: false) }
    private func restart(clear: Bool) {
        guard let s = source else { return }
        job?.cancel(); job = nil
        if clear { CaptionFiles.remove(s.key); track = nil }
        start()
    }
    private func stop() {
        job?.cancel(); job = nil
        if let track, !track.heard.isEmpty { CaptionFiles.write(track) }
        source = nil; track = nil; status = .idle; needs = nil
    }
    /// نفس اللغة، ومعها مين ترجم: اللي انحفظ بترجمة النظام ينعاد لما يتركب المترجم الذكي.
    private func mark(_ lang: String) -> String { CaptionCloud.shared.ready ? lang + "+ai" : lang }
    /// يمسحها ويترجم من جديد.
    func afresh() { restart(clear: true) }
    private func start() {
        guard let s = source else { return }
        let lang = language(s.home), tag = mark(lang)
        said = []
        let old = CaptionFiles.read(s.key, len: s.len)
        track = old?.lang == tag || old?.lang == lang + "+ai" ? old : CaptionTrack(key: s.key, len: s.len, lang: tag)
        if track?.gap(from: 0) == nil { status = .done; return }
        guard !DemoData.enabled else { status = .failed("ما تشتغل في الوضع التجريبي"); return }
        if #available(iOS 26.0, *) {
            status = .listening
            job = Task { [weak self] in await self?.run(lang) }
        } else { status = .failed("تحتاج iOS 26 أو أحدث") }
    }
    private func fail(_ why: String) { if !Task.isCancelled { status = .failed(why); needs = nil } }

    #if canImport(Translation)
    /// مترجم من [code] للعربي. لو العربي ما هو محمّل، النظام يسأله مرة. nil = وقفنا وقلنا ليش.
    @available(iOS 26.0, *)
    private func arabic(_ code: String) async -> TranslationSession? {
        let from = Locale.Language(identifier: code), to = Locale.Language(identifier: "ar")
        let have = LanguageAvailability()
        var state = await have.status(from: from, to: to)
        if state == .unsupported {
            fail("الكلام \(Locale(identifier: "ar").localizedString(forLanguageCode: code) ?? code)، والنظام ما يترجمها للعربي"); return nil
        }
        if state != .installed {
            status = .language; needs = code
            for _ in 0..<300 where state != .installed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return nil }
                state = await have.status(from: from, to: to)
            }
            needs = nil
            if state != .installed { fail("ما تحمّلت اللغة العربية. اضغط «جرّب مرة ثانية» ووافق على التحميل"); return nil }
        }
        return TranslationSession(installedSource: from, target: to)
    }
    @available(iOS 26.0, *)
    private func translated(_ cues: [CaptionCue], _ session: TranslationSession) async throws -> [CaptionCue] {
        guard !cues.isEmpty else { return [] }
        var out = cues
        let got = try await session.translations(from: cues.map { TranslationSession.Request(sourceText: $0.t) })
        for i in out.indices where i < got.count { out[i].t = got[i].targetText }
        return CaptionCut.spread(out)
    }

    /// ما نقدر نترجم هاللغة، وقلنا ليش ([fail]).
    private struct Stopped: Error {}
    @available(iOS 26.0, *)
    private func tongue(_ code: String) async -> TranslationSession? {
        if let t = tongues[code] as? TranslationSession { return t }
        let t = await arabic(code)
        tongues[code] = t
        return t
    }
    /// المترجم الذكي أول. ما رد، أو خلص رصيد اليوم، أو نسي سطر: ترجمة النظام.
    @available(iOS 26.0, *)
    private func inArabic(_ cues: [CaptionCue], _ code: String) async throws -> [CaptionCue] {
        guard !cues.isEmpty else { return [] }
        let before = said
        said = Array((said + cues.map(\.t)).suffix(6))
        if CaptionCloud.shared.ready, let got = try? await CaptionCloud.shared.translate(cues.map(\.t), before: before) {
            var out = cues, left: [Int] = []
            for i in out.indices { if let t = got[i] { out[i].t = t } else { left.append(i) } }
            if left.isEmpty { return CaptionCut.spread(out) }
            if left.count < cues.count, let s = await tongue(code), let more = try? await s.translations(from: left.map { TranslationSession.Request(sourceText: cues[$0].t) }) {
                for (n, i) in left.enumerated() where n < more.count { out[i].t = more[n].targetText }
                return CaptionCut.spread(out)
            }
        }
        if Task.isCancelled { throw CancellationError() }
        guard let s = await tongue(code) else { throw Stopped() }
        return try await translated(cues, s)
    }

    /// وين الجزء الجاي: من مكانه لآخره، ولو خلص نرجع لأوله. nil = كله انسمع.
    private func next(_ long: Double) -> (from: Double, to: Double)? {
        guard let t = track, let hole = t.gap(from: at - 2) ?? t.gap(from: 0) else { return nil }
        return (hole.from, min(hole.to, hole.from + (abs(hole.from - at) < 40 ? 40 : long)))
    }
    /// قدامه ربع ساعة: يكفي الحين. التلفزيون ياخذ الكل، عشان الجوال يرتاح بعدها.
    private func enough(_ from: Double) -> Bool { owner == .player && (from > at + 900 || from < at - 3) }

    /// الطريق الأساسي: Parakeet يسمع ويعرف اللغة، وترجمة النظام للعربي. false = ما قدر يجهّز، والسماع القديم يكمل.
    @available(iOS 26.0, *)
    private func runAuto() async -> Bool {
        status = .model(0)
        do {
            try await SpeechEar.shared.prepare { p in
                Task { @MainActor in
                    let c = CaptionCenter.shared
                    if case .model = c.status { c.status = .model(min(100, Int(p * 100))) }
                }
            }
        } catch { return Task.isCancelled }
        if !CaptionCloud.shared.ready, await tongue("en") == nil { return true }
        var votes: [String: Int] = [:]
        var bad = 0
        while !Task.isCancelled {
            guard let s = source, let part = next(300) else {
                if let track { status = .done; CaptionFiles.write(track); TVCaptions.shared.keep(track.key); CaptionAbout.make(track) }
                await SpeechEar.shared.rest()
                return true
            }
            status = .listening
            if enough(part.from) { try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
            do {
                guard let sound = try await sound(s, part.from, part.to) else { continue }   // قدّم لمكان ثاني
                let heard = try await SpeechEar.shared.words(sound.x)
                if Task.isCancelled { return true }
                let a = part.from
                var lines = CaptionCut.sentences(heard.map { CaptionWord($0.text, a + $0.start, a + $0.end) })
                let read = Double(sound.x.count) / Double(SpeechEar.rate)
                let short = read < part.to - a - 5
                if sound.bad, short, read < 5 { throw EarError() }
                var end = short ? (sound.bad ? a + read : s.len) : part.to
                // آخر جملة على حد الجزء ممكن تكون مقصوصة: الجزء الجاي يبدأ منها
                if !short, part.to < s.len - 2, let last = lines.last, last.e > part.to - 1.5, last.s > a + 8 { lines.removeLast(); end = last.s }
                if !lines.isEmpty {
                    let code = Self.spoken(lines.map(\.t).joined(separator: " "), &votes)
                    lines = try await inArabic(lines, code)
                }
                guard source?.key == s.key, end > a else { continue }
                track?.add(lines, from: a, to: end)
                keep()
                bad = 0
            } catch {
                if Task.isCancelled || error is Stopped { return true }
                bad += 1
                if bad >= 3 { fail("ما قدرت أقرا صوت الفيديو"); return true }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        return true
    }

    private static let european: [NLLanguage] = [.bulgarian, .croatian, .czech, .danish, .dutch, .english, .finnish, .french, .german, .greek, .hungarian, .italian, .polish, .portuguese, .romanian, .russian, .slovak, .spanish, .swedish, .ukrainian]
    /// لغة الجزء. القصير واللي ما هو واضح ياخذ لغة أغلب الفيديو.
    private static func spoken(_ text: String, _ votes: inout [String: Int]) -> String {
        let r = NLLanguageRecognizer()
        r.languageConstraints = european
        r.processString(text)
        let best = r.languageHypotheses(withMaximum: 1).first
        if let best, best.value > 0.6, text.count > 25 { votes[best.key.rawValue, default: 0] += text.count }
        let most = votes.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? "en"
        if let best, best.value > 0.9, text.count > 120 { return best.key.rawValue }
        return most
    }

    /// صوت الجزء كامل. nil = تغيّر مكانه قبل ما يخلص.
    private func sound(_ s: CaptionSource, _ a: Double, _ b: Double) async throws -> (x: [Float], bad: Bool)? {
        let ear = CaptionEar(url: s.url, headers: s.headers, from: a, seconds: b - a, rate: SpeechEar.rate, float: true)
        defer { ear.stop() }
        while !ear.done {
            try await Task.sleep(nanoseconds: 100_000_000)
            if let hole = track?.gap(from: at - 2), abs(hole.from - at) < 40, hole.from < a - 5 || hole.from > b + 5 { return nil }
        }
        let bad = ear.bad, file = ear.file
        let x = await Task.detached(priority: .userInitiated) { () -> [Float] in
            guard let d = try? Data(contentsOf: file) else { return [] }
            var out = [Float](repeating: 0, count: d.count / 4)
            _ = out.withUnsafeMutableBytes { d.copyBytes(to: $0) }
            return out
        }.value
        if x.isEmpty { throw EarError() }
        return (x, bad)
    }
    #endif

    @available(iOS 26.0, *)
    private func run(_ wanted: String) async {
        #if canImport(Translation)
        var lang = wanted
        if lang == Self.auto {
            if await runAuto() { return }
            lang = Self.english   // ما نزل الملف: السماع اللي في النظام
        }
        var found: Locale?, keyboard = false
        if SpeechTranscriber.isAvailable { found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: lang)) }
        if found == nil { found = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: lang)); keyboard = true }
        guard let locale = found else { return fail("جوالك ما يدعم سماع هاللغة") }
        let code = String(lang.prefix(2))
        if !CaptionCloud.shared.ready, await tongue(code) == nil { return }
        do {
            let probe: any SpeechModule = Hearing(locale, keyboard: keyboard).module
            if let ask = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
                status = .model(nil)
                try await ask.downloadAndInstall()
            }
        } catch { return fail("ما نزل ملف اللغة، تأكد من النت") }
        var bad = 0
        while !Task.isCancelled {
            guard let t = track, let s = source else { return }
            guard let part = next(240) else { status = .done; CaptionFiles.write(t); return }
            status = .listening
            if enough(part.from) { try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
            do {
                try await listen(s, from: part.from, to: part.to, locale: locale, keyboard: keyboard, code: code)
                bad = 0
            } catch {
                if Task.isCancelled || error is Stopped { return }
                bad += 1
                if bad >= 3 { return fail("ما قدرت أقرا صوت الفيديو") }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        #else
        fail("تحتاج iOS 26 أو أحدث")
        #endif
    }

    #if canImport(Translation)
    private struct EarError: Error {}

    /// يسمع جزء ويضيف أسطره أول بأول.
    @available(iOS 26.0, *)
    private func listen(_ s: CaptionSource, from a: Double, to b: Double, locale: Locale, keyboard: Bool, code: String) async throws {
        let hearing = Hearing(locale, keyboard: keyboard)
        let analyzer = SpeechAnalyzer(modules: [hearing.module])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [hearing.module]) else { throw EarError() }
        let float = format.commonFormat == .pcmFormatFloat32
        let ear = CaptionEar(url: s.url, headers: s.headers, from: a, seconds: b - a, rate: Int(format.sampleRate), float: float)
        let (input, put) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let feed = Task.detached(priority: .userInitiated) { () -> Double in
            defer { put.finish() }
            return await Self.feed(ear, format, float: float) { put.yield(AnalyzerInput(buffer: $0)) }
        }
        let closing = Task.detached {
            let seconds = await feed.value
            if seconds > 0.5 { try? await analyzer.finalizeAndFinishThroughEndOfInput() } else { await analyzer.cancelAndFinishNow() }
        }
        defer { ear.stop(); feed.cancel(); closing.cancel() }
        try await analyzer.start(inputSequence: input)
        var reached = a, moved = false, held = false
        do {
            for try await r in hearing.results() {
                if Task.isCancelled { moved = true; break }
                var words: [CaptionWord] = []
                for run in r.text.runs {
                    guard let span = run.audioTimeRange else { continue }
                    let w = String(r.text[run.range].characters)
                    words.append(CaptionWord(w, a + span.start.seconds, a + span.end.seconds))
                }
                let end = min(b, a + max(0, r.range.end.seconds))
                var cues = CaptionCut.sentences(words)
                // آخر كلمة على حد الجزء ممكن تكون مقصوصة: الجزء الجاي يبدأ منها
                var stop = end
                if b < s.len - 2, end > b - 0.8, let last = cues.last, last.s > a + 8 { cues.removeLast(); stop = last.s; held = true }
                cues = try await inArabic(cues, code)
                guard source?.key == s.key, stop > reached else { continue }
                track?.add(cues, from: reached, to: stop)
                reached = stop
                keep()
                // قدّم لمكان بعيد: نروح له
                if let hole = track?.gap(from: at - 2), abs(hole.from - at) < 40, hole.from < a - 5 || hole.from > b + 5 { moved = true; break }
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
        if moved { await analyzer.cancelAndFinishNow(); return }
        let seconds = await feed.value
        guard seconds > 0.5 else { throw EarError() }
        let short = seconds < b - a - 5
        if ear.bad, short { mark(s, reached, a + seconds); throw EarError() }
        // الباقي بدون كلام: انسمع خلاص. الصوت أقصر من الفيديو: ما وراه شي
        if !held { mark(s, reached, short ? s.len : b) }
    }
    private func mark(_ s: CaptionSource, _ a: Double, _ b: Double) {
        guard source?.key == s.key, b > a else { return }
        track?.add([], from: a, to: b); keep()
    }

    /// يمشي ورا الملف وهو ينكتب. يرجّع كم ثانية قرا.
    nonisolated private static func feed(_ ear: CaptionEar, _ format: AVAudioFormat, float: Bool, _ put: (AVAudioPCMBuffer) -> Void) async -> Double {
        var h: FileHandle?
        var left = Data(), total = 0
        let width = float ? 4 : 2
        defer { try? h?.close() }
        while !Task.isCancelled {
            let over = ear.done
            if h == nil { h = try? FileHandle(forReadingFrom: ear.file) }
            let d = (try? h?.read(upToCount: 64 * 1024)) ?? nil
            guard let d, !d.isEmpty else {
                if over { break }
                try? await Task.sleep(nanoseconds: 80_000_000)
                continue
            }
            left.append(d)
            let n = left.count / width
            guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { continue }
            buf.frameLength = AVAudioFrameCount(n)
            let bytes = n * width
            left.withUnsafeBytes { raw in
                guard let from = raw.baseAddress, let to = buf.mutableAudioBufferList.pointee.mBuffers.mData else { return }
                memcpy(to, from, bytes)
            }
            left = Data(left.dropFirst(bytes))
            total += n
            put(buf)
        }
        return Double(total) / format.sampleRate
    }
    #endif

    private func keep() {
        guard let track, Date().timeIntervalSince(savedAt) > 10 else { return }
        savedAt = Date(); CaptionFiles.write(track)
    }

    /// لغات يقدر الجوال يسمعها، بأسمائها.
    static func languages() async -> [(id: String, name: String)] {
        guard #available(iOS 26.0, *) else { return [] }
        let ar = Locale(identifier: "ar")
        var seen = Set<String>(), out: [(id: String, name: String)] = []
        for l in await SpeechTranscriber.supportedLocales + DictationTranscriber.supportedLocales {
            guard let code = l.language.languageCode?.identifier, code != "ar", code != "ja", seen.insert(code).inserted else { continue }
            let id = code == "en" ? english : l.identifier(.bcp47)
            out.append((id: id, name: ar.localizedString(forLanguageCode: code) ?? code))
        }
        return [(id: auto, name: "تلقائي")] + out.sorted { $0.name < $1.name }
    }
}

/// سماع النظام: الأساسي، أو سماع لوحة المفاتيح للغات اللي ما هي فيه. نفس النتيجة من الاثنين.
@available(iOS 26.0, *)
private struct Hearing {
    struct Phrase: Sendable { let text: AttributedString; let range: CMTimeRange }
    let module: any SpeechModule
    private let main: SpeechTranscriber?
    private let keys: DictationTranscriber?
    init(_ locale: Locale, keyboard: Bool) {
        if keyboard {
            let k = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange])
            keys = k; main = nil; module = k
        } else {
            let s = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            main = s; keys = nil; module = s
        }
    }
    func results() -> AsyncThrowingStream<Phrase, Error> {
        let main = main, keys = keys
        return AsyncThrowingStream { put in
            let t = Task {
                do {
                    if let main { for try await r in main.results { put.yield(Phrase(text: r.text, range: r.range)) } }
                    if let keys { for try await r in keys.results { put.yield(Phrase(text: r.text, range: r.range)) } }
                    put.finish()
                } catch { put.finish(throwing: error) }
            }
            put.onTermination = { _ in t.cancel() }
        }
    }
}

// MARK: - قبل ما يفتحه

/// «جهّز ترجمته»: يدوّر رابط العمل ويترجمه كله قبل ما يشغّله. ومن نفسه لـ«التالي» و«موعد الليلة» إذا الترجمة شغالة، على الواي فاي.
@MainActor @Observable final class CaptionPrep {
    static let shared = CaptionPrep()
    private(set) var asked: [WatchItem] = WatchFiles.read("cap_prep.json", [WatchItem].self) ?? []
    private(set) var now = ""
    /// وش صار على كل واحد: «جاهزة» أو ليش ما ضبط.
    private(set) var ended: [String: String] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?

    func contains(_ key: String) -> Bool { asked.contains { $0.key == key } }
    func toggle(_ it: WatchItem) {
        if contains(it.key) { asked.removeAll { $0.key == it.key } } else { ended[it.key] = nil; asked.append(it); if asked.count > 30 { asked.removeFirst() } }
        WatchFiles.write("cap_prep.json", asked)
    }
    func note(_ key: String) -> String? {
        if now == key { let c = CaptionCenter.shared; return c.track.map { "تتجهز ترجمته \(Int($0.share * 100))٪" } ?? "تتجهز ترجمته" }
        if contains(key) { return "ترجمته تنتظر دورها" }
        return ended[key]
    }
    func startAuto() {
        guard loop == nil, !DemoData.enabled else { return }
        _ = DataSaver.monitor
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                await self?.step()
            }
        }
    }
    private func step() async {
        guard let m = AppModel.shared, UIApplication.shared.applicationState == .active, CaptionCenter.shared.free(for: "") else { return }
        if let it = asked.first {
            UIApplication.shared.isIdleTimerDisabled = true   // طلبه بيده: الشاشة تبقى صاحية لين يخلص
            await make(it, m)
            UIApplication.shared.isIdleTimerDisabled = false
            return
        }
        guard CaptionCenter.shared.on, !DataSaver.expensive else { return }
        if let it = (PlayQueue.tonight.items + PlayQueue.shared.items).first(where: { ended[$0.key] == nil }) { await make(it, m) }
    }
    private func finish(_ it: WatchItem, _ text: String) {
        now = ""; ended[it.key] = text
        if contains(it.key) {
            asked.removeAll { $0.key == it.key }
            WatchFiles.write("cap_prep.json", asked)
            AppModel.shared?.flash("«\(it.title)»: \(text)")
        }
    }
    private func make(_ it: WatchItem, _ m: AppModel) async {
        now = it.key
        defer { now = "" }
        guard let (stage, _) = await NextFinding.resolve(it, m) else { return finish(it, "ما لقيت له رابط أترجم منه") }
        var key = "", url = "", home = "", headers: [String: String] = [:]
        switch stage {
        case .item(let p): key = p.watch?.key ?? it.key; url = p.url; headers = p.headers; home = p.watch?.studio ?? it.studio
        case .site(let s, _):
            key = "site:" + s.page
            guard let media = await SitesNet.resolve(s.page).media else { return finish(it, "رابطه ما يفتح إلا وهو شغّال. شغّله وتطلع الترجمة") }
            url = media.url.absoluteString; headers = media.headers
            for (k, v) in HTTPCookie.requestHeaderFields(with: SitesNet.cookies(for: media.url)) where !v.isEmpty { headers[k] = v }
            home = SiteCatalog.byHost(SiteCapture.host(s.page))?.id ?? ""
        case .finding: return finish(it, "ما لقيت له رابط أترجم منه")
        }
        if url.hasPrefix("/") || url.hasPrefix("file:") { headers = [:] }
        guard let len = await CaptionEar.length(url, headers), len > 30 else { return finish(it, "رابطه ما انفتح") }
        let center = CaptionCenter.shared
        let src = CaptionSource(key: key, url: url, headers: headers, len: len, home: home)
        guard center.free(for: key) else { return }   // شغّل شي: نرجع له بعدين
        center.tick(src, at: 0, owner: .prep)
        while !Task.isCancelled {
            guard center.free(for: key), center.owner == .prep else { return }
            switch center.status {
            case .done:
                center.leave(.prep)
                TVCaptions.shared.keep(key)
                return finish(it, "ترجمته جاهزة")
            case .failed(let why): center.leave(.prep); return finish(it, why)
            default: break
            }
            if contains(it.key) == false, asked.isEmpty == false { center.leave(.prep); return }   // طلب غيره بيده
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
}

/// «نبذة»: سطرين عن قصة العمل من كلامه بعد ما يترجم، بجهازك بس.
@MainActor enum CaptionAbout {
    private static var all: [String: String] = WatchFiles.read("cap_about.json", [String: String].self) ?? [:]
    static func text(_ key: String) -> String { all[key] ?? "" }
    static func put(_ key: String, _ t: String) {
        guard all[key] != t else { return }
        if all.count > 400 { all.removeAll() }
        all[key] = t; WatchFiles.write("cap_about.json", all)
    }
    static func make(_ t: CaptionTrack) {
        guard text(t.key).isEmpty, t.cues.count >= 8, CaptionCloud.shared.ready else { return }
        let lines = t.cues.map(\.t), key = t.key
        Task { let a = await CaptionCloud.shared.about(lines); if !a.isEmpty { put(key, a) } }
    }
}

/// صف «جهّز ترجمته» في قائمة البطاقة.
struct CaptionPrepButton: View {
    @Environment(AppModel.self) private var model
    @State private var prep = CaptionPrep.shared
    let item: WatchItem
    var body: some View {
        Button {
            Haptic.tap()
            let was = prep.contains(item.key)
            prep.toggle(item)
            if !was { model.flash("أجهّز ترجمته الحين، خلّ التطبيق مفتوح") { prep.toggle(item) } }
        } label: {
            Label(prep.contains(item.key) ? "وقّف تجهيز ترجمته" : "جهّز ترجمته", systemImage: "captions.bubble")
            if let n = prep.note(item.key) { Text(n) }
        }
    }
}

// MARK: - سؤال تحميل اللغة

/// النظام يعرض سؤال التحميل فوق الشاشة اللي عليها هذا. واحد على الجذر، وواحد في كل مشغّل.
struct CaptionHost: ViewModifier {
    let root: Bool
    func body(content: Content) -> some View {
        #if canImport(Translation)
        if #available(iOS 26.0, *) { content.modifier(CaptionAsk(root: root)) } else { content }
        #else
        content
        #endif
    }
}
#if canImport(Translation)
@available(iOS 26.0, *)
private struct CaptionAsk: ViewModifier {
    let root: Bool
    @State private var center = CaptionCenter.shared
    @State private var cfg: TranslationSession.Configuration?
    func body(content: Content) -> some View {
        content
            .translationTask(cfg) { session in try? await session.prepareTranslation() }
            .onChange(of: center.needs, initial: true) { _, n in
                guard let n, !root || center.hosts == 0 else { cfg = nil; return }
                cfg = TranslationSession.Configuration(source: Locale.Language(identifier: n), target: Locale.Language(identifier: "ar"))
            }
            .onAppear { if !root { center.hosts += 1 } }
            .onDisappear { if !root { center.hosts = max(0, center.hosts - 1) } }
    }
}
#endif

// MARK: - على الفيديو

struct CaptionLayer: View {
    let source: CaptionSource
    let time: Double
    /// أزرار المشغّل طالعة: السطر فوقها.
    let lifted: Bool
    @State private var center = CaptionCenter.shared
    static let sizes: [CGFloat] = [15, 19, 24]

    var body: some View {
        VStack {
            Spacer()
            if center.on {
                if center.track?.key == source.key, let line = center.track?.line(time - center.shift) {
                    Text(line).font(Theme.font(Self.sizes[min(max(center.size, 0), 2)], .semibold)).multilineTextAlignment(.center).lineLimit(3)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        .accessibilityIdentifier("captions.line")
                } else if lifted, center.status != .done, !center.status.text.isEmpty, center.track?.gap(from: time).map({ $0.from <= time + 1 }) ?? true {
                    Text("الترجمة: " + center.status.text).font(Theme.font(TextSize.note)).padding(.horizontal, 12).padding(.vertical, 5).background(.black.opacity(0.6), in: Capsule())
                }
            }
        }
        .foregroundStyle(.white).padding(.horizontal, 24).padding(.bottom, lifted ? 118 : 22)
        .allowsHitTesting(false)
        .modifier(CaptionHost(root: false))
        .onChange(of: safeInt(time * 2), initial: true) { _, _ in center.tick(source, at: time, owner: .player) }
        .onChange(of: center.on) { _, on in if on { center.tick(source, at: time, owner: .player) } }
        .task(id: center.on) { if center.on { await center.loadLanguages() } }
        .onDisappear { center.leave(.player) }
    }
}

/// صفوف «ترجمة عربية» في مشغّلي الجوال.
struct CaptionMenuRows: View {
    let home: String
    @State private var center = CaptionCenter.shared
    var body: some View {
        Button { center.on.toggle() } label: { Label(center.on ? "وقّف الترجمة العربية" : "ترجمة عربية", systemImage: center.on ? "captions.bubble.fill" : "captions.bubble") }
        if center.on {
            if case .failed(let why) = center.status { Button { center.again() } label: { Label("جرّب مرة ثانية", systemImage: "arrow.clockwise"); Text(why) } }
            else if !center.status.text.isEmpty { Text(center.status.text) }
            Picker(selection: $center.size) { Text("صغير").tag(0); Text("وسط").tag(1); Text("كبير").tag(2) } label: { Label("حجم الخط", systemImage: "textformat.size") }.pickerStyle(.menu)
            Menu {
                Button("أخّرها نص ثانية") { center.shift += 0.5 }
                Button("قدّمها نص ثانية") { center.shift -= 0.5 }
                if center.shift != 0 { Button("رجّعها") { center.shift = 0 } }
            } label: { Label(center.shift == 0 ? "التوقيت" : "التوقيت \(center.shift.formatted()) ث", systemImage: "timer") }
            Picker(selection: Binding(get: { center.language(home) }, set: { center.setLanguage($0, home: home) })) {
                if center.langs.isEmpty { Text("تلقائي").tag(CaptionCenter.auto) }
                ForEach(center.langs, id: \.id) { Text($0.name).tag($0.id) }
            } label: { Label("لغة الكلام", systemImage: "globe") }.pickerStyle(.menu)
            Button { center.afresh() } label: { Label("ترجمه من جديد", systemImage: "arrow.clockwise"); Text(CaptionCloud.shared.line) }
        }
    }
}

// MARK: - للتلفزيون

/// التلفزيون يطلب ترجمة اللي يشتغل عليه: الجوال يسويها ويرسلها له أول بأول (`/v1/captions`).
struct TVCaptionWant: Decodable, Equatable, Sendable {
    var key: String
    var url: String
    var headers: [String: String]?
    var len: Double
    var pos: Double
    var home: String?
}
private struct TVCaptionOut: Encodable {
    var key: String
    var len: Double
    var cues: [CaptionCue]
    var heard: [[Double]]
    var status: String
    var done: Bool
}
private struct TVCaptionReply: Decodable {
    struct Track: Decodable { var key: String; var len: Double; var cues: [CaptionCue]?; var heard: [[Double]]?; var about: String? }
    var want: TVCaptionWant?
    var track: Track?
}
/// فيديو ترجمه التلفزيون لحاله. [n] يزيد كل ما تحسنت أسطره.
struct TVCaptionMade: Decodable, Equatable, Sendable { var key: String; var len: Double; var n: Int? }
private struct TVCaptionGet: Encodable { var get: String }

@MainActor @Observable final class TVCaptions {
    static let shared = TVCaptions()
    private(set) var working = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var pair = ""

    func want(_ w: TVCaptionWant?, _ p: TVPair) {
        guard let w else { if pair == p.id { end() }; return }
        guard loop == nil else { return }
        pair = p.id; working = true
        loop = Task { [weak self] in await self?.serve(w, p) }
    }
    /// ترجمة جهزت قبل ما يشغّله: تنرسل للتلفزيون أول ما يتصل، فتطلع هناك بدون الجوال.
    func keep(_ key: String) {
        var all = (UserDefaults.standard.dictionary(forKey: "cap_send") as? [String: [String]]) ?? [:]
        for p in TVSync.shared.pairs { all[p.id] = Array(((all[p.id] ?? []).filter { $0 != key } + [key]).suffix(60)) }
        UserDefaults.standard.set(all, forKey: "cap_send")
        for p in TVSync.shared.pairs { deliver(p) }
    }
    func deliver(_ p: TVPair) {
        guard !sending, let keys = (UserDefaults.standard.dictionary(forKey: "cap_send") as? [String: [String]])?[p.id], !keys.isEmpty, let ep = TVSync.shared.endpoint(p) else { return }
        sending = true
        Task {
            defer { sending = false }
            for k in keys {
                if let t = CaptionFiles.read(k), let body = try? JSONEncoder().encode(TVCaptionOut(key: t.key, len: t.len, cues: t.cues, heard: t.heard, status: "", done: true)) {
                    guard (try? await TVWire.post(p, ep, "/v1/captions", body, timeout: 15)) != nil else { return }
                }
                var all = (UserDefaults.standard.dictionary(forKey: "cap_send") as? [String: [String]]) ?? [:]
                all[p.id] = (all[p.id] ?? []).filter { $0 != k }
                UserDefaults.standard.set(all, forKey: "cap_send")
            }
        }
    }
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var taking = false
    /// اللي ترجمه التلفزيون يوصل للجوال: ما ينعاد ولا ياخذ رصيد مرتين.
    func take(_ made: [TVCaptionMade], _ p: TVPair) {
        let got = (UserDefaults.standard.dictionary(forKey: "cap_got") as? [String: Int]) ?? [:]
        let new = made.reversed().filter { got[$0.key] != ($0.n ?? 1) }.prefix(6)
        guard !taking, !new.isEmpty, let ep = TVSync.shared.endpoint(p) else { return }
        taking = true
        Task {
            defer { taking = false }
            for m in new {
                guard let body = try? JSONEncoder().encode(TVCaptionGet(get: m.key)), let d = try? await TVWire.post(p, ep, "/v1/captions", body, timeout: 15) else { return }
                if let t = (try? JSONDecoder().decode(TVCaptionReply.self, from: d))?.track, t.key == m.key, !CaptionCenter.shared.using(t.key) {
                    var mine = CaptionTrack(key: t.key, len: t.len, lang: CaptionCenter.auto + "+ai")
                    let cues = t.cues ?? []
                    for h in t.heard ?? [] where h.count == 2 { mine.add(cues.filter { $0.s >= h[0] && $0.s < h[1] }, from: h[0], to: h[1]) }
                    if let a = t.about, !a.isEmpty { CaptionAbout.put(t.key, a) }
                    let old = CaptionFiles.read(t.key, len: t.len)
                    if !mine.heard.isEmpty, (old?.share ?? 0) <= mine.share + 0.02 || old?.lang.hasSuffix("+ai") != true { CaptionFiles.write(mine) }
                }
                var all = (UserDefaults.standard.dictionary(forKey: "cap_got") as? [String: Int]) ?? [:]
                if all.count > 200 { all = [:] }
                all[m.key] = m.n ?? 1
                UserDefaults.standard.set(all, forKey: "cap_got")
            }
        }
    }
    private func end() { loop?.cancel(); loop = nil; working = false; pair = ""; CaptionCenter.shared.leave(.tv); UIApplication.shared.isIdleTimerDisabled = false }

    private func serve(_ first: TVCaptionWant, _ p: TVPair) async {
        let center = CaptionCenter.shared
        var w = first, fails = 0, sent = "", sentAt = Date.distantPast
        while !Task.isCancelled {
            guard UIApplication.shared.applicationState != .background else { try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
            center.tick(CaptionSource(key: w.key, url: w.url, headers: w.headers ?? [:], len: w.len, home: w.home ?? ""), at: w.pos, owner: .tv)
            let mine = center.owner == .tv && center.track?.fits(w.key, w.len) == true
            let t = mine ? center.track : CaptionFiles.read(w.key, len: w.len)
            let note = mine ? center.status.text : "جوالك يترجم فيديو ثاني"
            let done = mine && center.status == .done
            // الشاشة تبقى صاحية لين يخلص، وإلا يوقف النظام القراءة
            UIApplication.shared.isIdleTimerDisabled = mine && center.busy
            let mark = "\(w.key)|\(t?.cues.count ?? 0)|\(t?.heard.count ?? 0)|\(t?.heard.last?.last ?? 0)|\(note)"
            if mark != sent || Date().timeIntervalSince(sentAt) > 6 {
                let out = TVCaptionOut(key: w.key, len: w.len, cues: t?.cues ?? [], heard: t?.heard ?? [], status: note, done: done)
                guard let body = try? JSONEncoder().encode(out), let ep = TVSync.shared.endpoint(p) else { break }
                do {
                    let d = try await TVWire.post(p, ep, "/v1/captions", body, timeout: 10)
                    fails = 0; sent = mark; sentAt = Date()
                    guard let next = (try? JSONDecoder().decode(TVCaptionReply.self, from: d))?.want else { break }
                    w = next
                } catch { fails += 1; if fails > 4 { break } }
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        if !Task.isCancelled { end() }
    }
}
