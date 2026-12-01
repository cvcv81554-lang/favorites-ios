import SwiftUI
import FavCore

// MARK: - البطولة

/// بطولة إقصائية بين مفضلاتك (8/16/32): تختار من كل مواجهة حتى تبقى البطلة. الفائزة تأخذ نقاط Elo أيضًا.
struct BracketView: View {
    @Environment(AppModel.self) private var model
    @State private var b: Bracket?
    @State private var size = 16
    var body: some View {
        VStack(spacing: 14) {
            if let br = b, let m = br.match, let x = model.performer(m.0), let y = model.performer(m.1) {
                HStack { Text(br.roundName).font(Theme.font(17, .semibold)); Spacer(); Text("\(br.progress.done + 1) من \(br.progress.total)").font(Theme.font(13)).foregroundStyle(Theme.muted) }
                HStack(spacing: 10) { side(x, y); side(y, x) }
                Text("اضغط على من تفضّلها").font(Theme.font(12)).foregroundStyle(Theme.muted)
                Spacer()
            } else if let br = b, let c = br.champion, let p = model.performer(c) {
                Spacer()
                Image(systemName: "crown.fill").font(.system(size: 40)).foregroundStyle(Theme.gold)
                PosterCard(p: p, width: 220, height: 300)
                Text("بطلة بطولة الـ\(br.size)").font(Theme.font(20, .semibold))
                if br.history.count >= 2, let final = br.history.dropLast().last, final.count == 2 {
                    Text("النهائي: \(final.compactMap { model.performer($0)?.name }.joined(separator: " ضد "))").font(Theme.font(13)).foregroundStyle(Theme.muted)
                }
                Button("بطولة جديدة") { b = nil; try? model.store.setKV("bracket", .null) }.buttonStyle(.borderedProminent)
                Spacer()
            } else {
                setup
            }
        }
        .padding(16).background(Theme.bg).navigationTitle("البطولة")
        .onAppear { if b == nil { b = Bracket(json: model.store.kv("bracket")) } }
    }
    var pool: [Performer] {
        let rank = (model.store.kv("my_rank")?.array ?? []).compactMap { $0.string }
        let r = Dictionary(rank.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return model.performers.filter { ($0.fav || $0.rating >= 4) && !$0.cover.isEmpty }
            .sorted { (r[$0.id] ?? 9999, -$0.rating, -$0.elo) < (r[$1.id] ?? 9999, -$1.rating, -$1.elo) }
    }
    var setup: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "trophy").font(.system(size: 44)).foregroundStyle(Theme.gold)
            Text("بطولة بين مفضلاتك").font(Theme.font(22, .semibold))
            Text("المصنفات حسب «ترتيبي» ثم تقييمك: الأولى تواجه الأخيرة. اختر من كل مواجهة حتى تبقى واحدة.").font(Theme.font(13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Picker("الحجم", selection: $size) { Text("8").tag(8); Text("16").tag(16); Text("32").tag(32) }.pickerStyle(.segmented)
            Button("ابدأ") { start() }.buttonStyle(.borderedProminent).disabled(pool.count < 4)
            if pool.count < 4 { Text("تحتاج 4 مفضلات لها صور على الأقل").font(Theme.font(12)).foregroundStyle(Theme.muted) }
            Spacer()
        }
    }
    func start() { var x = Bracket(seeded: pool.map(\.id), size: size); if x.size < 2 { return }; x.winners = []; b = x; save() }
    func side(_ w: Performer, _ l: Performer) -> some View {
        Button { pick(w, l) } label: {
            VStack(spacing: 6) {
                PhotoView(ref: w.cover).frame(height: 330).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 16))
                Text(w.name).font(Theme.font(15, .medium)).lineLimit(1)
                if w.rating > 0 { Stars(value: w.rating, size: 10) }
            }
        }.buttonStyle(.plain)
    }
    func pick(_ w: Performer, _ l: Performer) {
        Haptic.tap()
        let (nw, nl) = eloUpdate(winner: w.elo, loser: l.elo)
        model.save([w.with(["elo": .double(nw), "duels": .int(Int64(duelsOf(w) + 1)), "dw": .int(Int64((w.raw["dw"]?.int ?? 0) + 1))]),
                    l.with(["elo": .double(nl), "duels": .int(Int64(duelsOf(l) + 1))])])
        withAnimation(.easeOut(duration: 0.2)) { b?.pick(w.id) }
        if b?.champion != nil { Haptic.success() }
        save()
    }
    func save() { try? model.store.setKV("bracket", b?.json ?? .null) }
}

// MARK: - تصفح بالوسوم

