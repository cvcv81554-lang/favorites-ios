import SwiftUI
import WebKit
import AVKit
import MediaPlayer
import FavCore

/// تشغيل فيديو من موقع داخل التطبيق:
/// 1. المستخرج السريع ياخذ ٣ ثواني، وبنفس الوقت الصفحة تنفتح بمتصفح مخفي يرصد الرابط اللي يحمّله مشغّلها.
/// 2. الرابط يشتغل بمشغّل الآيفون من أعلى جودة (≤ 1080p)، مع ترويسات الصفحة وكوكيزها.
/// 3. ما اشتغل، أو مقصوص، أو صوت بلا صورة: الرابط اللي بعده، ثم نفس الفيديو من موقع ثاني. جودته ضعيفة: ندوّر أحسن مرة وحدة ونرجع له لو ما لقينا.
/// 4. ما زبط شي ⇒ السبب بكلام واضح، وصفحة الموقع ما تنفتح إلا لو اخترتها.
/// 5. خلص ⇒ التالي لنفس الممثلة بعد عشر ثواني.
struct SitePlayerView: View {
    let item: SitePlayItem
    /// يبدأ من هاللحظة بدل آخر مكان («لحظاتي»).
    var startAt: Double? = nil
    var body: some View { PlayChain(first: .site(item, startAt)) }
}

struct SitePlayer: View {
    let item: SitePlayItem
    var startAt: Double? = nil
    let hop: PlayHop
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var root: SitePlayItem?
    @State private var mode = Mode.resolving
    @State private var started = false
    @State private var tries: [SitePlayItem] = []
    @State private var idx = 0
    @State private var round = 0
    @State private var queue: [SiteMedia] = []
    @State private var cookies: [HTTPCookie] = []
    @State private var fromQuick = false
    @State private var skipQuick = false
    @State private var fail = SiteCaptureFail.noVideo
    @State private var capturer: SiteCapturer?
    @State private var progress = "أفتح الصفحة…"
    @State private var note = ""
    @State private var sniffed: [SiteMediaCand] = []
    /// نسخة ضعيفة لقيناها أول: نبقيها ونحن ندوّر أحسن منها.
    @State private var poor: (idx: Int, queue: [SiteMedia], cookies: [HTTPCookie])?
    @State private var tryStart = Date()
    @State private var recorded = false
    @State private var nextUp: WatchItem?
    @State private var nextHit: SiteHit?
    @State private var nextQueued = false
    @State private var line = PlayQueue.shared
    /// خلص: النجوم والتالي.
    @State private var over = false
    /// آخر فيديو انكتب «شفته» في هالمشغّل.
    @State private var noted = ""
    /// عدّاد «كم مرة» لفيديو واحد: آخر نداء من اللي قبل يجي بعد «التالي».
    @State private var meter = (page: "", m: PlayMeter())
    enum Mode { case resolving, native, failed, web }

