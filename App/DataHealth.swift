import SwiftUI
import FavCore

// «اكتمال مكتبتك»: كم من بياناتك ناقص، وتكميله — تلقائيًا كل يوم على الواي فاي (بهدوء، بلا شاشة انتظار)، أو يدويًا من هنا.

struct LibraryHealth {
    var performers = 0, linked = 0, withAttrs = 0, withBirth = 0, withPhotos = 0
    var works = 0, worksDated = 0, worksPoster = 0, worksDirector = 0
    var score: Int {
        let parts: [Double] = [ratio(linked, performers), ratio(withAttrs, performers), ratio(withBirth, performers), ratio(withPhotos, performers),
                               ratio(worksDated, works), ratio(worksPoster, works)]
        return Int((parts.reduce(0, +) / Double(parts.count) * 100).rounded())
    }
    func ratio(_ a: Int, _ b: Int) -> Double { b == 0 ? 1 : Double(a) / Double(b) }
    @MainActor static func compute(_ m: AppModel) -> LibraryHealth {
        var h = LibraryHealth()
        let ps = m.performers.filter { !$0.isMinor }
        h.performers = ps.count
        h.linked = ps.filter { !$0.stashIds.isEmpty || !$0.pdbIds.isEmpty }.count
        h.withAttrs = ps.filter { m.feats[$0.id] != nil }.count
        h.withBirth = ps.filter { !$0.birth.isEmpty }.count
        h.withPhotos = ps.filter { !$0.photos.isEmpty }.count
        h.works = m.works.count
        h.worksDated = m.works.filter { !$0.date.isEmpty }.count
        h.worksPoster = m.works.filter { !$0.p.isEmpty }.count
        h.worksDirector = m.works.filter { !$0.dr.isEmpty }.count
        return h
    }
}

enum DataCompleter {
    @MainActor static var running = false
    /// مرة في اليوم والتطبيق مفتوح وعلى واي فاي: يكمّل البيانات الوصفية لـ20 ممثلة مرتبطة بلا بيانات (مفضلاتك أولًا). بلا شاشة انتظار.
    @MainActor static func runIfDue(_ m: AppModel) async {
        let now = Date().timeIntervalSince1970
        guard !running, !DataSaver.expensive, now - (m.store.kv("completer_at")?.number ?? 0) > 86400 else { return }
        running = true; defer { running = false }
        try? m.store.setKV("completer_at", .double(now))
        _ = await fillAttributes(m, limit: 20)
    }
    /// نسخة هادئة من «تحديث بيانات مفضلاتك»: من ليس لها بيانات وصفية أولًا.
    @MainActor static func fillAttributes(_ m: AppModel, limit: Int, progress: ((String) -> Void)? = nil) async -> Int {
        var fresh: JSONObject = [:]
        let nowMs = Date().timeIntervalSince1970 * 1000
        let todo = m.performers.filter { !$0.isMinor && m.feats[$0.id] == nil && (!$0.stashIds.isEmpty || !$0.pdbIds.isEmpty) }
            .sorted { ($0.fav ? 1 : 0, $0.rating) > ($1.fav ? 1 : 0, $1.rating) }.prefix(limit)
        var n = 0
        for (i, p) in todo.enumerated() {
            if Task.isCancelled { break }
            progress?("\(p.name) (\(i + 1)/\(todo.count))")
            var d: JSONObject? = nil
            if let s = p.stashIds.first { d = try? await StashDB.performer(s) }
            if let t = p.pdbIds.first, let tp = try? await TPDB.performer(t) { d = d.map { fillFrom($0, tpdbAsStash(tp)) } ?? tpdbAsStash(tp) }
            if let d { fresh[p.id] = ["t": .double(nowMs), "d": .object(d)]; n += 1 }
        }
        if n > 0 { try? m.store.setKV("attr_cache", .object((m.store.kv("attr_cache")?.object ?? [:]).merging(fresh) { _, x in x })); m.reload() }
        return n
    }
}

