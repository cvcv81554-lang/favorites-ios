import SwiftUI
import FavCore

/// نتيجة جلب أحدث أعمال ممثلة من المصدرين.
struct FetchedWorks: Sendable {
    let id: String; let works: [JSONObject]; let ok: Bool
    /// ملفها الرسمي (بصيغة StashDB، مدموج من المصدرين) وعدد صورها الرسمية — للأخبار.
    var profile: JSONObject? = nil
    /// ملفها من كل مصدر على حدة (لـ«تغيّرات المصادر»).
    var facts: [(source: String, facts: JSONObject)] = []
    var images = 0
}

extension AppModel {
    /// أحدث أعمالها (الأحدث أولًا) من كل معرّفاتها في StashDB وThePornDB.
    static func latestWorks(_ p: Performer, pages: Int, profile: Bool = false) async -> FetchedWorks {
        var inc: [JSONObject] = []
        var ok = false
        for s in p.stashIds.prefix(2) { if let w = try? await StashDB.scenes(s, maxPages: pages) { inc += w; ok = true } }
        for t in p.pdbIds.prefix(2) { if let w = try? await TPDB.scenes(t, maxPages: pages) { inc += w; ok = true } }
        var r = FetchedWorks(id: p.id, works: inc, ok: ok)
        guard profile else { return r }
        var d: JSONObject? = nil
        var imgs = 0
        if let s = p.stashIds.first, let x = try? await StashDB.performer(s) { d = x; imgs += StashDB.images(x).count; r.facts.append(("StashDB", x)) }
        if let t = p.pdbIds.first, let tp = try? await TPDB.performer(t) { let x = tpdbAsStash(tp); r.facts.append(("ThePornDB", x)); d = d.map { fillFrom($0, x) } ?? x; imgs += TPDB.images(tp).count }
        // بوابة +18: ملف يقول إنها قاصر لا يُستخدم ولا يُعرض
        if let x = d, adultOk(["birth": x["birth_date"] ?? .null]) { r.profile = x; r.images = imgs }
        return r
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
            if n > 0 { linkedMsg = "، رُبطت \(n) ممثلة" }
        }
        let linked = performers.filter { p in follow.contains { $0.id == p.id } && (!p.stashIds.isEmpty || !p.pdbIds.isEmpty) }
        if linked.isEmpty { return "لا ممثلات مرتبطة بمصدر بعد — افتح ممثلة ← «تحديث من المصدرين»\(linkedMsg)" }
        // ما يتجمّع أثناء الجلب (دقائق) يُضاف في النهاية على الموجود وقتها، لا على نسخة من البداية
        var log: [JSONObject] = []
        var snaps = store.kv("profile_snap")?.object ?? [:]
        var attrsNew: JSONObject = [:]
        var news = 0
        var changed: [(id: String, base: JSONValue?, merged: [JSONObject], incoming: [JSONObject])] = []
        var added = 0, failed = 0, done = 0
        var facts: [(id: String, source: String, facts: JSONObject)] = [], diffs: [FieldDiff] = []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        func apply(_ r: FetchedWorks) {
            done += 1
            busy = "تحديث الأعمال \(done)/\(linked.count)…"
            guard r.ok else { failed += 1; return }
            guard let cur = performer(r.id) else { return }
            facts += r.facts.map { (cur.id, $0.source, $0.facts) }
            diffs += workDiffs(cur, incoming: r.works)
            // الأخبار: ما تغيّر في ملفها الرسمي منذ آخر تحديث (أول مرة = أساس للمقارنة فقط)
            if let d = r.profile {
                guard let birth = d["birth_date"]?.text, birthAgreement(cur.birth, birth) != false,
                      String(cur.birth.prefix(4)) == String(birth.prefix(4)) else { failed += 1; return }
                let snap = profileSnapshot(d, images: r.images)
                if let old = snaps[cur.id]?.object {
                    for (k, txt) in profileChanges(old: old, new: snap) { log.append(newsLogEntry(performerId: cur.id, kind: k, text: txt)); news += 1 }
                }
                snaps[cur.id] = .object(snap)
                attrsNew[cur.id] = ["t": .double(Date().timeIntervalSince1970 * 1000), "d": .object(d)]
            }
            guard !r.works.isEmpty else { return }
            let m = mergeWorks(cur.works, r.works)
            guard m.added > 0 || m.filled > 0 else { return }
            added += m.added
            if !cur.works.isEmpty, let ms = worksMilestone(before: cur.works.count, after: m.list.count) {
                log.append(newsLogEntry(performerId: cur.id, kind: .milestone, text: "وصلت إلى \(ms) عمل في مسيرتها")); news += 1
            }
            changed.append((id: cur.id, base: cur.raw["works"], merged: m.list, incoming: r.works))
        }
        await withTaskGroup(of: FetchedWorks.self) { group in
            var i = 0
            func pagesFor(_ p: Performer) -> Int { p.raw["worksAt"] == nil ? 10 : 2 }
            while i < min(4, linked.count) { let p = linked[i]; let pg = pagesFor(p); group.addTask { await AppModel.latestWorks(p, pages: pg, profile: true) }; i += 1 }
            for await r in group {
                apply(r)
                if i < linked.count { let p = linked[i]; let pg = pagesFor(p); group.addTask { await AppModel.latestWorks(p, pages: pg, profile: true) }; i += 1 }
            }
        }
        if !log.isEmpty { try? store.setKV("news_log", .array(trimNewsLog((store.kv("news_log")?.array ?? []).compactMap { $0.object } + log).map { .object($0) })) }
        try? store.setKV("profile_snap", .object(snaps))
        noteSourceFacts(facts); noteWorkDiffs(diffs)
        if !attrsNew.isEmpty { try? store.setKV("attr_cache", .object((store.kv("attr_cache")?.object ?? [:]).merging(attrsNew) { _, x in x })) }
        // على سجلها الحالي: ما قيّمته أو حذفته أو علّمته «شفته» أثناء التحديث يبقى (كانت تنحفظ نسختها القديمة فوقه)
        let updated: [Performer] = changed.compactMap { c in
            guard let cur = performer(c.id) else { return nil }
            let list = cur.raw["works"] == c.base ? c.merged : mergeWorks(cur.works, c.incoming).list
            return cur.with(["works": .array(list.map { .object($0) }), "worksAt": .int(nowMs)])
        }
        if !updated.isEmpty { save(updated, by: .source) }
        reload()
        // ما وصل شي أبدًا (بلا نت): نعيد بعد نصف ساعة بدل 6 ساعات
        let now = Date().timeIntervalSince1970
        try? store.setKV("works_at", .double(failed >= linked.count ? now - 5.5 * 3600 : now))
        WidgetBridge.publish(self)
        let fail = failed > 0 ? "، تعذّر \(failed) (الشبكة أو المفتاح)" : ""
        let nw = news > 0 ? "، \(news) خبر جديد" : ""
        return "حُدّثت \(linked.count) ممثلة: \(added == 0 ? "لا أعمال جديدة" : "\(added) عمل جديد")\(nw)\(fail)\(linkedMsg)"
    }

    // refreshPress() (أخبار الصحافة + Google News) انتقلت إلى App/NewsView.swift

    /// تحديث تلقائي عند فتح التطبيق أو العودة إليه: الأعمال كل 6 ساعات، والاكتشاف كل 12 ساعة.
    @MainActor func autoUpdate() async {
        if DemoData.enabled { return }
        let now = Date().timeIntervalSince1970
        // تحديث فوري مرة واحدة بعد هذا الإصدار: يستبدل ملصقات الأعمال الطولية بلقطات أفقية
        let imgFix = (store.kv("works_img_ver")?.number ?? 0) < 2
        if imgFix || now - (store.kv("works_at")?.number ?? 0) > 6 * 3600 {
            let m = await refreshAllWorks()
            if imgFix { try? store.setKV("works_img_ver", .double(2)) }
            if !m.contains("لا أعمال جديدة") && !m.hasPrefix("لا ممثلات") { toast = m }
        }
        if now - (store.kv("press_at")?.number ?? 0) > 30 * 60 { _ = await refreshPress() }
        if now - (store.kv("studio_at")?.number ?? 0) > 6 * 3600 { try? store.setKV("studio_at", .double(now)); await Background.refreshStudios(4) }
        await AlertCenter.shared.check(store, live: self)
        if discover.pool.isEmpty { discover.load(store) }
        if now - discover.at > 12 * 3600, (!Keychain.get(APIKeyName.stash.rawValue).isEmpty || !Keychain.get(APIKeyName.tpdb.rawValue).isEmpty), !discover.loading {
            await discover.refresh(self)
        }
        // مقاطع حسابات مفضلاتك (X وانستقرام): مرة كل ساعة على الأكثر، وكل حساب كل 6 ساعات
        _ = await refreshSocialFeed()   // الرئيسية والمقترح: كل 30 دقيقة على الأكثر
        if SocialCfg(store.kv("social_cfg")).on, now - (store.kv("social_at")?.number ?? 0) > 3600 {
            try? store.setKV("social_at", .double(now))
            let m = await refreshSocial()
            if (store.kv("social_status")?["n"]?.int ?? 0) > 0 && m.contains("مقطع جديد") { toast = "مقاطع حسابات مفضلاتك: \(m)" }
            await analyzeSocial()   // بصمات الصور (المكرر) والتعرّف بالوجه
        }
    }
}

