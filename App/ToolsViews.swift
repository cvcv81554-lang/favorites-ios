import SwiftUI
import FavCore

/// الأدوات: نفس أقسام الفهرس مجمّعة حسب شغلها.
struct ToolsView: View {
    private static let groups: [(String, [String])] = [
        ("التقييم والترتيب", ["top", "rating", "quickrate", "compare", "duel", "bracket", "tiers"]),
        ("القوائم", ["lists", "worklists", "smartlists", "wishlist"]),
        ("وش تشاهد", ["evening", "random", "onthisday"]),
        ("المكتبة", ["achievements", "completeness", "duplicates"]),
    ]
    var body: some View {
        ThemedList {
            ForEach(Self.groups, id: \.0) { g in
                PageSection(g.0) { ForEach(g.1.compactMap { AppSection.byId[$0] }) { $0.link } }
            }
        }.pageTitle("الأدوات")
    }
}

struct DuelView: View {
    @Environment(AppModel.self) private var model
    @State private var pair: (Performer, Performer)?
    @State private var last = Set<String>()
    @State private var favOnly = false
    @State private var board = false
    var pool: [Performer] { model.performers.filter { !$0.cover.isEmpty && (!favOnly || $0.fav) } }
    var body: some View {
        VStack(spacing: 14) {
            WordTabs(selection: $board, items: [(false, "العب"), (true, "الترتيب")])
            if board {
                ScrollView {
                    LazyVStack(spacing: Space.xs) {
                        ForEach(Array(pool.filter { duelsOf($0) > 0 }.sorted { $0.elo > $1.elo }.prefix(100).enumerated()), id: \.element.id) { e in
                            NavigationLink(value: Route.performer(e.element.id)) { RankRow(rank: e.offset + 1, p: e.element, value: "\(Int(e.element.elo)) نقطة، فازت \(e.element.raw["dw"]?.int ?? 0) من \(duelsOf(e.element))") }.buttonStyle(PressScale())
                        }
                    }
                }
            } else {
                Toggle("المفضلات فقط", isOn: $favOnly)
                Text("مين تفضّل؟").font(Theme.display(22))
                if let pr = pair {
                    HStack(spacing: 12) { side(pr.0, pr.1); side(pr.1, pr.0) }
                    Button("تخطَّ") { next() }.buttonStyle(.quiet)
                } else { Text("تحتاج ممثلتين لهما صور").foregroundStyle(Theme.muted) }
                Spacer()
            }
        }
        .padding(Space.page).background(Theme.bg).pageTitle("المواجهة")
        .onAppear { if pair == nil { next() } }
    }
    func side(_ w: Performer, _ l: Performer) -> some View {
        Button { vote(w, l) } label: {
            VStack { PhotoView(ref: w.cover).frame(height: 300).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)); Text(w.name).font(Theme.font(TextSize.body, .semibold)) }
        }.buttonStyle(.plain)
    }
    func vote(_ w: Performer, _ l: Performer) {
        // السجلات الحالية لا لقطة بداية المواجهة: ما نكتب فوق تعديل أو تحديث أعمال صار بينهما
        let w = model.performer(w.id) ?? w, l = model.performer(l.id) ?? l
        let (nw, nl) = eloUpdate(winner: w.elo, loser: l.elo)
        model.save([w.with(["elo": .double(nw), "duels": .int(Int64(duelsOf(w) + 1)), "dw": .int(Int64((w.raw["dw"]?.int ?? 0) + 1))]),
                    l.with(["elo": .double(nl), "duels": .int(Int64(duelsOf(l) + 1))])])
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        last = [w.id, l.id]; next()
    }
    func next() { var g = SystemRandomNumberGenerator(); pair = pickPair(pool, using: &g, last: last) }
}

struct TiersView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ThemedList {
            Button("تعيين تلقائي من التقييم (لمن بلا مستوى)") { model.save(model.performers.filter { $0.tier.isEmpty && $0.rating > 0 }.map { $0.with(["tier": .string(tierFromRating($0.rating))]) }) }
            ForEach(["S", "A", "B", "C", "D", ""], id: \.self) { t in
                let l = model.performers.filter { $0.tier == t }
                if !l.isEmpty {
                    PageSection(t.isEmpty ? "بلا مستوى (\(l.count))" : "المستوى \(t) (\(l.count))") {
                        ForEach(l) { p in
                            HStack { Avatar(p: p, size: 48); Text(p.name); Spacer()
                                Menu { ForEach(["S", "A", "B", "C", "D"], id: \.self) { x in Button(x) { model.save(p.with(["tier": .string(x)])) } }; Button("بلا") { model.save(p.with(["tier": .null])) } } label: { MenuChip(text: p.tier.isEmpty ? "بلا" : p.tier) }
                            }
                        }
                    }
                }
            }
        }.pageTitle("المستويات")
    }
}

