import SwiftUI
import UIKit
import FavCore

// رأيه في العمل غير النجوم (FavCore/Takes.swift): يستاهل أعيده، كم يثيرك، وش عجبك، من اللي عجبتك فيه. ومعه: «قيّم القديم»، «لسا على رأيك؟»، ولحظة النهاية.

@MainActor @Observable final class TakeStore {
    static let shared = TakeStore()
    private(set) var data = Takes()
    private(set) var rev = 0
    /// اللي تاخذه الاقتراحات منه، محسوب في الخلفية (TakesDriver).
    struct Lean: Sendable { var extra: [String: Double] = [:], redo: [String] = [], never: Set<String> = [], n = 0 }
    private(set) var lean = Lean()
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var watcher: NSObjectProtocol?

    private init() {
        read()
        watcher = NotificationCenter.default.addObserver(forName: Store.didRestore, object: nil, queue: .main) { _ in
            Task { @MainActor in let s = TakeStore.shared; s.ready = false; s.read(); s.rev += 1 }
        }
    }
    private func read() {
        guard !ready, let s = AppModel.shared?.store else { return }
        data = Takes(s.kv("takes")); ready = true
    }
    func edit(remote: Bool = false, _ f: (inout Takes) -> Void) {
        read()
        guard ready, let s = AppModel.shared?.store else { return }
        var d = data
        f(&d)
        if d == data { return }
        do { try s.setKV("takes", d.json) } catch { AppModel.shared?.toast = "ما انحفظ، جرّب مرة ثانية"; return }
        data = d; rev += 1
        if !remote { TVLiveNote.post() }
    }
    func set(_ keys: [String], _ f: String, _ v: String) { edit { $0.set(keys, f, v, now: nowMs()) } }
    func merge(_ o: Takes) { edit(remote: true) { _ = $0.merge(o) } }

