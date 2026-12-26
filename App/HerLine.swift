import SwiftUI
import FavCore

// «أعمالها بالترتيب»: من أول عمل لآخر عمل، ويتذكّر وين وصل (FavCore Timeline / SeriesRuns، ومشترك مع التلفزيون: `runs` في tv/SYNC.md).

@MainActor @Observable final class SeriesRunStore {
    static let shared = SeriesRunStore()
    private(set) var data = SeriesRuns()
    private(set) var rev = 0
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var watcher: NSObjectProtocol?

    private init() {
        read()
        watcher = NotificationCenter.default.addObserver(forName: Store.didRestore, object: nil, queue: .main) { _ in
            Task { @MainActor in let s = SeriesRunStore.shared; s.ready = false; s.read(); s.rev += 1 }
        }
    }
    private func read() {
        guard !ready, let s = AppModel.shared?.store else { return }
        data = SeriesRuns(wire: s.kv("series_runs")); ready = true
    }
    private func edit(remote: Bool = false, _ f: (inout SeriesRuns) -> Void) {
        read()
        guard ready, let s = AppModel.shared?.store else { return }
        var d = data
        f(&d)
        guard d != data, (try? s.setKV("series_runs", d.wire)) != nil else { return }
        data = d; rev += 1
        if !remote { TVLiveNote.post() }
    }
    func start(_ pid: String, after: FavCore.WorkGroup?) { edit { $0.start(pid, after: after, now: nowMs()) } }
    func stop(_ pid: String) { edit { $0.stop(pid, now: nowMs()) } }
    func merge(_ o: SeriesRuns) { edit(remote: true) { $0.merge(o) } }

    /// أعمالها بالترتيب، ومكان الجاي لو فيه مشي شغّال.
    func line(_ pid: String, _ m: AppModel) -> [FavCore.WorkGroup] {
        if let c = made[pid], c.rev == m.revision { return c.line }
        let l = m.performer(pid)?.isMinor == false ? Timeline.line(m.allWorks, pid: pid) : []
        made[pid] = (m.revision, l)
        return l
    }
    @ObservationIgnored private var made: [String: (rev: Int, line: [FavCore.WorkGroup])] = [:]
    func next(_ pid: String, _ line: [FavCore.WorkGroup]) -> Int? {
        guard let r = data.runs[pid], r.on else { return nil }
        return SeriesRuns.next(line, r, played: played(r))
    }
    private func played(_ r: SeriesRuns.Run) -> (FavCore.WorkGroup) -> Int64 {
        let day = todayStr(Date(timeIntervalSince1970: Double(r.ts) / 1000))
        return { (g: FavCore.WorkGroup) -> Int64 in
            let at: Int64 = PlayStore.shared.history(g).times.first?.at ?? 0
            // «علّمه شفته» بيده بعد ما بدأ يقدّمه بعد
            if g.seen, !g.wd.isEmpty, g.wd >= day { return max(at, r.ts + 1) }
            return at
        }
    }
    /// علّم أعمال «من زمان»: لو الجاي منها، يمشي بعده. يرجّع التراجع. وقت البداية يبقى (زيادة 1 بس)، فاللي شافه بعدها ينحسب.
    @discardableResult func passed(_ keys: Set<String>, _ m: AppModel) -> () -> Void {
        read()
        var back: [(pid: String, after: FavCore.WorkGroup?)] = []
        for x in data.running {
            let l = line(x.pid, m), at = played(x.run)
            guard let last = SeriesRuns.passed(l, x.run, marked: keys, played: at) else { continue }
            let i = SeriesRuns.next(l, x.run, played: at)
            back.append((pid: x.pid, after: i > 0 ? l[i - 1] : nil))
            edit { $0.start(x.pid, after: last, now: 0) }
        }
        return { for b in back { SeriesRunStore.shared.edit { $0.start(b.pid, after: b.after, now: 0) } } }
    }

    /// يشغّل من [i]، واللي بعده بالدور في «التالي».
    func play(_ i: Int, _ line: [FavCore.WorkGroup], _ p: Performer, _ smart: WatchSmartPlay, _ m: AppModel) {
        guard line.indices.contains(i) else { return }
        start(p.id, after: i > 0 ? line[i - 1] : nil)
        PlayQueue.shared.fill(line[(i + 1)...].prefix(10).map { WatchItem(work: $0) }, title: "أعمال \(p.name) بالترتيب")
        let g = line[i]
        if let s = g.site { SitePlayQueue.setWho(s.page, g.who.map(\.id)); smart.sitePlay = SitePlayItem(page: s.page, title: g.t, thumb: g.p) }
        else { Task { await smart.auto(.library(g), m) } }
    }
}

struct HerLineView: View {
    @Environment(AppModel.self) private var model
    @State private var runs = SeriesRunStore.shared
    @State private var plays = PlayStore.shared
    @State private var smart = WatchSmartPlay()
    @State private var placed = false
    let pid: String