/// «تقييم سريع»: ممثلات بلا تقييم، أو أعمال شافها وما قيّمها.
struct RatingSessionView: View {
    @AppStorage("quickrate_works") private var works = false
    var body: some View {
        VStack(spacing: 0) {
            WordTabs(selection: $works, items: [(false, "ممثلات"), (true, "قيّم القديم")]).padding(.horizontal, Space.page)
            if works { RateOldView() } else { PerformerRatingSession() }
        }.background(Theme.bg).pageTitle("جلسة تقييم")
    }
}

private struct PerformerRatingSession: View {
    @Environment(AppModel.self) private var model
    @State private var queue: [String] = []
    var body: some View {
        VStack(spacing: 14) {
            if let id = queue.first, let p = model.performer(id) {
                Text("جلسة تقييم، \(queue.count)").foregroundStyle(Theme.muted)
                PhotoView(ref: p.cover).frame(height: 420).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                Text(p.name).font(Theme.display(22))
                StarPicker(value: p.rating) { v in model.applyRating(p, RatingChange(rating: v), source: .session); queue.removeFirst() }
                HStack(spacing: Space.s) { Button(p.fav ? "من مفضلاتك" : "أضفها للمفضلة") { model.save(p.with(["fav": .bool(!p.fav)])) }; NavigationLink("ملفها", value: Route.performer(p.id)); Button("تخطَّ") { queue.removeFirst() } }.buttonStyle(.quiet)
            } else { EmptyStateView(icon: "checkmark.circle", title: "لا ممثلات بلا تقييم", message: "") }
            Spacer()
        }
        .padding(Space.page)
        .onAppear { if queue.isEmpty { queue = model.performers.filter { $0.rating == 0 && $0.criteriaValues.isEmpty }.map(\.id).shuffled() } }
    }
}

struct AchievementsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ps = model.performers, ws = model.allWorks, n = model.lists.count + model.wlists.count
        Computed(key: model.revision) { achievements(ps, ws, lists: n) } content: { list($0) }
            .pageTitle("الإنجازات")
    }
    func list(_ l: [Achievement]) -> some View {
        ThemedList { ForEach(l, id: \.title) { a in
            HStack(spacing: Space.l) {
                Image(systemName: a.icon).font(.system(size: 22)).foregroundStyle(a.reached > 0 ? Theme.text : Theme.muted.opacity(0.6)).frame(width: 34)
                VStack(alignment: .leading, spacing: 5) {
                    Text(a.title).font(Theme.font(TextSize.body, .semibold))
                    Text(a.next.map { "\(a.value) من \($0)" } ?? "اكتمل (\(a.value))").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    ProgressView(value: Double(a.value), total: Double(a.next ?? max(1, a.value))).tint(Theme.gold)
                }
                if a.reached > 0 { HStack(spacing: 1) { ForEach(0..<a.reached, id: \.self) { _ in Image(systemName: "star.fill").font(.system(size: 11)) } }.foregroundStyle(Theme.gold).accessibilityElement(children: .ignore).accessibilityLabel("\(a.reached) نجوم") }
            }
        } }
    }
}

struct CompletenessView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ps = model.performers
        Computed(key: model.revision) { () -> (Int, [(Performer, [(String, Bool)])]) in
            (libraryHealth(ps).score, Array(ps.map { ($0, completeness($0)) }.sorted { $0.1.filter(\.1).count < $1.1.filter(\.1).count }.prefix(40)))
        } content: { list($0.0, $0.1) }
            .pageTitle("اكتمال المكتبة")
    }
    func list(_ score: Int, _ least: [(Performer, [(String, Bool)])]) -> some View {
        ThemedList {
            Section { HStack { Text("صحة المكتبة"); Spacer(); Text("\(score)/100").font(Theme.display(20)).foregroundStyle(Theme.text) } }
            PageSection("الأقل اكتمالًا") {
                ForEach(least, id: \.0.id) { x in
                    NavigationLink(value: Route.performer(x.0.id)) { VStack(alignment: .leading) { Text(x.0.name); Text("ينقص: " + x.1.filter { !$0.1 }.map(\.0).joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } }
                }
            }
        }
    }
}

