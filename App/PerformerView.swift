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
    @State private var ageThen = AgeThen.any
    @State private var counted = false
    @State private var bioOpen = false
    @State private var outside: [(String, Int)]?
    /// كل ما يحتاج حسابًا ثقيلًا (مرتبطات، تشابه، تنبؤ، مسيرة، أعمالها) — يُحسب مرة في الخلفية لا في كل رسم.
    @State private var info: ProfileInfo?
    @State private var infoRev = -1
    @State private var page = 0
    @State private var section = 1
    /// الغلاف عدّى تحت العنوان: ينحط خلفه لون الخلفية.
    @State private var pastCover = false

    var body: some View {
        if let p = model.performer(id) {
            ScrollView {
                cover(p)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 250 } action: { pastCover = $0 }
                VStack(alignment: .leading, spacing: Space.xl) {
                    numbersStrip(p)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        mainButtons(p)
                        quickActions(p)
                    }
                    if let d = detective { detectiveCard(d) }
                    sectionBar(p)
                    tabContent(p)
                }.padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.section)
            }
            .accessibilityIdentifier("performer.screen")
            .noTopEdgeEffect()
            .onAppear { PerfProbe.shared.stop("open", as: "open_appear_ms"); DispatchQueue.main.async { PerfProbe.shared.stopOnce("open", as: "open_frame_ms") } }
            .ignoresSafeArea(edges: .top)
            .solidTopBar(pastCover)
            .pageTint(p.cover)
            .navigationTitle(p.name).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .zoomDest(id)
            .toolbar {
                // الاسم مكتوب على الغلاف؛ يطلع في الشريط بعد ما يعدي
                ToolbarItem(placement: .principal) { Text(p.name).font(Theme.display(17)).foregroundStyle(Theme.text).lineLimit(1).opacity(pastCover ? 1 : 0).accessibilityHidden(!pastCover) }
                ToolbarItem(placement: .topBarTrailing) { menu(p) }
            }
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
                    if let cur = model.performer(id) { model.save(cur.with(["views": .int(Int64(cur.views + 1)), "lastView": .double(Date().timeIntervalSince1970 * 1000)], touch: false), by: nil) }
                }
                await refreshExtras(p)
            }
        } else { EmptyStateView(icon: "person.slash", title: "غير موجودة", message: "") }
    }

    /// محتوى التبويب المختار (الأرقام ثابتة لكل تبويب).
    @ViewBuilder func tabContent(_ p: Performer) -> some View {
        switch section {
        case 1:
            if let sq = SitesQuery.forPerformer(p) { SitePerformerRow(name: sq.performers[0], aliases: p.aliases) }   // «فلانة من المواقع» (App/SitesViews.swift)
            worksShelf(p)
            worksSection(p)
        case 2:
            VStack(alignment: .leading, spacing: Space.section) {
                careerCard(p)
                PerformerExtraCards(p: p, mode: .career)
                coStarsCard(p)
                relatedCard(p)
            }
        case 3:
            photosGrid(p)
        case 4:
            VStack(alignment: .leading, spacing: Space.section) {
                accountsCard(p)
                NavigationLink(value: Route.social) { LinkChip(text: "مقاطع حساباتها في «الحسابات»", icon: "play.rectangle.on.rectangle") }.buttonStyle(PressScale())
                PerformerExtraCards(p: p, mode: .media)
            }
        default:
            // «عنها»: كل رقم ومعلومة مرة وحدة، ثم تقييمها ونبذتها
            VStack(alignment: .leading, spacing: Space.section) {
                factsCard(p)
                PerformerPulseCard(p: p)
                predictionCard(p)
                ratingCards(p)
                whyCard(p)
                bioCard(p)
                if !p.tags.isEmpty || !p.lists.isEmpty || !p.notes.isEmpty { extrasCard(p) }
            }
        }
    }

    /// الأرقام الأهم من الحافة للحافة.
    func numbersStrip(_ p: Performer) -> some View {
        let n = info?.numbers
        var items: [(String, String)] = [(p.age.map(String.init) ?? "—", "سنة")]
        if let h = p.height { items.append(("\(Int(h))", "سم")) } else if let h = heightFact(p) { items.append((h, "سم")) }
        let seen = (n?.seen ?? p.watchedCount) + (info?.fromSites ?? 0)
        items += [("\(n?.total ?? p.works.count)", "عمل"), ("\(seen)", "شفتها")]
        if let y = startYear(p) { items.append((y, "البداية")) }
        return StatStrip(items)
    }
    private func heightFact(_ p: Performer) -> String? {
        guard let v = officialData(p).map(officialFacts)?.first(where: { $0.0 == "الطول" })?.1 else { return nil }
        let digits = v.filter(\.isNumber)
        return digits.isEmpty ? nil : String(digits.prefix(3))
    }
    private func startYear(_ p: Performer) -> String? {
        let own = p.raw["cs"]?.text ?? ""
        if !own.isEmpty { return String(own.prefix(4)) }
        if let y = info?.career?.first { return "\(y)" }
        return nil
    }

    func mainButtons(_ p: Performer) -> some View {
        HStack(spacing: Space.s) {
            NavigationLink(value: Route.watchPerformer(p.id)) {
                HStack(spacing: Space.s) { Image(systemName: "play.fill").accessibilityHidden(true); Text("شغّل أعمالها").lineLimit(1).minimumScaleFactor(0.8) }
                    .font(Theme.font(16, .semibold)).foregroundStyle(Theme.onPrimary).frame(maxWidth: .infinity, minHeight: 50).background(Theme.primary, in: Capsule())
            }.buttonStyle(PressScale()).accessibilityIdentifier("performer.play")
            NavigationLink(value: Route.rate(p.id)) { QuietLabel(text: p.ratedCriteriaCount > 0 ? "عدّل تقييمها" : "قيّمها") }.buttonStyle(PressScale())
        }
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
            .tabViewStyle(.page(indexDisplayMode: .never))
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .global).minY
                return content.scaleEffect(y > 0 ? 1 + y / 600 : 1, anchor: .bottom)
            }
            HeroFade(from: 0.5)
            VStack(alignment: .leading, spacing: Space.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    HeroName(text: p.name)
                        let state = [statusLine(p), p.tier.isEmpty ? "" : "المستوى \(p.tier)"].facts()
                    if !state.isEmpty { Text(state).font(Theme.font(TextSize.body)).foregroundStyle(.white.opacity(0.75)) }
                }
                HStack(spacing: Space.m) {
                    StarPicker(value: p.rating) { v in
                        Haptic.success()
                        model.applyRating(p, RatingChange(rating: v), source: .quick)
                    }
                    Spacer(minLength: 0)
                Button { Haptic.tap(); model.save(p.with(["fav": .bool(!p.fav)])) } label: {
                    Image(systemName: p.fav ? "heart.fill" : "heart").font(.system(size: 27)).foregroundStyle(p.fav ? Theme.rose : .white)
                        .shadow(color: .black.opacity(0.4), radius: 4).frame(width: 48, height: 48).contentShape(Rectangle())
                        .contentTransition(.symbolEffect(.replace))
                }.buttonStyle(PressScale()).accessibilityLabel(p.fav ? "إزالة من المفضلة" : "أضف للمفضلة")
                }
            }.padding(.horizontal, Space.page).padding(.bottom, Space.s)
        }
        .containerRelativeFrame(.vertical) { h, _ in min(640, max(420, h * 0.62)) }
        .frame(maxWidth: .infinity)
    }

    func quickActions(_ p: Performer) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.xl) {
                if let r = model.myRank(p.id) {
                    NavigationLink(value: Route.topList) { quickWord("#\(r) في ترتيبي") }.buttonStyle(.plain)
                } else {
                    Button { var l = (model.store.kv("my_rank")?.array ?? []); l.append(.string(p.id)); try? model.store.setKV("my_rank", .array(l)); Haptic.success(); model.touch() } label: { quickWord("أضف لترتيبي") }.buttonStyle(.plain)
                }
                NavigationLink(value: Route.similar(p.id)) { quickWord("أشبهها") }.buttonStyle(.plain)
                NavigationLink(value: Route.compare([p.id])) { quickWord("قارن") }.buttonStyle(.plain)
            }
        }.scrollClipDisabled()
    }
    /// اختصار بالكلام تحت الأزرار: نفس الوصول وبدون ما يزاحمها.
    private func quickWord(_ t: String) -> some View { Text(t).font(Theme.font(14)).foregroundStyle(Theme.muted).lineLimit(1).frame(minHeight: 44).contentShape(Rectangle()) }

    /// كل معلوماتها في بطاقة واحدة: الأرقام فوق، وتحتها السطور (تعديلاتها + بياناتها الموثّقة) بلا تكرار.
    func factsCard(_ p: Performer) -> some View {
        let n = info?.numbers
        // المعلومة المضافة من «تعبئة المعلومات» مكتوب جنبها مصدرها
        let extra = model.store.kv("enrich")?[p.id]
        let from = Dictionary(enrichLabels.compactMap { l in extra?["fs"]?[l.key]?.string.map { (l.label, $0) } }, uniquingKeysWith: { a, _ in a })
        let known = Dictionary(officialFacts(model.store.kv("attr_cache")?[p.id]?["d"]?.object ?? [:]), uniquingKeysWith: { a, _ in a })
        let hasExtra = !(extra?["f"]?.object ?? [:]).isEmpty || !(extra?["al"]?.array ?? []).isEmpty || extra?["bio"] != nil
        let official = officialData(p).map(officialFacts) ?? []
        func fact(_ k: String) -> String { official.first { $0.0 == k }?.1 ?? "" }
        let years = [p.raw["cs"]?.text ?? "", p.raw["ce"]?.text ?? ""].filter { !$0.isEmpty }.joined(separator: " إلى ")
        let note = [(n?.avgDuration ?? 0) > 0 ? "متوسط مدة أعمالها \(n!.avgDuration) دقيقة" : "", (n?.upcoming ?? 0) > 0 ? "\(n!.upcoming) قادم" : ""].facts()
        let tags = n?.topTags ?? []
        let rest = official.filter { $0.0 != "الطول" && $0.0 != "المسيرة" }
        return Block {
            row("أسماء ثانية", p.aliases)
            row("البلد", p.country.isEmpty ? "" : countryNameAr(p.country))
            row("الطول", p.height.map { "\(Int($0)) سم" } ?? fact("الطول"))
            row("صورها", p.photos.isEmpty ? "" : "\(p.photos.count)")
            if let n, n.total > 0 {
                row("أعمالها في السنة", n.perYear >= 1 ? String(format: "%.0f", n.perYear) : String(format: "%.1f", n.perYear))
                row("سنوات النشاط", "\(n.activeYears)")
            }
            if p.age == nil { row("تاريخ الميلاد", p.birth.isEmpty ? "غير معروف — غير موثّق" : p.birth) }
            row("المسيرة", years.isEmpty ? fact("المسيرة") : years)
            ForEach(rest.indices, id: \.self) { i in row(rest[i].0, rest[i].1 + (known[rest[i].0] == rest[i].1 ? "" : from[rest[i].0].map { "، \($0)" } ?? "")) }
            row("المواجهات", p.raw["duels"] == nil ? "" : "\(Int(p.elo))، \(p.raw["duels"]?.int ?? 0) مواجهة")
            row("المصادر", [p.stashIds.isEmpty ? "" : "StashDB ×\(p.stashIds.count)", p.pdbIds.isEmpty ? "" : "ThePornDB ×\(p.pdbIds.count)"].facts())
            row("المصدر", p.raw["source"]?.text ?? "")
            if hasExtra {
                NavigationLink { EnrichedView(id: p.id).themedScreen() } label: {
                    HStack { Text("معلومات مضافة ومصادرها"); Spacer(); Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)) }
                        .font(Theme.font(TextSize.body)).foregroundStyle(Theme.text).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !note.isEmpty { Text(note).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
            if !tags.isEmpty {
                Text("أكثر ما يتكرر في أعمالها").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).padding(.top, Space.s)
                FlowLayout { ForEach(tags, id: \.0) { t in NavigationLink(value: Route.tag(t.0)) { Text("#\(t.0)  \(t.1)").font(Theme.font(TextSize.small)).foregroundStyle(Theme.text).padding(.horizontal, Space.m).frame(minHeight: 36).background(Theme.glass, in: Capsule()).contentShape(Rectangle().inset(by: -6)) }.buttonStyle(.plain) } }
            }
        }
    }

    /// «ابدأ من هنا»: خمسة أعمال مختارة فوق قائمة أعمالها.
    @ViewBuilder func worksShelf(_ p: Performer) -> some View {
        if let picks = info?.picks, !picks.isEmpty {
            Shelf(title: "ابدأ من هنا") { EmptyView() } items: {
                ForEach(picks) { s in NavigationLink(value: Route.work(s.g.key)) { WorkCard(g: s.g, caption: s.label) }.buttonStyle(PressScale()) }
            }.padding(.horizontal, -Space.page)
        }
    }

    @ViewBuilder func row(_ k: String, _ v: String) -> some View { FactRow(label: k, value: v) }

    @ViewBuilder func predictionCard(_ p: Performer) -> some View {
        if p.rating == 0, let pr = info?.prediction {
            Block {
                SectionHeader("تقييمك المتوقع") { ConfidenceBadge(value: pr.confidence) }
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
            Block("المعايير") {
                ForEach(Performer.criteria.indices, id: \.self) { i in if let v = p.criteriaValues[Performer.criteria[i].0] { BarRow(label: Performer.criteria[i].1, value: v, max: 5) } }
            }
        }
        if !p.bodyValues.isEmpty {
            Block("تفاصيل الجسم") {
                ForEach(Performer.bodyDetails.indices, id: \.self) { i in if let v = p.bodyValues[Performer.bodyDetails[i].0] { BarRow(label: Performer.bodyDetails[i].1, value: v, max: 5) } }
            }
        }
    }

    @ViewBuilder func whyCard(_ p: Performer) -> some View {
        if p.fav || p.rating >= 4, let inf = info {
            let traits = inf.traits
            let costars = inf.costarFavs
            if !traits.isEmpty || !costars.isEmpty {
                Block("لماذا تحبها؟") {
                    ForEach(Array(traits.prefix(6).enumerated()), id: \.offset) { _, t in BarRow(label: t.0, value: t.2, max: 1, text: "\(t.1)/\(inf.othersCount)") }
                    if !costars.isEmpty { Text("عملت مع مفضلاتك: " + costars.prefix(5).joined(separator: "، ")).font(Theme.font(12.5)) }
                    Text("من بيانات المصادر الموثّقة فقط — تشابه وليس سببًا مؤكدًا.").font(Theme.font(11)).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @ViewBuilder func careerCard(_ p: Performer) -> some View {
        if let c = info?.career, !c.isEmpty {
            Block("مسيرتها") {
                Chart(c.years, id: \.year) { y in
                    BarMark(x: .value("السنة", String(y.year)), y: .value("الأعمال", y.count)).foregroundStyle(Theme.wine)
                    BarMark(x: .value("السنة", String(y.year)), y: .value("شاهدت", y.seen)).foregroundStyle(Theme.gold)
                }.quietChart().frame(height: 170)
                Text(careerLine(c)).font(Theme.font(TextSize.body))
                if !c.topStudios.isEmpty { Text("أكثر الاستديوهات: " + c.topStudios.prefix(3).map { "\($0.0) (\($0.1))" }.joined(separator: "، ")).font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
            }
        }
    }
    func careerLine(_ c: Career) -> String {
        var parts: [String] = []
        if let f = c.first { parts.append("أول سنة \(f)") }
        if let pk = c.peak { parts.append("الذروة \(pk)") }
        if let t = c.trend { parts.append(t > 0.2 ? "تقييمك لها يرتفع" : t < -0.2 ? "تقييمك لها ينخفض" : "تقييمك ثابت") }
        return parts.joined(separator: "، ")
    }

    @ViewBuilder func relatedCard(_ p: Performer) -> some View {
        let rel: [(Performer, String)] = info?.related ?? []
        if !rel.isEmpty {
            Block("مرتبطات بها في مكتبتك") {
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
            Block("حساباتها") {
                FlowLayout { ForEach(acc, id: \.1) { a in Link(destination: a.1) { Text(a.0).font(Theme.font(TextSize.note)).foregroundStyle(Theme.text).padding(.horizontal, Space.l).frame(minHeight: 44).background(Theme.glass, in: Capsule()) } } }
            }
        }
    }

    /// ملفها الموثّق كاملًا من المصادر (ذاكرة attr_cache).
    func officialData(_ p: Performer) -> JSONObject? { applyOwn(AppModel.withExtra(model.store.kv("attr_cache")?[p.id]?["d"]?.object, model.store.kv("enrich")?[p.id]), p) }
    /// سطر الحالة تحت الاسم: من تواريخ أعمالها الفعلية. سنة البداية في بطاقة المعلومات.
    func statusLine(_ p: Performer) -> String {
        let st = model.derived.today.status[p.id] ?? careerStatus(p, activeFlag: model.feats[p.id]?["active"]?.str, endYear: model.feats[p.id]?["career_end_year"]?.num.map { Int($0) })
        return st == .unknown ? "" : st.label
    }

    @ViewBuilder func bioCard(_ p: Performer) -> some View {
        let bio = (p.raw["bio"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !bio.isEmpty {
            Block("نبذة") {
                Text(bio).font(Theme.font(14)).foregroundStyle(.primary.opacity(0.9)).lineLimit(bioOpen ? nil : 5)
                if bio.count > 280 { Button(bioOpen ? "أقل" : "المزيد") { withAnimation { bioOpen.toggle() } }.font(Theme.font(13)) }
            }
        }
    }

    /// أكثر من عملت معهن: من مكتبتك (من الأعمال المشتركة) + من خارجها (ThePornDB، عند الطلب).
    @ViewBuilder func coStarsCard(_ p: Performer) -> some View {
        let inLib = info?.coStars ?? []
        if !inLib.isEmpty || !p.pdbIds.isEmpty {
            Block {
                SectionHeader("عملت معهن") { if !inLib.isEmpty { NavigationLink { StarMapView(focus: p.id).themedScreen() } label: { MoreLabel(text: "الخريطة") } } }
                if !inLib.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(inLib.indices, id: \.self) { i in
                                NavigationLink(value: Route.performer(inLib[i].0.id)) {
                                    RoundPerformer(p: inLib[i].0, caption: "\(inLib[i].1) عمل", size: 72)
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
        Block {
            if !p.tags.isEmpty { FlowLayout { ForEach(p.tags, id: \.self) { t in Text("#\(t)").font(Theme.font(12.5)).padding(.horizontal, 14).frame(minHeight: 38).background(Theme.glass, in: Capsule()) } } }
            if !p.lists.isEmpty { Text("القوائم: " + p.lists.map(model.listName).joined(separator: "، ")).font(Theme.font(13)) }
            if !p.notes.isEmpty { Text(p.notes).font(Theme.font(14)) }
        }
    }

    func detectiveCard(_ d: [FieldConflict]) -> some View {
        Block("محقق البيانات") {
            if d.isEmpty { Text("المصدران متفقان في الحقول المتاحة.").font(Theme.font(13)) }
            ForEach(d) { c in VStack(alignment: .leading) { Text(c.field).font(Theme.font(13, .semibold)); Text("StashDB: \(c.stash)، ThePornDB: \(c.tpdb)").font(Theme.font(12.5)).foregroundStyle(Theme.muted) } }
        }
    }

    /// تبويبات صفحتها (الأرقام ثابتة لكل تبويب).
    func sectionBar(_ p: Performer) -> some View {
        ChipRow {
            ForEach([(1, "أعمالها"), (3, "صورها"), (2, "مسيرتها"), (0, "عنها"), (4, "حساباتها")], id: \.0) { t in
                Chip(text: t.1, on: section == t.0) { section = t.0 }.accessibilityIdentifier("performer.tab.\(t.0)")
            }
        }.padding(.horizontal, -Space.page)
    }

    @ViewBuilder func photosGrid(_ p: Performer) -> some View {
        if p.photos.isEmpty { EmptyStateText(icon: "photo.on.rectangle", title: "ما لها صور بعد", message: "حدّثها من المصدرين من القائمة ⋯ فوق.").frame(maxWidth: .infinity).padding(.vertical, Space.xxl) }
        else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(Array(p.photos.enumerated()), id: \.offset) { i, ref in
                    Button { viewer = i } label: { CardImage { PhotoView(ref: ref, smart: true) } }.buttonStyle(PressScale()).accessibilityLabel("صورة \(i + 1) من \(p.photos.count)")
                }
            }
            FlowLayout(spacing: Space.s) {
                NavigationLink { LookTimelineView(id: p.id).themedScreen() } label: { LinkChip(text: "شكلها عبر السنين", icon: "clock.arrow.circlepath") }.buttonStyle(PressScale())
                NavigationLink { PhotoTidyView(id: p.id).themedScreen() } label: { LinkChip(text: "ترتيب صورها وغلافها", icon: "photo.stack") }.buttonStyle(PressScale())
                if p.photos.count >= 2 { NavigationLink(value: Route.facesAlbum(p.id)) { LinkChip(text: "فحصها بالوجه", icon: "face.smiling") }.buttonStyle(PressScale()) }
            }
        }
    }

    @ViewBuilder func worksSection(_ p: Performer) -> some View {
        let all = info?.works ?? [], web = info?.fromSites ?? 0
        if info == nil { LoadingRows(count: 4).padding(-Space.l) }
        else if all.isEmpty { EmptyStateText(icon: "film", title: "ما لها أعمال بعد", message: "حدّثها من المصدرين من القائمة ⋯ فوق.").frame(maxWidth: .infinity).padding(.vertical, Space.xxl) }
        else {
            LazyVStack(alignment: .leading, spacing: Space.m) {   // كسول: مئات الأعمال بصورها ما تنرسم كلها مرة وحدة
                ChipRow {
                    ForEach(Array(["الكل", "ما شفتها", "قيّمتها", "قادمة", "بعمرها"].enumerated()), id: \.offset) { n, t in let i = [0, 1, 3, 2, 4][n]; Chip(text: t, on: workFilter == i) { workFilter = i } }
                }.padding(.horizontal, -Space.page)
                if workFilter == 0, all.count >= 3 {
                    NavigationLink(value: Route.herLine(p.id)) { LinkChip(text: "أعمالها بالترتيب", icon: "list.number") }.buttonStyle(PressScale()).accessibilityIdentifier("performer.line")
                }
                if web > 0 && workFilter == 0 { Text("منها \(web) شفتها من المواقع، ما تنحسب من أعمالها الرسمية").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                if workFilter != 4 && filterWorks(all).isEmpty { Text("ما فيه أعمال بهالفلتر").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).padding(.vertical, Space.l) }
                if workFilter == 4 {
                    let b = p.birth
                    ChipRow { ForEach(AgeThen.allCases, id: \.self) { a in Chip(text: a.title, on: ageThen == a) { ageThen = a } } }.padding(.horizontal, -Space.page)
                    let byAge = Dictionary(grouping: filterWorks(all).filter { ageThen.fits($0, performerId: p.id) }) { exactAgeAtWork(birth: b, workDate: $0.d) ?? 0 }
                    if byAge.isEmpty { Text(ageThen == .any ? "يحتاج تاريخ ميلادها وتواريخ أعمالها كاملة" : "ما لها أعمال بهالعمر").font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
                    ForEach(byAge.keys.sorted(), id: \.self) { a in
                        Text("عمرها \(a)، \(byAge[a]!.count) عمل").font(Theme.display(16)).foregroundStyle(Theme.text).padding(.top, Space.m)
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
            return all.filter { exactAgeAtWork(birth: b, workDate: $0.d) != nil }.sorted { $0.d < $1.d }
        default: return all
        }
    }

    @ViewBuilder private func dataRows(_ p: Performer) -> some View {
        NavigationLink(value: Route.link(p.id)) { Label(p.stashIds.isEmpty && p.pdbIds.isEmpty ? "ربط بمصدر" : "ربط بسجل ثاني", systemImage: "link") }
        NavigationLink { ChangeWatchView(performerId: p.id).themedScreen() } label: { Label("فروقها عن المصادر", systemImage: "arrow.left.arrow.right.square") }
        if !p.stashIds.isEmpty && !p.pdbIds.isEmpty {
            Button { Task { await runDetective(p) } } label: { Label("قارن المصدرين", systemImage: "magnifyingglass.circle") }
        }
        NavigationLink { HistoryView(performerId: p.id).themedScreen() } label: { Label("وش تغيّر", systemImage: "clock.badge.checkmark") }
        if !p.works.isEmpty { NavigationLink(value: Route.missing(p.id)) { Label("ناقصة من خادمك", systemImage: "rectangle.stack.badge.minus") } }
    }

    /// تذكير وأرقام، ثم التعديل، ثم الإخفاء، والحذف آخر شي لحاله.
    func menu(_ p: Performer) -> some View {
        Menu {
            Section {
                RemindMenu(performer: p)
                NavigationLink { ListStatsView(title: p.name, source: .performers([p])) } label: { Label("إحصائياتها", systemImage: "chart.pie") }
                Menu {
                    Button("متأكد") { model.save(p.with(["rconf": 3], touch: false)) }
                    Button("جزئي") { model.save(p.with(["rconf": 2], touch: false)) }
                    Button("غير متأكد") { model.save(p.with(["rconf": 1], touch: false)) }
                } label: { Label("ثقة تقييمي", systemImage: "gauge.with.dots.needle.50percent") }
                Button { UIPasteboard.general.string = p.name; model.flash("نُسخ الاسم") } label: { Label("انسخ الاسم", systemImage: "doc.on.doc") }
            }
            Section {
                Button { editing = true } label: { Label("تعديل", systemImage: "pencil") }
                Button { Task { model.toast = await model.refreshFromSources(p) } } label: { Label("تحديث من المصدرين", systemImage: "arrow.triangle.2.circlepath") }
                Menu { dataRows(p) } label: { Label("بياناتها ومصادرها", systemImage: "link") }
            }
            Section { DontSuggestButton(key: Ignored.performer(p.id), title: p.name) }
            Section { Button(role: .destructive) { confirmDelete = true } label: { Label("حذف", systemImage: "trash") } }
        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات")
    }

    /// يحسب البيانات الثقيلة خارج خيط الواجهة من لقطة ثابتة للمكتبة.
    @MainActor func computeInfo() async {
        let lib = model.performers, works = model.works, sites = model.siteWorks, lists = model.lists, feats = model.feats, pid = id, rev = model.tasteRevision
        guard infoRev != rev else { return }   // رجعت من صفحة ثانية بلا تعديل
        let r = await Task.detached(priority: .userInitiated) { ProfileInfo.compute(id: pid, lib: lib, works: works, sites: sites, lists: lists, feats: feats) }.value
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
    var numbers: PerformerNumbers?
    /// اللي شافها لها من المواقع (برا العدد الرسمي).
    var fromSites = 0
    var picks: [StartPick] = []

    static func compute(id: String, lib: [Performer], works: [FavCore.WorkGroup], sites: [FavCore.WorkGroup] = [], lists: [JSONObject], feats: [String: Features]) -> ProfileInfo {
        var o = ProfileInfo()
        guard let p = lib.first(where: { $0.id == id }) else { return o }
        let mine = works.filter { g in g.who.contains { $0.id == id } }.sorted { $0.date > $1.date }
        // بدون تاريخ إصدار: مكانها يوم شافها
        let web = sites.filter { g in g.who.contains { $0.id == id } }
        func when(_ g: FavCore.WorkGroup) -> String { g.date.isEmpty ? g.wd : g.date }
        o.works = web.isEmpty ? mine : (mine + web).sorted { when($0) > when($1) }
        o.fromSites = web.filter(\.seen).count
        o.numbers = performerNumbers(p); o.picks = startHere(id, works)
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
        HStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: value - Double(i) >= 1 ? "star.fill" : value - Double(i) >= 0.5 ? "star.leadinghalf.filled" : "star").font(.system(size: 21)).foregroundStyle(Theme.gold)
                    .frame(width: 27, height: 44)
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
                Button { dismiss() } label: { Image(systemName: "xmark").padding(12).background(.ultraThinMaterial, in: Circle()) }.accessibilityLabel("إغلاق")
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
        model.save(cur.with(["photos": .array(l.map { .string($0) }), "thumb": .string(x), "coverBy": "me", "coverWas": .null])); i = 0
    }
    func remove(_ refs: [String]) {
        guard i < refs.count, let cur = model.performer(p.id) else { return }
        var l = refs; l.remove(at: i)
        model.save(cur.with(["photos": .array(l.map { .string($0) }), "thumb": .string(l.first ?? "")])); i = max(0, i - 1)
    }
}
