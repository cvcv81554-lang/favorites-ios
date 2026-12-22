import SwiftUI
import Charts
import FavCore

/// صفحة الممثلة: صورها، معلوماتها، تقييمها ومعاييرها، «لماذا تحبها؟»، «مسيرتها»، تنبؤ التقييم، علاقاتها، وأعمالها.
struct PerformerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var editing = false
    @State private var viewer: Int?
    @State private var confirmDelete = false
    @State private var detective: [FieldConflict]?
    @State private var workFilter = 0
    @State private var counted = false
    @State private var bioOpen = false
    @State private var outside: [(String, Int)]?
    /// كل ما يحتاج حسابًا ثقيلًا (مرتبطات، تشابه، تنبؤ، مسيرة، أعمالها) — يُحسب مرة في الخلفية لا في كل رسم.
    @State private var info: ProfileInfo?
    @State private var infoRev = -1
    @State private var page = 0
    @State private var section = 0

    var body: some View {
        if let p = model.performer(id) {
            ScrollView {
                cover(p)
                VStack(alignment: .leading, spacing: 14) {
                    quickActions(p)
                    sectionBar(p)
                    switch section {
                    case 1:
                        NavigationLink(value: Route.watchPerformer(p.id)) { Label("شاهد أعمالها عبر إضافاتك", systemImage: "play.tv").font(Theme.font(14, .semibold)) }
                        if let sq = SitesQuery.forPerformer(p) { SitePerformerRow(name: sq.performers[0], aliases: p.aliases) }   // «فلانة من المواقع» (App/SitesViews.swift)
                        worksSection(p)
                    case 2:
                        careerCard(p)
                        PerformerExtraCards(p: p, mode: .career)
                        coStarsCard(p)
                        relatedCard(p)
                    case 3:
                        photosGrid(p)
                    case 4:
                        accountsCard(p)
                        NavigationLink(value: Route.social) { Label("مقاطع حساباتها في «الحسابات»", systemImage: "play.rectangle.on.rectangle").font(Theme.font(13.5, .semibold)) }
                        PerformerExtraCards(p: p, mode: .media)
                    default:
                        bioCard(p)
                        PerformerExtraCards(p: p, mode: .overview)
                        infoCard(p)
                        officialCard(p)
                        predictionCard(p)
                        ratingCards(p)
                        whyCard(p)
                        if !p.tags.isEmpty || !p.lists.isEmpty || !p.notes.isEmpty { extrasCard(p) }
                        if let d = detective { detectiveCard(d) }
                    }
                }.padding(16)
            }
            .accessibilityIdentifier("performer.screen")
            .noTopEdgeEffect()
            .onAppear { PerfProbe.shared.stop("open", as: "open_appear_ms"); DispatchQueue.main.async { PerfProbe.shared.stopOnce("open", as: "open_frame_ms") } }
            .ignoresSafeArea(edges: .top)
            .background(Theme.bg)
            .navigationTitle(p.name).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .zoomDest(id)
            .toolbar { menu(p) }
            .sheet(isPresented: $editing) { NavigationStack { EditPerformerView(existing: p) } }
            .fullScreenCover(item: Binding(get: { viewer.map { ViewerIndex(i: $0) } }, set: { viewer = $0?.i })) { v in PhotoViewer(p: p, start: v.i) }
            .confirmationDialog("حذف \(p.name)؟", isPresented: $confirmDelete, titleVisibility: .visible) { Button("حذف", role: .destructive) { model.delete(p.id); dismiss() } }
            .task(id: model.tasteRevision) { await computeInfo() }
            .onChange(of: p.photos.count) { _, n in if page >= n { page = max(0, n - 1) } }   // حذف صورة ما يترك الغلاف على صفحة فاضية
            .task {
                // عدد الزيارات (محلي على الجهاز) — بعد انتهاء حركة الفتح، فلا يُعاد رسم ما خلفها أثناء الانتقال
                if !counted {
                    counted = true
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if let cur = model.performer(id) { model.save(cur.with(["views": .int(Int64(cur.views + 1)), "lastView": .double(Date().timeIntervalSince1970 * 1000)], touch: false)) }
                }
                await refreshExtras(p)
            }
        } else { EmptyStateView(icon: "person.slash", title: "غير موجودة", message: "") }
    }

    /// الغلاف: صورها بعرض الشاشة (تمرير بينها)، يتمدد عند السحب، وعليه الاسم والتقييم والمفضلة.
    /// تُحمَّل الصورة الظاهرة وجارتاها فقط، والتمدد بتأثير مرئي (بلا إعادة ترتيب للصور مع كل إطار).
    func cover(_ p: Performer) -> some View {
        let refs = p.photos.isEmpty ? [p.thumb] : p.photos
        return ZStack(alignment: .bottom) {
            TabView(selection: $page) {
                ForEach(Array(refs.enumerated()), id: \.offset) { e in
                    Group {
                        if abs(e.offset - page) <= 1 { PhotoView(ref: e.element, smart: true) } else { Theme.surface }
                    }
                    .contentShape(Rectangle()).onTapGesture { viewer = e.offset }
                    .tag(e.offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: refs.count > 1 ? .automatic : .never))
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .global).minY
                return content.scaleEffect(y > 0 ? 1 + y / 600 : 1, anchor: .bottom)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.22), .init(color: .clear, location: 0.55),
                                   .init(color: Theme.bg.opacity(0.9), location: 0.88), .init(color: Theme.bg, location: 1)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.name).font(Theme.font(32, .bold)).foregroundStyle(.white).shadow(radius: 6)
                        if !p.aliases.isEmpty { Text(p.aliases).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                        Text([p.age.map { "\($0) سنة" } ?? "", p.country, statusLine(p), p.tier.isEmpty ? "" : "المستوى \(p.tier)"].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Theme.font(13)).foregroundStyle(Theme.gold)
                    }
                    Spacer()
                    GlassButton(icon: p.fav ? "heart.fill" : "heart", tint: p.fav ? Theme.rose : .white, label: p.fav ? "إزالة من المفضلة" : "أضف للمفضلة") { model.save(p.with(["fav": .bool(!p.fav)])) }
                }
                StarPicker(value: p.rating) { v in
                    Haptic.success()
                    model.applyRating(p, RatingChange(rating: v), source: .quick)
                }
            }.padding(.horizontal, 16).padding(.bottom, 8)
        }
        .frame(height: 600)
    }

    func quickActions(_ p: Performer) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let r = model.myRank(p.id) {
                    NavigationLink(value: Route.topList) { pill("#\(r) في ترتيبي", "list.number", Theme.gold) }.buttonStyle(.plain)
                } else {
                    Button { var l = (model.store.kv("my_rank")?.array ?? []); l.append(.string(p.id)); try? model.store.setKV("my_rank", .array(l)); Haptic.success(); model.touch() } label: { pill("أضف لترتيبي", "plus", Theme.muted) }.buttonStyle(.plain)
                }
                NavigationLink(value: Route.similar(p.id)) { pill("أشبهها", "person.2.wave.2", Theme.muted) }.buttonStyle(.plain)
                NavigationLink(value: Route.compare([p.id])) { pill("قارن", "rectangle.split.3x1", Theme.muted) }.buttonStyle(.plain)
                if p.photos.count > 1 { NavigationLink { PhotoTidyView(id: p.id).themedScreen() } label: { pill("صورها (\(p.photos.count))", "photo.stack", Theme.muted) }.buttonStyle(.plain) }
            }
        }
    }
    func pill(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label { Text(t).foregroundStyle(c == Theme.muted ? Color.primary : c) } icon: { Image(systemName: icon).foregroundStyle(c) }
            .font(Theme.font(13, .medium))
            .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    func infoCard(_ p: Performer) -> some View {
        Card {
            row("العمر", p.age.map { "\($0) سنة" } ?? (p.birth.isEmpty ? "غير معروف — غير موثّق" : p.birth))
            row("البلد", p.country)
            row("الطول", p.height.map { "\(Int($0)) سم" } ?? "")
            row("المسيرة", [p.raw["cs"]?.text ?? "", p.raw["ce"]?.text ?? ""].filter { !$0.isEmpty }.joined(separator: " – "))
            row("الأعمال", "\(p.works.count) · شاهدت \(p.watchedCount)")
            row("الصور", "\(p.photos.count)")
            row("المستوى", p.tier)
            row("المواجهات", p.raw["duels"] == nil ? "" : "\(Int(p.elo)) · \(p.raw["duels"]?.int ?? 0) مواجهة")
            row("المصادر", [p.stashIds.isEmpty ? "" : "StashDB ×\(p.stashIds.count)", p.pdbIds.isEmpty ? "" : "ThePornDB ×\(p.pdbIds.count)"].filter { !$0.isEmpty }.joined(separator: " · "))
            row("المصدر", p.raw["source"]?.text ?? "")
        }
    }
    @ViewBuilder func row(_ k: String, _ v: String) -> some View { if !v.isEmpty { HStack { Text(k).foregroundStyle(Theme.muted); Spacer(); Text(v).multilineTextAlignment(.trailing) }.font(Theme.font(14)) } }

    @ViewBuilder func predictionCard(_ p: Performer) -> some View {
        if p.rating == 0, let pr = info?.prediction {
            Card {
                HStack { Label("تقييمك المتوقع", systemImage: "wand.and.stars").font(Theme.font(15, .semibold)); Spacer(); ConfidenceBadge(value: pr.confidence) }
                HStack { Stars(value: pr.rating, size: 14); Text(String(format: "%.1f", pr.rating)).font(Theme.font(15, .bold)) }
                ForEach(pr.reasons, id: \.self) { Text("• \($0)").font(Theme.font(12.5)) }
                if !pr.missing.isEmpty { Text("ينقص: \(pr.missing.joined(separator: "، "))").font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
                Text("تنبؤ وليس حقيقة — يُقارن بتقييمك حين تقيّمها لتحسين الدقة.").font(Theme.font(11)).foregroundStyle(Theme.muted)
            }
            .onAppear { var log = PredictionLog(json: model.store.kv("intel_pred")); log.predict(p.id, pr); try? model.store.setKV("intel_pred", log.json) }
        }
    }

    @ViewBuilder func ratingCards(_ p: Performer) -> some View {
        RatingProfileCards(p: p)
        if !p.criteriaValues.isEmpty {
            Card {
                Text("المعايير").font(Theme.font(15, .semibold))
                ForEach(Performer.criteria.indices, id: \.self) { i in if let v = p.criteriaValues[Performer.criteria[i].0] { BarRow(label: Performer.criteria[i].1, value: v, max: 5) } }
            }
        }
        if !p.bodyValues.isEmpty {
            Card {
                Text("تفاصيل الجسم").font(Theme.font(15, .semibold))
                ForEach(Performer.bodyDetails.indices, id: \.self) { i in if let v = p.bodyValues[Performer.bodyDetails[i].0] { BarRow(label: Performer.bodyDetails[i].1, value: v, max: 5) } }
            }
        }
    }

    @ViewBuilder func whyCard(_ p: Performer) -> some View {
        if p.fav || p.rating >= 4, let inf = info {
            let traits = inf.traits
            let costars = inf.costarFavs
            if !traits.isEmpty || !costars.isEmpty {
                Card {
                    Text("لماذا تحبها؟").font(Theme.font(15, .semibold))
                    ForEach(Array(traits.prefix(6).enumerated()), id: \.offset) { _, t in BarRow(label: t.0, value: t.2, max: 1, text: "\(t.1)/\(inf.othersCount)") }
                    if !costars.isEmpty { Text("عملت مع مفضلاتك: " + costars.prefix(5).joined(separator: "، ")).font(Theme.font(12.5)) }
                    Text("من بيانات المصادر الموثّقة فقط — تشابه وليس سببًا مؤكدًا.").font(Theme.font(11)).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @ViewBuilder func careerCard(_ p: Performer) -> some View {
        if let c = info?.career, !c.isEmpty {
            Card {
                Text("مسيرتها").font(Theme.font(15, .semibold))
                Chart(c.years, id: \.year) { y in
                    BarMark(x: .value("السنة", String(y.year)), y: .value("الأعمال", y.count)).foregroundStyle(Theme.copper.opacity(0.6))
                    BarMark(x: .value("السنة", String(y.year)), y: .value("شاهدت", y.seen)).foregroundStyle(Theme.gold)
                }.frame(height: 140)
                Text(careerLine(c)).font(Theme.font(12.5))
                if !c.topStudios.isEmpty { Text("أكثر الاستوديوهات: " + c.topStudios.prefix(3).map { "\($0.0) (\($0.1))" }.joined(separator: "، ")).font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
            }
        }
    }
    func careerLine(_ c: Career) -> String {
        var parts: [String] = []
        if let f = c.first { parts.append("أول سنة \(f)") }
        if let pk = c.peak { parts.append("الذروة \(pk)") }
        if let t = c.trend { parts.append(t > 0.2 ? "تقييمك لها يرتفع" : t < -0.2 ? "تقييمك لها ينخفض" : "تقييمك ثابت") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder func relatedCard(_ p: Performer) -> some View {
        let rel: [(Performer, String)] = info?.related ?? []
        if !rel.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("مرتبطات بها في مكتبتك").font(Theme.font(15, .semibold))
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12) { ForEach(rel, id: \.0.id) { x in NavigationLink(value: Route.performer(x.0.id)) { MiniPerformer(p: x.0, caption: x.1) }.buttonStyle(.plain) } } }
            }
        }
    }

    @ViewBuilder func accountsCard(_ p: Performer) -> some View {
        let mine: [(String, URL)] = p.accounts.compactMap { a in accountURL(platform: a.platform, value: a.value).map { (platforms.first { $0.key == a.platform }?.label ?? a.platform, $0) } }
        let official: [(String, URL)] = (p.raw["links"]?.array ?? []).compactMap { x in
            guard let u = URL(string: x["u"]?.text ?? ""), u.scheme == "https" else { return nil }; return (x["n"]?.text ?? u.host ?? "", u)
        }
        let hosts = Set(mine.compactMap { $0.1.host })
        let acc = mine + official.filter { !hosts.contains($0.1.host ?? "") }
        if !acc.isEmpty {
            Card {
                Text("حساباتها").font(Theme.font(15, .semibold))
                FlowLayout { ForEach(acc, id: \.1) { a in Link(a.0, destination: a.1).font(Theme.font(13)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.bg, in: Capsule()) } }
            }
        }
    }

    /// ملفها الموثّق كاملًا من المصادر (ذاكرة attr_cache).
    func officialData(_ p: Performer) -> JSONObject? { model.store.kv("attr_cache")?[p.id]?["d"]?.object }
    /// سطر الحالة تحت الاسم: من تواريخ أعمالها الفعلية (+ سنة البداية الموثّقة)، لا من «بدأت» وحدها.
    func statusLine(_ p: Performer) -> String {
        let st = model.derived.today.status[p.id] ?? careerStatus(p, activeFlag: model.feats[p.id]?["active"]?.str, endYear: model.feats[p.id]?["career_end_year"]?.num.map { Int($0) })
        let start = officialData(p).flatMap { $0["career_start_year"]?.int }
        if st == .unknown { return start.map { "بدأت \($0)" } ?? "" }
        return st.label + (start.map { " · بدأت \($0)" } ?? "")
    }

    @ViewBuilder func officialCard(_ p: Performer) -> some View {
        let facts = officialData(p).map(officialFacts) ?? []
        if !facts.isEmpty {
            Card {
                Text("بياناتها الموثّقة").font(Theme.font(15, .semibold))
                ForEach(facts.indices, id: \.self) { i in row(facts[i].0, facts[i].1) }
                Text("من StashDB وThePornDB").font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
        }
    }

    @ViewBuilder func bioCard(_ p: Performer) -> some View {
        let bio = (p.raw["bio"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !bio.isEmpty {
            Card {
                Text("نبذة").font(Theme.font(15, .semibold))
                Text(bio).font(Theme.font(14)).foregroundStyle(.primary.opacity(0.9)).lineLimit(bioOpen ? nil : 5)
                if bio.count > 280 { Button(bioOpen ? "أقل" : "المزيد") { withAnimation { bioOpen.toggle() } }.font(Theme.font(13)) }
            }
        }
    }

    /// أكثر من عملت معهن: من مكتبتك (من الأعمال المشتركة) + من خارجها (ThePornDB، عند الطلب).
    @ViewBuilder func coStarsCard(_ p: Performer) -> some View {
        let inLib = info?.coStars ?? []
        if !inLib.isEmpty || !p.pdbIds.isEmpty {
            Card {
                Text("عملت معهن").font(Theme.font(15, .semibold))
                if !inLib.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(inLib.indices, id: \.self) { i in
                                NavigationLink(value: Route.performer(inLib[i].0.id)) {
                                    VStack(spacing: 4) { Avatar(p: inLib[i].0, size: 56); Text(inLib[i].0.name).font(Theme.font(12)).lineLimit(1); Text("\(inLib[i].1) عمل").font(Theme.font(12)).foregroundStyle(Theme.muted) }.frame(width: 76)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                if let others = outside {
                    if others.isEmpty { Text("لا أحد خارج مكتبتك").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                    ForEach(others.prefix(10).indices, id: \.self) { i in
                        HStack { Text(others[i].0); Spacer(); Text("\(others[i].1) عمل").foregroundStyle(Theme.muted); NavigationLink(value: Route.sources(others[i].0)) { Text("إضافة") } }.font(Theme.font(13))
                    }
                } else if let t = p.pdbIds.first {
                    Button { Task { await loadOutside(t) } } label: { Label("من خارج مكتبتك (ThePornDB)", systemImage: "person.2") }.font(Theme.font(13))
                }
            }
        }
    }
    @MainActor func loadOutside(_ pdb: String) async {
        guard let co = try? await TPDB.coStars(pdb) else { outside = []; return }
        let names = Set(model.performers.map { norm($0.name) })
        outside = co.values.filter { !names.contains(norm($0.0)) }.sorted { $0.1 > $1.1 }.map { ($0.0, $0.1) }
    }

    /// نبذتها وروابطها الرسمية — تُجلب عند فتح ملفها إن مرّ 14 يومًا (أو لم تُجلب)، ولا تغيّر «آخر تعديل».
    @MainActor func refreshExtras(_ p: Performer) async {
        guard !p.stashIds.isEmpty || !p.pdbIds.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        if let t = p.raw["linksAt"]?.number, now - t < 14 * 86400 { return }
        await model.fetchLinks(p)
    }

    func extrasCard(_ p: Performer) -> some View {
        Card {
            if !p.tags.isEmpty { FlowLayout { ForEach(p.tags, id: \.self) { t in Text("#\(t)").font(Theme.font(12.5)).padding(.horizontal, 8).padding(.vertical, 4).background(Theme.bg, in: Capsule()) } } }
            if !p.lists.isEmpty { Text("القوائم: " + p.lists.map(model.listName).joined(separator: "، ")).font(Theme.font(13)) }
            if !p.notes.isEmpty { Text(p.notes).font(Theme.font(14)) }
        }
    }

    func detectiveCard(_ d: [FieldConflict]) -> some View {
        Card {
            Text("محقق البيانات").font(Theme.font(15, .semibold))
            if d.isEmpty { Text("المصدران متفقان في الحقول المتاحة.").font(Theme.font(13)) }
            ForEach(d) { c in VStack(alignment: .leading) { Text(c.field).font(Theme.font(13, .semibold)); Text("StashDB: \(c.stash) · ThePornDB: \(c.tpdb)").font(Theme.font(12.5)).foregroundStyle(Theme.muted) } }
        }
    }

    /// تبويبات صفحتها: نظرة / أعمالها / مسيرتها / صورها / حساباتها.
    func sectionBar(_ p: Performer) -> some View {
        let tabs = ["نظرة", "أعمالها", "مسيرتها", "صورها", "حساباتها"]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tabs.indices, id: \.self) { i in
                    Button { withAnimation(.snappy) { section = i } } label: {
                        Text(i == 1 && !p.works.isEmpty ? "\(tabs[i]) \(p.works.count)" : i == 3 && !p.photos.isEmpty ? "\(tabs[i]) \(p.photos.count)" : tabs[i])
                            .font(Theme.font(13.5, section == i ? .bold : .regular)).padding(.horizontal, 14).padding(.vertical, 8)
                            .background(section == i ? Theme.gold : Theme.surface, in: Capsule()).foregroundStyle(section == i ? .black : .primary)
                    }.buttonStyle(.plain).accessibilityIdentifier("performer.tab.\(i)")
                }
            }
        }
    }

    @ViewBuilder func photosGrid(_ p: Performer) -> some View {
        if p.photos.isEmpty { Text("لا صور لها بعد — حدّثها من المصدرين من القائمة ⋯").font(Theme.font(13)).foregroundStyle(Theme.muted) }
        else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(Array(p.photos.enumerated()), id: \.offset) { i, ref in
                    Button { viewer = i } label: { PhotoView(ref: ref, smart: true).frame(height: 150).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 10)) }.buttonStyle(.plain)
                }
            }
            NavigationLink { PhotoTidyView(id: p.id).themedScreen() } label: { Label("ترتيب الصور واختيار الغلاف", systemImage: "photo.stack").font(Theme.font(13)) }
        }
    }

    @ViewBuilder func worksSection(_ p: Performer) -> some View {
        let all = info?.works ?? []
        if !all.isEmpty {
            LazyVStack(alignment: .leading, spacing: 8) {   // كسول: مئات الأعمال بصورها ما تنرسم كلها مرة وحدة
                Text("أعمالها (\(all.count))").font(Theme.font(17, .bold))
                Picker("", selection: $workFilter) { Text("الكل").tag(0); Text("لم أشاهد").tag(1); Text("قادمة").tag(2); Text("قيّمتها").tag(3); Text("بعمرها").tag(4) }.pickerStyle(.segmented)
                if workFilter == 4 {
                    let b = p.birth
                    let byAge = Dictionary(grouping: filterWorks(all)) { ageAtWork(birth: b, workDate: $0.d) ?? 0 }
                    if byAge.isEmpty { Text("يحتاج تاريخ ميلادها وتواريخ أعمالها").font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
                    ForEach(byAge.keys.sorted(), id: \.self) { a in
                        Text("عمرها \(a) · \(byAge[a]!.count) عمل").font(Theme.font(13, .bold)).foregroundStyle(Theme.gold).padding(.top, 6)
                        ForEach(byAge[a]!) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.buttonStyle(.plain) }
                    }
                } else {
                    ForEach(filterWorks(all)) { g in NavigationLink(value: Route.work(g.key)) { WorkRow(g: g) }.buttonStyle(.plain) }
                }
            }
        }
    }
    func filterWorks(_ all: [FavCore.WorkGroup]) -> [FavCore.WorkGroup] {
        switch workFilter {
        case 1: return all.filter { !$0.seen && !$0.isUpcoming() }
        case 2: return all.filter { $0.isUpcoming() }
        case 3: return all.filter { $0.r > 0 }.sorted { $0.r > $1.r }
        case 4:
            let b = model.performer(id)?.birth ?? ""
            return all.filter { ageAtWork(birth: b, workDate: $0.d) != nil }.sorted { (ageAtWork(birth: b, workDate: $0.d) ?? 0, $0.d) < (ageAtWork(birth: b, workDate: $1.d) ?? 0, $1.d) }
        default: return all
        }
    }

    func menu(_ p: Performer) -> some View {
        Menu {
            Button { editing = true } label: { Label("تعديل", systemImage: "pencil") }
            Button { Task { model.toast = await model.refreshFromSources(p) } } label: { Label("تحديث من المصدرين", systemImage: "arrow.triangle.2.circlepath") }
            NavigationLink(value: Route.link(p.id)) { Label(p.stashIds.isEmpty && p.pdbIds.isEmpty ? "ربط بمصدر" : "ربط بسجل آخر", systemImage: "link") }
            if !p.stashIds.isEmpty && !p.pdbIds.isEmpty {
                Button { Task { await runDetective(p) } } label: { Label("محقق البيانات (مقارنة المصدرين)", systemImage: "magnifyingglass.circle") }
            }
            if !p.works.isEmpty { NavigationLink(value: Route.missing(p.id)) { Label("أعمالها الناقصة في خادمك", systemImage: "rectangle.stack.badge.minus") } }
            if p.photos.count >= 2 { NavigationLink(value: Route.facesAlbum(p.id)) { Label("فحص صورها بالوجه", systemImage: "face.smiling") } }
            if !p.photos.isEmpty { NavigationLink { PhotoTidyView(id: p.id).themedScreen() } label: { Label("ترتيب الصور واختيار الغلاف", systemImage: "photo.stack") } }
            Menu("ثقة تقييمي") {
                Button("متأكد") { model.save(p.with(["rconf": 3], touch: false)) }
                Button("جزئي") { model.save(p.with(["rconf": 2], touch: false)) }
                Button("غير متأكد") { model.save(p.with(["rconf": 1], touch: false)) }
            }
            Button(role: .destructive) { confirmDelete = true } label: { Label("حذف", systemImage: "trash") }
        } label: { Image(systemName: "ellipsis.circle") }
    }

    /// يحسب البيانات الثقيلة خارج خيط الواجهة من لقطة ثابتة للمكتبة.
    @MainActor func computeInfo() async {
        let lib = model.performers, works = model.works, lists = model.lists, feats = model.feats, pid = id, rev = model.tasteRevision
        guard infoRev != rev else { return }   // رجعت من صفحة ثانية بلا تعديل
        let r = await Task.detached(priority: .userInitiated) { ProfileInfo.compute(id: pid, lib: lib, works: works, lists: lists, feats: feats) }.value
        if !Task.isCancelled { info = r; infoRev = rev }
    }

    @MainActor func runDetective(_ p: Performer) async {
        model.busy = "مقارنة المصدرين…"
        let s = try? await StashDB.performer(p.stashIds[0])
        let t = try? await TPDB.performer(p.pdbIds[0])
        model.busy = nil
        detective = dataDetective(stash: s ?? nil, tpdb: t ?? nil)
    }
}

struct ViewerIndex: Identifiable { let i: Int; var id: Int { i } }

/// نتائج صفحة الممثلة الثقيلة (تُحسب مرة لكل تغيير حقيقي في المكتبة).
struct ProfileInfo: Sendable {
    var related: [(Performer, String)] = []
    var traits: [(String, Int, Double)] = []
    var othersCount = 0
    var costarFavs: [String] = []
    var prediction: Prediction?
    var career: Career?
    var coStars: [(Performer, Int)] = []
    var works: [FavCore.WorkGroup] = []

    static func compute(id: String, lib: [Performer], works: [FavCore.WorkGroup], lists: [JSONObject], feats: [String: Features]) -> ProfileInfo {
        var o = ProfileInfo()
        guard let p = lib.first(where: { $0.id == id }) else { return o }
        let mine = works.filter { g in g.who.contains { $0.id == id } }.sorted { $0.date > $1.date }
        o.works = mine
        let byId = Dictionary(lib.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let kg = KnowledgeGraph(lib: lib, works: works, lists: lists)
        o.related = kg.related(performer: id, k: 8).compactMap { r in byId[r.0].map { ($0, r.2) } }
        if let her = feats[id] {
            let others = lib.filter { ($0.fav || $0.rating >= 4) && $0.id != id }.compactMap { feats[$0.id] }
            o.traits = sharedTraits(her, others); o.othersCount = others.count
            o.prediction = predictRating(her, samples: samples(lib, feats), excludeId: id)
        }
        o.costarFavs = Array(Set(mine.flatMap(\.who).filter { $0.id != id && $0.fav }.map(\.name)))
        o.career = careerOf(p)
        o.coStars = Array(coStarsInLibrary(id, works: mine).prefix(12))
        return o
    }
}

/// نجوم قابلة للضغط (أنصاف).
struct StarPicker: View {
    let value: Double; let onChange: (Double) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: value - Double(i) >= 1 ? "star.fill" : value - Double(i) >= 0.5 ? "star.leadinghalf.filled" : "star").font(.system(size: 20)).foregroundStyle(Theme.gold)
                    .contentTransition(.symbolEffect(.replace)).animation(.snappy, value: value)
                    .overlay(HStack(spacing: 0) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { Haptic.select(); onChange(Double(i) + 0.5) }
                        Color.clear.contentShape(Rectangle()).onTapGesture { Haptic.select(); onChange(Double(i) + 1) }
                    })
            }
        }.environment(\.layoutDirection, .leftToRight)
    }
}

