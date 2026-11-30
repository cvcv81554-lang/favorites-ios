import SwiftUI
import FavCore

/// نتيجة جلب أحدث أعمال ممثلة من المصدرين.
struct FetchedWorks: Sendable { let id: String; let works: [JSONObject]; let ok: Bool }

extension AppModel {
    /// أحدث أعمالها (الأحدث أولًا) من كل معرّفاتها في StashDB وThePornDB.
    static func latestWorks(_ p: Performer, pages: Int) async -> FetchedWorks {
        var inc: [JSONObject] = []
        var ok = false
        for s in p.stashIds.prefix(2) { if let w = try? await StashDB.scenes(s, maxPages: pages) { inc += w; ok = true } }
        for t in p.pdbIds.prefix(2) { if let w = try? await TPDB.scenes(t, maxPages: pages) { inc += w; ok = true } }
        return FetchedWorks(id: p.id, works: inc, ok: ok)
    }

    /// تحديث أعمال كل من تتابعهن (مفضلة أو تقييم 3.5+): 4 في وقت واحد، دمج بلا تكرار ولا حذف،
    /// وتسجيل كل عمل جديد في «آخر الأخبار». [link] يربط أيضًا غير المرتبطات (حتى 8) بالمصادر.
    @MainActor func refreshAllWorks(link: Bool = false) async -> String {
        guard !worksUpdating else { return "التحديث جارٍ بالفعل" }
        worksUpdating = true
        defer { worksUpdating = false; busy = nil }
        let follow = performers.filter { !$0.isMinor && ($0.fav || $0.rating >= 3.5) }
        var linkedMsg = ""
        if link {
            let unlinked = follow.filter { $0.stashIds.isEmpty && $0.pdbIds.isEmpty }.prefix(8)
            var n = 0
            for p in unlinked { busy = "ربط \(p.name) بالمصادر…"; let r = await refreshFromSources(p); if r.hasPrefix("تم") { n += 1 } }
            if n > 0 { linkedMsg = " · رُبطت \(n) ممثلة" }
        }
        let linked = performers.filter { p in follow.contains { $0.id == p.id } && (!p.stashIds.isEmpty || !p.pdbIds.isEmpty) }
        if linked.isEmpty { return "لا ممثلات مرتبطة بمصدر بعد — افتح ممثلة ← «تحديث من المصدرين»\(linkedMsg)" }
        var log = (store.kv("news_log")?.array ?? []).compactMap { $0.object }
        var changed: [Performer] = []
        var added = 0, failed = 0, done = 0
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        func apply(_ r: FetchedWorks) {
            done += 1
            busy = "تحديث الأعمال \(done)/\(linked.count)…"
            guard r.ok else { failed += 1; return }
            guard let cur = performer(r.id), !r.works.isEmpty else { return }
            let before = Set(cur.works.map(wKeyOf))
            let m = mergeWorks(cur.works, r.works)
            guard m.added > 0 || m.filled > 0 else { return }
            added += m.added
            if !cur.works.isEmpty {   // أول جلب لممثلة ليس «خبرًا»
                for w in m.list where !before.contains(wKeyOf(w)) { log.append(newsLogEntry(performerId: cur.id, work: w)) }
            }
            changed.append(cur.with(["works": .array(m.list.map { .object($0) }), "worksAt": .int(nowMs)]))
        }
        await withTaskGroup(of: FetchedWorks.self) { group in
            var i = 0
            func pagesFor(_ p: Performer) -> Int { p.raw["worksAt"] == nil ? 10 : 2 }
            while i < min(4, linked.count) { let p = linked[i]; let pg = pagesFor(p); group.addTask { await AppModel.latestWorks(p, pages: pg) }; i += 1 }
            for await r in group {
                apply(r)
                if i < linked.count { let p = linked[i]; let pg = pagesFor(p); group.addTask { await AppModel.latestWorks(p, pages: pg) }; i += 1 }
            }
        }
        if !changed.isEmpty { save(changed) }
        try? store.setKV("news_log", .array(trimNewsLog(log).map { .object($0) }))
        try? store.setKV("works_at", .double(Date().timeIntervalSince1970))
        if pref("notify_release")?.bool ?? true { await Background.scheduleReleaseReminders(works) }
        WidgetBridge.publish(self)
        let fail = failed > 0 ? " · تعذّر \(failed) (الشبكة أو المفتاح)" : ""
        return "حُدّثت أعمال \(linked.count) ممثلة: \(added == 0 ? "لا جديد" : "\(added) عمل جديد")\(fail)\(linkedMsg)"
    }

