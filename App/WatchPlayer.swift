import SwiftUI
import AVKit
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
    /// رقم الملف داخل التورنت (حزمة فيها أكثر من عمل).
    var fileIdx: Int? = nil
    var id: String { url.isEmpty ? hash : url }
    /// مفتاح مهمة الريل ديبريد لهذا الملف.
    var rdKey: String { rdJobKey(hash, fileIdx: fileIdx) }

    init(url: String, title: String, headers: [String: String] = [:], start: Double = 0, watch: WatchItem? = nil, native: Bool = false, addon: String = "", alts: [AddonStream] = [], hash: String = "", filename: String = "", fileIdx: Int? = nil) {
        self.url = url; self.title = title; self.headers = headers; self.start = start; self.watch = watch; self.native = native
        self.addon = addon; self.alts = alts; self.hash = hash; self.filename = filename; self.fileIdx = fileIdx
    }
    init(_ s: AddonStream, title: String, start: Double, watch: WatchItem?, alts: [AddonStream]) {
        self.init(url: s.url, title: title, headers: s.headers, start: start, watch: watch, addon: s.addon, alts: alts,
                  hash: torrentHash(infoHash: s.infoHash, url: s.url) ?? "", filename: s.filename, fileIdx: s.fileIdx)
    }
}

/// يقدر يشتغل؟ رابط مباشر، أو تورنت والريل ديبريد متصل.
@MainActor func canPlay(_ s: AddonStream) -> Bool {
    s.playable || (RealDebrid.shared.enabled && torrentHash(infoHash: s.infoHash, url: s.url) != nil)
}