    /// الفيديو اللي اختاره (يتغيّر مع «التالي»)، و[current] النسخة اللي نجربها منه.
    var main: SitePlayItem { root ?? item }
    var current: SitePlayItem { tries.indices.contains(idx) ? tries[idx] : main }
    var media: SiteMedia? { queue.first }
    var host: String { (URL(string: current.page)?.host ?? "").replacingOccurrences(of: "www.", with: "") }
    var siteName: String { SiteCatalog.byHost(host)?.name ?? host }
    var taskKey: String { "\(main.page)|\(mode == .resolving)|\(idx)|\(round)" }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            switch mode {
            case .resolving: resolving
            case .native:
                if let media {
                    // «التالي» يبدّل [main] قبل ما يختفي المشغّل: اللي انشغل ينكتب على فيديوه هو
                    let m = main, c = current
                    SiteNativePlayer(media: media, page: current.page, title: main.title, site: siteName, cookies: cookies,
                                     from: root == nil ? startAt ?? lastSpot(m, c) : lastSpot(m, c), expected: SitePlayQueue.hit(current.page)?.durSec ?? 0, strict: idx + 1 < tries.count,
                                     close: { dismiss() }, onStarted: { didStart(m, c, $0, $1) }, onFail: playerFailed, onPosition: { position(m, c, $0, $1) }, onWatched: { watched(m, c, $0, $1) }, onEnded: ended, moment: watchItem(m), who: SitePlayQueue.who(m.page), exact: startAt != nil && root == nil, play: { hop($0, after: key, queued: true) })
                        .id(media.url)
                }
            case .failed: failedView
            case .web: SiteWebView(page: current.page, sniffed: $sniffed).padding(.top, 52).ignoresSafeArea(edges: .bottom)
            }
            if mode != .native { topBar }
            if !note.isEmpty { noteChip }
            if over { SiteNextUp(next: nextUp, title: main.title, target: rateTarget, spot: { PlaySpot(sec: safeInt(meter.m.last), minutes: safeInt((meter.m.watched / 60).rounded(.up)), key: "site:" + main.page) }, go: goNext, stop: { over = false; nextUp = nil; nextHit = nil }) }
        }
        .onChange(of: line.rev) { if over { pickNext() } }
        .onChange(of: PlaySleep.shared.atEnd) { if over { pickNext() } }   // مؤقت النوم خلص والعدّاد ماشي
        .task(id: taskKey) {
            if !started {
                started = true
                tries = [main] + SitePlayQueue.alternatives(main.page).map { SitePlayItem(page: $0.page, title: $0.title, thumb: $0.thumb) }
                if main.browse || !SitesPrefs.shared.preferNative || SiteCapture.isBrowsePage(main.page) { mode = .web; return }
            }
            if mode == .resolving { await capture() }
        }
        .task(id: note) {
            guard !note.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { note = "" }
        }
    }

    var resolving: some View {
        ZStack {
            if let capturer { SiteCaptureHost(capturer: capturer).id(ObjectIdentifier(capturer)).ignoresSafeArea() }
            // غطاء: الصفحة ما تنشاف ولا تنسمع (فيديوهاتها مكتومة)
            Color.black.ignoresSafeArea()
            if !main.thumb.isEmpty { PhotoView(ref: main.thumb, trusted: true).blur(radius: 24).opacity(0.35).ignoresSafeArea().allowsHitTesting(false) }
            VStack(spacing: Space.m) {
                ProgressView().tint(.white)
                Text("أجهّز الفيديو من \(siteName)…").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(.white)
                if !main.title.isEmpty { Text(main.title).font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.7)).lineLimit(2).multilineTextAlignment(.center) }
                Text(progress + (tries.count > 1 ? "، نسخة \(idx + 1) من \(tries.count)" : "")).font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.75))
                Button { capturer?.destroy(); mode = .web } label: {
                    Label("افتح صفحة الموقع", systemImage: "globe").font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 44)
                }.tint(.white.opacity(0.8))
            }.padding(.horizontal, Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var failedView: some View {
        let tried = Set(tries.map(\.page))
        let more = SitePlayQueue.alternatives(main.page, max: 8).first { !tried.contains($0.page) }
        return VStack(spacing: Space.m) {
            Image(systemName: fail == .blocked || fail == .ageWall ? "wifi.exclamationmark" : "play.slash").font(.system(size: 36, weight: .light)).foregroundStyle(.white.opacity(0.8))
            Text(SiteCapture.message(fail)).font(Theme.display(19)).foregroundStyle(.white).multilineTextAlignment(.center)
            Text(siteName + (tries.count > 1 ? "، جرّبت \(tries.count) نسخ" : "")).font(Theme.font(TextSize.small)).foregroundStyle(.white.opacity(0.65))
            Button {
                if let more { tries.append(SitePlayItem(page: more.page, title: more.title, thumb: more.thumb)); idx = tries.count - 1 } else { idx = 0 }
                restart()
            } label: { PrimaryLabel(text: more == nil ? "جرّب مرة ثانية" : "جرّب موقع ثاني") }.buttonStyle(PressScale()).padding(.top, Space.xs)
            HStack(spacing: Space.xl) {
                if more != nil { Button("جرّب مرة ثانية") { idx = 0; restart() }.frame(minHeight: 44) }
                Button("افتح صفحة الموقع") { mode = .web }.frame(minHeight: 44)
            }.font(Theme.font(TextSize.note, .semibold)).tint(.white)
            if !SiteCapDiag.last.isEmpty {
                DisclosureGroup("تفاصيل للدعم") {
                    Text(SiteCapDiag.last).font(Theme.font(11)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center).textSelection(.enabled)
                }.font(Theme.font(TextSize.small)).tint(.white.opacity(0.6)).frame(maxWidth: 300)
            }
        }.padding(Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var topBar: some View {
        HStack(spacing: Space.s) {
            GlassButton(icon: "xmark", label: "إغلاق") { capturer?.destroy(); dismiss() }
            Text(siteName).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            Spacer()
            if mode == .web {
                GlassButton(icon: "moon.fill", label: "تعتيم") { Blackout.shared.show() }
                if let c = SiteExtract.fromSniffed(sniffed), let u = URL(string: c.url) {
                    Button {
                        queue = [SiteMedia(url: u, headers: SitesNet.headers(referer: current.page), quality: c.quality, hls: c.hls)]
                        cookies = []; fromQuick = false
                        mode = .native
                    } label: {
                        Label("شغّله بمشغّل الآيفون", systemImage: "play.rectangle.fill").font(Theme.font(TextSize.note, .semibold))
                            .padding(.horizontal, Space.m).frame(minHeight: 44).background(Theme.primary, in: Capsule()).foregroundStyle(Theme.onPrimary)
                    }
                }
            }
        }.padding(.horizontal, Space.m).padding(.top, Space.xs)
    }

    var noteChip: some View {
        Text(note).font(Theme.font(TextSize.note, .semibold)).padding(.horizontal, 14).padding(.vertical, 7)
            .background(Theme.primary, in: Capsule()).foregroundStyle(Theme.onPrimary).multilineTextAlignment(.center)
            .padding(.top, 60).padding(.horizontal, Space.page).allowsHitTesting(false)
    }

    // MARK: اللي بعده

    func restart() { skipQuick = false; queue = []; note = ""; poor = nil; round += 1; mode = .resolving }

    /// الرابط ما اشتغل: اللي بعده من نفس الصفحة، أو التقاط الصفحة نفسها (لو كان من المستخرج)، أو النسخة اللي بعدها.
    @MainActor func playerFailed(_ why: String) {
        DiagLog.shared.info("FavSites: player fail host=\(host) why=\(why)")
        let rest = Array(queue.dropFirst())
        if !rest.isEmpty { queue = rest; note = "أجرّب رابط ثاني من نفس الصفحة…" }
        else if fromQuick && why != "short" && why != "no picture" { fromQuick = false; skipQuick = true; queue = []; round += 1; mode = .resolving }
        else { next(.player) }
    }

    func mark(_ ok: Bool, height: Int = 0) {
        guard !recorded, let id = SiteCatalog.byHost(host)?.id else { return }
        recorded = true
        SitesPrefs.shared.record(id, ok: ok, ms: Int(Date().timeIntervalSince(tryStart) * 1000), height: height)
    }

    @MainActor func next(_ f: SiteCaptureFail) {
        mark(false)
        if idx + 1 < tries.count {
            idx += 1
            DiagLog.shared.info("FavSites: try next n=\(idx + 1) host=\(host) after=\(f.rawValue)")
            note = "\(f == .player ? "النسخة ما اشتغلت" : "ما طلع الفيديو") — أجرّب نسخة ثانية (\(idx + 1) من \(tries.count))"
            skipQuick = false; queue = []; mode = .resolving
        } else if let p = poor { usePoor(p) } else {
            fail = f; mode = .failed
            // من «التالي»: نقول له ونروح للي بعده
            guard QueueRun.playing(key) else { return }
            QueueRun.bad(key); PlayQueue.shared.remove(key); QueueRun.took(key)
            if let n = QueueRun.next(after: key) { hop(n, after: key, queued: true, note: "«\(main.title)» ما اشتغل، شلته من التالي") }
        }
    }
    func usePoor(_ p: (idx: Int, queue: [SiteMedia], cookies: [HTTPCookie])) {
        poor = nil; idx = p.idx; queue = p.queue; cookies = p.cookies; fromQuick = true; note = ""; mode = .native
    }

    /// لقينا رابط: يشتغل، إلا لو جودته ضعيفة وباقي نسخة نشوفها.
    @MainActor func found(_ l: [SiteMedia], _ c: [HTTPCookie], quick: Bool) {
        let q = l.first?.quality ?? 0
        if poor == nil, (1..<720).contains(q), idx + 1 < tries.count {
            poor = (idx, l, c)
            note = "لقيته بجودة \(q)p — أدوّر على أحسن"
            idx += 1; skipQuick = false; queue = []
        } else if let p = poor, q > 0, q <= (p.queue.first?.quality ?? 0) { usePoor(p) }
        else { queue = l; cookies = c; fromQuick = quick; mode = .native }
    }

    @MainActor final class QuickBox { var done = false; var media: SiteMedia?; var fail: SiteCaptureFail? }

    @MainActor func capture() async {
        let page = current.page
        tryStart = Date(); recorded = false
        let pages = SiteExtract.capturePages(page)
        var cap = SiteCapturer(page: pages[0])
        capturer = cap
        progress = cap.progress
        defer { cap.destroy(); if capturer === cap { capturer = nil } }
        let box = QuickBox()
        let quick: Task<Void, Never>? = (!skipQuick && SiteCatalog.byHost(URL(string: page)?.host ?? "") != nil)
            ? Task { @MainActor in let r = await SitesNet.resolve(page); box.media = r.media; box.fail = r.fail; box.done = true } : nil
        if quick == nil { box.done = true }
        let first = cap
        let capTask = Task { @MainActor in await first.run() }
        let ticker = Task { @MainActor in
            while !Task.isCancelled { if let c = capturer { progress = c.progress }; try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        defer { ticker.cancel(); quick?.cancel() }
        let t0 = Date()
        while !box.done && Date().timeIntervalSince(t0) < SiteCapture.quick && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if Task.isCancelled { capTask.cancel(); return }
        if let m = box.media {
            DiagLog.shared.info("FavSites: extractor ok host=\(host)")
            capTask.cancel()
            found([m], [], quick: true)
            return
        }
        var r = await withTaskCancellationHandler { await capTask.value } onCancel: { capTask.cancel() }
        if Task.isCancelled { return }
        // المستخرج رد متأخر وهو أسرع من صفحة ثانية
        if r.media.isEmpty, let m = box.media { found([m], [], quick: true); return }
        // المضمّن فتح بس ما طلّع فيديو: صفحة الفيديو الكاملة مرة وحدة
        if r.media.isEmpty, r.fail == .noVideo, pages.count > 1 {
            cap.destroy()
            cap = SiteCapturer(page: pages[1]); capturer = cap
            let second = cap
            let t = Task { @MainActor in await second.run() }
            r = await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
            if Task.isCancelled { return }
        }
        guard var m = r.media.first else { next(r.fail == nil || r.fail == .noVideo ? box.fail ?? .noVideo : r.fail!); return }
        m = await SitesNet.sharpest(m, cookies: r.cookies)
        if Task.isCancelled { return }
        found([m] + r.media.dropFirst(), r.cookies, quick: false)
    }

    // MARK: اللي انشغل

    func lastSpot(_ main: SitePlayItem, _ current: SitePlayItem) -> Double {
        let here = max(SitesPrefs.shared.position(current.page), SitesPrefs.shared.position(main.page))
        if here > 30 { return here }
        // وقف فيه على التلفزيون: مكانه في السجل بس
        guard let e = WatchHistory.shared.entry("site:" + main.page), !e.done else { return here }
        return max(here, e.pos)
    }
    /// الفيديو كعنصر مشاهدة: «كمّل المشاهدة»، اللحظات، والتلفزيون (المفتاح site:<الصفحة>).
    func watchItem(_ main: SitePlayItem) -> WatchItem {
        let old = WatchHistory.shared.entry("site:" + main.page)?.item, hit = SitePlayQueue.hit(main.page)
        // الصورة: صورة العمل من نتائج الموقع، أو اللي انحفظت أول مرة (لو رجع من «كمّل المشاهدة»)
        let img = [main.thumb, hit?.thumb ?? "", old?.poster ?? ""].first { !$0.isEmpty } ?? ""
        return WatchItem(key: "site:" + main.page, title: main.title.isEmpty ? (old?.title ?? "") : main.title, date: "", poster: img, performerIds: [], metas: [], workKey: nil)
    }

    func didStart(_ main: SitePlayItem, _ current: SitePlayItem, _ height: Int, _ length: Double) {
        PlayQueue.shared.started("site:" + main.page, work: PlayStore.shared.linked(main.page))
        QueueRun.took("site:" + main.page)
        poor = nil   // الأحسن اشتغل فعلًا: الضعيفة ما عاد لها داعي
        mark(true, height: height)
        NetworkWatch.everUsedVPN = NetworkWatch.vpnActive()   // المواقع تفتح له كذا
        // يعيده من جديد: يرجع في «كمّل»
        if let e = WatchHistory.shared.entry("site:" + main.page), e.done { WatchHistory.shared.markDone(e.item, false) }
        SiteFacts.shared.played(current.page, height: height, sec: safeInt(length))
    }
    func position(_ main: SitePlayItem, _ current: SitePlayItem, _ t: Double, _ d: Double) {
        if meter.page != main.page { meter = (main.page, PlayMeter()) }
        if meter.m.tick(pos: t, len: d) { PlayStore.shared.watched(PlayStore.shared.key(page: main.page)); seen(main, d) }
        QuickExits.shared.tick(watchItem(main), pos: t, len: d, page: current.page)
        guard d > 60, t > 20 else { return }
        SitesPrefs.shared.savePosition(current.page, t, dur: d)
        if main.page != current.page { SitesPrefs.shared.savePosition(main.page, t, dur: d) }
        if t > d * 0.85 { seen(main, d) }
        // يطلع في «كمّل المشاهدة» ويتزامن مع التلفزيون (المفتاح site:<الصفحة>)
        let it = watchItem(main)
        if t > d - 45 { WatchHistory.shared.markDone(it) } else { WatchHistory.shared.progress(it, pos: t, len: d, stream: nil) }
    }
    /// الفيديو نفسه، حتى لو انفتح من «كمّل» أو لحظة (بدون نتيجة بحث).
    private func hit(_ main: SitePlayItem, _ sec: Int) -> SiteHit {
        var h = SitePlayQueue.hit(main.page) ?? SiteHit(siteId: SiteCatalog.byHost(URL(string: main.page)?.host ?? "")?.id ?? "", title: main.title, page: main.page, thumb: main.thumb)
        if h.durSec == 0 { h.durSec = sec }
        return h
    }
    /// عمل المكتبة اللي هو أكيد، مو مقطع منه ولا نتيجة تشبهه.
    private func whole(_ page: String, _ h: SiteHit) -> String? {
        PlayStore.shared.linked(page).flatMap { model.work($0) }.flatMap { HitRules.certain(h, $0) ? $0.key : nil }
    }
    /// «شفته» مرة وحدة لكل تشغيل: من هنا هو عمل من أعماله.
    private func seen(_ main: SitePlayItem, _ d: Double) {
        guard noted != main.page else { return }
        noted = main.page
        PlayQueue.tonight.started("site:" + main.page, work: PlayStore.shared.linked(main.page))
        let h = hit(main, safeInt(d))
        SiteStore.shared.watched(h, who: SitePlayQueue.who(main.page), work: whole(main.page, h))
    }
    private var rateTarget: RateTarget {
        let h = hit(main, 0), who = SitePlayQueue.who(main.page)
        return .site(h, who: who.isEmpty ? SiteStore.shared.who(main.page) : who, work: whole(main.page, h) ?? SiteStore.shared.data.works[main.page]?.wk)
    }
    func watched(_ main: SitePlayItem, _ current: SitePlayItem, _ sec: Int, _ d: Double) {
        let h = SitePlayQueue.hit(main.page) ?? SiteHit(siteId: SiteCatalog.byHost(URL(string: current.page)?.host ?? "")?.id ?? "", title: main.title, page: main.page, thumb: main.thumb)
        SiteStore.shared.played(h, watched: sec, dur: safeInt(d), who: SitePlayQueue.who(main.page))
    }
    func ended() {
        seen(main, 0)
        pickNext()
        guard nextUp != nil || !WatchPrefs.incognito else { return }
        withAnimation { over = true }
    }
    var key: String { "site:" + main.page }
    /// قائمته أول، ثم التالي من نفس النتايج.
    private func pickNext() {
        let stop = PlaySleep.shared.atEnd, mine = stop ? nil : QueueRun.next(after: key)
        nextQueued = mine != nil
        nextHit = mine == nil && !stop && WatchPrefs.autoNext ? QueueRun.line(after: key) : nil
        nextUp = mine ?? nextHit.map { WatchItem(site: $0, who: SitePlayQueue.who($0.page)) }
    }
    private func goNext() {
        if nextQueued, let n = nextUp { hop(n, after: key, queued: true) }
        else if let h = nextHit { QueueRun.off(); playNext(h) }
    }
    func playNext(_ h: SiteHit) {
        nextUp = nil; nextHit = nil; over = false; noted = ""
        // عنوان ينعرض بدون وسوم الموقع
        root = SitePlayItem(page: h.page, title: HitRules.display(h.title), thumb: h.thumb)
        started = false; idx = 0; tries = []
        restart()
    }
}

/// خلص الفيديو: يقيّمه، والتالي لنفس الممثلة (لو فيه) بعد عشر ثواني، أو الحين، أو لا.
struct SiteNextUp: View {
    let next: WatchItem?
    let title: String
    let target: RateTarget
    let spot: () -> PlaySpot
    let go: () -> Void
    let stop: () -> Void
    @State private var left = 10
    var body: some View {
        ZStack {
            Color.black.opacity(0.75).ignoresSafeArea()
            VStack(spacing: Space.m) {
                if !WatchPrefs.incognito { rating }
                if let next { card(next) } else { Button(action: stop) { PrimaryLabel(text: "تم") }.buttonStyle(PressScale()) }
            }.padding(Space.xl).frame(maxWidth: 420)
        }
        .task(id: next?.key) {
            while next != nil, left > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                if !Blackout.shared.on { withAnimation { left -= 1 } }
            }
            if next != nil { go() }
        }
    }
    private var rating: some View {
        VStack(spacing: Space.xs) {
            Text("خلصته، كم تعطيه؟").font(Theme.display(TextSize.title)).foregroundStyle(.white)
            Text(title).font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.7)).lineLimit(2).multilineTextAlignment(.center)
            WorkRateRows(target: target, place: .player, touched: { left = 10 }, spot: spot).foregroundStyle(.white)   // يقيّم: العدّاد يبدأ من جديد
        }
    }
    @ViewBuilder private func card(_ n: WatchItem) -> some View {
        Text("التالي بعد \(left) ثواني").font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.7)).contentTransition(.numericText())
        CardImage(ratio: 16 / 9, width: 220) { PhotoView(ref: n.poster, trusted: true) }
        Text(n.title).font(Theme.font(TextSize.body, .semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
        if !n.studio.isEmpty { Text(n.studio).font(Theme.font(TextSize.small)).foregroundStyle(Theme.gold) }
        Button(action: go) { PrimaryLabel(text: "شغّله الحين", icon: "forward.end.fill") }.buttonStyle(PressScale())
        Button("وقّف", action: stop).font(Theme.font(TextSize.note, .semibold)).tint(.white).frame(minWidth: 88, minHeight: 44)
    }
}

// MARK: مشغّل الآيفون

/// AVPlayer واحد لرابط واحد: يعرف لو كان مقصوص أو بلا صورة أو معلّق، ويبدأ من آخر مكان.
@MainActor @Observable final class SiteEngine {
    let player = AVPlayer()
    var time = 0.0
    var length = 0.0
    var height = 0
    var playing = false
    var buffering = true
    var rate: Float = 1
    private(set) var ready = false
    @ObservationIgnored var onStarted: (Int, Double) -> Void = { _, _ in }
    @ObservationIgnored var onFail: (String) -> Void = { _ in }
    @ObservationIgnored var onPosition: (Double, Double) -> Void = { _, _ in }
    @ObservationIgnored var onWatched: (Int, Double) -> Void = { _, _ in }
    @ObservationIgnored var onEnded: () -> Void = {}
    @ObservationIgnored private(set) var watched = 0

    @ObservationIgnored private var media: SiteMedia?
    @ObservationIgnored private var opts: [String: Any] = [:]
    @ObservationIgnored private var expected = 0
    @ObservationIgnored private var strict = false
    @ObservationIgnored private var from = 0.0
    /// أقل من كذا نبدأ من الأول.
    @ObservationIgnored var resumeFrom = 30.0
    /// مكانه المعتاد في هالموقع لو ما فيه مكان محفوظ؛ [beganAt] > 0 = بدينا منه فعلًا.
    @ObservationIgnored var usual: (Double) -> Double = { _ in 0 }
    var beganAt = 0.0
    @ObservationIgnored var onLanded: (Int) -> Void = { _ in }
    @ObservationIgnored private var startWatch: StartWatch?
    @ObservationIgnored private var watchers: [Any] = []
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var dead = false
    @ObservationIgnored private var counted = false
    @ObservationIgnored private var stalls = 0
    /// عدّاد النبض (أربع في الثانية)، وكم كان لمن انفتح الرابط الحالي.
    @ObservationIgnored private var beat = 0
    @ObservationIgnored private var openedAt = 0
    @ObservationIgnored private var soughtAt = Date.distantPast
    @ObservationIgnored private var session: MPNowPlayingSession?

    func start(_ m: SiteMedia, cookies extra: [HTTPCookie], at: Double, expected: Int, strict: Bool) {
        guard media == nil else { return }
        media = m; from = at; self.expected = expected; self.strict = strict
        opts = ["AVURLAssetHTTPHeaderFieldsKey": m.headers]
        var cookies = SitesNet.cookies(for: m.url)
        for c in extra { cookies.removeAll { $0.name == c.name && $0.domain == c.domain }; cookies.append(c) }
        if !cookies.isEmpty { opts[AVURLAssetHTTPCookiesKey] = cookies }
        ReelAudio.ensure()   // صوت وPiP حتى والجوال على الصامت
        try? AVAudioSession.sharedInstance().setActive(true)
        PiPManager.shared.stop()
        open(m.url)
        watchers.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let done = n.object as AnyObject?
            MainActor.assumeIsolated { if let self, done === self.player.currentItem, self.counted, !self.dead { self.onEnded() } }
        })
        // أزرار شاشة القفل والسماعة
        let s = MPNowPlayingSession(players: [player])
        s.automaticallyPublishesNowPlayingInfo = true
        s.remoteCommandCenter.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.play() }; return .success }
        s.remoteCommandCenter.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        s.becomeActiveIfPossible()
        session = s
        player.play()
        clock = Task { [weak self] in
            var n = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled else { return }
                n += 1
                self.beat = n
                self.tick(n)
            }
        }
    }
    private func open(_ url: URL) {
        openedAt = beat
        guard DemoWall.allows(url, demo: DemoData.enabled) else { return }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: opts))
        item.preferredMaximumResolution = CGSize(width: 1920, height: 1080)
        player.replaceCurrentItem(with: item)
    }

    func fail(_ why: String) { guard !dead else { return }; dead = true; player.pause(); onFail(why) }

    /// أربع مرات في الثانية: حالة المشغّل، وكل ثانية الحساب والحراسة.
    private func tick(_ n: Int) {
        guard !dead, let item = player.currentItem else { return }
        if item.status == .failed { fail("failed"); return }
        let t = player.currentTime().seconds, d = item.duration.seconds
        if t.isFinite { time = t }
        if d.isFinite, d > 0 { length = d }
        let now = player.timeControlStatus
        if playing != (now == .playing) { playing = now == .playing }
        let wait = now == .waitingToPlayAtSpecifiedRate || !ready
        if wait != buffering {
            buffering = wait
            // بدا على أعلى جودة والاتصال ما لحّق مرتين: يرجع للقائمة اللي تتكيّف
            if wait, counted, Date().timeIntervalSince(soughtAt) > 3 {
                stalls += 1
                if stalls == 2, let m = media?.master { media?.master = nil; ready = false; from = time; open(m); player.rate = rate; return }
            }
        }
        let h = Int(item.presentationSize.height)
        if h > 0, h != height { height = h }
        if item.status == .readyToPlay, !ready {
            ready = true
            // مقطع ملتقط قصير = إعلان؛ وأقصر من نص المكتوب = مقصوص وباقي نسخة ثانية
            if media?.web == true, d > 0, d <= 45, !(1...45).contains(expected) { fail("preview"); return }
            if strict, d.isFinite, d > 0, expected >= 300, d < Double(expected) / 2 { fail("short"); return }
            if from > resumeFrom, !d.isFinite || from < d - (resumeFrom < 30 ? 5 : 60) { seek(from) }
            else if from <= resumeFrom, resumeFrom >= 30, d.isFinite, !counted {
                let u = usual(d)
                if u > 0 { seek(u); beganAt = u }
                startWatch = StartWatch(at: u, usual: u > 0)
            }
        }
        if playing, ready, !counted, t > 0.2 { counted = true; onStarted(height, length) }
        guard n % 4 == 0 else { return }
        if playing { watched += 1; if let at = startWatch?.tick(time) { onLanded(at) } }
        if PlaySleep.shared.due() { pause(); onSlept() }
        if !ready, n - openedAt >= 80 { fail("stall"); return }
        // صوت بلا صورة: نوع ما يفكه الجوال
        if (7...12).contains(watched), height == 0 { fail("no picture"); return }
        if n % 40 == 0, counted { onPosition(time, length) }
    }

    @ObservationIgnored var onSlept: () -> Void = {}
    var fastRate: Float { rate >= 2 ? 3 : 2 }
    func boost(_ on: Bool) { if player.rate > 0 { player.rate = on ? fastRate : rate } }
    func play() { player.rate = rate }
    func pause() { player.pause() }
    func toggle() { playing || player.rate > 0 ? pause() : play() }
    func setRate(_ r: Float) { rate = r; if player.rate > 0 { player.rate = r } }
    func seek(_ t: Double) {
        soughtAt = Date()
        let to = max(0, length > 0 ? min(t, length - 1) : t)
        time = to
        player.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 1, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
    }
    func stop() {
        clock?.cancel()
        if counted { onPosition(time, length) }
        onWatched(watched, length)
        // الشاشة ماسكة المشغّل وهو ماسكها: بدون هذا يبقى كل مشغّل في الذاكرة
        onStarted = { _, _ in }; onFail = { _ in }; onPosition = { _, _ in }; onWatched = { _, _ in }; onEnded = {}; onLanded = { _ in }; onSlept = {}
        dead = true
        session = nil
        watchers.forEach { NotificationCenter.default.removeObserver($0) }; watchers = []
        player.pause(); player.replaceCurrentItem(with: nil)
    }
}

