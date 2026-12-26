import SwiftUI
import UIKit
import FavCore

// شيت التقييم الواحد لأي عمل أو فيديو (docs/RATING-WORKS.md): من القائمة المطوّلة، صفحة العمل، وبعد المشاهدة. كل ضغطة تنحفظ على طول ومعها «تراجع».
// التقييم ما يعلّم «شفته» أبدًا: «متى شفته؟» سطر لحاله.

/// اللي ينقيّم: عمل في مكتبته (أو من المواقع)، عنصر من الإضافات، أو فيديو موقع ما له سجل للحين. [work]: عمل المكتبة اللي هو، لو عرفناه.
enum RateTarget {
    case work(String), item(WatchItem), site(SiteHit, who: [String], work: String?)
}

@MainActor struct WorkRating {
    let t: RateTarget
    let m: AppModel

    var g: FavCore.WorkGroup? {
        switch t {
        case .work(let k): return m.work(k)
        case .item(let i): return WatchLink.work(i) ?? m.work(i.key)
        case .site(let h, _, let k): return k.flatMap { m.work($0) } ?? m.work(SiteWorks.key(h.page))
        }
    }
    var title: String {
        switch t {
        case .work: return g?.t ?? ""
        case .item(let i): return i.title
        case .site(let h, _, _): return HitRules.display(h.title)
        }
    }
    var poster: String {
        switch t {
        case .work: return g?.p ?? ""
        case .item(let i): return i.poster
        case .site(let h, _, _): return h.thumb
        }
    }
    var stars: Double {
        if let g { return g.stars }
        if case .site(let h, _, _) = t { return SiteStore.shared.data.stars(h.page) }
        return 0
    }
    var seen: Bool { g?.seen ?? false }
    /// المفاتيح اللي تنكتب بها علامته الخاصة، الأول هو الأساسي.
    var keys: [String] {
        if let g {
            let l = FxStore.keys(g, m)
            // علّمه قبل ما يصير عمل: مفتاح العنصر معه، عشان اللي ينشال ينشال من الاثنين
            if case .item(let i) = t, !l.contains(i.key) { return l + [i.key] }
            return l
        }
        switch t {
        case .work(let k): return [k]
        case .item(let i): return [i.key]
        case .site(let h, _, _): return [SiteWorks.key(h.page)]
        }
    }

    func rate(_ v: Double) {
        let was = stars, k = keys, now = nowMs()
        if v != was { TakeStore.shared.edit { $0.rated(k, v, was: was, now: now) } }
        if let g { QuickEdit.rateWork(m, g, v > 0 ? v : nil); return }
        switch t {
        case .work: return
        case .item(let i):
            Haptic.tap(); m.flash("انضاف لمكتبتك بتقييم \(v.formatted()) ★")
            Task { await WatchLink.addNew(i, m, rating: v) }
        case .site(let h, let who, let k):
            SiteStore.shared.rate(h, who: who, work: k, v)
            Haptic.tap(); m.flash(v > 0 ? "التقييم \(v.formatted()) ★" : "أُزيل التقييم") { SiteStore.shared.rate(h, who: who, work: k, was) }
        }
    }

    /// nil = «ما شفته».
    func see(_ when: SeenWhen?) {
        let hist = WatchHistory.shared
        switch t {
        case .item(let i):
            if when == nil || when == .today { hist.markDone(i, when != nil) } else { hist.notRecent(i.key) }
        case .site(let h, _, _): if when != .today { hist.notRecent(SiteWorks.key(h.page), keep: when == nil) }
        case .work: break
        }
        if let g {
            if let when { QuickEdit.setSeen(m, g, when) } else if g.seen { QuickEdit.toggleSeen(m, g) }
            // العمل من مكتبته، والبطاقة فيديو له: علامة الفيديو معه
            if case .site(let h, let who, let k) = t, g.site == nil { site(h, who, k ?? g.key, when) }
            return
        }
        switch t {
        case .work: return
        case .item(let i):
            guard let when else { return }
            Haptic.tap(); m.flash(when == .today ? "علّمته شفته" : OldWatch.label(when.wo))
            Task { await WatchLink.addNew(i, m, when: when) }
        case .site(let h, let who, let k):
            let before = SiteStore.shared.data.before(h.page)
            site(h, who, k, when)
            Haptic.tap(); m.flash(when.map { $0 == .today ? "علّمته شفته" : OldWatch.label($0.wo) } ?? "شلت علامة «شفته»") { SiteStore.shared.putBack(before) }
        }
    }
    private func site(_ h: SiteHit, _ who: [String], _ k: String?, _ when: SeenWhen?) {
        if let when, when != .today { SiteStore.shared.setOld(h, who: who, work: k, when.wo) } else { SiteStore.shared.setSeen(h, when != nil, who: who, work: k) }
    }