struct OnThisDayView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let d = onThisDay(model.allWorks)
        let b = upcomingBirthdays(model.performers, days: 0)
        ThemedList {
            if !b.isEmpty { PageSection("أعياد ميلاد اليوم") { ForEach(b, id: \.0.id) { x in NavigationLink(value: Route.performer(x.0.id)) { HStack(spacing: 14) { Avatar(p: x.0, size: 52); Text(x.0.name).font(Theme.font(16, .semibold)).foregroundStyle(Theme.text).lineLimit(1); Spacer(minLength: Space.s); Text("تكمل \(x.2)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }.accessibilityElement(children: .combine) } } } }
            PageSection("شفته في مثل هذا اليوم") { ForEach(d.watched) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } }; if d.watched.isEmpty { Text("ما شفت شي في هاليوم من السنين اللي راحت").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } }
            PageSection("صدر في مثل هذا اليوم") { ForEach(d.released.prefix(30)) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } } }
        }.pageTitle("في مثل هذا اليوم")
    }
}

struct WishListView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [String] = []
    @State private var name = ""
    var body: some View {
        ThemedList {
            HStack { TextField("اسم تضيفه لاحقًا", text: $name).fieldFace(); Button("إضافة") { add() }.disabled(name.isEmpty) }
            if items.isEmpty { EmptyNote(icon: "sparkles", title: "القائمة فاضية", message: "اكتب اسم وحدة تبغى تضيفها بعدين.") }
            ForEach(items, id: \.self) { n in NavigationLink { SourceSearchView(initial: n, linkTo: nil).themedScreen() } label: { Text(n) } }.onDelete { items.remove(atOffsets: $0); persist() }
        }
        .pageTitle("قائمة الأمنيات")
        .onAppear { items = ((try? JSONValue.parse((model.store.kv("prefs")?["vkte_wish"]?.string) ?? "[]"))?.array ?? []).compactMap { $0["n"]?.string ?? $0.string }.filter { n in !model.performers.contains { norm($0.name) == norm(n) } } }
    }
    func add() { if !model.performers.contains(where: { norm($0.name) == norm(name) }) && !items.contains(name) { items.append(name) }; name = ""; persist() }
    func persist() {
        var prefs = model.store.kv("prefs")?.object ?? [:]
        prefs["vkte_wish"] = .string(String(decoding: (try? JSONValue.array(items.map { .object(["n": .string($0), "t": .double(Date().timeIntervalSince1970 * 1000)]) }).encoded()) ?? Data(), as: UTF8.self))
        try? model.store.setKV("prefs", .object(prefs))
    }
}

struct WorkListsManager: View {
    @Environment(AppModel.self) private var model
    @State private var newName = ""
    /// داخل «محفوظاتي»: القوائم اللي اسمها أو أعمالها تطابق فلترها، وتحتها باقي قوائمه.
    var filter: SavedFilter? = nil

    private func members(_ id: String) -> [FavCore.WorkGroup] {
        let all = filter == nil ? model.works : model.allWorks
        return all.filter { g in g.ls.contains(id) && (filter?.who.map { w in g.who.contains { $0.id == w } } ?? true) }
    }
    private var shown: [Int] {
        guard let f = filter, f.on else { return Array(model.wlists.indices) }
        let nq = norm(f.q)
        return model.wlists.indices.filter { i in
            let l = members(model.wlists[i]["id"]?.string ?? "")
            if f.who != nil && l.isEmpty { return false }
            return nq.isEmpty || norm(model.wlists[i]["name"]?.text ?? "").contains(nq) || l.contains { norm($0.t).contains(nq) }
        }
    }
    var body: some View {
        let rows = shown
        ThemedList {
            HStack { TextField("قائمة أعمال جديدة", text: $newName).fieldFace(); Button("إضافة") { model.setWLists(model.wlists + [["id": .string("W" + UUID().uuidString.prefix(8)), "name": .string(newName)]]); newName = "" }.disabled(newName.isEmpty) }
            if model.wlists.isEmpty { EmptyNote(icon: "film.stack", title: "ما عندك قوائم أعمال للحين", message: "سمّ قائمة فوق، وأضف لها من صفحة أي عمل.") }
            else if rows.isEmpty { EmptyNote(icon: "magnifyingglass", title: "ما فيه قائمة تطابق") }
            ForEach(rows, id: \.self) { i in row(i) }
                .onDelete { idx in let gone = Set(idx.map { rows[$0] }); model.setWLists(model.wlists.enumerated().filter { !gone.contains($0.offset) }.map(\.element)) }
            if filter != nil {
                PageSection("قوائم ثانية") { ForEach(["lists", "smartlists", "wishlist"].compactMap { AppSection.byId[$0] }) { $0.link } }
            }
        }.pageTitle("قوائم الأعمال")
    }
    private func row(_ i: Int) -> some View {
        let id = model.wlists[i]["id"]?.string ?? "", name = model.wlists[i]["name"]?.text ?? id, who = filter?.who
        return NavigationLink { FilteredWorksView(title: name, filter: { g in g.ls.contains(id) && (who.map { w in g.who.contains { $0.id == w } } ?? true) }) } label: {
            HStack { Text(name); Spacer(); Text("\(members(id).count)").foregroundStyle(Theme.muted) }
        }
    }
}

