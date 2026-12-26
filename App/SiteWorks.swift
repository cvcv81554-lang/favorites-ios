import SwiftUI
import FavCore

// فيديوهات المواقع اللي شافها كأعمال: البناء في الخلفية، الربط بالمكتبة، والتقييم (docs/SITE-WORKS.md، المنطق في FavCore/SiteWorks.swift).

@MainActor final class SiteWorkCenter {
    static let shared = SiteWorkCenter()
    private let builder = SiteWorkBuilder()
    private var job: Task<Void, Never>?
    private var lastKey = ""
    private var lastSig = 0
    private init() {}

    static func key(_ m: AppModel) -> String { "\(m.tasteRevision)|\(SiteStore.shared.rev)|\(PlayStore.shared.rev)|\(TimeZone.current.identifier)" }

    /// بعد أي تغيير في العلامات أو المرات أو المكتبة (SiteWorksDriver). يقف لحاله لمن ما يبقى جديد.
    func refresh(_ m: AppModel) {
        let k = Self.key(m)
        guard k != lastKey else { return }
        lastKey = k
        job?.cancel()
        job = Task { [builder] in
            await SiteStore.shared.load()
            try? await Task.sleep(nanoseconds: 250_000_000)   // تغييرات ورا بعض = بناء واحد
            if Task.isCancelled { return }
            let asked = Self.key(m), site = SiteStore.shared.rev, played = PlayStore.shared.rev
            let data = SiteStore.shared.data, plays = PlayStore.shared.data, past = Self.past()
            let old = await Task.detached(priority: .utility) { data.harvest(past, plays) }.value
            if Task.isCancelled { return }
            if !old.works.isEmpty { SiteStore.shared.adopt(old); return }   // العدّاد زاد: يرجع هنا من جديد
            let input = SiteWorkInput(data: data, plays: plays, performers: m.performers, unverified: m.unverified, works: m.works)
            let out = await builder.build(input)
            let sig = await Task.detached(priority: .utility) { Self.signature(out) }.value
            if Task.isCancelled { return }
            if Self.key(m) != asked { self.refresh(m); return }   // قرر شي أثناء البناء: ما نكتب على العمل من لقطة قديمة
            if sig != self.lastSig || out.groups.count != m.siteWorks.count { self.lastSig = sig; m.setSiteWorks(out.groups, linked: out.linked) }
            if !out.joins.isEmpty {
                guard await AutoBackup.runBeforeSiteWorks(m) else { if !Task.isCancelled { self.lastKey = "" }; return }
                if Task.isCancelled { return }
                if Self.key(m) != asked { self.refresh(m); return }
            }
            // أول تشغيل: مئات الأعمال. دفعات صغيرة بينها فراغ عشان الشاشة ما تعلق؛ لو غيّر شي بينها ينبني من جديد ويكمل الباقي
            for n in stride(from: 0, to: out.joins.count, by: 25) {
                self.lastKey = Self.key(m)
                if n > 0 { try? await Task.sleep(nanoseconds: 40_000_000) }
                if Task.isCancelled { return }
                if Self.key(m) != self.lastKey { self.refresh(m); return }
                self.join(Array(out.joins[n..<min(n + 25, out.joins.count)]), m)
            }
            self.lastKey = "\(m.tasteRevision)|\(site)|\(played)|\(TimeZone.current.identifier)"
            if Self.key(m) != self.lastKey { self.refresh(m) }   // صار شي أثناء البناء
        }
    }
    /// تعديل ظهر على الشاشة قبل البناء: اللي يجي بعده ينحط حتى لو طلع مثل آخر بناء.
    func shownEarly() { lastSig = 0 }

    private static func past() -> [SiteData.Past] {
        WatchHistory.shared.entries.values.compactMap { e in
            SiteWorks.page(e.item.key).map {
                SiteData.Past(page: $0, title: e.item.title, thumb: e.item.poster, dur: safeInt(e.len), pos: e.pos, done: e.done, at: Int64(e.updated * 1000), who: e.item.performerIds)
            }
        }
    }
    nonisolated private static func signature(_ o: SiteWorkOutput) -> Int {
        var h = Hasher()
        for g in o.groups {
            h.combine(g.key); h.combine(g.t); h.combine(g.p); h.combine(g.du); h.combine(g.seen); h.combine(g.wd); h.combine(g.rx); h.combine(g.a)
            h.combine(g.q); h.combine(g.fav); h.combine(g.rec); h.combine(g.n); h.combine(g.ls); h.combine(g.rc); h.combine(g.site?.page)
            for p in g.who { h.combine(p.id); h.combine(p.updated) }
        }
        h.combine(o.linked)
        return h.finalize()
    }

