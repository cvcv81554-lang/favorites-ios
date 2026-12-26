import SwiftUI
import FavCore

// التشغيل ورا بعض بين المشغّلين (الإضافات والمواقع): شاشة وحدة تبدّل المشغّل بدل ما يطلع ويدخل.
// الترتيب بعد كل فيديو: «التالي» اللي اختاره ← اللي كان شغّال (نتايج ممثلة، جلسة) ← اختيار التطبيق.

/// اللي يشتغل من «التالي»، ووين كان قبله: لمن تخلص القائمة يكمل من هناك.
@MainActor enum QueueRun {
    private(set) static var key = ""
    /// مفتاحه في «التالي» نفسها: عمل من المكتبة يشتغل بمفتاح ثاني ([became]).
    private static var asked = ""
    private static var from = ""
    /// ما اشتغلت في هالجلسة: ما نرجع لها.
    private(set) static var failed: Set<String> = []

    static func playing(_ id: String) -> Bool { !key.isEmpty && key == id }
    /// آخر فيديو ما كان من القائمة.
    static func base(_ id: String) -> String { playing(id) && !from.isEmpty ? from : id }
    static func go(_ n: WatchItem, after id: String) { from = id.isEmpty ? "" : base(id); key = n.key; asked = n.key }
    /// عمل من المكتبة لقينا له رابط: صار له مفتاح ثاني.
    static func became(_ id: String) { if !key.isEmpty { key = id } }
    static func off() { key = ""; from = ""; asked = "" }
    static func bad(_ id: String) { failed.insert(id); if playing(id) { failed.insert(asked) } }
    /// اشتغل أو ما نفع: يطلع من القائمة بالمفتاح اللي انحط به.
    static func took(_ id: String) { if playing(id) { PlayQueue.shared.remove(asked) } }
    static func end() { off(); failed = [] }

    static func next(after id: String, work: String? = nil) -> WatchItem? { PlayQueue.shared.next(after: id, work: work, skip: failed) }
    /// التالي من القائمة اللي كان فيها قبل («نتايج ممثلة»).
    static func line(after id: String) -> SiteHit? {
        let b = base(id)
        return b.hasPrefix("site:") ? SitePlayQueue.next(String(b.dropFirst(5))) : nil
    }
}

/// مؤقت النوم: واحد لكل المشغّلات، يبقى لمن يتبدّل الفيديو.
@MainActor @Observable final class PlaySleep {
    static let shared = PlaySleep()
    var at: Date?
    var atEnd = false
    var on: Bool { at != nil || atEnd }
    func after(_ m: Int) { atEnd = false; at = Date().addingTimeInterval(Double(m) * 60) }
    func off() { at = nil; atEnd = false }
    /// حان وقته؟ مرة وحدة.
    func due() -> Bool { guard let a = at, Date() >= a else { return false }; at = nil; atEnd = true; return true }
}

/// «مؤقت النوم» في لوحة أي مشغّل.
struct SleepMenu: View {
    @State private var sleep = PlaySleep.shared
    let say: (String) -> Void
    var body: some View {
        Menu {
            ForEach([15, 30, 60], id: \.self) { m in Button("بعد \(m) دقيقة") { sleep.after(m); say("بيتوقف بعد \(m) دقيقة") } }
            Button("نهاية هذا العمل") { sleep.at = nil; sleep.atEnd = true; say("بيتوقف لمن يخلص العمل") }
            if sleep.on { Button("إلغاء المؤقت", role: .destructive) { sleep.off() } }
        } label: { Label(sleep.on ? "مؤقت النوم شغّال" : "مؤقت النوم", systemImage: "moon.zzz") }
    }
}

/// يعطيه المشغّل للي بعده: العنصر، مفتاح الحالي، من «التالي» أو لا، ورسالة تنشاف فوق الجديد.
struct PlayHop {
    let go: @MainActor (_ next: WatchItem, _ after: String, _ queued: Bool, _ note: String) -> Void
    @MainActor func callAsFunction(_ n: WatchItem, after id: String, queued: Bool, note: String = "") { go(n, id, queued, note) }
}