/// طبقة الفيديو ومعها «صورة داخل صورة».
private struct SiteLayer: UIViewRepresentable {
    let player: AVPlayer
    let fill: Bool
    let pip: PiPBox
    @MainActor final class PiPBox { var controller: AVPictureInPictureController? }
    func makeUIView(context: Context) -> PlayerLayerView.V {
        let v = PlayerLayerView.V()
        v.backgroundColor = .black
        v.pl.player = player
        if AVPictureInPictureController.isPictureInPictureSupported() { pip.controller = AVPictureInPictureController(playerLayer: v.pl) }
        return v
    }
    func updateUIView(_ v: PlayerLayerView.V, context: Context) { v.pl.videoGravity = fill ? .resizeAspectFill : .resizeAspect }
}

/// المشغّل بأزرارنا (نفس شكل مشغّل «المشاهدة»): سحب بلقطات، ضغطتين ±١٠، تعتيم، سرعة، نافذة صغيرة، AirPlay.
struct SiteNativePlayer: View {
    let media: SiteMedia
    let page: String
    let title: String
    let site: String
    let cookies: [HTTPCookie]
    let from: Double
    let expected: Int
    let strict: Bool
    let close: () -> Void
    let onStarted: (Int, Double) -> Void
    let onFail: (String) -> Void
    let onPosition: (Double, Double) -> Void
    let onWatched: (Int, Double) -> Void
    let onEnded: () -> Void
    /// لحفظ اللحظات وإرساله للتلفزيون.
    var moment: WatchItem? = nil
    var who: [String] = []
    /// بدا من لحظة اختارها: حتى لو في أول الفيديو.
    var exact = false
    /// واحد من «التالي» يشتغل الحين.
    var play: (WatchItem) -> Void = { _ in }
    @State private var queueOpen = false
    @State private var fast = false
    @State private var fastEnd = Date.distantPast
    @Environment(AppModel.self) private var model
    @State private var moments = MomentStore.shared
    @State private var note = ""
    @State private var e = SiteEngine()
    @State private var pip = SiteLayer.PiPBox()
    @State private var controls = true
    @State private var fill = false
    @State private var scrub: Double?
    @State private var hide: Task<Void, Never>?
    @State private var flash = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SiteLayer(player: e.player, fill: fill, pip: pip).ignoresSafeArea().allowsHitTesting(false)
            CaptionLayer(source: CaptionSource(key: "site:" + page, url: e.ready ? media.url.absoluteString : "", headers: captionHeaders, len: e.length, home: siteId), time: e.time, lifted: controls)
            HStack(spacing: 0) { zone(-10); zone(10) }.environment(\.layoutDirection, .leftToRight).ignoresSafeArea()
            if e.buffering { ProgressView().tint(.white).scaleEffect(1.4).allowsHitTesting(false) }
            if !flash.isEmpty {
                Text(flash).font(Theme.font(TextSize.body, .bold)).padding(.horizontal, Space.page).padding(.vertical, Space.s)
                    .background(.ultraThinMaterial, in: Capsule()).allowsHitTesting(false)
            }
            if controls { overlay.transition(.opacity) }
            if e.beganAt > 0 { FromStartChip(at: e.beganAt, tap: { e.beganAt = 0; e.seek(0); autoHide() }, gone: { e.beganAt = 0 }) }
            if fast { HoldMark(speed: e.fastRate) }
            if !note.isEmpty { noteView }
        }
        .foregroundStyle(.white)
        .statusBarHidden(!controls)
        .persistentSystemOverlays(controls ? .automatic : .hidden)
        .onAppear {
            e.onStarted = onStarted; e.onFail = onFail; e.onPosition = onPosition; e.onWatched = onWatched
            e.onEnded = { withAnimation { controls = true }; onEnded() }
            e.resumeFrom = exact ? 1 : 30
            let id = SiteCatalog.byHost(SiteCapture.host(page))?.id ?? ""
            e.usual = { UsualStarts.start(site: id, length: $0) }
            e.onLanded = { UsualStarts.note(site: id, $0) }
            e.onSlept = { note = "مؤقت النوم: وقّفت التشغيل"; controls = true }
            e.start(media, cookies: cookies, at: from, expected: expected, strict: strict)
            autoHide()
        }
        .onDisappear { hide?.cancel(); e.stop() }
        .sheet(isPresented: $queueOpen) { PlayQueueSheet(play: play) }
    }
    private var siteId: String { SiteCatalog.byHost(SiteCapture.host(page))?.id ?? "" }
    private var captionHeaders: [String: String] {
        var h = media.headers
        let jar = SitesNet.cookies(for: media.url) + cookies
        for (k, v) in HTTPCookie.requestHeaderFields(with: jar) where !v.isEmpty { h[k] = v }
        return h
    }
    private func hold(_ on: Bool) {
        if on { guard e.playing else { return }; fast = true; Haptic.soft() } else { guard fast else { return }; fast = false; fastEnd = Date() }
        e.boost(on)
    }

    func zone(_ by: Double) -> some View {
        Color.clear.contentShape(Rectangle())
            .gesture(TapGesture(count: 2).onEnded { jump(by); flash = by > 0 ? "+10 ث" : "−10 ث"; Haptic.soft(); Task { try? await Task.sleep(nanoseconds: 700_000_000); flash = "" } }
                .exclusively(before: TapGesture().onEnded { guard !fast, Date().timeIntervalSince(fastEnd) > 0.4 else { return }; withAnimation(.easeOut(duration: 0.2)) { controls.toggle() }; autoHide() }))
            .modifier(HoldSpeed(change: hold))
            .accessibilityHidden(true)
    }
    func jump(_ by: Double) { e.seek(e.time + by); autoHide() }
    func autoHide() {
        hide?.cancel()
        hide = Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if !Task.isCancelled, e.playing, scrub == nil { withAnimation { controls = false } } }
    }
    private var noteView: some View {
        Text(note).font(Theme.font(TextSize.note, .semibold)).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, Space.s)
            .background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark).padding(.top, 72).padding(.horizontal, Space.l)
            .frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
            .task(id: note) { try? await Task.sleep(nanoseconds: 3_000_000_000); if !Task.isCancelled { note = "" } }
    }
    private func pin(_ item: WatchItem) {
        let t = e.time
        var it = item; it.performerIds = who   // بوابة العمر والتلفزيون يعرفون لمن
        if moments.add(it, t) { Haptic.success(); note = "حفظت لحظة عند \(fmtTime(t))" } else { Haptic.warn(); note = "فيه لحظة محفوظة هنا" }
        autoHide()
    }
    private func toTV(_ item: WatchItem) {
        let at = e.time, was = e.player.rate > 0
        e.pause()
        Task {
            let ok = await TVSync.shared.playSiteOnTV(page: String(item.key.dropFirst(5)), title: item.title, thumb: item.poster, who: who, at: at)
            if ok { onPosition(e.time, e.length); Haptic.success(); model.flash("اشتغل على التلفزيون"); close() }
            else { Haptic.warn(); note = TVSync.shared.lastPlayError; if was { e.play() } }
        }
    }
    /// نفس ترتيب لوحة مشغّل «المشاهدة».
    @ViewBuilder private var panel: some View {
        SwiftUI.Section {
            RateSpeedMenu(rate: e.rate) { e.setRate($0) }
            SleepMenu { note = $0 }
            Button { fill.toggle() } label: { Label(fill ? "الصورة كاملة" : "املأ الشاشة", systemImage: fill ? "rectangle.compress.vertical" : "rectangle.expand.vertical") }
            if let c = pip.controller { Button { c.startPictureInPicture() } label: { Label("نافذة صغيرة", systemImage: "pip.enter") } }
        }
        SwiftUI.Section { Menu { CaptionMenuRows(home: siteId) } label: { Label("الترجمة", systemImage: "captions.bubble") } }
        SwiftUI.Section { QueueRow { queueOpen = true } }
        if let moment {
            SwiftUI.Section {
                MomentJumpMenu(key: moment.key) { e.seek($0); autoHide() }
                FxPlayerItems(item: moment, who: who, spot: { PlaySpot(sec: safeInt(e.time), minutes: (e.watched + 59) / 60, key: moment.key) }, say: { note = $0 }) { e.seek($0); autoHide() }
                if TVSync.shared.canPlayOnTV { Button { toTV(moment) } label: { Label("كمّل على التلفزيون", systemImage: "tv") } }
            }
        }
    }

    func dark() {
        let was = e.player.rate > 0
        Blackout.shared.show(pause: { e.pause() }, resume: { if was { e.play() }; autoHide() })
    }

    var overlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                GlassButton(icon: "xmark", label: "إغلاق", action: close)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.isEmpty ? site : title).font(Theme.font(TextSize.note, .semibold)).lineLimit(1)
                    Text(site + (e.height > 0 ? "، \(e.height)p" : media.label.isEmpty ? "" : "، \(media.label)")).font(Theme.font(TextSize.small)).foregroundStyle(Theme.gold)
                }
                Spacer(minLength: Space.s)
                if let moment { GlassButton(icon: "mappin.and.ellipse", label: "احفظ هاللحظة") { pin(moment) } }
                GlassButton(icon: "moon.fill", label: "تعتيم", action: dark)
                AirPlayButton().frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()).accessibilityLabel("AirPlay")
                Menu { panel } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }
                    .accessibilityLabel("خيارات")
            }.padding(.horizontal, Space.m).padding(.top, Space.xs)
            Spacer()
            HStack(spacing: 46) {
                Button { jump(-10) } label: { Image(systemName: "gobackward.10").font(.system(size: 26)).frame(width: 56, height: 56).contentShape(Rectangle()) }.accessibilityLabel("ارجع عشر ثواني")
                Button { e.toggle(); autoHide() } label: {
                    Image(systemName: e.playing || e.buffering ? "pause.fill" : "play.fill").font(.system(size: 36)).frame(width: 74, height: 74).background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel(e.playing ? "وقّف" : "شغّل")
                Button { jump(10) } label: { Image(systemName: "goforward.10").font(.system(size: 26)).frame(width: 56, height: 56).contentShape(Rectangle()) }.accessibilityLabel("قدّم عشر ثواني")
            }.environment(\.layoutDirection, .leftToRight)
            Spacer()
            SeekBar(time: e.time, length: e.length, story: media.story, headers: media.headers, marks: moment.map { moments.data.seconds($0.key) } ?? [], scrub: $scrub) { e.seek($0); autoHide() }
                .padding(.horizontal, Space.page).padding(.bottom, Space.m)
        }
        .background(LinearGradient(colors: [.black.opacity(0.6), .clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
    }
}

/// شريط الوقت: لمن تسحب تطلع فوق إصبعك صورة هاللحظة (لو الموقع يعطيها) ووقتها، والفيديو ينتقل لمن ترفع.
struct SeekBar: View {
    let time: Double
    let length: Double
    var story: [StoryFrame] = []
    var headers: [String: String] = [:]
    /// لحظاته المحفوظة: علامات فوق الشريط.
    var marks: [Int] = []
    @Binding var scrub: Double?
    let seek: (Double) -> Void
    var body: some View {
        VStack(spacing: Space.xs) {
            if let s = scrub, length > 0 {
                GeometryReader { g in
                    let w: CGFloat = story.isEmpty ? 80 : 168
                    let x = g.size.width * CGFloat(s / length)
                    StoryPicture(frame: SiteStory.at(story, s), time: fmtTime(s), headers: headers).frame(width: w)
                        .position(x: min(max(w / 2, x), g.size.width - w / 2), y: g.size.height / 2)
                }.frame(height: story.isEmpty ? 28 : 122).allowsHitTesting(false)
            }
            Slider(value: Binding(get: { min(scrub ?? time, max(1, length)) }, set: { scrub = $0 }), in: 0...max(1, length)) { on in
                if !on, let s = scrub { seek(s); scrub = nil }
            }.tint(Theme.gold).disabled(length <= 0).overlay { MomentTicks(seconds: marks, length: length) }.accessibilityLabel("مكان الفيديو").accessibilityValue(fmtTime(scrub ?? time))
            HStack { Text(fmtTime(scrub ?? time)); Spacer(); Text(length > 0 ? "-" + fmtTime(length - (scrub ?? time)) : "") }
                .font(Theme.font(TextSize.small)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
        }.environment(\.layoutDirection, .leftToRight)
    }
}

private struct StoryPicture: View {
    let frame: StoryFrame?
    let time: String
    let headers: [String: String]
    @State private var image: (url: String, img: UIImage)?
    private static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 60; c.totalCostLimit = 40_000_000; return c }()

    var body: some View {
        VStack(spacing: Space.xs) {
            if let img = cropped {
                Image(uiImage: img).resizable().scaledToFill().frame(width: 160, height: 90).clipShape(RoundedRectangle(cornerRadius: Radius.s))
                    .overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Theme.gold, lineWidth: 1.5))
            }
            Text(time).font(Theme.font(TextSize.body, .bold)).monospacedDigit()
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .task(id: frame?.url) { await load() }
    }
    /// ورقة اللقطات الجديدة يمكن توها بالطريق: الصورة السابقة تبقى وقتها.
    private var cropped: UIImage? {
        guard let frame, let image else { return nil }
        if frame.w == 0 { return image.img }
        guard image.url == frame.url else { return nil }
        return image.img.cgImage?.cropping(to: CGRect(x: frame.x, y: frame.y, width: frame.w, height: frame.h)).map { UIImage(cgImage: $0) }
    }
    private func load() async {
        guard let u = frame?.url, image?.url != u else { return }
        if let c = Self.cache.object(forKey: u as NSString) { image = (u, c); return }
        try? await Task.sleep(nanoseconds: 60_000_000)   // يسحب بسرعة: ما نجيب صور ما بيوقف عندها
        guard !Task.isCancelled, let url = URL(string: u) else { return }
        var r = URLRequest(url: url, timeoutInterval: 8)
        if let ref = headers["Referer"] { r.setValue(ref, forHTTPHeaderField: "Referer") }
        guard let (d, _) = try? await SitesNet.session.data(for: r), let img = UIImage(data: d) else { return }
        Self.cache.setObject(img, forKey: u as NSString, cost: Int(img.size.width * img.size.height * 4))
        if !Task.isCancelled { image = (u, img) }
    }
}

