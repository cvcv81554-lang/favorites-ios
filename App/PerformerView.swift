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
    @State private var section = 0
    /// الغلاف عدّى تحت العنوان: ينحط خلفه لون الخلفية.
    @State private var pastCover = false
    @ScaledMetric(relativeTo: .headline) private var factWidth: CGFloat = 72

    var body: some View {
        if let p = model.performer(id) {
            ScrollView {
                cover(p)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 200 } action: { pastCover = $0 }
                VStack(alignment: .leading, spacing: Space.l) {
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
                        // بطاقة معلومات واحدة (كل رقم يطلع مرة)، ثم أعمالها، صورها، تقييمها، حساباتها
                        if let d = detective { detectiveCard(d) }
                        factsCard(p)
                        PerformerPulseCard(p: p)
                        worksShelf(p)
                        photosShelf(p)
                        predictionCard(p)
                        ratingCards(p)
                        whyCard(p)
                        accountsCard(p)
                        bioCard(p)
                        if !p.tags.isEmpty || !p.lists.isEmpty || !p.notes.isEmpty { extrasCard(p) }
                    }
                }.padding(Space.l)
            }
            .accessibilityIdentifier("performer.screen")
            .noTopEdgeEffect()
            .onAppear { PerfProbe.shared.stop("open", as: "open_appear_ms"); DispatchQueue.main.async { PerfProbe.shared.stopOnce("open", as: "open_frame_ms") } }
            .ignoresSafeArea(edges: .top)
            .background(Theme.bg)
            .solidTopBar(pastCover)
            .navigationTitle(p.name).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .zoomDest(id)
            .toolbar {
                // الاسم مكتوب على الغلاف؛ يطلع في الشريط بعد ما يعدي
                ToolbarItem(placement: .principal) { Text(p.name).font(Theme.font(17, .semibold)).foregroundStyle(Theme.text).lineLimit(1).opacity(pastCover ? 1 : 0).accessibilityHidden(!pastCover) }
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
                        Text(p.name).font(Theme.font(TextSize.display, .bold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7).shadow(radius: 6).accessibilityAddTraits(.isHeader)
                        if !p.aliases.isEmpty { Text(p.aliases).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                        let state = [statusLine(p), p.tier.isEmpty ? "" : "المستوى \(p.tier)"].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !state.isEmpty { Text(state).font(Theme.font(TextSize.note)).foregroundStyle(Theme.gold) }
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
        .containerRelativeFrame(.vertical) { h, _ in min(600, max(420, h * 0.6)) }
        .frame(maxWidth: .infinity)
    }

    func quickActions(_ p: Performer) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let r = model.myRank(p.id) {
                    NavigationLink(value: Route.topList) { LinkChip(text: "#\(r) في ترتيبي", icon: "list.number") }.buttonStyle(.plain)
                } else {
                    Button { var l = (model.store.kv("my_rank")?.array ?? []); l.append(.string(p.id)); try? model.store.setKV("my_rank", .array(l)); Haptic.success(); model.touch() } label: { LinkChip(text: "أضف لترتيبي", icon: "plus") }.buttonStyle(.plain)
                }
                NavigationLink(value: Route.similar(p.id)) { LinkChip(text: "أشبهها", icon: "person.2.wave.2") }.buttonStyle(.plain)
                NavigationLink(value: Route.compare([p.id])) { LinkChip(text: "قارن", icon: "rectangle.split.3x1") }.buttonStyle(.plain)
                if p.photos.count > 1 { NavigationLink { PhotoTidyView(id: p.id).themedScreen() } label: { LinkChip(text: "رتّب صورها", icon: "photo.stack") }.buttonStyle(.plain) }
            }
        }
    }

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
        let height = p.height.map { "\(Int($0)) سم" } ?? fact("الطول")
        let years = [p.raw["cs"]?.text ?? "", p.raw["ce"]?.text ?? ""].filter { !$0.isEmpty }.joined(separator: " – ")
        var tiles: [(String, String)] = [(p.age.map(String.init) ?? "—", "العمر"), (p.country.isEmpty ? "—" : countryNameAr(p.country), "البلد")]
        if !height.isEmpty { tiles.append((height, "الطول")) }
        tiles += [("\(n?.total ?? p.works.count)", "أعمالها"), ("\(n?.seen ?? p.watchedCount)", "شاهدت"), ("\(p.photos.count)", "صورها")]
        if let n, n.total > 0 {
            tiles.append((n.perYear >= 1 ? String(format: "%.0f", n.perYear) : String(format: "%.1f", n.perYear), "في السنة"))
            tiles.append(("\(n.activeYears)", n.activeYears == 1 ? "سنة نشاط" : "سنوات نشاط"))
        }
        let note = [(n?.avgDuration ?? 0) > 0 ? "متوسط مدة أعمالها \(n!.avgDuration) دقيقة" : "", (n?.upcoming ?? 0) > 0 ? "\(n!.upcoming) قادم" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let tags = n?.topTags ?? []
        let rest = official.filter { $0.0 != "الطول" && $0.0 != "المسيرة" }
        let cells = tiles
        return Card {
            Text("معلوماتها").font(Theme.font(TextSize.body, .semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: factWidth), spacing: Space.s)], spacing: Space.m) {
                ForEach(cells.indices, id: \.self) { i in
                    VStack(spacing: 2) {
                        Text(cells[i].0).font(Theme.font(17, .bold)).foregroundStyle(Theme.gold).lineLimit(1).minimumScaleFactor(0.6)
                        Text(cells[i].1).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                    }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                }
            }.padding(.vertical, Space.xs)
            if p.age == nil { row("تاريخ الميلاد", p.birth.isEmpty ? "غير معروف — غير موثّق" : p.birth) }
            row("المسيرة", years.isEmpty ? fact("المسيرة") : years)
            ForEach(rest.indices, id: \.self) { i in row(rest[i].0, rest[i].1 + (known[rest[i].0] == rest[i].1 ? "" : from[rest[i].0].map { " · \($0)" } ?? "")) }
            row("المواجهات", p.raw["duels"] == nil ? "" : "\(Int(p.elo)) · \(p.raw["duels"]?.int ?? 0) مواجهة")
            row("المصادر", [p.stashIds.isEmpty ? "" : "StashDB ×\(p.stashIds.count)", p.pdbIds.isEmpty ? "" : "ThePornDB ×\(p.pdbIds.count)"].filter { !$0.isEmpty }.joined(separator: " · "))
            row("المصدر", p.raw["source"]?.text ?? "")
            if hasExtra {
                NavigationLink { EnrichedView(id: p.id).themedScreen() } label: {
                    HStack { Text("معلومات مضافة ومصادرها"); Spacer(); Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)) }
                        .font(Theme.font(14)).foregroundStyle(Theme.gold).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !note.isEmpty { Text(note).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
            if !tags.isEmpty {
                Text("أكثر ما يتكرر في أعمالها").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                FlowLayout { ForEach(tags, id: \.0) { t in NavigationLink(value: Route.tag(t.0)) { Text("#\(t.0) · \(t.1)").font(Theme.font(TextSize.small)).foregroundStyle(Theme.text).padding(.horizontal, Space.m).frame(minHeight: 32).background(Theme.surface2, in: Capsule()).contentShape(Rectangle().inset(by: -6)) }.buttonStyle(.plain) } }
            }
        }
    }

    /// «ابدأ من هنا»: خمسة أعمال مختارة، و«الكل» يفتح تبويب أعمالها.
    @ViewBuilder func worksShelf(_ p: Performer) -> some View {
        if let inf = info, !inf.works.isEmpty {
            Shelf(title: inf.picks.isEmpty ? "أعمالها" : "ابدأ من هنا") { Button { openSection(1) } label: { MoreLabel() }.accessibilityLabel("كل أعمالها") } items: {
                if inf.picks.isEmpty {
                    ForEach(inf.works.prefix(10)) { g in NavigationLink(value: Route.work(g.key)) { WorkCard(g: g) }.buttonStyle(PressScale()) }
                } else {
                    ForEach(inf.picks) { s in NavigationLink(value: Route.work(s.g.key)) { WorkCard(g: s.g, caption: s.label) }.buttonStyle(PressScale()) }
                }
            }.padding(.horizontal, -Space.l)
        }
    }

    @ViewBuilder func photosShelf(_ p: Performer) -> some View {
        if p.photos.count > 1 {
            Shelf(title: "صورها") { Button { openSection(3) } label: { MoreLabel() }.accessibilityLabel("كل صورها") } items: {
                ForEach(Array(p.photos.prefix(12).enumerated()), id: \.offset) { i, ref in
                    Button { viewer = i } label: { CardImage(width: 110) { PhotoView(ref: ref) } }.buttonStyle(PressScale()).accessibilityLabel("صورة \(i + 1) من \(p.photos.count)")
                }
            }.padding(.horizontal, -Space.l)
        }
    }
    func openSection(_ i: Int) { Haptic.select(); withAnimation(.snappy) { section = i } }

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
                FlowLayout { ForEach(acc, id: \.1) { a in Link(destination: a.1) { Text(a.0).font(Theme.font(TextSize.note)).foregroundStyle(Theme.gold).padding(.horizontal, Space.m).frame(minHeight: 44).background(Theme.surface2, in: Capsule()) } } }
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
                SectionHeader("عملت معهن") { if !inLib.isEmpty { NavigationLink { StarMapView(focus: p.id).themedScreen() } label: { MoreLabel(text: "الخريطة") } } }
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
            if !p.tags.isEmpty { FlowLayout { ForEach(p.tags, id: \.self) { t in Text("#\(t)").font(Theme.font(12.5)).padding(.horizontal, 8).padding(.vertical, 4).background(Theme.surface2, in: Capsule()) } } }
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

    /// تبويبات صفحتها بترتيب محتوى «نظرة»: نظرة / أعمالها / صورها / مسيرتها / حساباتها (الأرقام ثابتة لكل تبويب).
    func sectionBar(_ p: Performer) -> some View {
        ChipRow {
            ForEach([(0, "نظرة"), (1, "أعمالها"), (3, "صورها"), (2, "مسيرتها"), (4, "حساباتها")], id: \.0) { t in
                Chip(text: t.1, on: section == t.0) { withAnimation(.snappy) { section = t.0 } }.accessibilityIdentifier("performer.tab.\(t.0)")
            }
        }.padding(.horizontal, -Space.l)
    }

    @ViewBuilder func photosGrid(_ p: Performer) -> some View {
        if p.photos.isEmpty { EmptyStateText(icon: "photo.on.rectangle", title: "ما لها صور بعد", message: "حدّثها من المصدرين من القائمة ⋯ فوق.").frame(maxWidth: .infinity).padding(.vertical, Space.xxl) }
        else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s)], spacing: Space.s) {
                ForEach(Array(p.photos.enumerated()), id: \.offset) { i, ref in
                    Button { viewer = i } label: { CardImage { PhotoView(ref: ref, smart: true) } }.buttonStyle(PressScale()).accessibilityLabel("صورة \(i + 1) من \(p.photos.count)")
                }
            }
            NavigationLink { PhotoTidyView(id: p.id).themedScreen() } label: { Label("ترتيب الصور واختيار الغلاف", systemImage: "photo.stack").font(Theme.font(13)) }
            NavigationLink { LookTimelineView(id: p.id).themedScreen() } label: { Label("شكلها عبر السنين", systemImage: "clock.arrow.circlepath").font(Theme.font(13)) }
        }
    }

    @ViewBuilder func worksSection(_ p: Performer) -> some View {
        let all = info?.works ?? []
        if info == nil { ProgressView().frame(maxWidth: .infinity).padding(40) }
        else if all.isEmpty { EmptyStateText(icon: "film", title: "ما لها أعمال بعد", message: "حدّثها من المصدرين من القائمة ⋯ فوق.").frame(maxWidth: .infinity).padding(.vertical, Space.xxl) }
        else {
            LazyVStack(alignment: .leading, spacing: 8) {   // كسول: مئات الأعمال بصورها ما تنرسم كلها مرة وحدة
                ChipRow {
                    ForEach(Array(["الكل", "لم أشاهد", "قادمة", "قيّمتها", "بعمرها"].enumerated()), id: \.offset) { i, t in Chip(text: t, on: workFilter == i) { workFilter = i } }
                }.padding(.horizontal, -Space.l)
                if workFilter != 4 && filterWorks(all).isEmpty { Text("ما فيه أعمال بهالفلتر").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).padding(.vertical, Space.l) }
                if workFilter == 4 {
                    let b = p.birth
                    ChipRow { ForEach(AgeThen.allCases, id: \.self) { a in Chip(text: a.title, on: ageThen == a) { ageThen = a } } }.padding(.horizontal, -Space.l)
                    let byAge = Dictionary(grouping: filterWorks(all).filter { ageThen.fits($0, performerId: p.id) }) { exactAgeAtWork(birth: b, workDate: $0.d) ?? 0 }
                    if byAge.isEmpty { Text(ageThen == .any ? "يحتاج تاريخ ميلادها وتواريخ أعمالها كاملة" : "ما لها أعمال بهالعمر").font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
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
            return all.filter { exactAgeAtWork(birth: b, workDate: $0.d) != nil }.sorted { $0.d < $1.d }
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
            NavigationLink { HistoryView(performerId: p.id).themedScreen() } label: { Label("وش تغيّر", systemImage: "clock.badge.checkmark") }
            NavigationLink { ChangeWatchView(performerId: p.id).themedScreen() } label: { Label("فروقها عن المصادر", systemImage: "arrow.left.arrow.right.square") }
            NavigationLink { ListStatsView(title: p.name, source: .performers([p])) } label: { Label("إحصائياتها", systemImage: "chart.pie") }
            RemindMenu(performer: p)
            NavigationLink { LookTimelineView(id: p.id).themedScreen() } label: { Label("شكلها عبر السنين", systemImage: "clock.arrow.circlepath") }
            NavigationLink { StarMapView(focus: p.id).themedScreen() } label: { Label("خريطة اللي اشتغلوا معها", systemImage: "point.3.connected.trianglepath.dotted") }
            DontSuggestButton(key: Ignored.performer(p.id), title: p.name)
            Menu("ثقة تقييمي") {
                Button("متأكد") { model.save(p.with(["rconf": 3], touch: false)) }
                Button("جزئي") { model.save(p.with(["rconf": 2], touch: false)) }
                Button("غير متأكد") { model.save(p.with(["rconf": 1], touch: false)) }
            }
            Button(role: .destructive) { confirmDelete = true } label: { Label("حذف", systemImage: "trash") }
        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات")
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
    var numbers: PerformerNumbers?
    var picks: [StartPick] = []

    static func compute(id: String, lib: [Performer], works: [FavCore.WorkGroup], lists: [JSONObject], feats: [String: Features]) -> ProfileInfo {
        var o = ProfileInfo()
        guard let p = lib.first(where: { $0.id == id }) else { return o }
        let mine = works.filter { g in g.who.contains { $0.id == id } }.sorted { $0.date > $1.date }
        o.works = mine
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
        model.save(cur.with(["photos": .array(l.map { .string($0) }), "thumb": .string(x), "coverBy": "me", "coverWas": .null])); i = 0
    }
    func remove(_ refs: [String]) {
        guard i < refs.count, let cur = model.performer(p.id) else { return }
        var l = refs; l.remove(at: i)
        model.save(cur.with(["photos": .array(l.map { .string($0) }), "thumb": .string(l.first ?? "")])); i = max(0, i - 1)
    }
}