    func note(_ s: String) { if let g { QuickEdit.work(m, g, "انحفظت ملاحظتك") { $0["n"] = s.isEmpty ? nil : .string(s) } } }
}

// MARK: - متى شفته

/// «علّمه شفته»: اليوم، من زمان، أو سنة. نفس الاختيارات في كل مكان.
struct WhenChoices: View {
    let pick: (SeenWhen) -> Void
    var body: some View {
        Button("اليوم") { pick(.today) }
        Button("من زمان") { pick(.old) }
        Menu("سنة…") { ForEach(OldWatch.choices(), id: \.self) { y in Button(String(y)) { pick(.year(y)) } } }
    }
}

/// نفسها لسحب الصف (السحب ما يفتح قائمة).
private struct WhenSheet: View {
    @Environment(AppModel.self) private var model
    let key: String
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("متى شفته؟").font(Theme.display(TextSize.title))
            WhenButtons { if let g = model.work(key) { QuickEdit.setSeen(model, g, $0) }; close() }
        }
        .padding(Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// ثلاثة أزرار في سطر.
struct WhenButtons: View {
    let pick: (SeenWhen) -> Void
    var body: some View {
        HStack(spacing: Space.s) {
            Button("اليوم") { pick(.today) }.accessibilityIdentifier("rate.today")
            Button("من زمان") { pick(.old) }.accessibilityIdentifier("rate.old")
            Menu { ForEach(OldWatch.choices(), id: \.self) { y in Button(String(y)) { pick(.year(y)) } } } label: { MenuChip(text: "سنة…") }
        }.buttonStyle(.quiet).controlSize(.small)
    }
}

// MARK: - السطور

/// سطور التقييم: نفسها في الشيت، وفي بطاقة «خلصته» للمشغّلين. الترتيب واللي ينعرض في `RateRow` (FavCore).
struct WorkRateRows: View {
    @Environment(AppModel.self) private var model
    let target: RateTarget
    var place = RatePlace.sheet
    /// لمس شي: العدّاد في المشغّل يوقف.
    var touched: () -> Void = {}
    /// من المشغّل: وين كان لمن ضغط «خلّصت عليه».
    var spot: (() -> PlaySpot)? = nil
    @AppStorage("rate_more") private var more = false
    @State private var picked: Double?
    /// علامة انضافت من هالشاشة: يقدر يشيلها، ولو قال «من زمان» بعدها يتغيّر وقتها.
    @State private var mine: Int64?
    @State private var note = ""
    @State private var noted = false
    /// علّمنا الفيديو «من زمان» مع علامته: السطر يبقى عشان يغيّره.
    @State private var asOld = false

    var body: some View {
        let r = WorkRating(t: target, m: model), g = r.g
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(RateRow.shown(place, seen: r.seen && !asOld, rated: (picked ?? r.stars) > 0, hasWork: g != nil, cast: g?.who.count ?? 1, more: more)) { row in
                switch row {
                case .stars: line("التقييم") { StarPicker(value: picked ?? r.stars) { v in touched(); picked = v; r.rate(v) } }
                case .when: when(r, g)
                case .fx: fx(r, g)
                case .redo: RedoRow(keys: r.keys, touched: touched)
                case .heat: HeatRow(keys: r.keys, touched: touched)
                case .like: likes(r, g)
                case .her: her(r, g)
                case .note: noteRow(r, g)
                }
            }
            Button { Haptic.select(); touched(); withAnimation(.snappy) { more.toggle() } } label: {
                HStack(spacing: Space.xs) { Text(more ? "أقل" : "أكثر"); Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(more ? 180 : 0)).accessibilityHidden(true) }
                    .font(Theme.font(TextSize.note, .semibold)).frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("rate.more")
        }
        .onChange(of: g?.stars) { _, _ in picked = nil }   // «تراجع»، أو انحفظ
        .onChange(of: g?.key) { _, k in if let k { FxStore.shared.copy(r.keys + own, to: k) } }
        .onAppear { if !noted { note = g?.n ?? ""; noted = true } }
    }
    /// عنصر الإضافة صار عمل في مكتبته: علامته كانت بمفتاح العنصر.
    private var own: [String] { if case .item(let i) = target { return [i.key] }; return [] }

    private func line<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack(spacing: Space.m) { Text(t); Spacer(minLength: Space.s); v() }.frame(minHeight: 44)
    }

    @ViewBuilder private func when(_ r: WorkRating, _ g: FavCore.WorkGroup?) -> some View {
        if r.seen, let g {
            line(g.seenLabel) {
                Menu {
                    WhenChoices { see(r, $0) }
                    Button("ما شفته", role: .destructive) { see(r, nil) }
                } label: { MenuChip(text: "غيّر") }
            }
        } else {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("متى شفته؟")
                WhenButtons { see(r, $0) }
            }
        }
    }
    private func see(_ r: WorkRating, _ w: SeenWhen?) {
        touched()
        let old = r.g?.wo ?? "", keys = r.keys
        r.see(w)
        // علّمها قبل ما يقول متى: الوقت يصير وقت المشاهدة
        if let t = mine, let w, w.wo != old { mine = FxStore.shared.move(keys, from: t, wo: w.wo) }
    }

    private func fx(_ r: WorkRating, _ g: FavCore.WorkGroup?) -> some View {
        let on = mine != nil
        return line("خلّصت عليه؟") {
            let before = place == .player || model.privacy.hasPin ? 0 : FxStore.shared.times(r.keys).count - (on ? 1 : 0)
            if before > 0 { Text("قبلها \(fxCount(before))").font(Theme.font(TextSize.note)).foregroundStyle(.secondary) }
            Button {
                touched(); Haptic.tap()
                if let t = mine { FxStore.shared.remove(r.keys, t); mine = nil; return }
                mine = FxStore.shared.add(r.keys, wo: place != .player && g?.isOldWatch == true ? g?.wo ?? "" : "", spot: spot?())
                if mine == nil { model.flash("انحسبت قبل شوي") }
                // من الإضافات وما هو في مكتبته: لازم يكون عمل عشان يطلع في قائمته
                guard g == nil, place != .player else { return }
                switch target {
                case .item(let i): Task { await WatchLink.addNew(i, model) }
                // فيديو موقع ما له سجل: أكيد شافه، وما ندري متى. يومه يختاره هو من السطر اللي فوق
                case .site(let h, let who, let k): SiteStore.shared.setOld(h, who: who, work: k, OldWatch.long); asOld = true
                case .work: break
                }
            } label: { Label("نعم", systemImage: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.gold : Theme.text) }
                .buttonStyle(.quiet).controlSize(.small).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("rate.fx")
        }
    }

    private func likes(_ r: WorkRating, _ g: FavCore.WorkGroup?) -> some View {
        let l = TakeStore.shared.data.likes(r.keys)
        var items = LikeChoice.all(tags: g?.tg ?? [], had: l)
        var item: WatchItem?
        // بعد المشاهدة من الإضافات: نفس الكلمات اللي كانت هنا من أول، وتنكتب على العمل زي ما كانت
        if place == .player, case .item(let i) = target {
            item = i
            for w in ["كيمياء", "إثارة", "إضاءة"] where !items.contains(where: { $0.title == w }) { items.append((id: "#" + w, title: w)) }
        }
        return PickRow(title: "وش عجبك؟", items: items, on: Set(l)) { x in
            touched(); TakeStore.shared.edit { $0.toggleLike(r.keys, x, now: nowMs()) }
            if let item {
                let old = ["perf": "أداء", "story": "قصة", "photo": "تصوير"]
                var words: [String] = []
                for l in TakeStore.shared.data.likes(r.keys) { if l.hasPrefix("#") { words.append(String(l.dropFirst())) } else if let w = old[l] { words.append(w) } }
                WatchLink.tags(item, model, words)
            }
        }
    }
    /// ما يغيّر تقييمها هي.
    @ViewBuilder private func her(_ r: WorkRating, _ g: FavCore.WorkGroup?) -> some View {
        let who = g?.who ?? [], on = TakeStore.shared.data.her(r.keys)
        PickRow(title: "من اللي عجبتك فيه؟", items: who.map { (id: $0.id, title: $0.name) }, on: [on]) { x in
            touched(); TakeStore.shared.set(r.keys, Takes.Field.her, x == on ? "" : x)
        }
    }

    @ViewBuilder private func noteRow(_ r: WorkRating, _ g: FavCore.WorkGroup?) -> some View {
        HStack(spacing: Space.m) {
            TextField("ملاحظتك", text: $note, axis: .vertical).frame(minHeight: 44)
            if note != g?.n ?? "" { Button("احفظ") { r.note(note) }.buttonStyle(.quiet).controlSize(.small) }
        }
    }
}