    /// فيديو طلع عمل في المكتبة: العمل ياخذ يوم المشاهدة والتقييم، والسجل يتذكر إنه أعطاه.
    private func join(_ l: [SiteWorkOutput.Join], _ m: AppModel) {
        guard !l.isEmpty else { return }
        var lib = Dictionary(m.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), changed = Set<String>()
        for j in l where j.day != nil || j.stars > 0 {
            guard let g = m.work(j.key) else { continue }
            let out = applyToGroup(g, in: lib) { w in
                if let d = j.day {
                    w["w"] = 1; w["q"] = nil
                    if (w["wd"]?.text ?? "").isEmpty, !d.isEmpty { w["wd"] = .string(d) }
                }
                if j.stars > 0 { w["r"] = workRatingJSON(j.stars) }
            }
            for p in out { lib[p.id] = p; changed.insert(p.id) }
        }
        if !changed.isEmpty, !m.save(changed.compactMap { lib[$0] }) { return }
        SiteStore.shared.link(l)
    }
}

/// يراقب من الجذر، مثل DerivedDriver.
struct SiteWorksDriver: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: SiteWorkCenter.key(model), initial: true) { _, _ in SiteWorkCenter.shared.refresh(model) }
    }
}

extension AppModel {
    /// تعديل عمل من موقع بنفس تعديلات الأعمال كلها. يظهر على طول، ويرجّع «تراجع».
    @MainActor @discardableResult func editSite(_ g: FavCore.WorkGroup, _ fn: (inout JSONObject) -> Void) -> () -> Void {
        let cur = work(g.key) ?? g
        var o = cur.siteRecord
        fn(&o)
        let new = cur.siteEdited(o)
        guard let before = SiteStore.shared.edit(cur, new) else { return {} }
        SiteWorkCenter.shared.shownEarly()
        showSite(new)
        return { [weak self] in
            SiteStore.shared.putBack(before)
            SiteWorkCenter.shared.shownEarly()
            self?.showSite(cur)
        }
    }
}

// MARK: التقييم

/// «قيّمه» في قائمة بطاقة فيديو أو عمل. فيديو ما له سجل: التقييم يسوي له واحد.
struct RateMenu: View {
    @Environment(AppModel.self) private var model
    let e: BrowseEntry
    var body: some View {
        let g = target
        if g != nil || e.siteHit != nil {
            let now = g?.stars ?? 0
            Menu {
                ForEach([5, 4.5, 4, 3.5, 3, 2.5, 2, 1], id: \.self) { (v: Double) in Button("\(v.formatted()) ★") { rate(v, g) } }
                if now > 0 { Button("بلا تقييم", role: .destructive) { rate(0, g) } }
            } label: { Label(now > 0 ? "التقييم (\(now.formatted()) ★)" : "قيّمه", systemImage: "star") }
        }
    }
    private var target: FavCore.WorkGroup? {
        (e.workKey ?? (e.full ? e.link : nil)).flatMap { model.work($0) } ?? e.siteHit.flatMap { model.work(SiteWorks.key($0.page)) } ?? e.itemKey.flatMap { model.work($0) }
    }
    private func rate(_ v: Double, _ g: FavCore.WorkGroup?) {
        if let g { QuickEdit.rateWork(model, g, v > 0 ? v : nil); return }
        guard let h = e.siteHit else { return }
        SiteStore.shared.rate(h, who: e.performerIds, v)
        Haptic.tap(); model.flash("التقييم \(v.formatted()) ★") { SiteStore.shared.rate(h, who: e.performerIds, 0) }
    }
}

// MARK: صفحة العمل

/// زر التشغيل وجنبه التلفزيون و«مثل هذا» لعمل من موقع (بدل الإضافات والبحث في المواقع).
struct SiteWorkPlay: View {
    @Environment(AppModel.self) private var model
    let g: FavCore.WorkGroup, site: SiteOrigin
    @State private var play: SitePlayItem?
    @State private var similar: BrowseEntry?
    var body: some View {
        let who = g.who.map(\.id)
        VStack(spacing: Space.s) {
            Button { SitePlayQueue.setWho(site.page, who); play = SitePlayItem(page: site.page, title: g.t, thumb: g.p) } label: {
                PrimaryLabel(text: "شغّله من \(site.siteName)", icon: "play.fill").frame(maxWidth: .infinity)
            }.buttonStyle(PressScale())
            HStack(spacing: Space.s) {
                Button { similar = entry } label: { LinkChip(text: "مثل هذا", icon: "sparkles") }.buttonStyle(PressScale())
                TVSiteButton(page: site.page, title: g.t, thumb: g.p, who: who).buttonStyle(.quiet)
            }
        }
        .fullScreenCover(item: $play) { SitePlayerView(item: $0) }
        .sheet(item: $similar) { e in NavigationStack { SiteSimilarView(entry: e) } }
    }
    private var entry: BrowseEntry {
        var e = BrowseEntry(id: g.key, title: g.t)
        e.performerIds = g.who.map(\.id); e.poster = g.p; e.durSec = site.seconds; e.page = site.page; e.siteName = site.siteName; e.seen = g.seen
        e.siteHit = SiteHit(siteId: site.siteId, title: g.t, page: site.page, thumb: g.p, durSec: site.seconds, names: g.who.map(\.name))
        return e
    }
}