// MARK: - آخر الأخبار
// شاشة الأخبار (NewsView) انتقلت إلى App/NewsView.swift

// MARK: - 18–21

/// 18–21 (تاريخ ميلاد كامل موثّق فقط): مرشحات الاكتشاف + من في مكتبتك. يُعاد حساب العمر في كل عرض،
/// فمن تكمل 22 تخرج تلقائيًا، والقائمة تتجدد مع كل تحديث للاكتشاف.
struct YoungView: View {
    @Environment(AppModel.self) private var model
    @State private var onlyMatch = false
    @State private var tab = 0

    var body: some View {
        let st = model.discover
        let scored = model.derived.scored.filter { $0.c.young18to21 && st.youngVerify[$0.id] != "x" }
        let shown = onlyMatch ? scored.filter { $0.match >= minTasteMatch } : scored.sorted { $0.match > $1.match }
        let mine = model.performers.filter { verifiedYoungAdult($0.birth) != nil }.sorted { $0.birth > $1.birth }
        VStack(spacing: 0) {
            WordTabs(selection: $tab, items: [(0, "مقترحات (\(shown.count))"), (1, "في مكتبتك (\(mine.count))")]).padding()
            if tab == 0 {
                ThemedList {
                    Section {
                        Toggle("تطابق 70٪ فأكثر فقط", isOn: $onlyMatch)
                        HStack {
                            Text(st.at == 0 ? "لم تُجمع المرشحات بعد" : "آخر تحديث: " + Date(timeIntervalSince1970: st.at).formatted(.relative(presentation: .named))).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                            Spacer()
                            Button { Task { await st.refresh(model) } } label: { st.loading ? AnyView(ProgressView()) : AnyView(Image(systemName: "arrow.clockwise")) }.disabled(st.loading)
                        }
                        if !st.msg.isEmpty { Text(st.msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                        Text("من StashDB: مواليد آخر 22 سنة بتاريخ ميلاد كامل، والعمر يُتحقق منه محليًا (18–21). تاريخ ناقص ⇒ لا تظهر. ويُقارن بتاريخها في ThePornDB: إن اختلف التاريخان تُستبعد.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                    ForEach(shown) { s in NavigationLink(value: Route.candidate(s.c)) { candRow(s) } }
                    if shown.isEmpty && st.at > 0 { Text(onlyMatch ? "لا مرشحات 18–21 بتطابق 70٪+ الآن — جرّب إلغاء الحد أو حدّث لاحقًا." : "لا مرشحات الآن").foregroundStyle(Theme.muted) }
                }.scrollContentBackground(.hidden)
            } else {
                List(mine) { p in NavigationLink(value: Route.performer(p.id)) { HStack { Avatar(p: p, size: 48); VStack(alignment: .leading) { Text(p.name); Text("\(verifiedYoungAdult(p.birth) ?? 0) سنة، \(p.country)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } } } }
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
                Text(s.c.name).font(Theme.font(TextSize.body, .semibold))
                Text([s.c.age.map { "\($0) سنة" } ?? "", s.c.country, s.c.careerStart.map { "منذ \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                if let w = s.why.first { Text(w).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1) }
                Text(model.discover.youngVerify[s.id] == "2" ? "العمر مؤكد من مصدرين" : "العمر من مصدر واحد").font(Theme.font(TextSize.note)).foregroundStyle(model.discover.youngVerify[s.id] == "2" ? Theme.ok : Theme.muted)
            }
            Spacer()
            Text(s.match < 0 ? "—" : "\(Int((s.match * 100).rounded()))٪").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(s.match >= minTasteMatch ? Theme.ok : Theme.muted)
        }
    }
}