// MARK: - الشيت

@MainActor enum WorkRater {
    static func open(_ t: RateTarget, _ m: AppModel) { SheetHost.present(m, detents: [.medium(), .large()]) { WorkRateSheet(target: t, close: $0) } }
    /// سحب «شفته» على صف.
    static func when(_ g: FavCore.WorkGroup, _ m: AppModel) {
        SheetHost.present(m, detents: [.custom { _ in 190 }]) { WhenSheet(key: g.key, close: $0) }
    }
}

private struct WorkRateSheet: View {
    @Environment(AppModel.self) private var model
    let target: RateTarget
    let close: () -> Void
    var body: some View {
        let r = WorkRating(t: target, m: model)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                HStack(spacing: Space.m) {
                    PhotoView(ref: r.poster, trusted: true).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    Text(r.title.isEmpty ? "بدون عنوان" : r.title).font(Theme.font(TextSize.body, .semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                    Button("تم", action: close).buttonStyle(.quiet).controlSize(.small).accessibilityIdentifier("rate.done")
                }
                WorkRateRows(target: target)
            }.padding(Space.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .bottom) { if let t = model.toast { ToastBar(text: t).id(t).padding(.bottom, Space.l) } }   // رسالة التطبيق تحت الشيت ما تنشاف
    }
}

/// شيت فوق أي شاشة، حتى المشغّل والقائمة المطوّلة (ما لها مكان تعلّق عليه شيت في SwiftUI).
@MainActor enum SheetHost {
    static func present<V: View>(_ m: AppModel, detents: [UISheetPresentationController.Detent], @ViewBuilder _ v: @escaping (@escaping () -> Void) -> V) {
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)   // القائمة المطوّلة تتقفل أول
            guard let top = top() else { return }
            weak var shown: UIViewController?
            let root = v { shown?.dismiss(animated: true) }
                .environment(m).environment(\.layoutDirection, .rightToLeft).environment(\.locale, Locale(identifier: "ar"))
                .font(Theme.font(16)).foregroundStyle(Theme.text).tint(Theme.text).dynamicTypeSize(...DynamicTypeSize.xxxLarge).toggleStyle(AccentToggleStyle())
            let c = UIHostingController(rootView: root)
            c.overrideUserInterfaceStyle = .dark
            c.view.backgroundColor = UIColor(Theme.bg)
            c.sheetPresentationController?.detents = detents
            c.sheetPresentationController?.prefersGrabberVisible = true
            shown = c
            top.present(c, animated: true)
        }
    }
    private static func top() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.activationState == .foregroundActive }.flatMap(\.windows)
        var c = (windows.first { $0.isKeyWindow && $0.windowLevel == .normal } ?? windows.first { $0.windowLevel == .normal && !$0.isHidden })?.rootViewController
        while let n = c?.presentedViewController, !n.isBeingDismissed { c = n }
        return c
    }
}