struct DataHealthView: View {
    @Environment(AppModel.self) private var model
    @State private var h = LibraryHealth()
    @State private var busy: String?
    @State private var msg = ""
    @State private var reviewCount = 0
    var body: some View {
        ThemedList {
            Section {
                HStack {
                    ZStack {
                        Circle().stroke(Theme.line, lineWidth: 8)
                        Circle().trim(from: 0, to: Double(h.score) / 100).stroke(Theme.gold, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text("\(h.score)٪").font(Theme.font(20, .bold))
                    }.frame(width: 84, height: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("اكتمال مكتبتك").font(Theme.font(17, .bold))
                        Text("يكمّل التطبيق الناقص وحده كل يوم على الواي فاي (20 ممثلة في المرة). وتقدر تكمّل الآن من تحت.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                }
            }
            Section {
                NavigationLink { DataReviewView().themedScreen() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.gold)
                            .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("مراجعة البيانات").font(Theme.font(TextSize.body, .semibold))
                            Text(reviewCount == 0 ? "صور مو لها، ممثلات بالغلط، ومسيرة من المصدر" : "\(reviewCount) ملاحظة تحتاج نظرة").font(Theme.font(TextSize.note)).foregroundStyle(reviewCount == 0 ? Theme.muted : Theme.gold)
                        }
                    }
                }
            }
            EnrichSection()
            PageSection("الممثلات (\(h.performers))") {
                line("مرتبطة بمصدر", h.linked, h.performers)
                line("لها بيانات وصفية (شعر، عرق، طول…)", h.withAttrs, h.performers)
                line("لها تاريخ ميلاد", h.withBirth, h.performers)
                line("لها صور", h.withPhotos, h.performers)
            }
            PageSection("الأعمال (\(h.works))") {
                line("لها تاريخ", h.worksDated, h.works)
                line("لها صورة", h.worksPoster, h.works)
                line("معروف مخرجها", h.worksDirector, h.works)
            }
            Section {
                Button { Task { await run { p in await DataCompleter.fillAttributes(model, limit: 60, progress: p) } done: { "أُكملت بيانات \($0) ممثلة" } } } label: { Label("كمّل البيانات الوصفية (حتى 60)", systemImage: "person.text.rectangle") }
                Button { Task { busy = "ربط وتحديث الأعمال…"; msg = await model.refreshAllWorks(link: true); busy = nil; h = LibraryHealth.compute(model) } } label: { Label("اربط غير المربوطات وحدّث الأعمال (والمخرجين)", systemImage: "link") }
                if let busy { HStack { ProgressView(); Text(busy).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } }
                if !msg.isEmpty { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.ok) }
            } header: { ListHeader("كمّل الآن") } footer: { Text("الصور وتواريخ الميلاد تأتي مع «ربط وتحديث». الممثلة غير المرتبطة بمصدر لا يمكن تكميلها تلقائيًا — اربطها من صفحتها.").font(Theme.font(TextSize.note)) }
            let missing = model.performers.filter { !$0.isMinor && ($0.fav || $0.rating >= 4) && ($0.stashIds.isEmpty && $0.pdbIds.isEmpty) }.prefix(30)
            if !missing.isEmpty {
                PageSection("مفضلات غير مرتبطة بمصدر") {
                    ForEach(Array(missing)) { p in NavigationLink(value: Route.link(p.id)) { HStack { Avatar(p: p, size: 48); Text(p.name); Spacer(); Text("اربط").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } } }
                }
            }
        }
        .navigationTitle("اكتمال مكتبتك")
        .task {
            h = LibraryHealth.compute(model)
            if let l = await loadReviewIssues(model) { reviewCount = l.count }
        }
    }
    func line(_ t: String, _ a: Int, _ b: Int) -> some View {
        let r = b == 0 ? 1 : Double(a) / Double(b)
        return VStack(alignment: .leading, spacing: 4) {
            HStack { Text(t).font(Theme.font(13.5)); Spacer(); Text("\(a) من \(b)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Theme.line); Capsule().fill(r >= 0.9 ? Theme.ok : r >= 0.6 ? Theme.gold : Theme.rose).frame(width: g.size.width * r) } }.frame(height: 6)
        }.padding(.vertical, 2)
    }
    func run(_ work: (@escaping (String) -> Void) async -> Int, done: (Int) -> String) async {
        busy = "…"; msg = ""
        let n = await work { s in busy = s }
        busy = nil; msg = done(n); h = LibraryHealth.compute(model)
    }
}
