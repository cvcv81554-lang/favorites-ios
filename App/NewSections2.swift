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
                HStack { Text(br.roundName).font(Theme.display(17)); Spacer(); Text("\(br.progress.done + 1) من \(br.progress.total)").font(Theme.font(13)).foregroundStyle(Theme.muted) }
                HStack(spacing: 10) { side(x, y); side(y, x) }
                Text("اضغط على من تفضّلها").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                Spacer()
            } else if let br = b, let c = br.champion, let p = model.performer(c) {
                Spacer()
                Image(systemName: "crown.fill").font(.system(size: 40)).foregroundStyle(Theme.gold)
                PosterCard(p: p, width: 220, height: 300)
                Text("بطلة بطولة الـ\(br.size)").font(Theme.display(20))
                if br.history.count >= 2, let final = br.history.dropLast().last, final.count == 2 {
                    Text("النهائي: \(final.compactMap { model.performer($0)?.name }.joined(separator: " ضد "))").font(Theme.font(13)).foregroundStyle(Theme.muted)
                }
                Button("بطولة جديدة") { b = nil; try? model.store.setKV("bracket", .null) }.buttonStyle(.primary)
                Spacer()
            } else {
                setup
            }
        }
        .padding(Space.page).background(Theme.bg).navigationTitle("البطولة")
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
            Image(systemName: "trophy").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.muted)
            Text("بطولة بين مفضلاتك").font(Theme.display(22))
            Text("المصنفات حسب «ترتيبي» ثم تقييمك: الأولى تواجه الأخيرة. اختر من كل مواجهة حتى تبقى واحدة.").font(Theme.font(13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            WordTabs(selection: $size, items: [(8, "8"), (16, "16"), (32, "32")]).fixedSize()
            Button("ابدأ") { start() }.buttonStyle(.primary).disabled(pool.count < 4)
            if pool.count < 4 { Text("تحتاج 4 مفضلات لها صور على الأقل").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            Spacer()
        }
    }
    func start() { var x = Bracket(seeded: pool.map(\.id), size: size); if x.size < 2 { return }; x.winners = []; b = x; save() }
    func side(_ w: Performer, _ l: Performer) -> some View {
        Button { pick(w, l) } label: {
            VStack(spacing: 6) {
                PhotoView(ref: w.cover).frame(height: 330).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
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
        let ws = model.works, fav = favOnly, keys = Set(chosen.map { norm($0) })
        Computed(key: "\(model.tasteRevision)|\(fav)|\(keys.sorted().joined(separator: "|"))") { () -> (count: Int, next: [(tag: String, count: Int)], works: [FavCore.WorkGroup]) in
            let hits = worksWithTags(ws.filter { !fav || $0.who.contains(where: \.fav) }, keys)
            return (hits.count, tagCounts(hits, excluding: keys).prefix(40).map { ($0.tag, $0.count) }, keys.isEmpty ? [] : Array(hits.sorted { $0.date > $1.date }.prefix(150)))
        } content: { list($0.count, $0.next, $0.works) }
            .navigationTitle("الوسوم")
    }
    func list(_ total: Int, _ next: [(tag: String, count: Int)], _ works: [FavCore.WorkGroup]) -> some View {
        ThemedList {
            Section {
                Toggle("أعمال مفضلاتي فقط", isOn: $favOnly)
                if !chosen.isEmpty {
                    FlowLayout { ForEach(chosen, id: \.self) { t in Button { chosen.removeAll { $0 == t } } label: { Label(t, systemImage: "xmark").font(Theme.font(13)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.gold.opacity(0.2), in: Capsule()) }.buttonStyle(.plain) } }
                }
                Text(chosen.isEmpty ? "اختر وسمًا للبدء" : "\(total) عمل").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            if next.isEmpty && chosen.isEmpty { EmptyNote(icon: "tag", title: "ما فيه وسوم للحين", message: "تطلع بعد ما تحدّث الأعمال من المصدرين.") }
            if !next.isEmpty {
                PageSection(chosen.isEmpty ? "الوسوم" : "ضيّق أكثر") {
                    FlowLayout {
                        ForEach(next.indices, id: \.self) { i in
                            Button { chosen.append(next[i].tag) } label: { Text("\(next[i].tag)  \(next[i].count)").font(Theme.font(13)).padding(.horizontal, 14).frame(minHeight: 38).background(Theme.glass, in: Capsule()) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if !chosen.isEmpty { PageSection("الأعمال") { ForEach(works) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) } } } }
        }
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
    @State private var ranked: [(String, Int)] = []
    @State private var libNames = Set<String>()
    var body: some View {
        ThemedList {
            Section {
                HStack {
                    Text(followed.isEmpty ? "لا تتابع استوديوهات بعد" : "تتابع \(followed.count)").font(Theme.font(13)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { Task { await refresh() } } label: { loading ? AnyView(ProgressView()) : AnyView(Label("تحديث", systemImage: "arrow.clockwise")) }.disabled(loading || followed.isEmpty)
                }
                if !msg.isEmpty { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            }
            ForEach(followed, id: \.self) { s in
                Section {
                    let l = feed[s] ?? []
                    if l.isEmpty { Text(loading ? "…" : "لا إصدارات محمّلة — اضغط تحديث").foregroundStyle(Theme.muted) }
                    ForEach(l.indices, id: \.self) { i in releaseRow(l[i]) }
                } header: {
                    HStack { Text(s); Spacer(); Button("إلغاء المتابعة") { followed.removeAll { $0 == s }; save() }.font(Theme.font(TextSize.note)) }
                }
            }
            let sug = suggestions
            if !sug.isEmpty {
                PageSection("مقترحة من أعمال مفضلاتك") {
                    ForEach(0..<min(15, sug.count), id: \.self) { i in
                        HStack { Text(sug[i].0); Spacer(); Text("\(sug[i].1)").foregroundStyle(Theme.muted); Button("تابع") { followed.append(sug[i].0); save(); Task { await refresh() } }.buttonStyle(.quiet) }
                    }
                }
            }
        }
        .navigationTitle("استوديوهاتي")
        .task(id: model.tasteRevision) {
            let ws = model.works, ps = model.performers
            let r = await Task.detached(priority: .userInitiated) { () -> ([(String, Int)], Set<String>) in
                var c: [String: Int] = [:]
                for g in ws where !g.s.isEmpty && g.who.contains(where: { $0.fav || $0.rating >= 4 }) { c[g.s, default: 0] += 1 }
                return (c.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { ($0.key, $0.value) }, Set(ps.map { norm($0.name) }))
            }.value
            if !Task.isCancelled { ranked = r.0; libNames = r.1 }
        }
        .onAppear {
            followed = (model.store.kv("my_studios")?.array ?? []).compactMap { $0.string }
            feed = (model.store.kv("studio_feed")?.object ?? [:]).mapValues { ($0.array ?? []).compactMap { $0.object } }
        }
    }
    var suggestions: [(String, Int)] {
        let f = Set(followed.map { norm($0) })
        return ranked.filter { !f.contains(norm($0.0)) }
    }
    func releaseRow(_ w: JSONObject) -> some View {
        let names = (w["who"]?.array ?? []).compactMap { $0.string }
        let mine = names.filter { libNames.contains(norm($0)) }
        return HStack(spacing: 10) {
            PhotoView(ref: w["p"]?.text ?? "").frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(w["t"]?.text ?? "").font(Theme.font(13.5, .medium)).lineLimit(1)
                Text([w["d"]?.text ?? "", names.prefix(2).joined(separator: "، ")].facts()).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1)
                if !mine.isEmpty { Text("من مكتبتك: \(mine.joined(separator: "، "))").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1) }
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
    @AppStorage("accent") private var accent = ""
    @AppStorage("palette") private var palette = "wine"
    @State private var icon: String? = UIApplication.shared.alternateIconName
    @State private var iconMsg = ""
    let icons: [(String?, String, String)] = [(nil, "AppIcon", "الأصلية"), ("AltNotes", "AltNotes", "ملاحظات (متخفية)"), ("AltFiles", "AltFiles", "ملفات (متخفية)")]
    var body: some View {
        FormList {
            Section("أيقونة التطبيق") {
                ForEach(icons.indices, id: \.self) { i in
                    Button { setIcon(icons[i].0) } label: {
                        HStack(spacing: 12) {
                            Image(uiImage: UIImage(named: icons[i].1) ?? UIImage()).resizable().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                            Text(icons[i].2); Spacer()
                            if icon == icons[i].0 { Image(systemName: "checkmark").foregroundStyle(Theme.gold) }
                        }
                    }.buttonStyle(.plain)
                }
                Text("أيقونة محايدة لا توحي بمحتوى التطبيق على شاشتك الرئيسية. اسم التطبيق تحتها يبقى «المفضلة» (iOS لا يسمح بتغييره).").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                if !iconMsg.isEmpty { Text(iconMsg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose) }
            }
            Section("شكل التطبيق") {
                ForEach(Palette.all, id: \.id) { p in
                    Button { palette = p.id; accent = ""; apply() } label: {
                        HStack(spacing: 14) {
                            PaletteSwatch(p: p)
                            Text(p.name); Spacer()
                            if palette == p.id { Image(systemName: "checkmark").foregroundStyle(Theme.gold) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Section("لون التمييز") {
                Button { accent = ""; apply() } label: { HStack { Text("لون الشكل نفسه"); Spacer(); if accent.isEmpty { Image(systemName: "checkmark").foregroundStyle(Theme.gold) } }.contentShape(Rectangle()) }.buttonStyle(.plain)
                ForEach(Theme.accents, id: \.id) { a in
                    Button { accent = a.id; apply() } label: {
                        HStack { Circle().fill(a.color).frame(width: 22, height: 22); Text(a.name); Spacer(); if accent == a.id { Image(systemName: "checkmark").foregroundStyle(a.color) } }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.navigationTitle("المظهر")
    }
    /// الألوان محفوظة في الذاكرة: نحدّثها ثم يعيد التطبيق رسم كل شي ويرجع لهذي الشاشة.
    private func apply() { Theme.reloadAccent(); Haptic.tap(); LookStamp.shared.changed() }
    func setIcon(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons else { iconMsg = "جهازك لا يدعم تغيير الأيقونة"; return }
        UIApplication.shared.setAlternateIconName(name) { err in
            Task { @MainActor in if let err { iconMsg = err.localizedDescription } else { icon = name; iconMsg = ""; Haptic.success() } }
        }
    }
}

/// مصغّر من ألوان الشكل: خلفيته وسطحه ولونه.
struct PaletteSwatch: View {
    let p: Palette
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if p.id == "picture" { LinearGradient(colors: [Theme.hex(0x3B5F7A), Theme.hex(0x5A2A3C), Theme.hex(0x1C0D14)], startPoint: .topLeading, endPoint: .bottomTrailing) } else { Theme.hex(p.bg) }
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(Theme.text).frame(width: 26, height: 4)
                Capsule().fill(Theme.hex(p.accent)).frame(width: 14, height: 4)
            }.padding(8)
        }
        .frame(width: 64, height: 44).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        
    }
}

/// يزيد مع كل تغيير للشكل: جذر التطبيق ينرسم من جديد (الألوان قيم ثابتة في الذاكرة، مو حالة SwiftUI).
@MainActor @Observable final class LookStamp {
    static let shared = LookStamp()
    private(set) var n = 0
    func changed() { n += 1; QuickLaunch.shared.pending = "to:sec:appearance" }
}

// MARK: - «لأنك تحب…»

/// رف في الرئيسية: مرشحات يشبهن ممثلتك الأولى (تطابق 70٪+).
struct BecauseYouLikeShelf: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let b = model.derived.because {
            let a = b.anchor, l = b.items
            if !l.isEmpty {
                Shelf(title: "لأنك تحب \(a.name)") { EmptyView() } items: {
                    ForEach(l) { sc in NavigationLink(value: Route.candidate(sc.c)) { CandCard(s: sc) }.buttonStyle(PressScale()) }
                }
            }
        }
    }
}