// MARK: صفحة الموقع

/// صفحة الموقع داخل التطبيق: تبقى على الموقع (الإعلانات اللي تنقلك لموقع ثاني تنمنع، والنوافذ المنبثقة ما تفتح)،
/// تأكيد العمر يتضغط تلقائيًا، وطلبات الفيديو اللي يسويها مشغّل الصفحة تنرصد لزر مشغّل الآيفون.
struct SiteWebView: UIViewRepresentable {
    let page: String
    @Binding var sniffed: [SiteMediaCand]

    func makeCoordinator() -> Coordinator { Coordinator(page: page, sniffed: $sniffed) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsPictureInPictureMediaPlayback = true
        let uc = cfg.userContentController
        uc.add(context.coordinator.sink, name: "fav")
        uc.addUserScript(WKUserScript(source: Self.sniffJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        uc.addUserScript(WKUserScript(source: Self.gateJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false
        w.backgroundColor = .black
        w.navigationDelegate = context.coordinator
        w.allowsBackForwardNavigationGestures = true
        w.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        Blackout.shared.cover(w)
        guard let url = URL(string: page) else { return w }
        // كوكيز «فوق 18» لدومين الموقع قبل التحميل، عشان أغلب بوابات العمر ما تطلع أصلًا
        let store = cfg.websiteDataStore.httpCookieStore
        let cookies = SitesNet.ageCookies(for: url.host ?? "")
        let group = DispatchGroup()
        for c in cookies { group.enter(); store.setCookie(c) { group.leave() } }
        guard DemoWall.allows(url, demo: DemoData.enabled) else { return w }
        group.notify(queue: .main) { [weak w] in w?.load(URLRequest(url: url)) }
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {}

    static func dismantleUIView(_ w: WKWebView, coordinator: Coordinator) {
        w.configuration.userContentController.removeScriptMessageHandler(forName: "fav")
        w.navigationDelegate = nil
        w.stopLoading()
        w.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let home: String
        let brand: String
        let allowed: Set<String>
        let sink = Sink()

        init(page: String, sniffed: Binding<[SiteMediaCand]>) {
            let host = URL(string: page)?.host ?? ""
            home = SiteCatalog.baseDomain(host)
            brand = home.components(separatedBy: ".").first ?? ""
            allowed = Set(SiteCatalog.byHost(host)?.domains ?? [])
            super.init()
            sink.onURL = { u in
                guard let c = SiteExtract.sniffed(u), !sniffed.wrappedValue.contains(where: { $0.url == c.url }), sniffed.wrappedValue.count < 40 else { return }
                sniffed.wrappedValue.append(c)
            }
        }

        /// يبقى على الموقع ومراياه؛ أي انتقال للصفحة كاملة لموقع ثاني (إعلان) ينمنع. الإطارات الداخلية (المشغّل) مسموحة.
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = a.request.url else { decisionHandler(.cancel); return }
            if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { decisionHandler(.allow); return }
            guard url.scheme == "https" || url.scheme == "http" else { decisionHandler(.cancel); return }
            guard a.targetFrame?.isMainFrame == true else { decisionHandler(a.targetFrame == nil ? .cancel : .allow); return }
            let d = SiteCatalog.baseDomain(url.host ?? "")
            let ok = d == home || allowed.contains(d) || (brand.count >= 4 && d.hasPrefix(brand))
            decisionHandler(ok ? .allow : .cancel)
        }
    }

    /// يستقبل الروابط من الصفحة — منفصل عشان ما يمسك المتصفح بالمنسّق.
    final class Sink: NSObject, WKScriptMessageHandler {
        var onURL: ((String) -> Void)?
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let u = m.body as? String, u.count < 4000 else { return }
            onURL?(u)
        }
    }

    /// قبل سكربتات الصفحة: ينسخ روابط الفيديو اللي يطلبها مشغّلها (XHR و fetch و <video>) — الصفحة تشتغل عادي.
    static let sniffJS = #"""
    (function(){
      if (window.__favSniff) return; window.__favSniff = true;
      var seen = {};
      function tell(u){ try {
        if (!u) return; u = String(u);
        if (u.indexOf('blob:') === 0 || u.indexOf('data:') === 0) return;
        if (!/\.m3u8|\.mp4|\/get_file\//i.test(u)) return;
        if (u.indexOf('//') === 0) u = location.protocol + u; else if (u.indexOf('/') === 0) u = location.origin + u;
        if (seen[u]) return; seen[u] = 1;
        window.webkit.messageHandlers.fav.postMessage(u);
      } catch (e) {} }
      var o = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(m, u){ tell(u); return o.apply(this, arguments); };
      var f = window.fetch;
      if (f) window.fetch = function(i){ try { tell(typeof i === 'string' ? i : (i && i.url)); } catch (e) {} return f.apply(this, arguments); };
      setInterval(function(){
        var vs = document.querySelectorAll('video');
        for (var i = 0; i < vs.length; i++) { tell(vs[i].currentSrc || vs[i].src); var ss = vs[i].querySelectorAll('source'); for (var j = 0; j < ss.length; j++) tell(ss[j].src); }
      }, 1500);
    })();
    """#

    /// يضغط «عمري فوق 18 / Enter» لو طلعت بوابة العمر (نفس كلمات التلفزيون).
    static let gateJS = #"""
    (function(){
      var words = ['i am 18','i am over 18',"i'm 18",'im 18','18 or older','over 18','enter','i agree','agree','continue','18+','yes'];
      function gate(){
        var els = [].slice.call(document.querySelectorAll('button,a,[role=button],.btn,input[type=button],input[type=submit]'));
        for (var i = 0; i < els.length; i++) {
          var t = (els[i].innerText || els[i].value || '').trim().toLowerCase();
          if (t.length > 0 && t.length < 70) for (var j = 0; j < words.length; j++) {
            if (t.indexOf(words[j]) >= 0 && t.indexOf('exit') < 0 && t.indexOf('leave') < 0 && t.indexOf('under') < 0) { try { els[i].click(); } catch (e) {} return; }
          }
        }
      }
      [1500, 4000, 8000].forEach(function(ms){ setTimeout(gate, ms); });
    })();
    """#
}
