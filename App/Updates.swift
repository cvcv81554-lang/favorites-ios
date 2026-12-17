import SwiftUI
import FavCore

/// نتيجة جلب أحدث أعمال ممثلة من المصدرين.
struct FetchedWorks: Sendable {
    let id: String; let works: [JSONObject]; let ok: Bool
    /// ملفها الرسمي (بصيغة StashDB، مدموج من المصدرين) وعدد صورها الرسمية — للأخبار.
    var profile: JSONObject? = nil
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
        if let s = p.stashIds.first, let x = try? await StashDB.performer(s) { d = x; imgs += StashDB.images(x).count }
        if let t = p.pdbIds.first, let tp = try? await TPDB.performer(t) { let x = tpdbAsStash(tp); d = d.map { fillFrom($0, x) } ?? x; imgs += TPDB.images(tp).count }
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
            if n > 0 { linkedMsg = " · رُبطت \(n) ممثلة" }
        }
        let linked = performers.filter { p in follow.contains { $0.id == p.id } && (!p.stashIds.isEmpty || !p.pdbIds.isEmpty) }
        if linked.isEmpty { return "لا ممثلات مرتبطة بمصدر بعد — افتح ممثلة ← «تحديث من المصدرين»\(linkedMsg)" }
        var log = (store.kv("news_log")?.array ?? []).compactMap { $0.object }
        var snaps = store.kv("profile_snap")?.object ?? [:]
        var attrCache = store.kv("attr_cache")?.object ?? [:]
        var news = 0
        var changed: [Performer] = []
        var added = 0, failed = 0, done = 0
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        func apply(_ r: FetchedWorks) {
            done += 1
            busy = "تحديث الأعمال \(done)/\(linked.count)…"
            guard r.ok else { failed += 1; return }
            guard let cur = performer(r.id) else { return }
            // الأخبار: ما تغيّر في ملفها الرسمي منذ آخر تحديث (أول مرة = أساس للمقارنة فقط)
            if let d = r.profile {
                guard let birth = d["birth_date"]?.text, birthAgreement(cur.birth, birth) != false,
                      String(cur.birth.prefix(4)) == String(birth.prefix(4)) else { failed += 1; return }
                let snap = profileSnapshot(d, images: r.images)
                if let old = snaps[cur.id]?.object {
                    for (k, txt) in profileChanges(old: old, new: snap) { log.append(newsLogEntry(performerId: cur.id, kind: k, text: txt)); news += 1 }
                }
                snaps[cur.id] = .object(snap)
                attrCache[cur.id] = ["t": .double(Date().timeIntervalSince1970 * 1000), "d": .object(d)]
            }
            guard !r.works.isEmpty else { return }
            let m = mergeWorks(cur.works, r.works)
            guard m.added > 0 || m.filled > 0 else { return }
            added += m.added
            if !cur.works.isEmpty, let ms = worksMilestone(before: cur.works.count, after: m.list.count) {
                log.append(newsLogEntry(performerId: cur.id, kind: .milestone, text: "وصلت إلى \(ms) عمل في مسيرتها")); news += 1
            }
            changed.append(cur.with(["works": .array(m.list.map { .object($0) }), "worksAt": .int(nowMs)]))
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
        try? store.setKV("news_log", .array(trimNewsLog(log).map { .object($0) }))
        try? store.setKV("profile_snap", .object(snaps))
        try? store.setKV("attr_cache", .object(attrCache))
        if !changed.isEmpty { save(changed) }
        reload()
        try? store.setKV("works_at", .double(Date().timeIntervalSince1970))
        if pref("notify_release")?.bool ?? true { await Background.scheduleReleaseReminders(works) }
        WidgetBridge.publish(self)
        let fail = failed > 0 ? " · تعذّر \(failed) (الشبكة أو المفتاح)" : ""
        let nw = news > 0 ? " · \(news) خبر جديد" : ""
        return "حُدّثت \(linked.count) ممثلة: \(added == 0 ? "لا أعمال جديدة" : "\(added) عمل جديد")\(nw)\(fail)\(linkedMsg)"
    }

    /// أخبار الصحافة من خلاصات RSS الرسمية (XBIZ، AVN): ما يذكر ممثلاتك بالاسم الكامل فقط، آخر 60 يومًا، بلا تكرار.
    /// يعيد عدد الأخبار الجديدة ورسالة عن المصادر التي تعذّرت (محجوبة على شبكتك مثلًا).
    @MainActor func refreshPress() async -> (added: Int, note: String) {
        var items: [FeedItem] = []
        var failed: [String] = []
        await withTaskGroup(of: (PressSource, Data?, String).self) { g in
            for src in pressSources {
                g.addTask {
                    guard let u = URL(string: src.url) else { return (src, nil, "") }
                    var req = URLRequest(url: u, timeoutInterval: 20)
                    req.setValue("Favorites-iOS (RSS reader)", forHTTPHeaderField: "User-Agent")
                    do {
                        let (d, r) = try await URLSession.shared.data(for: req)
                        if let h = r as? HTTPURLResponse, h.statusCode >= 400 { return (src, nil, "HTTP \(h.statusCode)") }
                        return (src, d, "")
                    } catch { return (src, nil, error.localizedDescription) }
                }
            }
            for await (src, d, err) in g {
                if let d {
                    let parsed = parseFeed(d, source: src.name)
                    if parsed.isEmpty { failed.append("\(src.name) ما رجّع أخبار") }
                    items += parsed
                } else { failed.append(looksBlocked(err) ? "\(src.name) محجوب على شبكتك" : "\(src.name) لم يستجب") }
            }
        }
        let since = todayStr(Calendar.current.date(byAdding: .day, value: -60, to: Date()) ?? Date())
        var log = (store.kv("news_log")?.array ?? []).compactMap { $0.object }
        var seenKey = Set(log.filter { $0["kind"]?.string == "press" }.compactMap { e in e["p"]?.string.map { "\($0)|\(pressKey(e["txt"]?.string ?? ""))" } })
        var added = 0
        for (it, p) in matchPress(items, lib: performers, since: since) {
            let k = "\(p.id)|\(pressKey(it.title))"
            if seenKey.contains(k) { continue }
            log.append(newsLogEntry(performerId: p.id, kind: .press, text: it.title, at: it.date.isEmpty ? todayStr() : it.date,
                                    url: it.link, source: it.source, category: pressCategory(it.title)))
            seenKey.insert(k); added += 1
        }
        if added > 0 { try? store.setKV("news_log", .array(trimNewsLog(log).map { .object($0) })); tasteRevision += 1 }
        if !items.isEmpty { try? store.setKV("press_at", .double(Date().timeIntervalSince1970)) }
        try? store.setKV("press_status", .string(failed.joined(separator: " · ")))
        return (added, failed.joined(separator: " · "))
    }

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