/// عارض الصور: تمرير، تكبير بإصبعين، تعيين رئيسية، حذف.
struct PhotoViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let p: Performer; let start: Int
    @State private var i = 0
    @State private var scale: CGFloat = 1
    var body: some View {
        let refs = model.performer(p.id)?.photos ?? p.photos
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $i) {
                ForEach(Array(refs.enumerated()), id: \.offset) { k, ref in
                    Group { if abs(k - i) <= 1 { PhotoView(ref: ref, fit: true) } else { Color.black } }.scaleEffect(scale)
                        .gesture(MagnificationGesture().onChanged { scale = max(1, $0) }.onEnded { _ in withAnimation { scale = 1 } }).tag(k)
                }
            }.tabViewStyle(.page)
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").padding(12).background(.ultraThinMaterial, in: Circle()) }
                Spacer()
                Text("\(min(i + 1, refs.count))/\(refs.count)").font(Theme.font(13))
                Spacer()
                Menu {
                    Button("تعيينها رئيسية") { setMain(refs) }
                    Button("حذف الصورة", role: .destructive) { remove(refs) }
                } label: { Image(systemName: "ellipsis").padding(12).background(.ultraThinMaterial, in: Circle()) }
            }.padding()
        }
        .onAppear { i = start }
    }
    func setMain(_ refs: [String]) {
        guard i < refs.count, let cur = model.performer(p.id) else { return }
        var l = refs; let x = l.remove(at: i); l.insert(x, at: 0)
        model.save(cur.with(["photos": .array(l.map { .string($0) }), "thumb": .string(x)])); i = 0
    }
    func remove(_ refs: [String]) {
        guard i < refs.count, let cur = model.performer(p.id) else { return }
        var l = refs; l.remove(at: i)
        model.save(cur.with(["photos": .array(l.map { .string($0) }), "thumb": .string(l.first ?? "")])); i = max(0, i - 1)
    }
}