/// تحويل آمن: Int(NaN/∞) يوقف التطبيق (SIGTRAP).
func safeInt(_ d: Double) -> Int { d.isFinite ? Int(max(-1e12, min(1e12, d))) : 0 }
func fmtTime(_ s: Double) -> String { let t = safeInt(max(0, s)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }
func fmtLeft(_ s: Double) -> String { let m = safeInt(s / 60); return m >= 60 ? "باقي \(m / 60) س \(m % 60) د" : "باقي \(max(1, m)) د" }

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
        DemoWallProtocol.guard(c)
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

// MARK: الشاشة

/// يفتح رابط ويكمل بعده باللي في «التالي»، حتى لو من المواقع (App/PlayChain.swift).
struct PlayerView: View {
    let play: PlayItem
    var body: some View { PlayChain(first: .item(play)) }
}

struct WatchPlayer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let play: PlayItem
    let hop: PlayHop
    @State private var cur: PlayItem?
    @State private var c = PlayerEngine()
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
    @State private var sleep = PlaySleep.shared
    @State private var queue = PlayQueue.shared
    /// التالي من قائمته هو، مو اختيار التطبيق.
    @State private var nextQueued = false
    @State private var queueOpen = false
    /// ضعف السرعة وهو ضاغط، ومتى رفع إصبعه (الرفع ما ينحسب ضغطة).
    @State private var fast = false
    @State private var fastEnd = Date.distantPast
    /// بدا من مكانه المعتاد (0 = لا).
    @State private var usualAt = 0.0
    @State private var usualDue = false
    @State private var fromTop = false
    @State private var startWatch: StartWatch?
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
    @State private var tryLabel = ""
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1
    @State private var meter = PlayMeter()
    @State private var moments = MomentStore.shared
    let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var item: PlayItem { cur ?? play }
    var w: WatchItem? { item.watch }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            MPVSurface(c: c).ignoresSafeArea().scaleEffect(zoom).clipped()
            if !locked && !rating { gestureLayer }
            if (c.buffering || caching || checking) && !c.failed && !rating && !allFailed && rdWait == nil {
                VStack(spacing: 10) {
                    ProgressView().tint(.white).scaleEffect(1.4)
                    if checking { Text(caching ? "الرابط مو جاهز على الديبريد — أجرب غيره (\(tried + 1))…" : (tryLabel.isEmpty ? "أتأكد إن الرابط جاهز…" : tryLabel)).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.8)) }
                }.allowsHitTesting(false)
            }
            if allFailed && !rating && rdWait == nil { failCard }
            if rdWait != nil && !rating && !playedOK { rdCard }
            if controls && !rating && !allFailed && !locked { overlay.transition(.opacity) }
            if locked { lockOverlay }
            if fast { HoldMark(speed: c.fastRate) }
            if usualAt > 0, playedOK, !rating, !locked { FromStartChip(at: usualAt, tap: { usualAt = 0; c.seek(0); autoHide() }, gone: { usualAt = 0 }) }
            if !flash.isEmpty { Text(flash).font(Theme.font(15, .bold)).padding(.horizontal, Space.page).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark).allowsHitTesting(false) }
            if !toast.isEmpty { VStack { Text(toast).font(Theme.font(12.5, .semibold)).padding(.horizontal, 14).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark).padding(.top, 60); Spacer() }.allowsHitTesting(false) }
            if rating { rateCard.transition(.scale(scale: 0.95).combined(with: .opacity)) }
        }
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            autoHide()
            fromTop = UsualStarts.takeSkip()
            if let w, WatchHistory.shared.entry(w.key)?.done == true { WatchHistory.shared.markDone(w, false) }
            Task { try? await Task.sleep(nanoseconds: 150_000_000); await begin(item) }
        }
        .onReceive(ticker) { _ in tick() }
        .onChange(of: c.ended) { _, e in if e { ended() } }
        .onChange(of: queue.rev) { if finished, let w { pickNext(after: w) } }
        .sheet(isPresented: $queueOpen) { PlayQueueSheet { n in save(); hop(n, after: w?.key ?? "", queued: true) } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            save(); WatchHistory.shared.flush(); WatchFiles.flushAll()
        }
        .onDisappear {
            save(); WatchHistory.shared.flush(); WatchStats.shared.flush(model); WatchHistory.shared.exportProgress(model)
            c.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: المنطق

    func tick() {
        // mpv ما يمنع قفل الشاشة لحاله مثل مشغّل النظام
        if !Blackout.shared.on, UIApplication.shared.isIdleTimerDisabled != c.playing { UIApplication.shared.isIdleTimerDisabled = c.playing }
        if c.playing && !rating { secsSince += 1; if secsSince >= 10 { if let w { WatchStats.shared.tick(w, secs: secsSince, model) }; secsSince = 0; save() } }
        if playedOK, c.playing, let w, !c.looksLikePlaceholder, meter.tick(pos: c.time, len: c.length) { PlayStore.shared.watched(PlayStore.shared.key(w)); PlayQueue.tonight.started(w.key, work: w.workKey) }
        if playedOK, c.playing, let w { QuickExits.shared.tick(w, pos: c.time, len: c.length, addon: item.addon) }
        if c.time > 3, !playedOK {
            playedOK = true; caching = false; rdWait = nil
            AddonHealth.shared.play(item.addon, ok: true)
            if !playingHash.isEmpty { RealDebrid.shared.markPlayed(playingHash) }
            if let w { PlayQueue.shared.started(w.key, work: w.workKey) }
            identify()
        }
        // الطول معروف: من مكانه المعتاد لو يبدأ من الأول
        if usualDue, c.length > 90, c.playing, c.time > 0.8 {
            usualDue = false
            let u = fromTop ? 0 : UsualStarts.start(studio: w?.studio ?? "", length: c.length)
            if u > 0 { c.seek(u) }
            usualAt = u; startWatch = StartWatch(at: u, usual: u > 0)
        }
        if playedOK, c.playing, let at = startWatch?.tick(c.time) { UsualStarts.note(studio: w?.studio ?? "", at) }
        if let wait = rdWait, !playedOK { rdPoll += 1; if rdPoll % 5 == 0 { Task { await pollRD(wait) } } }
        if !playedOK, !checking, !allFailed, item.watch != nil, c.failed || c.stalled || c.looksLikePlaceholder { failover(placeholder: c.looksLikePlaceholder) }
        if allFailed, retryIn > 0 { retryIn -= 1; if retryIn == 0 { Task { await refetch() } } }
        checkFinish()
        if sleep.due() { countdown = 0; c.pause(); show("مؤقت النوم: وقّفت التشغيل") }
        if rating, countdown > 0, !Blackout.shared.on { countdown -= 1; if countdown == 0, let next { Task { await playNext(next) } } }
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
        // فحص مسبق: الرابطين اللي بعده يتفحصون بنفس الوقت، فالتبديل للرابط التالي يصير فوري بدل ما ننتظر كل واحد
        var probes: [String: Task<StreamProbe.Result, Never>] = [:]
        defer { for t in probes.values { t.cancel() } }
        let rdOn = RealDebrid.shared.enabled
        func probeTask(_ q: PlayItem) -> Task<StreamProbe.Result, Never> {
            if let t = probes[q.url] { return t }
            let u = q.url, h = q.headers
            let t = Task { await StreamProbe.check(u, headers: h) }
            probes[q.url] = t
            return t
        }
        let total = start.alts.count + 1
        for step in 0..<10 {
            tryLabel = total > 1 ? "أجرب الرابط \(step + 1) من \(total)…" : ""
            var tryAddon = !p.url.isEmpty
            let direct = p.alts.prefix(2).filter { !$0.url.isEmpty && ($0.url.hasPrefix("http")) && (!rdOn || torrentHash(infoHash: $0.infoHash, url: $0.url) == nil) }
            for a in direct { _ = probeTask(PlayItem(url: a.url, title: "", headers: a.headers)) }
            if RealDebrid.shared.enabled, !p.url.hasPrefix("file:"), !p.hash.isEmpty {
                let r = await RealDebrid.shared.resolve(hash: p.hash, fileIdx: p.fileIdx, filenameHint: p.filename, item: p.watch, keepIfDownloading: waiting == nil)
                switch r {
                case .ready(let u, _, _):
                    playingHash = p.rdKey
                    // لو فيه تورنت ثاني كان ينتظر وما احتجناه، نشيله
                    if let wt = waiting, wt.rdKey != p.rdKey { Task { await RealDebrid.shared.delete(wt.rdKey) } }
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
                let r = await probeTask(p).value
                switch r {
                case .ok(let final): playingHash = ""; launch(p, url: final); return
                case .unknown:
                    // ما قدرنا نتأكد — نخلي VLC يفتحه بنفسه ونصبر عليه أكثر
                    playingHash = ""; launch(p, url: p.url, patience: 60); return
                case .notReady: caching = true; AddonHealth.shared.play(p.addon, ok: false); reasons["مو جاهز على الديبريد", default: 0] += 1
                case .http(let code):
                    AddonHealth.shared.play(p.addon, ok: false)
                    reasons[[403, 404, 410].contains(code) ? "رابط منتهي" : code == 415 ? "مو فيديو" : "خطأ \(code)", default: 0] += 1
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
        c.halt()
        if let waiting {
            // ما فيه رابط جاهز — العمل ينزل على الديبريد الحين، ويشتغل لحاله لمن يخلص
            rdWait = waiting; rdPoll = 0
            skipQueued(later: true)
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
        skipQueued()
    }

    /// يشغّل الرابط (مع الوسيط المحلي لو الرابط يحتاج بيانات خاصة).
    func launch(_ p: PlayItem, url: String, patience: Double = 20) {
        cur = p; playedOK = false; identified = false
        c.patience = patience
        DiagLog.shared.info("Watch play \(URL(string: url)?.host ?? "?") patience=\(Int(patience))")
        // mpv يرسل كل البيانات الخاصة بنفسه — ما نحتاج الوسيط المحلي
        tryLabel = ""
        usualAt = 0; startWatch = nil
        usualDue = p.start <= 1 && p.watch != nil
        c.load(PlayItem(url: url, title: p.title, headers: p.headers, start: p.start, watch: p.watch, addon: p.addon, alts: p.alts, hash: p.hash, filename: p.filename, fileIdx: p.fileIdx), from: p.start)
    }

    /// يتابع تنزيل الديبريد؛ أول ما يجهز يشتغل.
    func pollRD(_ wait: PlayItem) async {
        let r = await RealDebrid.shared.resolve(hash: wait.hash, fileIdx: wait.fileIdx, filenameHint: wait.filename, item: wait.watch)
        switch r {
        case .ready(let u, _, _):
            playingHash = wait.rdKey; rdWait = nil; caching = false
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
        let url = c.currentURL.isEmpty ? item.url : c.currentURL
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
        guard !alts.isEmpty else { c.halt(); allFailed = true; if caching, retries < 5 { retryIn = 60 }; skipQueued(); return }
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
            PlayQueue.tonight.started(w.key, work: w.workKey)
            WatchHistory.shared.markDone(w)
            WatchLink.markSeen(w, model)
            WatchStats.shared.finished(w, model)
            WatchQueue.shared.remove(w.key)
            pickNext(after: w)
        }
    }
    func ended() {
        guard playedOK else { return }
        checkFinish(force: true)
        if w != nil { openRate() }
    }
    func openRate() {
        c.pause()
        stars = WatchLink.work(w!)?.r ?? 0
        if let w { pickNext(after: w) }
        if next != nil, WatchPrefs.autoNext || nextQueued, !sleep.atEnd { countdown = 12 }
        withAnimation(.spring(duration: 0.35)) { rating = true }
    }
    func close() {
        if finished && w != nil && !rating { openRate() } else { dismiss() }
    }

    /// قائمته أول، ثم اللي كان شغّال قبلها (نتايج مواقع)، ثم اختيار التطبيق.
    func pickNext(after w: WatchItem) {
        let mine = QueueRun.next(after: w.key, work: w.workKey)
        if mine == nil, !nextQueued, next != nil { return }
        nextQueued = mine != nil
        next = mine ?? QueueRun.line(after: w.key).map { WatchItem(site: $0, who: SitePlayQueue.who($0.page)) } ?? automatic(after: w)
        if next == nil { countdown = 0 }
    }
    private func automatic(after w: WatchItem) -> WatchItem? {
        if let q = WatchQueue.shared.next(after: w.key), q.key != w.key { return q }
        let pool = WatchFeed.shared.items + WatchScan.shared.fresh
        let idx = WatchIndex.shared
        return pool.first { it in
            it.key != w.key && !Set(it.performerIds).isDisjoint(with: w.performerIds)
                && idx.work(it.workKey)?.seen != true && WatchHistory.shared.entry(it.key)?.done != true
        }
    }

    /// اللي من القائمة وما اشتغل: نقول له ونروح للي بعده. [later]: ينزّل على الديبريد، يرجع آخر القائمة.
    private func skipQueued(later: Bool = false) {
        guard let w, QueueRun.playing(w.key) else { return }
        QueueRun.bad(w.key)
        guard let n = QueueRun.next(after: w.key, work: w.workKey) else { return }
        if later { PlayQueue.shared.add(w) } else { PlayQueue.shared.started(w.key, work: w.workKey) }
        hop(n, after: w.key, queued: true, note: later ? "«\(w.title)» ينزّل على الديبريد، خليته آخر القائمة" : "«\(w.title)» ما اشتغل، شلته من التالي")
    }

    func playNext(_ n: WatchItem) async {
        countdown = 0
        // من القائمة أو من المواقع: المشغّل نفسه يتبدّل
        if nextQueued || n.sitePage != nil { hop(n, after: w?.key ?? "", queued: nextQueued); return }
        QueueRun.off()
        show("أجهّز «\(n.title)»…")
        let s = await WatchFeed.shared.streams(n, AddonStore.shared)
        guard let p = playItem(n, s, from: WatchHistory.shared.entry(n.key).map { $0.done ? 0 : $0.pos } ?? 0) else { show("ما لقيت رابط للتالي"); return }
        withAnimation { rating = false }
        finished = false; playedOK = false; meter = PlayMeter(); caching = false; allFailed = false; tags = []; stars = 0; next = nil; usualAt = 0; startWatch = nil; fromTop = false
        tried = 0; retries = 0; lastResort = false; rdWait = nil; blocked = 0; playingHash = ""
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
    var skipTo: Double { model.store.kv("watch_skip")?[skipKey]?.number ?? UsualStarts.learned(studio: w?.studio ?? "") ?? 45 }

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
            }.exclusively(before: TapGesture().onEnded { guard Date().timeIntervalSince(fastEnd) > 0.4, !fast else { return }; withAnimation { controls.toggle() }; autoHide() }))
            .simultaneousGesture(DragGesture(minimumDistance: 24).onChanged { v in
                guard !fast, abs(v.translation.height) > abs(v.translation.width) else { return }
                let d = -v.translation.height / max(1, size.height)
                if right {
                    if gestureStart == nil { gestureStart = Double(c.volume) }
                    let nv = Int32((gestureStart ?? 100) + d * 200)
                    c.volume = nv; flash = "الصوت \(Int(max(0, min(200, nv)) / 2))%"
                } else {
                    if gestureStart == nil { gestureStart = Double(UIScreen.main.brightness) }
                    let b = max(0, min(1, (gestureStart ?? 0.5) + d))
                    UIScreen.main.brightness = CGFloat(b); flash = "السطوع \(Int(b * 100))%"
                }
            }.onEnded { _ in gestureStart = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { flash = "" } })
            .modifier(HoldSpeed(change: hold))
    }
    private func hold(_ on: Bool) {
        if on { guard c.playing, !rating, gestureStart == nil else { return }; fast = true; Haptic.soft() }
        else { guard fast else { return }; fast = false; fastEnd = Date() }
        c.boost(on)
    }

    // MARK: الواجهات

    var overlay: some View {
        VStack {
            HStack(spacing: 10) {
                circleBtn("xmark") { close() }.accessibilityLabel("إغلاق")
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(Theme.font(14, .semibold)).lineLimit(1)
                    if tried > 0 { Text("رابط بديل \(tried)").font(Theme.font(10.5)).foregroundStyle(.white.opacity(0.6)) }
                }
                Spacer()
                if let w { circleBtn("mappin.and.ellipse") {
                    if moments.add(w, c.time) { Haptic.success(); show("حفظت لحظة عند \(fmtTime(c.time))") } else { Haptic.warn(); show("فيه لحظة محفوظة هنا") }
                }.accessibilityLabel("احفظ هاللحظة") }
                AirPlayButton().frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                circleBtn("moon.fill") {
                    let was = c.playing
                    Blackout.shared.show(pause: { c.pause() }, resume: { if was { c.play() }; autoHide() })
                }.accessibilityLabel("تعتيم")
                circleBtn("lock") { withAnimation { locked = true; controls = false } }.accessibilityLabel("قفل اللمس")
                Menu { panel } label: { Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }.accessibilityLabel("خيارات")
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
                quick
            }.padding(.horizontal, 18).foregroundStyle(.white)
            VStack(spacing: 4) {
                SeekBar(time: c.time, length: c.length, marks: w.map { moments.data.seconds($0.key) } ?? [], scrub: $scrub) { c.seek($0); autoHide() }
            }.padding(.horizontal, 18).padding(.bottom, 14)
        }
        .background(LinearGradient(colors: [.black.opacity(0.65), .clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }

    /// اللي ينضغط كثير، فوق الشريط على طول: السرعة، الصوت، الترجمة، ملء الشاشة، التلفزيون.
    @ViewBuilder private var quick: some View {
        Menu { RateSpeedPicker(rate: c.rate) { c.setRate($0) } } label: {
            Text(c.rate == 1 ? "1×" : RateSpeedMenu.label(c.rate)).font(Theme.font(13, .semibold)).frame(minWidth: 44, minHeight: 44).background(.ultraThinMaterial, in: Circle())
        }.accessibilityLabel("السرعة")
        if c.audio.count > 1 { Menu { ForEach(c.audio, id: \.0) { a in Button(a.1) { c.selectAudio(a.0) } } } label: { circle("waveform") }.accessibilityLabel("الصوت") }
        if !c.subs.isEmpty { Menu { Button("بدون ترجمة") { c.selectSub(nil) }; ForEach(c.subs, id: \.0) { s in Button(s.1) { c.selectSub(s.0) } } } label: { circle("captions.bubble") }.accessibilityLabel("الترجمة") }
        circleBtn(c.fill ? "rectangle.compress.vertical" : "rectangle.expand.vertical") { c.setFill(!c.fill); autoHide() }.accessibilityLabel(c.fill ? "الصورة كاملة" : "املأ الشاشة")
        if let w, TVSync.shared.canPlayOnTV { circleBtn("tv") { toTV(w) }.accessibilityLabel("كمّل على التلفزيون") }   // يرسل المكان الحالي ويوقف الجوال
    }
    private func circle(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
    }

    /// لوحة المشغّل: نفس ترتيب مشغّل المواقع والتلفزيون (docs/MENUS.md). كل اختيار في قائمته، وقيمته جنب اسمه.
    @ViewBuilder private var panel: some View {
        Section {
            SleepMenu { show($0) }
        }
        Section { QueueRow { queueOpen = true } }
        if let w {
            Section {
                MomentJumpMenu(key: w.key) { c.seek($0); autoHide() }
            }
        }
    }
    private func toTV(_ w: WatchItem) {
        let at = c.time
        Task {
            let ok = await TVSync.shared.playItemOnTV(w, at: at)
            if ok { save(); c.pause(); dismiss() }
            TVPlay.report(ok, model, onFail: { show($0) })
        }
    }

    func circleBtn(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }
    }

    var lockOverlay: some View {
        VStack {
            Spacer()
            Button { withAnimation { locked = false; controls = true }; autoHide() } label: {
                Label("فك القفل", systemImage: "lock.open").font(Theme.font(13, .semibold)).padding(.horizontal, Space.page).padding(.vertical, 10).background(.ultraThinMaterial, in: Capsule())
            }.foregroundStyle(.white).environment(\.colorScheme, .dark).padding(.bottom, 40)
        }
    }

    var rdCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.and.arrow.down").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.8))
            Text("الديبريد ينزّل العمل الحين").font(Theme.display(19))
            ProgressView(value: rdProgress / 100).tint(Theme.gold).environment(\.layoutDirection, .leftToRight).frame(width: 220)
            Text("\(safeInt(rdProgress))%" + (rdSpeed > 0 ? "، \(ByteCountFormatter.string(fromByteCount: rdSpeed, countStyle: .file))/ث" : "")).font(Theme.font(13, .semibold)).foregroundStyle(.white.opacity(0.85))
            Text("ما لقيت رابط جاهز، فأرسلته للريل ديبريد. أول ما يخلص يشتغل هنا لحاله — ولو طلعت أنبهك لمن يجهز.").font(Theme.font(12)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            if blocked > 0 { Text("\(blocked) رابط محجوب من الريل ديبريد (فلتر الأسماء)").font(Theme.font(11)).foregroundStyle(Theme.copper) }
            HStack(spacing: 10) {
                Button("رجوع (يكمل التنزيل)") { dismiss() }.buttonStyle(.primary)
                Button("روابط ثانية") { rdWait = nil; retryLater() }.buttonStyle(.quiet)
            }
        }
        .foregroundStyle(.white).padding(24).frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22)).environment(\.colorScheme, .dark)
    }

    var failCard: some View {
        VStack(spacing: 12) {
            Image(systemName: caching ? "hourglass" : "exclamationmark.triangle").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.8))
            Text(caching ? "العمل يتجهز على الديبريد" : blocked > 0 ? "الريل ديبريد حاجب الملف" : "تعذّر تشغيل الروابط").font(Theme.display(19)).multilineTextAlignment(.center)
            Text(caching ? "جرّبت \(tried + 1) رابط وكلها مو جاهزة. الإضافة أرسلتها للريل ديبريد عشان ينزّلها — عادة ياخذ دقيقة لين كم دقيقة." : "جرّبت \(tried + 1) رابط وما اشتغل منها شي — جرّب بعد شوي أو اختر رابط ثاني.")
                .font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            if !reasons.isEmpty { Text(reasons.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }.joined(separator: "، ")).font(Theme.font(11.5, .semibold)).foregroundStyle(Theme.copper).multilineTextAlignment(.center) }
            if retryIn > 0 { Text("بعيد المحاولة تلقائيًا بعد \(retryIn) ث (محاولة \(retries + 1) من 5)").font(Theme.font(13, .semibold)).foregroundStyle(.white) }
            HStack(spacing: 10) {
                Button { retryLater() } label: { Label("جرّب الحين", systemImage: "arrow.clockwise") }.buttonStyle(.primary)
                Button("رجوع") { dismiss() }.buttonStyle(.quiet)
            }
        }
        .foregroundStyle(.white).padding(24).frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22)).environment(\.colorScheme, .dark)
    }

    static let tagChoices = ["أداء", "كيمياء", "تصوير", "إثارة", "قصة", "إضاءة"]
    var rateCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 38)).foregroundStyle(Theme.ok)
            Text("خلصته، وتعلّم شفته").font(Theme.display(19)).multilineTextAlignment(.center)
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
                HStack(spacing: 10) {
                    PhotoView(ref: next.poster, trusted: true).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(countdown > 0 ? "التالي بعد \(countdown)" : "التالي").font(Theme.font(12)).foregroundStyle(.white.opacity(0.75))
                        Text(next.title).font(Theme.font(12.5, .semibold)).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Button { Task { await playNext(next) } } label: { Label("شغّل التالي", systemImage: "forward.end.fill") }.buttonStyle(.primary)
                    Button("إغلاق") { dismiss() }.buttonStyle(.quiet)
                }
            } else {
                Button("تم") { dismiss() }.buttonStyle(.primary)
            }
        }
        .foregroundStyle(.white).padding(24).frame(maxWidth: 360)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        .environment(\.colorScheme, .dark)
    }

    func autoHide() { hide?.cancel(); hide = Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if !Task.isCancelled, c.playing { withAnimation { controls = false } } } }
}