    static func key(_ m: AppModel) -> String { "\(m.tasteRevision)|\(shared.rev)|\(FxStore.shared.rev)|\(PlayStore.shared.rev)" }
    /// الميل وقائمة الإعادة. بدون أي رأي: ما فيه حساب.
    func refresh(_ m: AppModel) async {
        let t = data, f = FxStore.shared.data
        if t.all.isEmpty && !f.used { if lean.n > 0, !(lean.extra.isEmpty && lean.redo.isEmpty && lean.never.isEmpty) { lean = Lean(n: lean.n + 1) }; return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        if Task.isCancelled { return }
        let ws = m.allWorks, linked = m.siteLinked, plays = PlayStore.shared.data, n = lean.n + 1, now = nowMs()
        let r = await Task.detached(priority: .utility) { () -> Lean in
            let l = takeRows(ws, t, linked: linked), rows = fxRows(ws, f, linked: linked)
            var her: [String: String] = [:], never: Set<String> = []
            for r in l {
                her[r.g.key] = t.her(r.keys)
                if t.redo(r.keys) == false { never.insert(r.g.key) }
            }
            func last(_ g: FavCore.WorkGroup) -> Int64 {
                var day: Int64 = 0
                if g.wd.count == 10, let d = ISO8601DateFormatter().date(from: g.wd + "T12:00:00Z") { day = Int64(d.timeIntervalSince1970 * 1000) }
                let keys: [String] = playKeys(g) + (linked[g.key] ?? []).map(SiteWorks.key)
                return max(day, plays.of(keys).last ?? 0)
            }
            let strong = fxStrongest(ws, rows, her: her)
            let redo = TakeRules.redo(l, t, last: last, now: now).map(\.key)
            return Lean(extra: TakeRules.bonus(l, t, strong: strong), redo: redo, never: never, n: n)
        }.value
        if !Task.isCancelled { lean = r }
    }
    func rows(_ m: AppModel, all: Bool = false) async -> [TakeRow] {
        let ws = m.allWorks, t = data, linked = m.siteLinked
        return await Task.detached(priority: .userInitiated) { takeRows(ws, t, linked: linked, all: all) }.value
    }
}

struct TakesDriver: View {
    @Environment(AppModel.self) private var model
    var body: some View { Color.clear.frame(width: 0, height: 0).task(id: TakeStore.key(model)) { await TakeStore.shared.refresh(model) } }
}

/// وين وقف في المشغّل لمن ضغط: ثانيته، كم دقيقة انشغلت فعلًا، ومفتاح النسخة.
struct PlaySpot { let sec: Int, minutes: Int, key: String }

// MARK: - سطورها في شيت التقييم

/// «يستاهل أعيده؟»: نعم أو لا، وضغطة ثانية تشيل الجواب.
struct RedoRow: View {
    let keys: [String]
    let touched: () -> Void
    @State private var store = TakeStore.shared
    var body: some View {
        let v = store.data.redo(keys)
        HStack(spacing: Space.s) {
            Text("يستاهل أعيده؟"); Spacer(minLength: Space.s)
            pick("نعم", true, v); pick("لا", false, v)
        }.frame(minHeight: 44)
    }
    private func pick(_ t: String, _ x: Bool, _ v: Bool?) -> some View {
        let on = v == x
        return Button { touched(); Haptic.tap(); store.set(keys, Takes.Field.redo, on ? "" : x ? "1" : "0") } label: {
            Label(t, systemImage: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.gold : Theme.text)
        }.buttonStyle(.quiet).controlSize(.small).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(x ? "rate.redo" : "rate.noredo")
    }
}

/// «كم يثيرك»: خاص، غير النجوم. بقفل: ما نعرض اللي قاله قبل.
struct HeatRow: View {
    @Environment(AppModel.self) private var model
    let keys: [String]
    let touched: () -> Void
    @State private var store = TakeStore.shared
    @State private var picked: Double?
    var body: some View {
        HStack(spacing: Space.s) {
            Text("كم يثيرك"); Spacer(minLength: Space.s)
            StarPicker(value: picked ?? (model.privacy.hasPin ? 0 : store.data.heat(keys))) { v in
                touched()
                let n = v == picked ? 0 : v
                picked = n; store.set(keys, Takes.Field.heat, n > 0 ? "\(n)" : "")
            }
        }.frame(minHeight: 44)
    }
}

/// «وش عجبك؟» و«من اللي عجبتك فيه؟»: كلمات تنضغط.
struct PickRow: View {
    let title: String
    let items: [(id: String, title: String)]
    let on: Set<String>
    let tap: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
            FlowLayout(spacing: Space.s) {
                ForEach(items, id: \.id) { x in
                    Button { Haptic.tap(); tap(x.id) } label: { MenuChip(text: x.title, on: on.contains(x.id), chevron: false).frame(minHeight: 44) }
                        .buttonStyle(PressScale()).accessibilityAddTraits(on.contains(x.id) ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - في المشغّل

/// سطرين في لوحة المشغّل: يعلّمها عند هالثانية، ويروح للحظة النهاية.
struct FxPlayerItems: View {
    @Environment(AppModel.self) private var model
    let item: WatchItem
    var who: [String] = []
    let spot: () -> PlaySpot
    let say: (String) -> Void
    let jump: (Double) -> Void
    var body: some View {
        if !WatchPrefs.incognito {
            Button { mark() } label: { Label("خلّصت عليه الحين", systemImage: "checkmark.seal") }
            let end = last
            if model.privacy.hasPin ? FxStore.shared.used : end != nil {
                Button { FxSheet.unlock(model) { if let s = last { jump(Double(max(0, s - 5))) } else { say("ما فيه لحظة محفوظة هنا") } } } label: { Label("روح للحظة النهاية", systemImage: "forward.end") }
            }
        }
    }
    private var keys: [String] { WorkRating(t: .item(item), m: model).keys }
    private var last: Int? { let k = keys; 
        for t in FxStore.shared.times(k).reversed() { if let s = TakeStore.shared.data.spot(k, t) { return s.sec } }
        return nil
    }
    private func mark() {
        let k = keys, s = spot()
        guard FxStore.shared.add(k, wo: "", spot: s) != nil else { say("انحسبت قبل شوي"); return }
        Haptic.success(); say("انحفظت")
        // يتفرج عليه فعلًا: لازم يكون عمل من أعماله عشان يطلع في قائمته
        if item.key.hasPrefix("site:") {
            let page = String(item.key.dropFirst(5))
            guard model.work(item.key) == nil else { return }
            SiteStore.shared.watched(SitePlayQueue.hit(page) ?? SiteHit(siteId: SiteCatalog.byHost(URL(string: page)?.host ?? "")?.id ?? "", title: item.title, page: page, thumb: item.poster), who: who, work: nil)
        } else { WatchLink.markSeen(item, model) }
    }
}

// MARK: - «قيّم القديم»

/// أعمال شافها وما قيّمها، وحدة ورا وحدة. يوقف ويرجع لنفس المكان: اللي قيّمه راح من القائمة، واللي تخطّاه آخرها.
struct RateOldView: View {
    @Environment(AppModel.self) private var model
    @State private var line: [String]?
    @State private var at = 0
    @State private var done = 0
    var body: some View {
        Group {
            if let line, at < line.count, let g = model.work(line[at]) { card(g, left: line.count - at) }
            else if line == nil { ScrollView { LoadingRows(count: 4) } }
            else { EmptyStateView(icon: "checkmark.circle", title: "قيّمت كل اللي شفته", message: done > 0 ? "قيّمت \(done) الحين." : "") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
        .task { if line == nil { let t = TakeStore.shared.data; line = TakeRules.unrated(await TakeStore.shared.rows(model, all: true), t).map(\.g.key) } }
    }
    private func card(_ g: FavCore.WorkGroup, left: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                CardImage(ratio: 16 / 9, width: nil) { PhotoView(ref: g.p, trusted: g.fromSite) }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 3) {
                    Text(g.t.isEmpty ? "بدون عنوان" : g.t).font(Theme.display(TextSize.title)).lineLimit(2)
                    Text([g.who.prefix(3).map(\.name).joined(separator: "، "), g.seenLabel].facts()).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2)
                }
                WorkRateRows(target: .work(g.key), place: .session).id(g.key)
                HStack(spacing: Space.s) {
                    Button { next(g) } label: { PrimaryLabel(text: g.stars > 0 ? "التالي" : "تخطّ", icon: "chevron.forward") }.buttonStyle(PressScale()).accessibilityIdentifier("old.next")
                    NavigationLink("صفحته", value: Route.work(g.key)).buttonStyle(.quiet)
                    Spacer()
                    Text("باقي \(left)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }.padding(Space.page)
        }
    }
    private func next(_ g: FavCore.WorkGroup) {
        if g.stars > 0 { done += 1 } else { TakeStore.shared.set(FxStore.keys(g, model), Takes.Field.skip, "\(nowMs())") }
        withAnimation { at += 1 }
    }
}

// MARK: - «لسا على رأيك؟»

@MainActor enum DoubtAsk {
    /// إذن السؤال من ميزانية الأسئلة المشتركة، فوق إنه مرة في الأسبوع.
    static func take() -> Bool { AskCenter.shared.take() }
}

/// سطر هادي أول «الأعمال»: عمل عجبه كثير أو ما عجبه، وقيّمه من زمان. مرة في الأسبوع على الأكثر، على الجهازين.
struct DoubtCard: View {
    @Environment(AppModel.self) private var model
    @State private var row: TakeRow?
    @State private var looked = false
    @MainActor private static var ready: TakeRow?
    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)   // بدونه ما فيه شي يشغّل المهمة
            if let row, let g = model.work(row.g.key) {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.m) {
                        PhotoView(ref: g.p, trusted: g.fromSite).frame(width: 84, height: 47).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("لسا على رأيك؟").font(Theme.font(TextSize.body, .semibold))
                            Text("عطيته \(g.stars.formatted()) ★، \(g.t)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button { self.row = nil } label: { Image(systemName: "xmark").foregroundStyle(Theme.muted).frame(width: 44, height: 44) }.buttonStyle(.borderless).accessibilityLabel("إخفاء")
                    }
                    HStack(spacing: Space.s) {
                        Button("إي، يبقى") { self.row = nil; Haptic.tap() }.buttonStyle(.quiet).controlSize(.small)
                        Button("غيّره") { self.row = nil; WorkRater.open(.work(g.key), model) }.buttonStyle(.quiet).controlSize(.small)
                    }
                }.padding(.horizontal, Space.page).padding(.bottom, Space.s).accessibilityIdentifier("works.doubt")
            }
        }
        .task {
            guard !looked else { return }
            looked = true
            let store = TakeStore.shared, now = nowMs()
            guard now - store.data.at(TakeRules.asked, Takes.Field.keep) >= TakeRules.doubtEvery else { return }   // أرخص من حساب كل الأعمال
            // القائمة ما تنزل تحت إصبعه: لو طلع الجواب متأخر ينحفظ للمرة الجاية
            var found = Self.ready
            Self.ready = nil
            if found == nil {
                found = TakeRules.doubt(await store.rows(model, all: true), store.data, now: now)
                if nowMs() - now > 250 { Self.ready = found; return }
            }
            guard let r = found, (model.work(r.g.key)?.stars ?? 0) > 0, DoubtAsk.take() else { return }
            store.edit { d in for k in [r.keys, TakeRules.asked] { d.set(k, Takes.Field.keep, "\(now)", now: now) } }
            row = r
        }
    }
}
