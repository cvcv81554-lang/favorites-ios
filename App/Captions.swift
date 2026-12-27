import SwiftUI
import AVFoundation
import Speech
import CryptoKit
import FavCore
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
    enum Owner { case player, tv }
    enum Status: Equatable {
        case idle, language, model, listening, done
        case failed(String)
        var text: String {
            switch self {
            case .idle: return ""
            case .language: return "تنتظر تحميل اللغة العربية"
            case .model: return "تنزّل ملف اللغة، مرة وحدة بس"
            case .listening: return "تسمع وتترجم"
            case .done: return "جاهزة لكل الفيديو"
            case .failed(let why): return why
            }
        }
    }

    private(set) var status: Status = .idle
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

    var on = UserDefaults.standard.bool(forKey: "cap_on") {
        didSet { UserDefaults.standard.set(on, forKey: "cap_on"); if !on, owner == .player { stop() } }
    }
    var size = UserDefaults.standard.object(forKey: "cap_size") as? Int ?? 1 { didSet { UserDefaults.standard.set(size, forKey: "cap_size") } }
    /// ثواني: موجب = الأسطر تتأخر.
    var shift = 0.0
    static let english = "en-US"
    func language(_ home: String) -> String { (UserDefaults.standard.dictionary(forKey: "cap_langs") as? [String: String])?[home] ?? Self.english }
    func setLanguage(_ id: String, home: String) {
        var all = (UserDefaults.standard.dictionary(forKey: "cap_langs") as? [String: String]) ?? [:]
        all[home] = id == Self.english ? nil : id
        UserDefaults.standard.set(all, forKey: "cap_langs")
        restart(clear: true)
    }

    /// المشغّل يناديها كل نبضة: تبدا لو ما بدت، وتلحقه لو قدّم.
    func tick(_ s: CaptionSource, at t: Double, owner o: Owner) {
        if o == .tv, owner == .player, job != nil { return }   // جواله أول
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
    private func start() {
        guard let s = source else { return }
        let lang = language(s.home)
        let old = CaptionFiles.read(s.key, len: s.len)
        track = old?.lang == lang ? old : CaptionTrack(key: s.key, len: s.len, lang: lang)
        if track?.gap(from: 0) == nil { status = .done; return }
        guard !DemoData.enabled else { status = .failed("ما تشتغل في الوضع التجريبي"); return }
        if #available(iOS 26.0, *) {
            status = .listening
            job = Task { [weak self] in await self?.run(lang) }
        } else { status = .failed("تحتاج iOS 26 أو أحدث") }
    }
    private func fail(_ why: String) { if !Task.isCancelled { status = .failed(why); needs = nil } }

    @available(iOS 26.0, *)
    private func run(_ lang: String) async {
        #if canImport(Translation)
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: lang)) else {
            return fail("جوالك ما يدعم سماع هاللغة")
        }
        // العربي: لو ما هو محمّل، النظام يسأله مرة
        let from = Locale.Language(identifier: String(lang.prefix(2))), to = Locale.Language(identifier: "ar")
        let have = LanguageAvailability()
        var state = await have.status(from: from, to: to)
        if state == .unsupported { return fail("النظام ما يترجم هاللغة للعربي") }
        if state != .installed {
            status = .language; needs = String(lang.prefix(2))
            for _ in 0..<300 where state != .installed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                state = await have.status(from: from, to: to)
            }
            needs = nil
            if state != .installed { return fail("ما تحمّلت اللغة العربية. اضغط «جرّب مرة ثانية» ووافق على التحميل") }
        }
        do {
            let probe = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            if let ask = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
                status = .model
                try await ask.downloadAndInstall()
            }
        } catch { return fail("ما نزل ملف اللغة، تأكد من النت") }
        let session = TranslationSession(installedSource: from, target: to)
        var bad = 0
        while !Task.isCancelled {
            guard let t = track, let s = source else { return }
            // من مكانه لآخره، ولو خلص (والتلفزيون يبي الكل) نرجع لأوله
            guard let hole = t.gap(from: at - 2) ?? t.gap(from: 0) else { status = .done; CaptionFiles.write(t); return }
            status = .listening
            if owner == .player, hole.from > at + 900 || hole.from < at - 3 {   // قدامه ربع ساعة: يكفي الحين
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                continue
            }
            let near = abs(hole.from - at) < 40
            let to = min(hole.to, hole.from + (near ? 40 : 240))
            do {
                try await listen(s, from: hole.from, to: to, locale: locale, session: session)
                bad = 0
            } catch {
                if Task.isCancelled { return }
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
    private func listen(_ s: CaptionSource, from a: Double, to b: Double, locale: Locale, session: TranslationSession) async throws {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw EarError() }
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
            for try await r in transcriber.results {
                if Task.isCancelled { moved = true; break }
                var words: [CaptionWord] = []
                for run in r.text.runs {
                    guard let span = run.audioTimeRange else { continue }
                    let w = String(r.text[run.range].characters)
                    words.append(CaptionWord(w, a + span.start.seconds, a + span.end.seconds))
                }
                let end = min(b, a + max(0, r.range.end.seconds))
                var cues = CaptionCut.cues(words)
                // آخر كلمة على حد الجزء ممكن تكون مقصوصة: الجزء الجاي يبدأ منها
                var stop = end
                if b < s.len - 2, end > b - 0.8, let last = cues.last, last.s > a + 8 { cues.removeLast(); stop = last.s; held = true }
                if !cues.isEmpty {
                    let ask = cues.map { TranslationSession.Request(sourceText: $0.t) }
                    let got = try await session.translations(from: ask)
                    for i in cues.indices where i < got.count { cues[i].t = got[i].targetText }
                }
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
        for l in await SpeechTranscriber.supportedLocales {
            guard let code = l.language.languageCode?.identifier, code != "ar", code != "ja", seen.insert(code).inserted else { continue }
            let id = code == "en" ? english : l.identifier(.bcp47)
            out.append((id: id, name: ar.localizedString(forLanguageCode: code) ?? code))
        }
        return out.sorted { $0.name < $1.name }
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
                if center.langs.isEmpty { Text("الإنجليزية").tag(CaptionCenter.english) }
                ForEach(center.langs, id: \.id) { Text($0.name).tag($0.id) }
            } label: { Label("لغة الكلام", systemImage: "globe") }.pickerStyle(.menu)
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
private struct TVCaptionReply: Decodable { var want: TVCaptionWant? }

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
            UIApplication.shared.isIdleTimerDisabled = mine && center.status == .listening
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