/// تصفح أعمالك بالوسوم: اختر وسمًا ثم ضيّق بوسم آخر… والقائمة تتحدث فورًا.
struct TagsBrowseView: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: [String] = []
    @State private var favOnly = false
    var body: some View {
        let keys = Set(chosen.map { norm($0) })
        let base = model.works.filter { !favOnly || $0.who.contains(where: \.fav) }
        let hits = worksWithTags(base, keys)
        let next = Array(tagCounts(hits, excluding: keys).prefix(40))
        List {
            Section {
                Toggle("أعمال مفضلاتي فقط", isOn: $favOnly)
                if !chosen.isEmpty {
                    FlowLayout { ForEach(chosen, id: \.self) { t in Button { chosen.removeAll { $0 == t } } label: { Label(t, systemImage: "xmark").font(Theme.font(13)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.gold.opacity(0.2), in: Capsule()) }.buttonStyle(.plain) } }
                }
                Text(chosen.isEmpty ? "اختر وسمًا للبدء" : "\(hits.count) عمل").font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            if !next.isEmpty {
                Section(chosen.isEmpty ? "الوسوم" : "ضيّق أكثر") {
                    FlowLayout {
                        ForEach(next.indices, id: \.self) { i in
                            Button { chosen.append(next[i].tag) } label: { Text("\(next[i].tag)  \(next[i].count)").font(Theme.font(13)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.surface, in: Capsule()).overlay(Capsule().stroke(Theme.line)) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if !chosen.isEmpty { Section("الأعمال") { ForEach(hits.sorted { $0.date > $1.date }.prefix(150)) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } } } }
        }
        .navigationTitle("الوسوم")
    }
}

// MARK: - استوديوهاتي

/// استوديوهات تتابعها + أحدث إصداراتها من StashDB (معلومات فقط). المقترح: الأكثر تكرارًا في أعمال مفضلاتك.
struct MyStudiosView: View {
    @Environment(AppModel.self) private var model
    @State private var followed: [String] = []
    @State private var feed: [String: [JSONObject]] = [:]
    @State private var loading = false
    @State private var msg = ""
    var body: some View {
        List {
            Section {
                HStack {
                    Text(followed.isEmpty ? "لا تتابع استوديوهات بعد" : "تتابع \(followed.count)").font(Theme.font(13)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { Task { await refresh() } } label: { loading ? AnyView(ProgressView()) : AnyView(Label("تحديث", systemImage: "arrow.clockwise")) }.disabled(loading || followed.isEmpty)
                }
                if !msg.isEmpty { Text(msg).font(Theme.font(12)).foregroundStyle(Theme.muted) }
            }
            ForEach(followed, id: \.self) { s in
                Section {
                    let l = feed[s] ?? []
                    if l.isEmpty { Text(loading ? "…" : "لا إصدارات محمّلة — اضغط تحديث").foregroundStyle(Theme.muted) }
                    ForEach(l.indices, id: \.self) { i in releaseRow(l[i]) }
                } header: {
                    HStack { Text(s); Spacer(); Button("إلغاء المتابعة") { followed.removeAll { $0 == s }; save() }.font(Theme.font(12)) }
                }
            }
            let sug = suggestions
            if !sug.isEmpty {
                Section("مقترحة من أعمال مفضلاتك") {
                    ForEach(0..<min(15, sug.count), id: \.self) { i in
                        HStack { Text(sug[i].0); Spacer(); Text("\(sug[i].1)").foregroundStyle(Theme.muted); Button("تابع") { followed.append(sug[i].0); save(); Task { await refresh() } }.buttonStyle(.bordered) }
                    }
                }
            }
        }
        .navigationTitle("استوديوهاتي")
        .onAppear {
            followed = (model.store.kv("my_studios")?.array ?? []).compactMap { $0.string }
            feed = (model.store.kv("studio_feed")?.object ?? [:]).mapValues { ($0.array ?? []).compactMap { $0.object } }
        }
    }
    var suggestions: [(String, Int)] {
        var c: [String: Int] = [:]
        for g in model.works where !g.s.isEmpty && g.who.contains(where: { $0.fav || $0.rating >= 4 }) { c[g.s, default: 0] += 1 }
        let f = Set(followed.map { norm($0) })
        return c.filter { !f.contains(norm($0.key)) }.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }
    func releaseRow(_ w: JSONObject) -> some View {
        let names = (w["who"]?.array ?? []).compactMap { $0.string }
        let mine = names.filter { n in model.performers.contains { norm($0.name) == norm(n) } }
        return HStack(spacing: 10) {
            PhotoView(ref: w["p"]?.text ?? "").frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(w["t"]?.text ?? "").font(Theme.font(13.5, .medium)).lineLimit(1)
                Text([w["d"]?.text ?? "", names.prefix(2).joined(separator: "، ")].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(1)
                if !mine.isEmpty { Text("من مكتبتك: \(mine.joined(separator: "، "))").font(Theme.font(12)).foregroundStyle(Theme.gold).lineLimit(1) }
            }
        }
    }
    func save() { try? model.store.setKV("my_studios", .array(followed.map { .string($0) })) }
    @MainActor func refresh() async {
        loading = true; defer { loading = false }
        var fails = 0
        for s in followed {
            msg = "\(s)…"
            if let r = try? await StashDB.studioLatest(s) { feed[s] = r.works } else { fails += 1 }
        }
        try? model.store.setKV("studio_feed", .object(feed.mapValues { .array($0.map { .object($0) }) }))
        msg = fails > 0 ? "تعذّر \(fails) (تحقق من مفتاح StashDB)" : ""
    }
}

// MARK: - المظهر

/// لون التمييز الوحيد في التطبيق (يُطبَّق فورًا على ما يُرسم بعده، وكاملًا بعد إعادة الفتح).
struct AppearanceView: View {
    @AppStorage("accent") private var accent = "gold"
    @State private var icon: String? = UIApplication.shared.alternateIconName
    @State private var iconMsg = ""
    let icons: [(String?, String, String)] = [(nil, "AppIcon", "الأصلية"), ("AltNotes", "AltNotes", "ملاحظات (متخفية)"), ("AltFiles", "AltFiles", "ملفات (متخفية)")]
    var body: some View {
        List {
            Section("أيقونة التطبيق") {
                ForEach(icons.indices, id: \.self) { i in
                    Button { setIcon(icons[i].0) } label: {
                        HStack(spacing: 12) {
                            Image(uiImage: UIImage(named: icons[i].1) ?? UIImage()).resizable().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
                            Text(icons[i].2); Spacer()
                            if icon == icons[i].0 { Image(systemName: "checkmark").foregroundStyle(Theme.gold) }
                        }
                    }.buttonStyle(.plain)
                }
                Text("أيقونة محايدة لا توحي بمحتوى التطبيق على شاشتك الرئيسية. اسم التطبيق تحتها يبقى «المفضلة» (iOS لا يسمح بتغييره).").font(Theme.font(12)).foregroundStyle(Theme.muted)
                if !iconMsg.isEmpty { Text(iconMsg).font(Theme.font(12)).foregroundStyle(Theme.rose) }
            }
            Section("لون التمييز") {
                ForEach(Theme.accents, id: \.id) { a in
                    Button { accent = a.id; Haptic.tap() } label: {
                        HStack { Circle().fill(a.color).frame(width: 22, height: 22); Text(a.name); Spacer(); if accent == a.id { Image(systemName: "checkmark").foregroundStyle(a.color) } }
                    }.buttonStyle(.plain)
                }
            }
            Section { Text("لون واحد يميّز تقييمك وترتيبك والزر الرئيسي، والباقي رمادي هادئ لتبقى الصور هي البطلة.").font(Theme.font(12)).foregroundStyle(Theme.muted) }
        }.navigationTitle("المظهر")
    }
    func setIcon(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons else { iconMsg = "جهازك لا يدعم تغيير الأيقونة"; return }
        UIApplication.shared.setAlternateIconName(name) { err in
            Task { @MainActor in if let err { iconMsg = err.localizedDescription } else { icon = name; iconMsg = ""; Haptic.success() } }
        }
    }
}

// MARK: - «لأنك تحب…»

/// رف في الرئيسية: مرشحات يشبهن ممثلتك الأولى (تطابق 70٪+).
struct BecauseYouLikeShelf: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let rank = (model.store.kv("my_rank")?.array ?? []).compactMap { $0.string }
        let anchor = rank.lazy.compactMap { model.performer($0) }.first { model.feats[$0.id] != nil }
            ?? model.performers.filter { model.feats[$0.id] != nil }.max { $0.rating < $1.rating }
        if let a = anchor, let f = model.feats[a.id] {
            let st = model.discover
            let names = Set(model.performers.map { norm($0.name) })
            let cands = st.pool.filter { $0.adult && !st.hidden.contains($0.id) && !names.contains(norm($0.name)) }.compactMap { c in st.candFeats[c.id].map { (c, $0) } }
            let l = mostSimilar(to: f, among: cands, limit: 12)
            if !l.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("لأنك تحب \(a.name)").font(Theme.font(19, .semibold)).padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(l.indices, id: \.self) { i in
                                NavigationLink(value: Route.candidate(l[i].0)) {
                                    CandCard(s: Scored(c: l[i].0, score: l[i].1.match, confidence: 0.7, why: l[i].1.same, diff: l[i].1.different, match: l[i].1.match))
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 16)
                    }
                }
            }
        }
    }
}