/// أخبار ومعلومات ممثلاتك فقط (لا قوائم أعمال): اعتزال/عودة، اسم فني جديد، تغيّر المظهر، صور رسمية جديدة، مراحل المسيرة، أعياد الميلاد.
struct NewsView: View {
    @Environment(AppModel.self) private var model
    @State private var filter: NewsItem.Kind?
    @State private var msg = ""

    var body: some View {
        let log = (model.store.kv("news_log")?.array ?? []).compactMap { $0.object }
        let all = newsFeed(lib: model.performers, log: log)
        let items = filter.map { k in all.filter { $0.kind == k } } ?? all
        let today = todayStr()
        let week = todayStr(Calendar.current.date(byAdding: .day, value: -7, to: Date())!)
        List {
            Section {
                ChipRow {
                    Chip(text: "الكل", on: filter == nil) { filter = nil }
                    Chip(text: "الصحافة", on: filter == .press) { filter = .press }
                    Chip(text: "المسيرة", on: filter == .career) { filter = .career }
                    Chip(text: "الأسماء", on: filter == .name) { filter = .name }
                    Chip(text: "المظهر", on: filter == .look) { filter = .look }
                    Chip(text: "صور جديدة", on: filter == .photos) { filter = .photos }
                    Chip(text: "مراحل", on: filter == .milestone) { filter = .milestone }
                    Chip(text: "أعياد ميلاد", on: filter == .birthday) { filter = .birthday }
                }.listRowInsets(EdgeInsets())
                HStack {
                    Text(lastUpdate).font(Theme.font(12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { Task { await refreshAll() } } label: { model.worksUpdating ? AnyView(ProgressView()) : AnyView(Label("تحديث الآن", systemImage: "arrow.clockwise")) }
                        .disabled(model.worksUpdating)
                }
                if !msg.isEmpty { Text(msg).font(Theme.font(12.5)).foregroundStyle(Theme.gold) }
                if let st = model.store.kv("press_status")?.string, !st.isEmpty { Text("مصادر الأخبار: \(st) — يُعاد المحاولة تلقائيًا.").font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
            }
            section("قريبًا", items.filter { $0.date > today })
            section("اليوم", items.filter { $0.date == today })
            section("هذا الأسبوع", items.filter { $0.date < today && $0.date >= week })
            section("سابقًا", items.filter { $0.date < week })
            if items.isEmpty {
                Text("لا أخبار بعد. المصادر: خلاصات الأخبار الرسمية (XBIZ وAVN) لما يذكر ممثلاتك بالاسم الكامل، وتغيّرات ملفاتهن الرسمية في StashDB وThePornDB بين كل تحديث وآخر، وأعياد الميلاد. التحديث تلقائي كل 6 ساعات.")
                    .font(Theme.font(13)).foregroundStyle(Theme.muted)
            }
        }
        .accessibilityIdentifier("news.list")
        .scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle("آخر الأخبار")
        .task {
            guard !DemoData.enabled else { return }
            while !Task.isCancelled {
                if Date().timeIntervalSince1970 - (model.store.kv("press_at")?.number ?? 0) > 1800 {
                    let result = await model.refreshPress()
                    msg = result.added > 0 ? "وصلك تحديث جديد من الصحافة" : result.note
                }
                do { try await Task.sleep(nanoseconds: 1_800_000_000_000) } catch { break }
            }
        }
        .refreshable { await refreshAll() }
    }

    @MainActor func refreshAll() async {
        let p = await model.refreshPress()
        let w = await model.refreshAllWorks(link: true)
        msg = w + (p.added > 0 ? " · \(p.added) خبر صحفي جديد" : "")
    }

    var lastUpdate: String {
        let t = model.store.kv("works_at")?.number ?? 0
        if t == 0 { return "لم يُحدَّث بعد" }
        return "آخر تحديث: " + Date(timeIntervalSince1970: t).formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    @ViewBuilder func section(_ title: String, _ l: [NewsItem]) -> some View {
        if !l.isEmpty {
            Section(title) {
                ForEach(l.prefix(100)) { n in
                    if n.kind == .press { pressRow(n) } else { NavigationLink(value: Route.performer(n.performerId)) { row(n) } }
                }
            }
        }
    }

    func row(_ n: NewsItem) -> some View {
        HStack(spacing: 12) {
            Group { if n.image.isEmpty { Theme.surface } else { PhotoView(ref: n.image) } }
                .frame(width: 48, height: 48).clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) { Circle().fill(color(n.kind)).frame(width: 6, height: 6); Text(n.name).font(Theme.font(15, .medium)); Image(systemName: icon(n.kind)).font(.system(size: 12)).foregroundStyle(Theme.muted) }
                Text(n.text).font(Theme.font(13))
            }
        }.padding(.vertical, 2)
    }
    /// خبر صحفي: العنوان، المصدر والتاريخ والتصنيف، ورابط الخبر الأصلي (يفتح في المتصفح). ملفها بالضغط على الصورة.
    func pressRow(_ n: NewsItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            NavigationLink(value: Route.performer(n.performerId)) {
                Group { if n.image.isEmpty { Theme.surface } else { PhotoView(ref: n.image) } }.frame(width: 48, height: 48).clipShape(Circle())
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(n.name).font(Theme.font(14, .medium))
                    Text(pressCategoryNames[n.category] ?? "خبر").font(Theme.font(11)).padding(.horizontal, 6).padding(.vertical, 1).background(Theme.gold.opacity(0.18), in: Capsule())
                }
                Text(n.text).font(Theme.font(13)).environment(\.layoutDirection, .leftToRight).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Text("\(n.source) · \(n.date)").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                    Spacer()
                    if let u = URL(string: n.url), u.scheme == "https" || u.scheme == "http" { Link(destination: u) { Label("المصدر", systemImage: "arrow.up.forward.square").font(Theme.font(12)) } }
                }
            }
        }.padding(.vertical, 2)
    }

    func icon(_ k: NewsItem.Kind) -> String {
        switch k {
        case .career: return "flag.fill"
        case .name: return "character.cursor.ibeam"
        case .look: return "sparkles"
        case .photos: return "photo.on.rectangle"
        case .milestone: return "trophy.fill"
        case .birthday: return "gift.fill"
        case .info: return "info.circle.fill"
        case .press: return "newspaper.fill"
        }
    }
    func color(_ k: NewsItem.Kind) -> Color {
        switch k {
        case .career: return Theme.copper
        case .name, .info: return Theme.gold
        case .look: return Theme.rose
        case .photos: return Theme.ok
        case .milestone: return Theme.gold
        case .birthday: return Theme.rose
        case .press: return Theme.gold
        }
    }
}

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
                        Text("من StashDB: مواليد آخر 22 سنة بتاريخ ميلاد كامل، والعمر يُتحقق منه محليًا (18–21). تاريخ ناقص ⇒ لا تظهر. ويُقارن بتاريخها في ThePornDB: إن اختلف التاريخان تُستبعد.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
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
                Text(model.discover.youngVerify[s.id] == "2" ? "العمر مؤكد من مصدرين" : "العمر من مصدر واحد").font(Theme.font(11)).foregroundStyle(model.discover.youngVerify[s.id] == "2" ? Theme.ok : Theme.muted)
            }
            Spacer()
            Text(s.match < 0 ? "—" : "\(Int((s.match * 100).rounded()))٪").font(Theme.font(15, .bold)).foregroundStyle(s.match >= minTasteMatch ? Theme.ok : Theme.muted)
        }
    }
}