    /// تحديث تلقائي عند فتح التطبيق أو العودة إليه: الأعمال كل 6 ساعات، والاكتشاف كل 12 ساعة.
    @MainActor func autoUpdate() async {
        let now = Date().timeIntervalSince1970
        if now - (store.kv("works_at")?.number ?? 0) > 6 * 3600 {
            let m = await refreshAllWorks()
            if !m.contains("لا جديد") && !m.hasPrefix("لا ممثلات") { toast = m }
        }
        if discover.pool.isEmpty { discover.load(store) }
        if now - discover.at > 12 * 3600, !Keychain.get(APIKeyName.stash.rawValue).isEmpty, !discover.loading {
            await discover.refresh(self)
        }
    }
}

// MARK: - آخر الأخبار

struct NewsView: View {
    @Environment(AppModel.self) private var model
    @State private var filter: NewsItem.Kind?
    @State private var msg = ""

    var body: some View {
        let log = (model.store.kv("news_log")?.array ?? []).compactMap { $0.object }
        let all = newsFeed(works: model.works, lib: model.performers, log: log)
        let items = filter.map { k in all.filter { $0.kind == k } } ?? all
        let today = todayStr()
        let week = todayStr(Calendar.current.date(byAdding: .day, value: -7, to: Date())!)
        List {
            Section {
                ChipRow {
                    Chip(text: "الكل", on: filter == nil) { filter = nil }
                    Chip(text: "صدر حديثًا", on: filter == .released) { filter = .released }
                    Chip(text: "اكتُشف جديد", on: filter == .found) { filter = .found }
                    Chip(text: "قادم", on: filter == .upcoming) { filter = .upcoming }
                    Chip(text: "أعياد ميلاد", on: filter == .birthday) { filter = .birthday }
                }.listRowInsets(EdgeInsets())
                HStack {
                    Text(lastUpdate).font(Theme.font(12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { Task { msg = await model.refreshAllWorks(link: true) } } label: { model.worksUpdating ? AnyView(ProgressView()) : AnyView(Label("تحديث الآن", systemImage: "arrow.clockwise")) }
                        .disabled(model.worksUpdating)
                }
                if !msg.isEmpty { Text(msg).font(Theme.font(12.5)).foregroundStyle(Theme.gold) }
            }
            section("اليوم", items.filter { $0.kind != .upcoming && $0.date == today })
            section("هذا الأسبوع", items.filter { $0.kind != .upcoming && $0.date < today && $0.date >= week })
            section("قادم قريبًا", items.filter { $0.kind == .upcoming })
            section("أعياد ميلاد قريبة", items.filter { $0.kind == .birthday && $0.date > today })
            section("سابقًا", items.filter { $0.kind != .upcoming && $0.kind != .birthday && $0.date < week })
            if items.isEmpty { Text("لا أخبار بعد — اضغط «تحديث الآن» لجلب أحدث أعمال ممثلاتك من المصدرين.").foregroundStyle(Theme.muted) }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle("آخر الأخبار")
        .refreshable { msg = await model.refreshAllWorks(link: true) }
    }

    var lastUpdate: String {
        let t = model.store.kv("works_at")?.number ?? 0
        if t == 0 { return "لم يُحدَّث بعد" }
        return "آخر تحديث: " + Date(timeIntervalSince1970: t).formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    @ViewBuilder func section(_ title: String, _ l: [NewsItem]) -> some View {
        if !l.isEmpty { Section(title) { ForEach(l.prefix(80)) { n in row(n) } } }
    }

    @ViewBuilder func row(_ n: NewsItem) -> some View {
        let content = HStack(spacing: 12) {
            Group { if n.image.isEmpty { Theme.surface } else { PhotoView(ref: n.image) } }
                .frame(width: n.kind == .birthday ? 48 : 84, height: 48).clipShape(RoundedRectangle(cornerRadius: n.kind == .birthday ? 24 : 8))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) { badge(n.kind); Text(n.title).font(Theme.font(14, .semibold)).lineLimit(1) }
                Text(n.detail).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(2)
            }
        }
        if let k = n.workKey { NavigationLink(value: Route.work(k)) { content } }
        else if let p = n.performerIds.first { NavigationLink(value: Route.performer(p)) { content } }
        else { content }
    }

    func badge(_ k: NewsItem.Kind) -> some View {
        let (t, c): (String, Color) = switch k {
        case .released: ("جديد", Theme.ok)
        case .found: ("أُضيف", Theme.gold)
        case .upcoming: ("قادم", Theme.copper)
        case .birthday: ("🎂", Theme.rose)
        }
        return Text(t).font(Theme.font(10.5, .bold)).padding(.horizontal, 6).padding(.vertical, 2).background(c.opacity(0.2), in: Capsule()).foregroundStyle(c)
    }
}

// MARK: - 18–21

/// 18–21 (تاريخ ميلاد كامل موثّق فقط): مرشحات الاكتشاف + من في مكتبتك. يُعاد حساب العمر في كل عرض،
/// فمن تكمل 22 تخرج تلقائيًا، والقائمة تتجدد مع كل تحديث للاكتشاف.
struct YoungView: View {
    @Environment(AppModel.self) private var model
    @State private var onlyMatch = true
    @State private var tab = 0

    var body: some View {
        let st = model.discover
        let profile = model.tasteProfile()
        let ranked = rankRecs(st.pool.filter(\.young18to21), model.performers, hidden: st.hidden)
        let scored = scoreCandidates(ranked, feats: st.candFeats, profile: profile, feedback: st.feedback)
        let shown = onlyMatch ? scored.filter { $0.match >= minTasteMatch } : scored.sorted { $0.match > $1.match }
        let mine = model.performers.filter { verifiedYoungAdult($0.birth) != nil }.sorted { $0.birth > $1.birth }
        VStack(spacing: 0) {
            Picker("", selection: $tab) { Text("مقترحات (\(shown.count))").tag(0); Text("في مكتبتك (\(mine.count))").tag(1) }.pickerStyle(.segmented).padding()
            if tab == 0 {
                List {
                    Section {
                        Toggle("تطابق 70٪ فأكثر فقط", isOn: $onlyMatch)
                        HStack {
                            Text(st.at == 0 ? "لم تُجمع المرشحات بعد" : "آخر تحديث: " + Date(timeIntervalSince1970: st.at).formatted(.relative(presentation: .named))).font(Theme.font(12)).foregroundStyle(Theme.muted)
                            Spacer()
                            Button { Task { await st.refresh(model) } } label: { st.loading ? AnyView(ProgressView()) : AnyView(Image(systemName: "arrow.clockwise")) }.disabled(st.loading)
                        }
                        if !st.msg.isEmpty { Text(st.msg).font(Theme.font(12)).foregroundStyle(Theme.muted) }
                        Text("من StashDB: مواليد آخر 22 سنة بتاريخ ميلاد كامل، والعمر يُتحقق منه محليًا (18–21). تاريخ ناقص ⇒ لا تظهر.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                    }
                    ForEach(shown) { s in NavigationLink(value: Route.candidate(s.c)) { candRow(s) } }
                    if shown.isEmpty && st.at > 0 { Text(onlyMatch ? "لا مرشحات 18–21 بتطابق 70٪+ الآن — جرّب إلغاء الحد أو حدّث لاحقًا." : "لا مرشحات الآن").foregroundStyle(Theme.muted) }
                }.scrollContentBackground(.hidden)
            } else {
                List(mine) { p in NavigationLink(value: Route.performer(p.id)) { HStack { Avatar(p: p, size: 44); VStack(alignment: .leading) { Text(p.name); Text("\(verifiedYoungAdult(p.birth) ?? 0) سنة · \(p.country)").font(Theme.font(12)).foregroundStyle(Theme.muted) } } } }
                    .scrollContentBackground(.hidden)
                    .overlay { if mine.isEmpty { Text("لا أحد في مكتبتك بين 18 و21 (بتاريخ كامل)").foregroundStyle(Theme.muted) } }
            }
        }
        .background(Theme.bg).navigationTitle("18–21")
        .task { if st.pool.isEmpty { st.load(model.store) }; if Date().timeIntervalSince1970 - st.at > 12 * 3600 && !st.loading { await st.refresh(model) } }
    }

    func candRow(_ s: Scored) -> some View {
        HStack(spacing: 12) {
            Group { if s.c.image.isEmpty { Theme.surface } else { PhotoView(ref: s.c.image) } }.frame(width: 56, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(s.c.name).font(Theme.font(15, .semibold))
                Text([s.c.age.map { "\($0) سنة" } ?? "", s.c.country, s.c.careerStart.map { "منذ \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(12)).foregroundStyle(Theme.muted)
                if let w = s.why.first { Text(w).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            Spacer()
            Text(s.match < 0 ? "—" : "\(Int((s.match * 100).rounded()))٪").font(Theme.font(15, .bold)).foregroundStyle(s.match >= minTasteMatch ? Theme.ok : Theme.muted)
        }
    }
}

extension AppModel {
    /// ملف ذوقك الحالي (المفضلات وتقييم 4+ ذات البيانات الموثّقة).
    func tasteProfile() -> TasteProfile {
        let favs = performers.filter { $0.fav || $0.rating >= 4 }
        let withF = favs.filter { feats[$0.id] != nil }
        let ignore = Set((store.kv("taste_ignore")?.array ?? []).compactMap { $0.string })
        return buildProfile(withF.compactMap { feats[$0.id] }, total: favs.count, weights: withF.map { tasteWeight(fav: $0.fav, rating: $0.rating) }, ignore: ignore)
    }
}
