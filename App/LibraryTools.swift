import SwiftUI
import FavCore

// MARK: - دمج المكرر

/// المكرر الأكيد (نفس الاسم أو نفس السجل)، ثم اللي يمكن مكرر (ميلاد، أعمال مشتركة، وجه…)، ثم الأعمال. الدمج بتأكيدك فقط، بلا فقد بيانات.
struct DuplicatesView: View {
    @Environment(AppModel.self) private var model
    @State private var confirm: [Performer]?
    @State private var works = false
    var body: some View {
        let ps = model.performers, ws = model.works, store = model.store
        Computed(key: model.revision) { RepeatsData.compute(ps, ws, store) } content: { list($0) }
        .navigationTitle("دمج المكرر")
        .confirmationDialog("دمج \(confirm?.count ?? 0) سجلات في سجل واحد؟", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("دمج") { if let g = confirm { merge(g) }; confirm = nil }
        }
    }
    func list(_ d: RepeatsData) -> some View {
        let groups = d.sure
        return ThemedList {
            Section { WordTabs(selection: $works, items: [(false, "ممثلات (\(groups.count + d.people.count))"), (true, "أعمال (\(d.works.count))")]) }.listRowBackground(Color.clear)
            if works {
                if d.works.isEmpty { Label("ما لقينا أعمال مكررة", systemImage: "checkmark.circle").foregroundStyle(Theme.ok) }
                RepeatWorksSections(pairs: d.works)
            } else {
            Section { Text("يبقى السجل الأغنى بالبيانات، وتُضاف إليه الأعمال والصور والمعرّفات والقوائم والملاحظات من البقية، ويؤخذ أعلى تقييم.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            ForEach(groups, id: \.first!.id) { g in
                Section {
                    ForEach(g) { p in
                        NavigationLink(value: Route.performer(p.id)) {
                            HStack { Avatar(p: p, size: 48)
                                VStack(alignment: .leading) {
                                    Text(p.name).font(Theme.font(TextSize.body, .semibold))
                                    Text("\(p.works.count) عمل، \(p.photos.count) صورة\(p.rating > 0 ? String(format: "، %.1f★", p.rating) : "")\(p.stashIds.isEmpty && p.pdbIds.isEmpty ? "" : "، مرتبطة")")
                                        .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                                }
                                if p.id == g[0].id { Spacer(); Text("الأساس").font(Theme.font(11, .bold)).foregroundStyle(Theme.muted) }
                            }
                        }
                    }
                    Button { confirm = g } label: { Label("دمج الـ\(g.count) في «\(g[0].name)»", systemImage: "arrow.triangle.merge") }
                }
            }
            if !d.people.isEmpty { Section { Text("يمكن نفس الممثلة").font(Theme.font(TextSize.body, .semibold)) } footer: { Text("تخمين من البيانات، وتطابق الوجه احتمال مو تأكيد. القرار لك.").font(Theme.font(TextSize.small)) } }
            RepeatPeopleSections(pairs: d.people) { confirm = $0 }
            if groups.isEmpty && d.people.isEmpty { Label("ما فيه تكرار في مكتبتك", systemImage: "checkmark.circle").foregroundStyle(Theme.ok) }
            }
        }
    }
    func merge(_ g0: [Performer]) {
        let g = g0.compactMap { model.performer($0.id) }   // السجلات الحالية لا لقطة الحساب
        guard g.count > 1 else { return }
        var base = g[0]
        for o in g.dropFirst() { guard let m = mergePerformers(base, o) else { model.toast = "تعذّر الدمج (بوابة +18)"; return }; base = m }
        if model.save(base) { SiteStore.shared.moveWho(g.dropFirst().map(\.id), to: base.id); for o in g.dropFirst() { model.delete(o.id) }; Haptic.success(); model.toast = "دُمجت في \(base.name)" }
    }
}

// MARK: - ترتيب الصور

/// ترتيب صورها بالسحب، اختيار الغلاف، وحذف ما لا تريده — دفعة واحدة.
struct PhotoTidyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var refs: [String] = []
    @State private var removed = Set<String>()
    @State private var changed = false
    var body: some View {
        ThemedList {
            Section { Text("اسحب لإعادة الترتيب • الأولى هي الغلاف • اسحب يسارًا للحذف").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            ForEach(refs, id: \.self) { r in
                HStack(spacing: 12) {
                    PhotoView(ref: r).frame(width: 78, height: 104).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    if r == refs.first { Label("الغلاف", systemImage: "star.fill").font(Theme.font(13, .bold)).foregroundStyle(Theme.gold) }
                    else { Button("اجعلها الغلاف") { refs.removeAll { $0 == r }; refs.insert(r, at: 0); changed = true; Haptic.tap() }.font(Theme.font(13)) }
                    Spacer()
                }
                .swipeActions { Button("حذف", role: .destructive) { refs.removeAll { $0 == r }; removed.insert(r); changed = true } }
            }
            .onMove { refs.move(fromOffsets: $0, toOffset: $1); changed = true }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("صورها (\(refs.count))")
        .toolbar { Button("حفظ") { save() }.disabled(!changed).font(Theme.font(TextSize.body, .semibold)) }
        .onAppear { if refs.isEmpty { refs = model.performer(id)?.photos ?? [] } }
    }
    func save() {
        guard let p = model.performer(id) else { return }
        var ch: JSONObject = ["photos": .array(refs.map { .string($0) }), "thumb": .string(refs.first ?? "")]
        if refs.first != p.cover { ch["coverBy"] = "me"; ch["coverWas"] = .null }   // اختاره بنفسه: «أفضل غلاف» ما يغيّره
        if model.save(p.with(ch)) { Haptic.success(); model.toast = "حُفظ ترتيب الصور"; dismiss() }
    }
}

// MARK: - إضافة مرشحة (مشتركة بين صفحتها والمراجعة بالسحب)

extension AppModel {
    /// يضيف مرشحة من الاكتشاف لمكتبتك (بوابة +18 أولًا)، يتعلّم من الإضافة، ثم يجلب سجلاتها من المصدرين.
    @MainActor func addCandidate(_ c: RecCand, feats f: Features) async -> String {
        guard c.adult else { return "رُفضت: العمر غير موثّق أو أقل من 18" }
        if performers.contains(where: { norm($0.name) == norm(c.name) }) { return "موجودة في مكتبتك" }
        let id = "p-" + UUID().uuidString.lowercased()
        var r: JSONObject = ["id": .string(id), "name": .string(c.name), "birth": .string(c.birth), "country": .string(c.country), "fav": true,
                             "source": .string("\(c.id.hasPrefix("tp:") ? "ThePornDB" : "StashDB") (اقتراح ذكي)"), "added": .double(Date().timeIntervalSince1970 * 1000),
                             "notes": .string("تمت الإضافة بناءً على اقتراح ذكي (\(c.reasons.first ?? ""))")]
        if c.id.hasPrefix("tp:") { r["pdbId"] = .string(String(c.id.dropFirst(3))) } else { r["stashId"] = .string(c.id) }
        r["origin"] = "suggest"   // مراجعة البيانات: تطلع في «انضافت من الاقتراحات» لين تقيّمها أو تشوف لها شي
        if !c.image.isEmpty {
            r["photos"] = [.string(c.image)]; r["thumb"] = .string(c.image)
            r["photoSrc"] = [c.image: .string(c.id.hasPrefix("tp:") ? "t:" + c.id.dropFirst(3) : "s:" + c.id)]
        }
        guard save(Performer(r)) else { return "رُفضت" }
        discover.feedback = learn(discover.feedback, f, 0.3); discover.persist(store)
        guard let p = performer(id) else { return "أُضيفت" }
        return await refreshFromSources(p)
    }
    /// «ليست ذوقي»: إخفاء + تعلّم عكسي.
    @MainActor func rejectCandidate(_ c: RecCand, feats f: Features) {
        setIgnored(Ignored.suggestion(c.id), true, title: c.name)   // تطلع في «اللي ما يُقترح عليك» وتوصل للتلفزيون
        discover.hidden.insert(c.id); discover.feedback = learn(discover.feedback, f, -0.3); discover.persist(store)
    }
}

// MARK: - فلاتر الاكتشاف

struct DiscoverFilter: Equatable {
    var minMatch = 0.0
    var ageMin = 18.0
    var ageMax = 60.0
    var heightMin = 140.0
    var heightMax = 195.0
    var hair = Set<String>()
    var countries = Set<String>()
    var careerFrom = 0
    var isDefault: Bool { self == DiscoverFilter() }

    init() {}
    init(_ j: JSONValue?) {
        minMatch = min(0.98, max(0, j?["m"]?.number ?? 0)); ageMin = j?["a0"]?.number ?? 18; ageMax = j?["a1"]?.number ?? 60
        heightMin = j?["h0"]?.number ?? 140; heightMax = j?["h1"]?.number ?? 195
        hair = Set((j?["hair"]?.array ?? []).compactMap { $0.string }); countries = Set((j?["cc"]?.array ?? []).compactMap { $0.string })
        careerFrom = j?["cf"]?.int ?? 0
    }
    var json: JSONValue {
        ["m": .double(minMatch), "a0": .double(ageMin), "a1": .double(ageMax), "h0": .double(heightMin), "h1": .double(heightMax),
         "hair": .array(hair.sorted().map { .string($0) }), "cc": .array(countries.sorted().map { .string($0) }), "cf": .int(Int64(careerFrom))]
    }
    /// يطابق؟ البيانات الناقصة لا تُسقط المرشحة إلا إن اخترت قيمة محددة لها.
    func accepts(_ s: Scored, _ f: Features) -> Bool {
        guard s.c.adult, minMatch == 0 || s.match >= minMatch else { return false }
        if let a = s.c.age, Double(a) < ageMin || Double(a) > ageMax { return false }
        if let h = f["height"]?.num, h < heightMin || h > heightMax { return false }
        if !hair.isEmpty { guard let v = f["hair_color"]?.str, hair.contains(v) else { return false } }
        if !countries.isEmpty { guard countries.contains(s.c.country.uppercased()) else { return false } }
        if careerFrom > 0 { guard let cs = s.c.careerStart, cs >= careerFrom else { return false } }
        return true
    }
}

struct DiscoverFilterView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var f = DiscoverFilter()
    let countries: [String]
    var body: some View {
        Form {
            Section("نسبة التطابق") {
                Slider(value: $f.minMatch, in: 0...0.98, step: 0.01) { Text("التطابق") }
                Text(f.minMatch == 0 ? "كل الترشيحات" : "\(Int((f.minMatch * 100).rounded()))٪ فأكثر").foregroundStyle(Theme.muted)
            }
            Section("العمر: \(Int(f.ageMin))–\(Int(f.ageMax))") {
                Slider(value: $f.ageMin, in: 18...60, step: 1) { Text("من") }
                Slider(value: $f.ageMax, in: 18...60, step: 1) { Text("إلى") }
            }
            Section("الطول: \(Int(f.heightMin))–\(Int(f.heightMax)) سم") {
                Slider(value: $f.heightMin, in: 140...195, step: 1) { Text("من") }
                Slider(value: $f.heightMax, in: 140...195, step: 1) { Text("إلى") }
            }
            Section("الشعر") {
                ForEach(["BLONDE", "BRUNETTE", "BLACK", "RED", "AUBURN"], id: \.self) { h in
                    Toggle(attrLabel("hair_color", h), isOn: Binding(get: { f.hair.contains(h) }, set: { if $0 { f.hair.insert(h) } else { f.hair.remove(h) } }))
                }
            }
            Section("البلد") {
                ForEach(countries.prefix(25), id: \.self) { c in
                    Toggle(c, isOn: Binding(get: { f.countries.contains(c) }, set: { if $0 { f.countries.insert(c) } else { f.countries.remove(c) } }))
                }
            }
            Section("بدأت مسيرتها من") {
                Picker("السنة", selection: $f.careerFrom) { Text("أي سنة").tag(0); ForEach((2010...Calendar.current.component(.year, from: Date())).reversed(), id: \.self) { Text(String($0)).tag($0) } }
            }
            Section { Button("إعادة الضبط") { f = DiscoverFilter() } }
        }
        .navigationTitle("فلاتر الاكتشاف")
        .toolbar { Button("تطبيق") { if f.ageMin > f.ageMax { let t = f.ageMin; f.ageMin = f.ageMax; f.ageMax = t }; if f.heightMin > f.heightMax { let t = f.heightMin; f.heightMin = f.heightMax; f.heightMax = t }; try? model.store.setKV("disc_filter", f.json); dismiss() }.font(Theme.font(TextSize.body, .semibold)) }
        .onAppear { f = DiscoverFilter(model.store.kv("disc_filter")) }
    }
}

// MARK: - مراجعة بالسحب

/// مرشحة واحدة في كل مرة: يمين = إضافة، يسار = ليست ذوقي، أعلى = لاحقًا. كل سحبة تعلّم التحليل فورًا.
struct SwipeDiscoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let items: [Scored]
    @State private var i = 0
    @State private var drag: CGSize = .zero
    @State private var added = 0
    @State private var leaving = false
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if i < items.count {
                VStack(spacing: 16) {
                    HStack { Button { dismiss() } label: { Image(systemName: "xmark").padding(10).background(.ultraThinMaterial, in: Circle()) }; Spacer(); Text("\(i + 1) من \(items.count)").font(Theme.font(13)).foregroundStyle(Theme.muted); Spacer(); Text("أضفت \(added)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                    ZStack {
                        if i + 1 < items.count { card(items[i + 1]).scaleEffect(0.94).opacity(0.6) }
                        card(items[i])
                            .offset(drag).rotationEffect(.degrees(Double(drag.width) / 22))
                            .overlay(alignment: .top) { stamp }
                            .gesture(DragGesture().onChanged { drag = $0.translation }.onEnded { v in decide(v.translation) })
                    }
                    HStack(spacing: 26) {
                        circle("xmark", Theme.rose) { decide(CGSize(width: -500, height: 0)) }
                        circle("bookmark.fill", Theme.gold) { decide(CGSize(width: 0, height: -500)) }
                        circle("heart.fill", Theme.ok) { decide(CGSize(width: 500, height: 0)) }
                    }
                }.padding(Space.page)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(Theme.gold)
                    Text("انتهت المرشحات").font(Theme.display(20))
                    Text("أضفت \(added)، وتعلّمت من كل اختيار").foregroundStyle(Theme.muted)
                    Button("تم") { dismiss() }.buttonStyle(.primary)
                }
            }
        }
    }
    @ViewBuilder var stamp: some View {
        if drag.width > 60 { Text("إضافة").stampStyle(Theme.ok) }
        else if drag.width < -60 { Text("ليست ذوقي").stampStyle(Theme.rose) }
        else if drag.height < -60 { Text("لاحقًا").stampStyle(Theme.gold) }
    }
    func card(_ s: Scored) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group { if s.c.image.isEmpty { Theme.surface } else { PhotoView(ref: s.c.image) } }
            LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 5) {
                HStack { Text(s.c.name).font(Theme.display(28)).lineLimit(2).minimumScaleFactor(0.7); Spacer(); Text("\(Int((s.match * 100).rounded()))٪").font(Theme.display(20)).foregroundStyle(Theme.muted) }
                Text([s.c.age.map { "\($0) سنة" } ?? "", s.c.country, s.c.careerStart.map { "منذ \($0)" } ?? ""].facts()).font(Theme.font(13)).foregroundStyle(.white.opacity(0.8))
                ForEach(s.why.prefix(3), id: \.self) { Text($0).font(Theme.font(TextSize.note)).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
            }.padding(18).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity).frame(height: 540)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    func circle(_ icon: String, _ c: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: icon).font(.system(size: 24, weight: .bold)).foregroundStyle(c).frame(width: 64, height: 64).background(Theme.surface, in: Circle()) }
    }
    func decide(_ t: CGSize) {
        guard i < items.count, !leaving else { return }   // ضغطة ثانية أثناء الحركة كانت تكرر القرار وتتخطى اللي بعدها
        let s = items[i]
        let f = model.discover.candFeats[s.id] ?? [:]
        if t.width > 110 {
            Haptic.success(); added += 1
            Task { model.toast = await model.addCandidate(s.c, feats: f) }
        } else if t.width < -110 {
            Haptic.tap(); model.rejectCandidate(s.c, feats: f)
        } else if t.height < -110 {
            Haptic.soft(); model.discover.saved.insert(s.id); model.discover.persist(model.store)
        } else { withAnimation(.spring) { drag = .zero }; return }
        leaving = true
        withAnimation(.easeOut(duration: 0.25)) { drag = CGSize(width: t.width * 2, height: t.height * 2) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { drag = .zero; i += 1; leaving = false }
    }
}

private extension Text {
    func stampStyle(_ c: Color) -> some View {
        self.font(Theme.display(22)).foregroundStyle(c).padding(.horizontal, 14).padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(c, lineWidth: 3)).rotationEffect(.degrees(-10)).padding(.top, 40)
    }
}
