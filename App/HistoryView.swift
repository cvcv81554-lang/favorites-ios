import SwiftUI
import FavCore

/// سجل التغييرات: وش تغيّر، متى، ومن وين، مع التراجع عن تغيير واحد. لكل المكتبة، أو ممثلة، أو عمل.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    var performerId: String? = nil
    var workKey: String? = nil
    @State private var items: [ChangeEntry]?
    @State private var source: ChangeSource?

    var body: some View {
        let shown = (items ?? []).filter { source == nil || $0.source == source }
        ThemedList {
            if let items {
                let used = ChangeSource.allCases.filter { s in items.contains { $0.source == s } }
                if used.count > 1 {
                    ChipRow {
                        Chip(text: "الكل", on: source == nil) { source = nil }
                        ForEach(used, id: \.self) { s in Chip(text: s.label, on: source == s) { source = source == s ? nil : s } }
                    }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if items.isEmpty {
                    EmptyStateView(icon: "clock", title: "ما فيه تغييرات للحين", message: "كل تعديل من الآن ينكتب هنا: منك، أو من المصادر، أو من التلفزيون.").listRowBackground(Color.clear)
                }
                ForEach(days(shown), id: \.day) { d in
                    Section(d.day) { ForEach(d.items) { row($0) } }
                }
            } else { LoadingRows(count: 6, thumb: false).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .navigationTitle(performerId != nil || workKey != nil ? "وش تغيّر" : "سجل التغييرات")
        .task(id: model.revision) { await load() }
    }

    private struct Day { let day: String; var items: [ChangeEntry] }
    private func days(_ l: [ChangeEntry]) -> [Day] {
        var out: [Day] = []
        for e in l {
            let d = Date(timeIntervalSince1970: Double(e.at) / 1000).formatted(.dateTime.weekday(.wide).day().month(.wide).year())
            if out.last?.day == d { out[out.count - 1].items.append(e) } else { out.append(Day(day: d, items: [e])) }
        }
        return out
    }

    private func load() async {
        await model.historyReady()
        let store = model.store, pid = performerId
        var ids: [String] = []
        if let k = workKey, let g = model.work(k) {
            let lib = Dictionary(g.refs.compactMap { r in model.performer(r.performerId).map { ($0.id, $0) } }, uniquingKeysWith: { a, _ in a })
            ids = groupIds(g, in: lib).sorted() + ["t:" + wKeyOf(["t": .string(g.t), "s": .string(g.s)])]
        }
        let byWork = workKey != nil
        let l = await Task.detached(priority: .userInitiated) { byWork ? store.changes(works: ids) : pid.map { store.changes(performer: $0) } ?? store.recentChanges() }.value
        if !Task.isCancelled { items = l }
    }

    private func row(_ e: ChangeEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                if workKey == nil, !(performerId != nil && e.work.isEmpty) { Text(e.title).font(Theme.font(TextSize.body, .semibold)).lineLimit(1) }
                Text(History.label(e)).font(Theme.font(TextSize.note, .medium)).foregroundStyle(Theme.gold)
                Text(detail(e)).font(Theme.font(TextSize.note)).lineLimit(3)
                Text("\(e.source.label) · \(Date(timeIntervalSince1970: Double(e.at) / 1000).formatted(date: .omitted, time: .shortened))").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            if canUndo(e) { Button("تراجع") { undo(e) }.buttonStyle(.borderless).font(Theme.font(TextSize.note, .semibold)).frame(minHeight: 44) }
        }
        .contentShape(Rectangle())
        .contextMenu { if performerId == nil, model.performer(e.pid) != nil { NavigationLink(value: Route.performer(e.pid)) { Label("افتح صفحتها", systemImage: "person.crop.rectangle") } } }
    }
    private func detail(_ e: ChangeEntry) -> String {
        switch e.field {
        case "+", "-": return "\(e.new.int ?? e.old.int ?? 0) عمل"
        case "works~": return "\(e.new.int ?? 0) عمل في تحديث واحد"
        case "works+": return "\(e.old.int ?? e.new.array?.count ?? 0): " + (e.new.array ?? []).prefix(3).compactMap { $0["t"]?.string }.joined(separator: "، ")
        case "works-": return "\(e.new.int ?? 0): " + (e.old.array ?? []).prefix(3).compactMap { $0["t"]?.text }.joined(separator: "، ")
        case "lists": return "من \(names(e.old)) إلى \(names(e.new))"
        case "own": return History.show(e.new, field: e.field)
        case "photos", "notes", "bio", "aliases", "n", "accounts", "stashIds", "pdbIds": return "\(History.show(e.old, field: e.field)) ← \(History.show(e.new, field: e.field))"
        default: return "\(History.show(e.old, field: e.field)) ← \(History.show(e.new, field: e.field))"
        }
    }
    private func names(_ v: JSONValue) -> String { let l = (v.array ?? []).compactMap(\.string).map(model.listName); return l.isEmpty ? "بدون" : l.joined(separator: "، ") }
    private func canUndo(_ e: ChangeEntry) -> Bool {
        guard !["+", "-", "works~"].contains(e.field), let p = model.performer(e.pid) else { return false }
        if case .ok = History.undo(e, on: p) { return true }
        return false
    }

    /// العمل يرجع عند كل ممثلاته.
    private func undo(_ e: ChangeEntry) {
        guard let p = model.performer(e.pid) else { return }
        let mates = e.work.isEmpty ? [p] : (model.works.first { g in g.refs.contains { r in r.performerId == p.id && r.index < p.works.count && History.workId(p.works[r.index]) == e.work } }?.who.compactMap { model.performer($0.id) } ?? [p])
        let out = mates.compactMap { q -> Performer? in
            var x = e; x.pid = q.id
            if case .ok(let n) = History.undo(x, on: q) { return n }
            return nil
        }
        guard !out.isEmpty, model.save(out, by: .undo) else { model.flash("تغيّرت بعدها، ما نقدر نرجّعها"); return }
        Haptic.success(); model.flash("رجّعناها")
    }
}