struct PlayChain: View {
    enum Stage { case item(PlayItem), site(SitePlayItem, Double?), finding(WatchItem) }
    @Environment(\.dismiss) private var dismiss
    let first: Stage
    @State private var now: Stage?
    @State private var round = 0
    @State private var note = ""

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            Group {
                switch now ?? first {
                case .item(let p): WatchPlayer(play: p, hop: hop)
                case .site(let i, let at): SitePlayer(item: i, startAt: at, hop: hop)
                case .finding(let w): NextFinding(item: w, found: { s, id in QueueRun.became(id); open(s) }, lost: { lost(w) })
                }
            }.id(round)
            if !note.isEmpty {
                Text(note).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, Space.s).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark)
                    .padding(.top, 72).padding(.horizontal, Space.l).allowsHitTesting(false)
                    .task(id: note) { try? await Task.sleep(nanoseconds: 5_000_000_000); if !Task.isCancelled { note = "" } }
            }
        }
        .preferredColorScheme(.dark)
        .playerScreen()
        .onAppear {
            Orientation.allow(.allButUpsideDown)
            if now == nil, case .finding(let w) = first { QueueRun.go(w, after: "") }
        }
        .onDisappear { Orientation.allow(.portrait); QueueRun.end(); PlaySleep.shared.off() }
    }

    private var hop: PlayHop {
        PlayHop { n, id, queued, text in
            if queued { QueueRun.go(n, after: id) } else { QueueRun.off() }
            note = text
            open(.finding(n))
        }
    }
    private func open(_ s: Stage) { now = s; round += 1 }
    /// ما له رابط: نقول له، ونروح للي بعده.
    private func lost(_ w: WatchItem) {
        let queued = PlayQueue.shared.contains(w.key)
        QueueRun.bad(w.key); PlayQueue.shared.remove(w.key)
        let text = "«\(w.title)» ما له رابط يشتغل الحين" + (queued ? "، شلته من التالي" : "")
        if let n = QueueRun.next(after: w.key, work: w.workKey) { hop(n, after: w.key, queued: true, note: text) }
        else if let h = QueueRun.line(after: w.key) { hop(WatchItem(site: h, who: SitePlayQueue.who(h.page)), after: w.key, queued: false, note: text) }
        else { AppModel.shared?.flash(text); dismiss() }
    }
}

/// بين فيديو وفيديو: يدوّر رابط اللي بعده.
private struct NextFinding: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let item: WatchItem
    let found: (PlayChain.Stage, String) -> Void
    let lost: () -> Void
    var body: some View {
        ZStack {
            if !item.poster.isEmpty { PhotoView(ref: item.poster, trusted: true).blur(radius: 24).opacity(0.35).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
            VStack(spacing: Space.m) {
                ProgressView().tint(.white)
                Text("أجهّز التالي…").font(Theme.font(TextSize.body, .semibold))
                Text(item.title).font(Theme.font(TextSize.note)).opacity(0.75).lineLimit(2).multilineTextAlignment(.center)
            }.foregroundStyle(.white).padding(.horizontal, Space.xl).accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) { GlassButton(icon: "xmark", label: "إغلاق") { dismiss() }.padding(.horizontal, Space.m).padding(.top, Space.xs) }
        .task {
            // المشغّل اللي قبله يخلص إغلاق (الصوت والذاكرة) قبل ما يفتح الجديد
            try? await Task.sleep(nanoseconds: 400_000_000)
            let r = await Self.resolve(item, model)
            guard !Task.isCancelled else { return }
            if let r { found(r.0, r.1) } else { lost() }
        }
    }

    /// أفضل مصدر، نفس ترتيب «شغّل»: ملف محمّل، الإضافات وريل ديبريد، ثم أقرب نتيجة أكيدة من المواقع.
    static func resolve(_ it: WatchItem, _ m: AppModel) async -> (PlayChain.Stage, String)? {
        if it.performerIds.contains(where: { m.performer($0)?.isMinor == true }) || m.unverified.contains(where: { it.performerIds.contains($0.id) }) { return nil }
        if let page = it.sitePage {
            guard SiteGate.allows(it.title), URL(string: page)?.host != nil else { return nil }
            if !it.performerIds.isEmpty { SitePlayQueue.setWho(page, it.performerIds) }
            return (.site(SitePlayItem(page: page, title: it.title, thumb: it.poster), nil), it.key)
        }
        let smart = WatchSmartPlay()
        let g = it.workKey.flatMap { m.work($0) }
        let e = g.map { BrowseEntry.library($0) }
        var addon: WatchItem? = it.metas.isEmpty ? nil : it
        if addon == nil, let e { addon = await smart.item(e, m) }
        if let a = addon ?? (it.key.hasPrefix("work:") ? nil : it) {
            let h = WatchHistory.shared.entry(a.key), from = h.map { $0.done ? 0 : $0.pos } ?? 0
            if let d = WatchDownloads.shared.entry(a.key), d.state == 1 {
                return (.item(PlayItem(url: d.url.absoluteString, title: a.title, start: from, watch: a)), a.key)
            }
            if !a.metas.isEmpty, let p = playItem(a, await WatchFeed.shared.streams(a, AddonStore.shared), from: from) { return (.item(p), a.key) }
        }
        guard let e, let q = smart.siteQuery(e, m) else { return nil }
        let hits = await SitesQuery.search(q)
        guard WatchBrowse.pick(hasPlayableStream: false, bestSiteScore: hits.first?.score) == .site, let h = SiteChoice.best(hits, stats: SitesPrefs.shared.stats) else { return nil }
        SitePlayQueue.setWho(h.page, e.performerIds); PlayStore.shared.link(h.page, e.workKey)
        return (.site(SitePlayItem(page: h.page, title: it.title.isEmpty ? h.title : it.title, thumb: h.thumb), nil), "site:" + h.page)
    }
}