/// أعضاء قائمة ممثلات (ذكية أو بيده) مع إحصائياتها.
struct MemberList: View {
    let title: String
    let members: [Performer]
    var body: some View {
        ThemedList { ForEach(members) { p in NavigationLink(value: Route.performer(p.id)) { PerformerRow(p: p) } } }
            .overlay { if members.isEmpty { EmptyStateText(icon: "person.2", title: "القائمة فاضية", message: "") } }
            .themedScreen().navigationTitle(title).statsButton(title) { .performers(members) }
    }
}

/// قوائم ذكية: شرط محفوظ (بحث باللغة الطبيعية) تتحدث عضويته تلقائيًا.
struct SmartListsView: View {
    @Environment(AppModel.self) private var model
    @State private var lists: [(String, String)] = []
    @State private var name = ""
    @State private var rule = ""
    var body: some View {
        ThemedList {
            PageSection("قائمة ذكية جديدة") {
                TextField("الاسم", text: $name).fieldFace()
                TextField("الشرط، مثل: شقراء تقييمها 4 فما فوق", text: $rule).fieldFace()
                if !rule.isEmpty { Text("فهمت: " + parseQuery(rule).labels.joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                Button("حفظ") { lists.append((name, rule)); persist(); name = ""; rule = "" }.disabled(name.isEmpty || parseQuery(rule).isEmpty)
            }
            PageSection("قوائمي الذكية") {
                if lists.isEmpty { EmptyNote(icon: "line.3.horizontal.decrease.circle", title: "ما عندك قوائم ذكية للحين", message: "اكتب شرط فوق، والقائمة تتحدث لحالها.") }
                ForEach(lists.indices, id: \.self) { i in
                    let q = parseQuery(lists[i].1)
                    let members = nlSort(q, model.performers.filter { nlMatch(q, $0, model.feats[$0.id] ?? [:]) })
                    NavigationLink { MemberList(title: lists[i].0, members: members) } label: {
                        HStack { VStack(alignment: .leading, spacing: 2) { Text(lists[i].0).font(Theme.font(16, .semibold)); Text(q.labels.joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }; Spacer(); Text("\(members.count)") }
                    }
                }.onDelete { lists.remove(atOffsets: $0); persist() }
            }
        }
        .pageTitle("قوائم ذكية")
        .onAppear { lists = (model.store.kv("smart_lists")?.array ?? []).compactMap { x in x["n"]?.string.map { ($0, x["r"]?.text ?? "") } } }
    }
    func persist() { try? model.store.setKV("smart_lists", .array(lists.map { .object(["n": .string($0.0), "r": .string($0.1)]) })) }
}

struct RandomPickView: View {
    @Environment(AppModel.self) private var model
    @State private var pick: FavCore.WorkGroup?
    @State private var favOnly = true
    var body: some View {
        VStack(spacing: 16) {
            Toggle("من المفضلات فقط", isOn: $favOnly)
            if let g = pick { NavigationLink(value: Route.work(g.key)) { FeatureWork(g: g, note: g.s) }.buttonStyle(PressScale()) }
            Button { draw() } label: { Text("اسحب لي عمل ما شفته") }.buttonStyle(.primary)
            Spacer()
        }.padding(Space.page).pageTitle("سحب عشوائي")
    }
    func draw() { pick = model.works.filter { !$0.seen && !$0.isUpcoming() && !model.ignored.hides($0) && (!favOnly || $0.who.contains(where: \.fav)) }.randomElement() }
}
