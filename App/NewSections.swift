import SwiftUI
import FavCore

// MARK: - أشبهها

/// ممثلات يشبهن ممثلة بعينها (خصائص موثّقة): من مرشحات الاكتشاف، ومن مكتبتك، وبحث جديد في StashDB انطلاقًا منها.
struct SimilarView: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var extra: [RecCand] = []
    @State private var extraAttrs: [String: Features] = [:]
    @State private var loading = false
    @State private var msg = ""

    struct SimItem: Identifiable { let id: String; let name: String; let image: String; let sub: String; let s: PairSimilarity; let route: Route }

    struct Result { var new: [SimItem] = [], mine: [SimItem] = [] }
    nonisolated static func newItems(_ f: Features, pool: [RecCand], hidden: Set<String>, candFeats: [String: Features], lib: [Performer]) -> [SimItem] {
        let names = Set(lib.map { norm($0.name) })
        var seen = Set<String>()
        var cands: [(RecCand, Features)] = []
        for c in pool where c.adult && !hidden.contains(c.id) && !names.contains(norm(c.name)) && seen.insert(c.id).inserted {
            if let cf = candFeats[c.id] { cands.append((c, cf)) }
        }
        return mostSimilar(to: f, among: cands, limit: 40).map { x in
            SimItem(id: x.0.id, name: x.0.name, image: x.0.image, sub: [x.0.age.map { "\($0) سنة" } ?? "", x.0.country].facts(), s: x.1, route: .candidate(x.0))
        }
    }
    nonisolated static func mineItems(_ id: String, _ f: Features, lib: [Performer], feats: [String: Features]) -> [SimItem] {
        var l: [(Performer, Features)] = []
        for q in lib where q.id != id { if let qf = feats[q.id] { l.append((q, qf)) } }
        return mostSimilar(to: f, among: l, limit: 20).map { x in SimItem(id: x.0.id, name: x.0.name, image: x.0.cover, sub: x.0.country, s: x.1, route: .performer(x.0.id)) }
    }

    var body: some View {
        if let p = model.performer(id) {
            let f = model.feats[p.id] ?? [:]
            let st = model.discover, pid = p.id, lib = model.performers, feats = model.feats
            let pool = st.pool + extra, hidden = st.hidden, cf = st.candFeats.merging(extraAttrs) { a, _ in a }
            Computed(key: "\(model.tasteRevision)|\(pool.count)|\(hidden.count)|\(cf.count)") {
                f.isEmpty ? Result() : Result(new: Self.newItems(f, pool: pool, hidden: hidden, candFeats: cf, lib: lib), mine: Self.mineItems(pid, f, lib: lib, feats: feats))
            } content: { list(p, f, $0.new, $0.mine) }
            .navigationTitle("أشبهها")
        } else { EmptyStateView(icon: "person.slash", title: "غير موجودة", message: "") }
    }
    func list(_ p: Performer, _ f: Features, _ newOnes: [SimItem], _ mine: [SimItem]) -> some View {
            ThemedList {
                Section {
                    HStack { Avatar(p: p, size: 54); VStack(alignment: .leading) { Text("يشبهن \(p.name)").font(Theme.display(17)); Text("من خصائصها الموثّقة (الشعر، العرق، العيون، الطول، العمر، القوام…) — تطابق 70٪ فأكثر").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } }
                    if f.isEmpty { Text("لا بيانات وصفية لها بعد — افتح ملفها ← ⋯ ← «تحديث من المصدرين».").foregroundStyle(Theme.muted) }
                    if !p.stashIds.isEmpty {
                        Button { Task { await search(p) } } label: { loading ? AnyView(HStack { ProgressView(); Text(msg) }) : AnyView(Label("ابحث عن المزيد انطلاقًا منها", systemImage: "sparkle.magnifyingglass")) }.disabled(loading || f.isEmpty)
                        if !loading && !msg.isEmpty { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose) }
                    }
                }
                PageSection("جديدات يشبهنها (\(newOnes.count))") {
                    ForEach(newOnes) { x in NavigationLink(value: x.route) { simRow(image: x.image, name: x.name, sub: x.sub, s: x.s) } }
                    if newOnes.isEmpty && !f.isEmpty { Text("لا أحد بعد — اضغط «ابحث عن المزيد».").foregroundStyle(Theme.muted) }
                }
                PageSection("في مكتبتك (\(mine.count))") {
                    ForEach(mine) { x in NavigationLink(value: x.route) { simRow(image: x.image, name: x.name, sub: x.sub, s: x.s) } }
                }
            }
    }

    func simRow(image: String, name: String, sub: String, s: PairSimilarity) -> some View {
        HStack(spacing: 12) {
            Group { if image.isEmpty { Theme.surface } else { PhotoView(ref: image) } }.frame(width: 60, height: 80).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(Theme.font(TextSize.body, .semibold))
                if !sub.isEmpty { Text(sub).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                Text(s.same.prefix(3).joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer()
            Text("\(Int((s.match * 100).rounded()))٪").font(Theme.font(16, .bold)).foregroundStyle(Theme.ok)
        }
    }

    /// من عملن معها + من بلدها في StashDB، مع خصائصهن (بوابة +18 داخل الجلب). تُضاف أيضًا لمرشحات الاكتشاف.
    @MainActor func search(_ p: Performer) async {
        guard let sid = p.stashIds.first else { return }
        loading = true; defer { loading = false }
        do {
            let got = try await StashDB.recPoolFull(seeds: [(sid, 1)], countries: p.country.isEmpty ? [] : [p.country.uppercased()]) { m in Task { @MainActor in msg = m } }
            extra = got.cands.filter(\.adult)
            extraAttrs = got.attrs.mapValues { featuresOf($0) }
            let st = model.discover
            var cache = model.store.kv("cand_attrs")?.object ?? [:]
            for (k, v) in got.attrs { cache[k] = .object(v) }
            for c in extra where !st.pool.contains(where: { $0.id == c.id }) { st.pool.append(c) }
            try? model.store.setKV("cand_attrs", .object(cache))
            try? model.store.setKV("rec_pool", .array(st.pool.map(\.json)))
            st.candFeats.merge(extraAttrs) { a, _ in a }
            msg = ""
        } catch { msg = error.localizedDescription }
    }
}

// MARK: - ترتيبي

/// ترتيبك الشخصي لمفضلاتك (بالسحب) مع حركة كل واحدة منذ آخر شهر.
struct TopListView: View {
    @Environment(AppModel.self) private var model
    @State private var ids: [String] = []
    @State private var adding = false
    /// قبل آخر تغيير، لزر «تراجع».
    @State private var before2: [String]?
    @State private var placing: String?
    @State private var place = ""
    var body: some View {
        let before = (model.store.kv("my_rank_snap")?["ids"]?.array ?? []).compactMap { $0.string }
        let moves = rankMovement(current: ids, before: before)
        ThemedList {
            Section { Text("اسحب من الطرف عشان تغيّر مكانها، واضغط الدائرة الحمراء عشان تحذفها، واضغط رقمها عشان تكتب رقم ثاني. ينحفظ لحاله.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            ForEach(Array(ids.enumerated()), id: \.element) { e in
                if let p = model.performer(e.element) {
                    HStack(spacing: 12) {
                        Button { place = "\(e.offset + 1)"; placing = p.id } label: {
                            Text("\(e.offset + 1)").font(Theme.display(24)).monospacedDigit().foregroundStyle(e.offset == 0 ? Theme.gold : Theme.muted.opacity(0.7)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.borderless).accessibilityLabel("رقمها \(e.offset + 1)، اضغط لتغييره")
                        PhotoView(ref: p.cover).frame(width: 60, height: 76).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        VStack(alignment: .leading) { Text(p.name).font(Theme.font(TextSize.body, .semibold)); if p.rating > 0 { Stars(value: p.rating, size: 9) } }
                        Spacer()
                        movement(moves[p.id], isNew: !before.isEmpty && moves[p.id] == nil)
                    }
                    .contextMenu { RankMenu(id: p.id) { before2 = ids; ids = model.rankIds } }
                }
            }
            .onMove { before2 = ids; ids.move(fromOffsets: $0, toOffset: $1); save(); Haptic.tap() }
            .onDelete { before2 = ids; ids.remove(atOffsets: $0); save(); Haptic.tap() }
        }
        .environment(\.editMode, .constant(.active))
        .pageTitle("ترتيبي")
        .toolbar {
            if let old = before2 { Button("تراجع") { ids = old; before2 = nil; save(); Haptic.tap() } }
            Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("أضف لترتيبك")
        }
        .alert("كم رقمها؟", isPresented: Binding(get: { placing != nil }, set: { if !$0 { placing = nil } })) {
            TextField("الرقم", text: $place).keyboardType(.numberPad)
            Button("تم") {
                if let id = placing, let n = Int(place.map { $0.wholeNumberValue.map(String.init) ?? "" }.joined()), n > 0 { before2 = ids; model.moveRank(id, to: n - 1); ids = model.rankIds }
                placing = nil
            }
            Button("إلغاء", role: .cancel) { placing = nil }
        }
        .sheet(isPresented: $adding) { NavigationStack { pickList } }
        .onAppear { load() }
    }
    @ViewBuilder func movement(_ m: Int?, isNew: Bool) -> some View {
        if isNew { Text("جديدة").font(Theme.font(11, .bold)).foregroundStyle(Theme.muted) }
        else if let m, m != 0 { Label("\(abs(m))", systemImage: m > 0 ? "arrow.up" : "arrow.down").font(Theme.font(12, .bold)).foregroundStyle(m > 0 ? Theme.ok : Theme.rose) }
        else { Text("—").foregroundStyle(Theme.muted) }
    }
    var pickList: some View {
        ThemedList {
            ForEach(model.performers.filter { !ids.contains($0.id) && ($0.fav || $0.rating >= 3.5) }.sorted { $0.rating > $1.rating }) { p in
                Button { ids.append(p.id); save() } label: { PerformerRow(p: p) }.buttonStyle(.plain)
            }
        }.themedScreen().navigationTitle("أضف لترتيبك").toolbar { Button("تم") { adding = false } }
    }
    func load() {
        ids = model.rankIds
        if model.store.kv("my_rank")?.array == nil { ids = model.performers.filter { $0.fav || $0.rating >= 4 }.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.elo > $1.elo }.prefix(20).map(\.id); save() }
        // لقطة شهرية للمقارنة
        let month = String(todayStr().prefix(7))
        if model.store.kv("my_rank_snap")?["m"]?.string != month {
            try? model.store.setKV("my_rank_snap", ["m": .string(month), "ids": .array(ids.map { .string($0) })])
        }
    }
    func save() { model.setRank(ids) }
}

extension AppModel {
    /// ترتيبها في «ترتيبي» (1 = الأولى) أو nil.
    func myRank(_ id: String) -> Int? { rankIds.firstIndex(of: id).map { $0 + 1 } }
    /// «ترتيبي» بالترتيب، كل وحدة مرة وحدة.
    var rankIds: [String] { var seen = Set<String>(); return (store.kv("my_rank")?.array ?? []).compactMap(\.string).filter { performer($0) != nil && seen.insert($0).inserted } }
    func setRank(_ ids: [String]) { var seen = Set<String>(); try? store.setKV("my_rank", .array(ids.filter { seen.insert($0).inserted }.map { .string($0) })); touch() }
    func moveRank(_ id: String, to: Int) { var l = rankIds.filter { $0 != id }; l.insert(id, at: max(0, min(to, l.count))); setRank(l) }
}

// MARK: - مقارنة

/// مقارنة جنبًا إلى جنب (حتى 3): الخصائص، التقييم، الأعمال، المشاهدة، ونسبة التشابه بينهن.
struct CompareView: View {
    @Environment(AppModel.self) private var model
    @State var ids: [String]
    @State private var picking = false
    var body: some View {
        let ps = ids.compactMap { model.performer($0) }
        ScrollView {
            VStack(spacing: Space.xl) {
                if ps.isEmpty { EmptyStateView(icon: "rectangle.split.3x1", title: "قارن بين ممثلاتك", message: "اختر ثنتين أو ثلاث، وشف الفروق جنب بعض.", actionTitle: "اختر ممثلة") { picking = true }.padding(.top, 60) }
                HStack(alignment: .top, spacing: 10) {
                    ForEach(ps) { p in
                        VStack(spacing: 6) {
                            NavigationLink(value: Route.performer(p.id)) { PosterCard(p: p, width: nil, height: 180) }.buttonStyle(.plain)
                            Button { ids.removeAll { $0 == p.id } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                        }
                    }
                    if !ps.isEmpty && ps.count < 3 {
                        Button { picking = true } label: { Color.clear.aspectRatio(2 / 3, contentMode: .fit).frame(maxWidth: .infinity).overlay { VStack { Image(systemName: "plus").font(.system(size: 26)); Text("أضف").font(Theme.font(TextSize.note)) } }.background(Theme.glass, in: RoundedRectangle(cornerRadius: Radius.m)) }.buttonStyle(.plain)
                    }
                }
                if ps.count >= 2 {
                    Block("التشابه") {
                        ForEach(0..<ps.count, id: \.self) { i in
                            ForEach((i + 1)..<ps.count, id: \.self) { j in
                                let s = pairSimilarity(model.feats[ps[i].id] ?? [:], model.feats[ps[j].id] ?? [:])
                                HStack { Text("\(ps[i].name)، \(ps[j].name)").font(Theme.font(TextSize.body)); Spacer(); Text(s.evidence == 0 ? "—" : "\(Int((s.match * 100).rounded()))٪").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(Theme.ok) }
                            }
                        }
                    }
                }
                ForEach(ps.isEmpty ? [] : rows(ps)) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.title).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(Array(r.values.enumerated()), id: \.offset) { v in
                                Text(v.element.isEmpty ? "—" : v.element).font(Theme.font(TextSize.body, .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                                    .foregroundStyle(best(r, v.offset) ? Theme.gold : .primary)
                            }
                            if ps.count < 3 { Spacer().frame(maxWidth: .infinity) }
                        }
                    }
                    .padding(.vertical, 6)
                    Color.clear.frame(height: 0)
                }
            }.padding(Space.page)
        }
        .background(Theme.bg).navigationTitle("مقارنة")
        .sheet(isPresented: $picking) {
            NavigationStack {
                ThemedList { ForEach(model.performers.filter { !ids.contains($0.id) }.sorted { $0.name < $1.name }) { p in Button { ids.append(p.id); picking = false } label: { PerformerRow(p: p) }.buttonStyle(.plain) } }
                    .themedScreen().navigationTitle("اختر ممثلة")
            }
        }
    }
    struct Row: Identifiable { let title: String; let values: [String]; let higherBetter: Bool; var id: String { title } }
    /// الصفوف: العنوان، القيم، وهل الأعلى أفضل (يُميَّز بالذهبي).
    func rows(_ ps: [Performer]) -> [Row] {
        func f(_ p: Performer, _ k: String) -> String {
            guard let v = model.feats[p.id]?[k] else { return "" }
            if let s = v.str { return attrLabel(k, s) }
            if let n = v.num { return "\(Int(n))" }
            return ""
        }
        let ws = model.works
        func seen(_ p: Performer) -> Int { ws.filter { g in g.seen && g.who.contains { $0.id == p.id } }.count }
        func topStudio(_ p: Performer) -> String { var c: [String: Int] = [:]; for w in p.works { let s = w["s"]?.text ?? ""; if !s.isEmpty { c[s, default: 0] += 1 } }; return c.max { $0.value < $1.value }?.key ?? "" }
        func r(_ t: String, _ v: [String], _ hb: Bool = false) -> Row { Row(title: t, values: v, higherBetter: hb) }
        return [
            r("تقييمك", ps.map { $0.rating > 0 ? String(format: "%.1f ★", $0.rating) : "" }, true),
            r("ترتيبي", ps.map { p in model.myRank(p.id).map { "#\($0)" } ?? "" }),
            r("العمر", ps.map { p in p.age.map { "\($0)" } ?? "" }),
            r("البلد", ps.map { $0.country }),
            r("الطول (سم)", ps.map { f($0, "height") }),
            r("الشعر", ps.map { f($0, "hair_color") }),
            r("العيون", ps.map { f($0, "eye_color") }),
            r("العرق", ps.map { f($0, "ethnicity") }),
            r("الصدر", ps.map { f($0, "breast_type") }),
            r("الوشوم", ps.map { f($0, "tattoos") }),
            r("بدأت", ps.map { f($0, "career_start_year") }),
            r("الأعمال", ps.map { "\($0.works.count)" }, true),
            r("شاهدت لها", ps.map { "\(seen($0))" }, true),
            r("المواجهات (Elo)", ps.map { $0.raw["elo"] == nil ? "" : "\(Int($0.elo))" }, true),
            r("أكثر استديو", ps.map { topStudio($0) }),
            r("زياراتك لملفها", ps.map { "\($0.views)" }, true),
        ]
    }
    func best(_ r: Row, _ i: Int) -> Bool {
        guard r.higherBetter else { return false }
        let nums = r.values.map { Double($0.filter { $0.isNumber || $0 == "." }) ?? -1 }
        guard let m = nums.max(), m > 0, nums.filter({ $0 == m }).count == 1 else { return false }
        return nums[i] == m
    }
}