// MARK: قائمة «التالي»

/// «التالي» و«موعد الليلة»: نفس الورقة في المشاهدة وفي المشغّلين. اسحب للترتيب، واضغط يشتغل الحين.
struct PlayQueueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var queue = PlayQueue.shared
    @State private var tonight = PlayQueue.tonight
    /// داخل مشغّل: يبدّل الفيديو فيه. وإلا تفتح مشغّل.
    var play: (WatchItem) -> Void
    var body: some View {
        NavigationStack {
            ThemedList {
                let rows = queue.rows, night = tonight.rows
                if rows.isEmpty, night.isEmpty {
                    EmptyNote(icon: "text.line.first.and.arrowtriangle.forward", title: "ما فيه شي بعده", message: "اضغط مطوّل على أي عمل أو فيديو واختر «شغّله بعده»، من الجوال أو من التلفزيون.")
                }
                if !rows.isEmpty {
                    SwiftUI.Section {
                        ForEach(rows) { r in row(r.item, at: rows.firstIndex(of: r)) { queue.remove(r.id) } }
                            .onMove { from, to in if let i = from.first { queue.move(rows[i].id, to: to > i ? to - 1 : to) } }
                    } header: { Text(queue.title.isEmpty ? "بالترتيب، اسحب وغيّره" : queue.title) }
                }
                if !night.isEmpty {
                    SwiftUI.Section { ForEach(night) { r in row(r.item) { tonight.remove(r.id) } } } header: { Text("موعد الليلة") } footer: { Text("يطلع أول شي في التلفزيون، ويروح بعد ١٢ ساعة أو لمن تشوفه.") }
                }
            }
            .themedScreen()
            .navigationTitle("التالي").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
                if queue.rows.count > 1 { ToolbarItem(placement: .cancellationAction) { Button("فضّها", role: .destructive) { queue.clear() } } }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("queue.sheet")
    }
    /// الورقة تنزل أول: مشغّل وورقة ما ينفتحون مع بعض.
    private func go(_ it: WatchItem) { dismiss(); Task { try? await Task.sleep(nanoseconds: 450_000_000); play(it) } }
    private func row(_ it: WatchItem, at: Int? = nil, remove: @escaping () -> Void) -> some View {
        Button { go(it) } label: {
            HStack(spacing: Space.m) {
                PhotoView(ref: it.poster, trusted: true).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(it.title.isEmpty ? "بدون عنوان" : it.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                    if !it.studio.isEmpty { Text(it.studio).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint("يشتغل الحين")
        .swipeActions { Button("شيله", role: .destructive, action: remove) }
        .contextMenu {
            Button { go(it) } label: { Label("شغّله الحين", systemImage: "play.fill") }
            if let at, at > 0 { Button { queue.move(it.key, to: at - 1) } label: { Label("قدّمه", systemImage: "arrow.up") } }
            if let at, at + 1 < queue.rows.count { Button { queue.move(it.key, to: at + 1) } label: { Label("أخّره", systemImage: "arrow.down") } }
            Button(role: .destructive, action: remove) { Label("شيله", systemImage: "xmark") }
        }
    }
}

/// صف «التالي» في لوحة المشغّلين.
struct QueueRow: View {
    @State private var queue = PlayQueue.shared
    let open: () -> Void
    var body: some View {
        let n = queue.rows.count
        Button(action: open) { Label(n > 0 ? "التالي (\(n))" : "التالي", systemImage: "text.line.first.and.arrowtriangle.forward") }
    }
}

/// «شغّله بعده» في قائمة البطاقة. فيه غيره في القائمة: قبله أو بعده.
struct PlayNextMenu: View {
    @Environment(AppModel.self) private var model
    @State private var queue = PlayQueue.shared
    let item: WatchItem
    var body: some View {
        if queue.contains(item.key) {
            Button { queue.remove(item.key) } label: { Label("شيله من «التالي»", systemImage: "text.badge.minus") }
        } else if queue.isEmpty {
            Button { put(first: true) } label: { label }
        } else {
            Menu {
                Button("بعد الحالي على طول") { put(first: true) }
                Button("آخر القائمة (\(queue.rows.count))") { put(first: false) }
            } label: { label }
        }
    }
    private var label: some View { Label("شغّله بعده", systemImage: "text.line.first.and.arrowtriangle.forward") }
    private func put(first: Bool) {
        let ok = first ? queue.addNext(item) : queue.add(item)
        guard ok else { Haptic.warn(); model.flash("«التالي» مليانة، شيل منها أول"); return }
        Haptic.tap()
        model.flash("انحط في «التالي»") { queue.remove(item.key) }
    }
}

/// «موعد الليلة»: يظهر لمن فيه تلفزيون مربوط.
struct TonightButton: View {
    @Environment(AppModel.self) private var model
    @State private var tonight = PlayQueue.tonight
    let item: WatchItem
    @MainActor static var shown: Bool { DemoData.enabled || !TVSync.shared.pairs.isEmpty }
    var body: some View {
        let on = tonight.items.contains { $0.key == item.key }
        Button {
            if on { tonight.remove(item.key); return }
            Haptic.tap()
            model.flash(tonight.add(item) ? "يطلع لك أول شي في التلفزيون الليلة" : "«موعد الليلة» مليان") { tonight.remove(item.key) }
        } label: { Label(on ? "شيله من «موعد الليلة»" : "خلّه لموعد الليلة", systemImage: on ? "moon.stars.fill" : "moon.stars") }
    }
}

// MARK: أدوات المشغّلين

/// مطوّل على الفيديو = ضعف السرعة لين يرفع إصبعه.
struct HoldSpeed: ViewModifier {
    @GestureState private var held = false
    let change: (Bool) -> Void
    func body(content: Content) -> some View {
        content
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).sequenced(before: DragGesture(minimumDistance: 0))
                .updating($held) { v, s, _ in if case .second(true, _) = v { s = true } })
            .onChange(of: held) { _, h in change(h) }
    }
}
struct HoldMark: View {
    let speed: Float
    var body: some View {
        Label("\(speed.formatted())×", systemImage: "forward.fill").font(Theme.font(TextSize.note, .bold)).foregroundStyle(.white).environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal, 14).padding(.vertical, 7).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark)
            .padding(.top, 20).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
    }
}