    var body: some View {
        let p = model.performer(pid), line = runs.line(pid, model), at = runs.next(pid, line)
        Group {
            if let p, !p.isMinor, !line.isEmpty { list(p, line, at) }
            else { EmptyStateView(icon: "list.number", title: "ما لها أعمال مرتبة", message: "حدّثها من المصدرين من صفحتها.") }
        }
        .themedScreen()
        .navigationTitle("أعمالها بالترتيب").navigationBarTitleDisplayMode(.inline)
        .watchSmartPlay(smart)
    }

    private func list(_ p: Performer, _ line: [FavCore.WorkGroup], _ at: Int?) -> some View {
        ScrollViewReader { page in
            ThemedList {
                head(p, line, at)
                ForEach(Array(line.enumerated()), id: \.element.key) { i, g in row(p, line, i, g, next: i == at) }
            }
            .onAppear {
                guard !placed else { return }
                placed = true
                if let at, at > 3, at < line.count { Task { try? await Task.sleep(nanoseconds: 300_000_000); page.scrollTo(line[at].key, anchor: .center) } }
            }
        }
    }

    @ViewBuilder private func head(_ p: Performer, _ line: [FavCore.WorkGroup], _ at: Int?) -> some View {
        let n = at ?? 0, done = n >= line.count, undated = line.filter { $0.d.isEmpty && $0.y.isEmpty }.count
        VStack(alignment: .leading, spacing: Space.m) {
            Text(p.name).font(Theme.display(TextSize.title)).foregroundStyle(Theme.text)
            Text(state(line.count, at)).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            if at != nil { ProgressView(value: Double(min(n, line.count)), total: Double(line.count)).tint(Theme.gold) }
            HStack(spacing: Space.m) {
                Button { runs.play(done ? 0 : n, line, p, smart, model) } label: { PrimaryLabel(text: at == nil ? "ابدأ من أولها" : done ? "من أولها" : "كمّل", icon: "play.fill") }
                    .buttonStyle(PressScale()).disabled(smart.busy != nil).accessibilityIdentifier("line.play")
                if at != nil { Button { runs.stop(p.id); model.flash("وقّفت الترتيب") { SeriesRunStore.shared.start(p.id, after: n > 0 ? line[n - 1] : nil) } } label: { QuietLabel(text: "وقّف") }.buttonStyle(PressScale()) }
            }
            if undated > 0 { Text("\(undated) بلا تاريخ، حطيتها في الأخير.").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
        }
    }

    private func state(_ all: Int, _ at: Int?) -> String {
        guard let at else { return "\(all) عمل، من أول ما بدت" }
        return at >= all ? "خلصتها كلها: \(all) عمل" : "وصلت \(at) من \(all)"
    }
    private func date(_ g: FavCore.WorkGroup, next: Bool) -> String {
        if next { return "الجاي" }
        if g.d.isEmpty && g.y.isEmpty { return "بلا تاريخ" }
        return workDateLabel(g)
    }

    private func row(_ p: Performer, _ line: [FavCore.WorkGroup], _ i: Int, _ g: FavCore.WorkGroup, next: Bool) -> some View {
        Button { runs.play(i, line, p, smart, model) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Space.s) {
                    Text("\(i + 1)").monospacedDigit().foregroundStyle(next ? Theme.gold : Theme.muted)
                    Text(date(g, next: next)).foregroundStyle(next ? Theme.text : Theme.muted)
                    if smart.busy == "w:" + g.key { ProgressView().controlSize(.small) }
                }.font(Theme.font(TextSize.small, next ? .semibold : .regular))
                WorkRow(g: g)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).id(g.key)
        .contextMenu { WorkQuickMenu(g: g) }
    }
}

/// صف في المشاهدة لكل ممثلة يمشي في أعمالها بالترتيب (لين ثلاث).
struct RunRows: View {
    @Environment(AppModel.self) private var model
    @State private var runs = SeriesRunStore.shared
    @State private var plays = PlayStore.shared
    var body: some View {
        let l = rows
        if !l.isEmpty {
            VStack(spacing: Space.xs) {
                ForEach(l, id: \.pid) { r in
                    NavigationLink(value: Route.herLine(r.pid)) { NavRowFace(icon: "list.number", title: "أعمال \(r.name) بالترتيب", note: r.note) }
                        .buttonStyle(PressScale()).accessibilityIdentifier("watch.run")
                }
            }.padding(.horizontal, Space.page)
        }
    }
    private struct Row { let pid: String, name: String, note: String }
    private var rows: [Row] {
        _ = plays.rev
        return runs.data.running.compactMap { r in
            guard let p = model.performer(r.pid), !p.isMinor else { return nil }
            let line = runs.line(r.pid, model)
            guard let at = runs.next(r.pid, line), at < line.count else { return nil }
            return Row(pid: r.pid, name: p.name, note: "الجاي \(at + 1) من \(line.count): \(line[at].t)")
        }.prefix(3).map { $0 }
    }
}