/// «السرعة» في لوحة أي مشغّل، والمختارة مكتوبة جنبها.
struct RateSpeedMenu: View {
    let rate: Float
    let set: (Float) -> Void
    static func label(_ r: Float) -> String { r == 1 ? "عادي" : "\(r.formatted())×" }
    var body: some View {
        Menu {
            RateSpeedPicker(rate: rate, set: set)
        } label: { Label(rate == 1 ? "السرعة" : "السرعة \(Self.label(rate))", systemImage: "gauge.with.dots.needle.67percent") }
    }
}

struct RateSpeedPicker: View {
    let rate: Float
    let set: (Float) -> Void
    var body: some View {
        Picker("السرعة", selection: Binding(get: { rate }, set: { set($0) })) { ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { Text(RateSpeedMenu.label($0)).tag($0) } }
    }
}

/// «لحظاتي هنا»: يروح لأي لحظة محفوظة.
struct MomentJumpMenu: View {
    @State private var moments = MomentStore.shared
    let key: String
    let jump: (Double) -> Void
    var body: some View {
        let l = moments.data.seconds(key)
        if !l.isEmpty {
            Menu {
                ForEach(l, id: \.self) { s in
                    let label = moments.data.label(key, s)
                    Button(label.isEmpty ? fmtTime(Double(s)) : "\(fmtTime(Double(s)))، \(label)") { jump(Double(s)) }
                }
            } label: { Label("لحظاتي هنا (\(l.count))", systemImage: "mappin") }
        }
    }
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
