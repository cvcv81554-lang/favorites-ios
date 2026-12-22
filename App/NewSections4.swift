import SwiftUI
import FavCore

// MARK: - رحلة اكتشاف

/// رحلة من 5 خطوات تبدأ من ممثلة تحبها: في كل خطوة 3 خيارات ممن عملن معها (من مكتبتك ومن المرشحات)،
/// تبدأ بالأقرب لذوقك ثم تبتعد قليلًا خطوة بعد خطوة. اختيارك يعلّم التوصيات، و«ليست ذوقي» يستبعد.
struct JourneyView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [Stop] = []
    @State private var options: [Stop] = []
    @State private var startId: String?
    static let steps = 5

    struct Stop: Identifiable, Hashable {
        let id: String; let name: String; let image: String; let fit: Double; let why: String
        let performer: String?   // في مكتبتك
        let cand: RecCand?       // مرشحة
    }

    var body: some View {
        ThemedList {
            if path.isEmpty {
                Section("ابدأ من ممثلة تحبها") {
                    let favs = model.performers.filter { $0.fav || $0.rating >= 4 }.sorted { $0.rating > $1.rating }.prefix(30)
                    if favs.isEmpty { Text("أضف مفضلات أولًا.").foregroundStyle(Theme.muted) }
                    ForEach(Array(favs)) { p in
                        Button { start(p) } label: { HStack { Avatar(p: p, size: 40); Text(p.name).foregroundStyle(.primary); Spacer(); if p.rating > 0 { Stars(value: p.rating, size: 9) } } }
                    }
                }
            } else {
                Section("مسارك (\(path.count - 1) من \(Self.steps))") {
                    ForEach(Array(path.enumerated()), id: \.offset) { i, s in stopRow(s, index: i) }
                }
                if path.count - 1 < Self.steps {
                    Section("الخطوة \(path.count): اختر واحدة") {
                        if options.isEmpty { Text("لا يوجد من عملن معها في بياناتك بعد — حدّث «اكتشف» أو أعمالها من المصدرين.").foregroundStyle(Theme.muted) }
                        ForEach(options) { o in
                            HStack(spacing: 12) {
                                thumb(o)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.name).font(Theme.font(15, .semibold))
                                    Text(o.why).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(2)
                                }
                                Spacer()
                                if o.fit >= 0 { Text("\(Int((o.fit * 100).rounded()))٪").font(Theme.font(13, .bold)).foregroundStyle(o.fit >= minTasteMatch ? Theme.ok : Theme.muted) }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { choose(o) }
                            .swipeActions { if let c = o.cand { Button("ليست ذوقي", role: .destructive) { model.rejectCandidate(c, feats: model.discover.candFeats[c.id] ?? [:]); next(from: path.last!) } } }
                        }
                    }
                } else {
                    Section { Text("انتهت الرحلة. أضف من أعجبتك، والتوصيات تعلّمت من اختياراتك.").font(Theme.font(13)) }
                }
                Section { Button("رحلة جديدة") { path = []; options = [] } }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle("رحلة اكتشاف")
        .onAppear { if model.discover.pool.isEmpty { model.discover.load(model.store) } }
    }

    @ViewBuilder func thumb(_ s: Stop) -> some View {
        Group { if s.image.isEmpty { ZStack { Theme.surface; Text(String(s.name.prefix(1))) } } else { PhotoView(ref: s.image) } }
            .frame(width: 48, height: 60).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder func stopRow(_ s: Stop, index i: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(i)").font(Theme.font(12, .bold)).foregroundStyle(Theme.gold).frame(width: 18)
            thumb(s)
            Text(s.name).font(Theme.font(14))
            Spacer()
            if let pid = s.performer { NavigationLink(value: Route.performer(pid)) { Text("ملفها").font(Theme.font(12)) }.fixedSize() }
            else if let c = s.cand { NavigationLink(value: Route.candidate(c)) { Text("عرض").font(Theme.font(12)) }.fixedSize() }
        }
    }

    func start(_ p: Performer) {
        let s = Stop(id: "p:\(p.id)", name: p.name, image: p.cover, fit: -1, why: "", performer: p.id, cand: nil)
        path = [s]; next(from: s)
    }

    func choose(_ o: Stop) {
        Haptic.tap()
        if let c = o.cand, let f = model.discover.candFeats[c.id] {   // اختيارك إشارة إعجاب خفيفة
            model.discover.feedback = learn(model.discover.feedback, f, 0.15); model.discover.persist(model.store)
        }
        path.append(o)
        next(from: o)
    }

    /// المرشحات المجاورة: من عملن مع المحطة الحالية (أعمال مكتبتك + روابط المرشحات بمفضلاتك)، بلا تكرار المسار.
    func next(from s: Stop) {
        let used = Set(path.map(\.id))
        let scored = Dictionary(model.derived.scored.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var near: [Stop] = []
        func addPerformer(_ p: Performer, _ why: String) {
            let id = "p:\(p.id)"; if used.contains(id) || near.contains(where: { $0.id == id }) { return }
            near.append(Stop(id: id, name: p.name, image: p.cover, fit: -1, why: why, performer: p.id, cand: nil))
        }
        func addCand(_ c: RecCand, _ why: String) {
            let id = "c:\(c.id)"; guard c.adult, !used.contains(id), !near.contains(where: { $0.id == id }) else { return }
            let sc = scored[c.id]
            near.append(Stop(id: id, name: c.name, image: c.image, fit: sc?.match ?? -1, why: sc?.why.first ?? why, performer: nil, cand: c))
        }
        if let pid = s.performer, let p = model.performer(pid) {
            for (q, n) in coStarsInLibrary(pid, works: model.works).prefix(12) { addPerformer(q, "عملت معها \(n) مرة (من مكتبتك)") }
            let keys = Set(p.stashIds + [p.id])
            for c in model.discover.pool where !c.withSeeds.isDisjoint(with: keys) { addCand(c, "عملت مع \(p.name)") }
        } else if let c = s.cand {
            let lib = model.performers.filter { p in !c.withSeeds.isDisjoint(with: Set(p.stashIds + [p.id])) }
            for p in lib { addPerformer(p, "عملت مع \(c.name)") }
            for o in model.discover.pool where o.id != c.id && !o.withSeeds.isDisjoint(with: c.withSeeds) { addCand(o, "قريبة من \(c.name) في شبكة التعاون") }
        }
        // الخطوة الأولى الأقرب لذوقك، ثم تبتعد قليلًا: نأخذ نافذة تنزل في الترتيب مع كل خطوة
        let ranked = near.sorted { ($0.fit, $0.cand == nil ? 0 : 1) > ($1.fit, $1.cand == nil ? 0 : 1) }
        let step = max(0, path.count - 1)
        let offset = min(max(0, ranked.count - 3), step * max(1, ranked.count / 8))
        options = Array(ranked.dropFirst(offset).prefix(3))
    }
}

// MARK: - ملخص الشهر

/// ملخص شهري: من أضفت، ماذا شاهدت، أكثر من شاهدت لها والاستوديوهات، وكيف تغيّر ذوقك هذا الشهر مقارنة بمكتبتك.
struct MonthRecapView: View {
    @Environment(AppModel.self) private var model
    @State private var offset = 0   // 0 = هذا الشهر، 1 = الشهر الماضي…

    var body: some View {
        let month = monthKey(offset)
        let start = monthStart(offset), end = monthStart(offset - 1)
        let added = model.performers.filter { Double($0.added) >= start * 1000 && Double($0.added) < end * 1000 }
        let watched = model.works.filter { $0.seen && $0.wd.hasPrefix(month) }
        let byP = Dictionary(grouping: watched.flatMap { g in g.who.map { ($0.id, g) } }, by: { $0.0 }).mapValues(\.count).sorted { $0.value > $1.value }
        let studios = Dictionary(grouping: watched.filter { !$0.s.isEmpty }, by: { $0.s }).mapValues(\.count).sorted { $0.value > $1.value }
        let rated = watched.filter { $0.r > 0 }
        let shift = tasteShift(added)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $offset) { ForEach(0..<6, id: \.self) { i in Text(monthName(i)).tag(i) } }.pickerStyle(.menu)
                HStack(spacing: 8) {
                    StatTile(value: "\(added.count)", label: "أضفت"); StatTile(value: "\(added.filter(\.fav).count)", label: "مفضلة جديدة")
                    StatTile(value: "\(watched.count)", label: "شاهدت"); StatTile(value: rated.isEmpty ? "—" : String(format: "%.1f", rated.map(\.stars).reduce(0, +) / Double(rated.count)), label: "متوسط تقييمك")
                }
                if let top = byP.first, let p = model.performer(top.key) {
                    Card {
                        Text("أكثر من شاهدت لها").font(Theme.font(15, .semibold))
                        NavigationLink(value: Route.performer(p.id)) { HStack { Avatar(p: p, size: 52); VStack(alignment: .leading) { Text(p.name).font(Theme.font(16, .bold)); Text("\(top.value) عمل هذا الشهر").font(Theme.font(12.5)).foregroundStyle(Theme.muted) } } }.buttonStyle(.plain)
                    }
                }
                if !studios.isEmpty {
                    Card {
                        Text("الاستوديوهات").font(Theme.font(15, .semibold))
                        ForEach(Array(studios.prefix(5)), id: \.key) { e in BarRow(label: e.key, value: Double(e.value), max: Double(studios.first?.value ?? 1), text: "\(e.value)") }
                    }
                }
                if !shift.isEmpty {
                    Card {
                        Text("ذوقك هذا الشهر").font(Theme.font(15, .semibold))
                        ForEach(shift, id: \.self) { Text("• \($0)").font(Theme.font(13)) }
                        Text("مقارنة صفات من أضفت هذا الشهر بمكتبتك كلها — من بيانات المصادر الموثّقة فقط.").font(Theme.font(11)).foregroundStyle(Theme.muted)
                    }
                }
                if !added.isEmpty { PerformerShelf(title: "أضفت هذا الشهر", items: added).padding(.horizontal, -16) }
                if added.isEmpty && watched.isEmpty { EmptyStateView(icon: "calendar", title: "لا نشاط مسجّل", message: "أضف ممثلات أو علّم أعمالًا «شاهدته» ليظهر ملخصك.").frame(height: 260) }
            }.padding(16)
        }
        .background(Theme.bg).navigationTitle("ملخص \(monthName(offset))")
    }

    /// ما الذي يميّز إضافات الشهر عن مكتبتك (الخصائص الغالبة التي زادت حصتها بوضوح).
    func tasteShift(_ added: [Performer]) -> [String] {
        let fa = added.compactMap { model.feats[$0.id] }
        guard fa.count >= 3 else { return [] }
        let now = buildProfile(fa), all = model.derived.profile
        var out: [String] = []
        for c in now.strongCats {
            let before = all.cats[c.field]?.shareOf(c.top.key) ?? 0
            if c.share - before >= 0.2 { out.append("\(fieldNames[c.field] ?? c.field): \(attrLabel(c.field, c.top.key)) — \(Int((c.share * 100).rounded()))٪ هذا الشهر مقابل \(Int((before * 100).rounded()))٪ عمومًا") }
        }
        return Array(out.prefix(4))
    }

    func monthDate(_ k: Int) -> Date { Calendar.current.date(byAdding: .month, value: -k, to: Date()) ?? Date() }
    func monthKey(_ k: Int) -> String { let c = Calendar.current.dateComponents([.year, .month], from: monthDate(k)); return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0) }
    func monthStart(_ k: Int) -> Double {
        var c = Calendar.current.dateComponents([.year, .month], from: monthDate(k)); c.day = 1
        return (Calendar.current.date(from: c) ?? Date()).timeIntervalSince1970
    }
    func monthName(_ k: Int) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "LLLL yyyy"
        return f.string(from: monthDate(k))
    }
}