/// مكانه المعتاد في أول الفيديو (القواعد في FavCore `UsualStart`)، ومعه وقت «تخطي المقدمة» اللي حدده بيده.
@MainActor enum UsualStarts {
    private static let kv = "watch_usual"
    /// «من البداية» اختارها قبل ما يفتح المشغّل.
    static var skipOnce = false
    static func start(site: String = "", studio: String = "", length: Double = 0) -> Double {
        guard let s = AppModel.shared?.store else { return 0 }
        if !norm(studio).isEmpty, let t = s.kv("watch_skip")?[norm(studio)]?.number, t > 0, UsualStart.fits(t, length) { return t }
        return UsualStart(json: s.kv(kv)).start(keys(site, studio), length: length).map(Double.init) ?? 0
    }
    static func takeSkip() -> Bool { defer { skipOnce = false }; return skipOnce }
    static func learned(studio: String) -> Double? { UsualStart(json: AppModel.shared?.store.kv(kv)).start(keys("", studio)).map(Double.init) }
    static func note(site: String = "", studio: String = "", _ sec: Int) {
        let k = keys(site, studio)
        guard !WatchPrefs.incognito, !k.isEmpty, let s = AppModel.shared?.store else { return }
        var u = UsualStart(json: s.kv(kv)); u.note(k, sec)
        try? s.setKV(kv, u.json)
    }
    private static func keys(_ site: String, _ studio: String) -> [String] { [UsualStart.studio(studio), UsualStart.site(site)].compactMap { $0 } }
}

/// «من البداية»: ثمان ثواني بعد ما بدينا من مكانه المعتاد.
struct FromStartChip: View {
    let at: Double
    let tap: () -> Void
    let gone: () -> Void
    var body: some View {
        Button(action: tap) {
            Label("من البداية", systemImage: "backward.end.fill").font(Theme.font(TextSize.note, .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(minHeight: 44).background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark)
        }
        .accessibilityHint("بدا من \(fmtTime(at))، مكانك المعتاد")
        .padding(.leading, Space.page).padding(.bottom, 96)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .task { try? await Task.sleep(nanoseconds: 8_000_000_000); if !Task.isCancelled { gone() } }
    }
}
