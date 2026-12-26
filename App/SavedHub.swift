import SwiftUI
import FavCore

// «محفوظاتي»: للمشاهدة، القوائم، اللحظات في صفحة وحدة وفلتر واحد. المعرّفات القديمة (`worklists`، `moments`) تفتح تبويبها.

struct SavedFilter: Equatable {
    var q = ""
    /// ممثلة وحدة.
    var who: String?
    var on: Bool { !q.trimmingCharacters(in: .whitespaces).isEmpty || who != nil }
}

struct SavedHubPage: View {
    @Environment(AppModel.self) private var model
    let start: String
    @State private var picked: String?
    @State private var filter = SavedFilter()
    @State private var moments = MomentStore.shared
    @State private var queue = WatchQueue.shared
    @State private var marks = SiteStore.shared

    private var tabs: [(id: String, title: String)] { SectionMap.family("saved")?.tabs ?? [] }
    /// اللي لهن شي هنا، الأكثر أول.
    private var people: [(id: String, name: String)] {
        var n: [String: Int] = [:]
        for g in model.works where (g.q && !g.seen) || !g.ls.isEmpty { for p in g.who { n[p.id, default: 0] += 1 } }
        for x in queue.items { for p in x.performerIds { n[p, default: 0] += 1 } }
        for k in marks.marks.saved { for p in k.who { n[p, default: 0] += 1 } }
        for r in moments.rows(model) { for p in r.item.performerIds { n[p, default: 0] += 1 } }
        let ids = n.sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }.map(\.key)
        var out: [(id: String, name: String)] = []
        for id in ids where out.count < 40 { if let p = model.performer(id), !p.isMinor { out.append((id: id, name: p.name)) } }
        return out
    }

    var body: some View {
        let on = picked ?? start
        VStack(spacing: 0) {
            Color.clear.frame(height: 1)   // مثل [SectionFamilyPage]
            ChipRow {
                ForEach(tabs, id: \.id) { t in Chip(text: t.title, on: t.id == on) { picked = t.id }.accessibilityIdentifier("family.\(t.id)") }
                who
            }
            Group {
                switch on {
                case "worklists": WorkListsManager(filter: filter)
                case "moments": MomentsView(filter: filter)
                default: SavedToWatch(filter: filter)
                }
            }.id(on).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.sectionTitle, "محفوظاتي")
        .themedScreen()
        .navigationTitle("محفوظاتي").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter.q, prompt: "عنوان، ممثلة، أو اسم قائمة")
    }
    private var who: some View {
        let l = people
        return Menu {
            Picker("الممثلة", selection: $filter.who) {
                Text("كلهن").tag(String?.none)
                ForEach(l, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
            }
        } label: { MenuChip(text: filter.who.flatMap { model.performer($0)?.name } ?? "الممثلة", on: filter.who != nil) }
            .accessibilityIdentifier("saved.who")
    }
}

/// «للمشاهدة»: الأعمال والإضافات وفيديوهات المواقع المحفوظة، مثل تبويبها في المشاهدة.
private struct SavedToWatch: View {
    @Environment(AppModel.self) private var model
    let filter: SavedFilter
    @State private var smart = WatchSmartPlay()
    @State private var all: [BrowseEntry]?
    @State private var queue = WatchQueue.shared
    @State private var marks = SiteStore.shared

    private var shown: [BrowseEntry] {
        let nq = norm(filter.q)
        return (all ?? []).filter { (e: BrowseEntry) -> Bool in
            if let w = filter.who, !e.performerIds.contains(w) { return false }
            if nq.isEmpty { return true }
            let names = e.performerIds.compactMap { model.performer($0)?.name }
            return ([e.title, e.studio] + names).contains { norm($0).contains(nq) }
        }
    }
    var body: some View {
        let l = shown, names = Dictionary(model.performers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        ScrollView {
            if all == nil { LoadingRows(count: 5).padding(Space.page) }
            else if l.isEmpty {
                EmptyNote(icon: "bookmark", title: filter.on ? "ما فيه شي يطابق" : "«للمشاهدة» فاضية", message: filter.on ? "" : "اضغط مطوّل على أي عمل وأضفه.").padding(.horizontal, Space.page)
            } else { SteadyGrid(entries: l, key: "\(filter.q)|\(filter.who ?? "")", hidden: marks.marks.hidden, names: names, smart: smart).padding(.vertical, Space.m) }
        }
        .watchSmartPlay(smart)
        .task(id: "\(model.revision)|\(queue.updated)|\(marks.rev)") {
            await marks.load()
            let i = BrowseInputs.saved(model)
            let r = await Task.detached(priority: .userInitiated) { BrowseBuild.entries(.watchlist, i, picked: []) }.value
            if !Task.isCancelled { all = r }
        }
    }
}

extension BrowseInputs {
    /// اللي يكفي «للمشاهدة» برا صفحة المشاهدة.
    @MainActor static func saved(_ m: AppModel) -> BrowseInputs {
        var i = BrowseInputs()
        i.works = m.works; i.queue = WatchQueue.shared.items; i.performers = m.performers; i.unverified = m.unverified
        i.minors = Set(m.unverified.map(\.id)); i.ignored = m.ignored
        i.marks = SiteStore.shared.marks; i.marksRev = SiteStore.shared.rev
        i.stats = SitesPrefs.shared.stats; i.sitesOn = Set(SitesPrefs.shared.enabled.map(\.id))
        for e in WatchHistory.shared.finished { i.doneItems.insert(e.item.key); if let wk = e.item.workKey { i.doneWorks.insert(wk) } }
        for (wk, a) in WatchAvail.shared.map where a.q > 0 { i.quality[wk] = a.q }
        i.notes = SiteRescue.shared.notes.merging(SiteUpgrader.notes) { a, _ in a }
        return i
    }
}
