import SwiftUI
import PhotosUI
import FavCore

/// نموذج الإضافة/التعديل: كل الحقول، الصور من المعرض، المعايير الثمانية وتفاصيل الجسم، الحسابات، القوائم، الأعمال.
/// الحفظ يرفض العمر الأقل من 18 أو التاريخ غير الصالح، ويطلب تأكيد البلوغ للإضافة اليدوية.
struct EditPerformerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let existing: Performer?
    @State private var name = ""
    @State private var aliases = ""
    @State private var country = ""
    @State private var birth = ""
    @State private var notes = ""
    @State private var tags = ""
    @State private var worksText = ""
    @State private var rating = 0.0
    @State private var fav = false
    @State private var useCriteria = false
    @State private var useBody = false
    @State private var crit: [String: Double] = [:]
    @State private var bodyMap: [String: Double] = [:]
    @State private var accounts: [(String, String)] = []
    @State private var lists = Set<String>()
    @State private var adult = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var newPhotos: [Data] = []
    @State private var error: String?
    @State private var careerManual = ""

    var body: some View {
        Form {
            Section("الأساسي") {
                TextField("الاسم (مطلوب)", text: $name)
                TextField("أسماء أخرى (مفصولة بفاصلة)", text: $aliases)
                TextField("البلد", text: $country)
                TextField("تاريخ الميلاد YYYY-MM-DD", text: $birth).keyboardType(.numbersAndPunctuation)
                Toggle("مفضلة ★", isOn: $fav)
            }
            Section("التقييم") {
                Toggle("بالمعايير الثمانية", isOn: $useCriteria)
                if useCriteria {
                    ForEach(Performer.criteria.indices, id: \.self) { i in slider(Performer.criteria[i].1, key: Performer.criteria[i].0, map: $crit) }
                    // تفاصيل الجسم تخص معيار «الجسم»: لو انعطت يصير متوسطها هو تقييم الجسم
                    Toggle("تفاصيل تقييم الجسم (اختياري)", isOn: $useBody)
                    if useBody { ForEach(Performer.bodyDetails.indices, id: \.self) { i in slider(Performer.bodyDetails[i].1, key: Performer.bodyDetails[i].0, map: $bodyMap) } }
                    Text("التقييم العام = متوسط المعايير: \(String(format: "%.1f", applyRatings(criteria: crit, body: useBody ? bodyMap : [:]).rating))").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    if let p = existing, p.ratingIsManual, !criteriaTouched {
                        Text("تقييمها العام الحالي \(p.rating.formatted())★ انحط يدويًا، وبيبقى زي ما هو لين تغيّر معيار.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                } else {
                    HStack { Text("التقييم"); Spacer(); StarPicker(value: rating) { rating = $0 } }
                    if let p = existing, !p.criteriaValues.isEmpty {
                        Text("إطفاء المعايير يمسح معاييرها وتفاصيل جسمها عند الحفظ، ويصير تقييمها بالنجوم بس. تقدر ترجعها من «سجل التقييم».").font(Theme.font(TextSize.note)).foregroundStyle(Theme.rose)
                    }
                }
            }
            Section("الصور") {
                PhotosPicker(selection: $picked, maxSelectionCount: 30, matching: .images) { Label("إضافة من المعرض", systemImage: "photo.on.rectangle") }
                if !newPhotos.isEmpty { Text("\(newPhotos.count) صورة جديدة").foregroundStyle(Theme.muted) }
            }
            Section {
                Picker("حالة المسيرة", selection: $careerManual) {
                    Text("تلقائي (من المصدر والأعمال)").tag("")
                    Text("نشطة").tag("active")
                    Text("معتزلة").tag("retired")
                }
            } header: { Text("المسيرة") } footer: {
                let src = existing.map { careerSourceText($0.with(["careerManual": .null], touch: false)) } ?? ""
                Text(src.isEmpty ? "اختيارك يغلب المصدر وتواريخ الأعمال، ويوصل للتلفزيون." : "المصدر: \(src). اختيارك يغلبه.").font(Theme.font(TextSize.note))
            }
            Section("الحسابات") {
                ForEach(accounts.indices, id: \.self) { i in
                    HStack {
                        Picker("", selection: Binding(get: { accounts[i].0 }, set: { accounts[i].0 = $0 })) { ForEach(platforms, id: \.key) { Text($0.label).tag($0.key) } }.labelsHidden()
                        TextField("اسم المستخدم أو الرابط", text: Binding(get: { accounts[i].1 }, set: { accounts[i].1 = $0 })).textInputAutocapitalization(.never)
                    }
                }.onDelete { accounts.remove(atOffsets: $0) }
                Button("إضافة حساب") { accounts.append(("instagram", "")) }
            }
            Section("الوسوم والقوائم") {
                TextField("وسوم (مفصولة بفاصلة)", text: $tags)
                ForEach(model.lists.indices, id: \.self) { i in
                    let id = model.lists[i]["id"]?.string ?? ""
                    Toggle(model.lists[i]["name"]?.text ?? id, isOn: Binding(get: { lists.contains(id) }, set: { if $0 { lists.insert(id) } else { lists.remove(id) } }))
                }
            }
            Section("أعمال (لصق: عنوان | موقع | سنة — سطر لكل عمل)") { TextEditor(text: $worksText).frame(minHeight: 80) }
            Section("ملاحظات") { TextEditor(text: $notes).frame(minHeight: 70) }
            if existing == nil { Section { Toggle("أؤكد أنها بالغة (18+)", isOn: $adult) } }
            if let error { Text(error).foregroundStyle(Theme.rose) }
        }
        .navigationTitle(existing == nil ? "ممثلة جديدة" : "تعديل")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("حفظ") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
        }
        .onAppear(perform: load)
        .onChange(of: picked) { _, items in Task { for it in items { if let d = try? await it.loadTransferable(type: Data.self) { newPhotos.append(d) } }; picked = [] } }
    }

    func slider(_ label: String, key: String, map: Binding<[String: Double]>) -> some View {
        HStack {
            Text(label).font(Theme.font(13)).frame(width: 120, alignment: .leading)
            Slider(value: Binding(get: { map.wrappedValue[key] ?? 0 }, set: { map.wrappedValue[key] = ($0 * 2).rounded() / 2 }), in: 0...5, step: 0.5)
            Text(String(format: "%.1f", map.wrappedValue[key] ?? 0)).font(Theme.font(TextSize.note)).frame(width: 30)
        }
    }

    /// تغيّر معيار أو تفصيل عن المحفوظ؟
    var criteriaTouched: Bool {
        let o = existing
        let c0 = (o?.criteriaValues ?? [:]).filter { $0.value > 0 }, b0 = (o?.bodyValues ?? [:]).filter { $0.value > 0 }
        let c1 = useCriteria ? crit.filter { $0.value > 0 } : [:]
        return c1 != c0 || bodyAfter(c0: c0, b0: b0) != b0
    }

    /// تفاصيل الجسم بعد الحفظ: مع المعايير = اللي في الشاشة؛ إطفاء المعايير يمسحها معها (التقييم يصير بالنجوم)،
    /// وسجل قديم فيه تفاصيل بدون معايير تبقى تفاصيله زي ما هي.
    func bodyAfter(c0: [String: Double], b0: [String: Double]) -> [String: Double] {
        if useCriteria { return useBody ? bodyMap.filter { $0.value > 0 } : [:] }
        return c0.isEmpty ? b0 : [:]
    }

    func ratingChange() -> RatingChange? {
        if criteriaTouched {
            let c0 = (existing?.criteriaValues ?? [:]).filter { $0.value > 0 }, b0 = (existing?.bodyValues ?? [:]).filter { $0.value > 0 }
            let c1 = useCriteria ? crit.filter { $0.value > 0 } : [:]
            let b1 = bodyAfter(c0: c0, b0: b0)
            return RatingChange(rating: c1.isEmpty && b1.isEmpty ? rating : nil, criteria: c1, body: b1)
        }
        if !useCriteria, rating != (existing?.rating ?? 0) { return RatingChange(rating: rating) }
        return nil
    }

    func load() {
        guard let p = existing, name.isEmpty else { return }
        name = p.name; aliases = p.aliases; country = p.country; birth = p.birth; notes = p.notes; tags = p.tags.joined(separator: ", ")
        rating = p.rating; fav = p.fav; crit = p.criteriaValues; bodyMap = p.bodyValues; useCriteria = !crit.isEmpty; useBody = !bodyMap.isEmpty
        accounts = p.accounts.map { ($0.platform, $0.value) }; lists = Set(p.lists)
        careerManual = p.careerManual
    }

    func save() {
        let b = birth.trimmingCharacters(in: .whitespaces)
        if !b.isEmpty { let a = sdAge(b); if a.invalid || (a.age ?? 0) < 18 { error = "التاريخ غير صالح أو العمر أقل من 18 — لا يُحفظ"; return } }
        if existing == nil && !adult { error = "أكّد أنها بالغة (18+)"; return }
        let n = name.trimmingCharacters(in: .whitespaces)
        if existing == nil, model.performers.contains(where: { norm($0.name) == norm(n) }) { error = "يوجد سجل بنفس الاسم — افتحه وعدّله بدل التكرار"; return }
        let id = existing?.id ?? "p-" + UUID().uuidString.lowercased()
        // السجل الحالي لا لقطة فتح الشاشة: أعمال أو صور وصلت أثناء التعديل ما تضيع
        let base = existing.map { model.performer($0.id) ?? $0 }
        var photos = base?.photos ?? []
        for (i, d) in newPhotos.enumerated() where photos.count < 30 {
            let uri = "data:image/jpeg;base64," + d.base64EncodedString()
            if let ref = model.store.storeImage(uri, id: id, index: Int(Date().timeIntervalSince1970) % 100000 + i) { photos.append(ref) }
        }
        var ch: JSONObject = ["id": .string(id), "name": .string(n), "aliases": .string(aliases), "country": .string(country), "birth": .string(b), "notes": .string(notes),
                              "fav": .bool(fav), "tags": .array(tags.components(separatedBy: CharacterSet(charactersIn: ",،")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { .string($0) }),
                              "lists": .array(lists.sorted().map { .string($0) }), "photos": .array(photos.map { .string($0) }),
                              "accounts": .array(accounts.filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }.map { .object(["p": .string($0.0), "v": .string($0.1)]) })]
        if (base?.thumb ?? "").isEmpty, let f = photos.first { ch["thumb"] = .string(f) }
        var works = base?.works ?? []
        if !worksText.isEmpty {
            let parsed = safeWorks(.array(worksText.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { .string($0) })).compactMap { $0.object }
            works = mergeWorks(works, parsed).list
        }
        ch["works"] = .array(works.map { .object($0) })
        if careerManual != (existing?.careerManual ?? "") { ch["careerManual"] = careerManual.isEmpty ? .null : .string(careerManual) }
        if existing == nil { ch["source"] = "إدخال يدوي"; ch["added"] = .double(Date().timeIntervalSince1970 * 1000) }
        var p = (base ?? Performer(["id": .string(id)])).with(ch)
        // التقييم يمشي من نفس الطريقة (السجل ووقت التعديل). ما ينعاد حساب التقييم العام إلا لو تغيّر معيار.
        if let rc = ratingChange() { p = rate(p, rc, source: rc.criteria != nil ? .detail : .quick) }
        if model.save(p) { dismiss() } else { error = "رُفض الحفظ" }
    }
}

/// البحث في المصدرين (StashDB + ThePornDB): إضافة ممثلة جديدة، أو ربط سجل موجود.
struct SourceSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let initial: String; let linkTo: String?
    @State private var q = ""
    @State private var results: [Candidate] = []
    @State private var msg = ""
    @State private var busy = false

    var body: some View {
        ThemedList {
            Section {
                HStack { TextField("اسم الممثلة", text: $q).onSubmit { Task { await search() } }.fieldFace(); Button("بحث") { Task { await search() } }.disabled(q.count < 2 || busy) }
                if !msg.isEmpty { Text(msg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            }
            ForEach(results) { c in
                Button { Task { await pick(c) } } label: {
                    HStack(spacing: 12) {
                        Group { if c.image.isEmpty { Theme.surface } else { PhotoView(ref: c.image) } }.frame(width: 56, height: 72).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(c.name).font(Theme.font(TextSize.body, .semibold))
                            Text([c.source == "stash" ? "StashDB" : "ThePornDB", c.birth, c.country].facts()).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                            if !c.aliases.isEmpty { Text(c.aliases).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1) }
                        }
                    }
                }.buttonStyle(.plain)
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle(linkTo == nil ? "إضافة من المصادر" : "ربط بمصدر")
        .onAppear { if q.isEmpty { q = initial.isEmpty ? (linkTo.flatMap { model.performer($0)?.name } ?? "") : initial } }
    }

    @MainActor func search() async {
        guard !busy, q.trimmingCharacters(in: .whitespaces).count >= 2 else { return }
        busy = true; msg = "البحث في StashDB وThePornDB…"; results = []
        async let s = (try? await StashDB.search(q)) ?? []
        async let t = (try? await TPDB.search(q)) ?? []
        let all = (await s) + (await t)
        results = all.filter(\.adult)   // بوابة +18 قبل عرض أي صورة
        let hidden = all.count - results.count
        msg = results.isEmpty ? "لا نتائج (تأكد من مفاتيح المصادر في «المزيد»)" : "\(results.count) نتيجة" + (hidden > 0 ? "، \(hidden) مستبعدة (أقل من 18 أو تاريخ غير صالح)" : "")
        busy = false
    }

    @MainActor func pick(_ c: Candidate) async {
        if let pid = linkTo, let p = model.performer(pid) {
            var ch: JSONObject = [:]
            if c.source == "stash" { ch["stashIds"] = .array(Array(Set(p.stashIds + [c.id])).map { .string($0) }); if p.stashId.isEmpty { ch["stashId"] = .string(c.id) } }
            else { ch["pdbIds"] = .array(Array(Set(p.pdbIds + [c.id])).map { .string($0) }); if p.pdbId.isEmpty { ch["pdbId"] = .string(c.id) } }
            if p.birth.isEmpty && !c.birth.isEmpty { ch["birth"] = .string(c.birth) }
            // ربطته أنت بيدك ⇒ «مراجعة البيانات» ما تفكه تلقائيًا، ويطلع من قائمة «مو لها» إن كان فيها
            let tag = (c.source == "stash" ? "s:" : "t:") + c.id
            let mine = (p.raw["herIds"]?.array ?? []).compactMap { $0.string }
            ch["herIds"] = .array((mine.contains(tag) ? mine : mine + [tag]).map { .string($0) })
            if let nh = p.raw["notHer"]?.array { ch["notHer"] = .array(nh.filter { $0.string != tag }) }
            model.save(p.with(ch))
            model.toast = await model.refreshFromSources(model.performer(pid)!)
            dismiss(); return
        }
        let r = await model.addFromSource(c)
        guard r.added else { msg = r.text; return }
        model.toast = r.text
        dismiss()
    }
}

extension AppModel {
    /// يضيف ممثلة من مصدر رسمي (بوابة +18 في الحفظ) ويجمع سجلاتها. من البحث في المصادر ومن الروابط المشاركة.
    @MainActor func addFromSource(_ c: Candidate) async -> (added: Bool, text: String) {
        guard c.adult else { return (false, "رُفضت (العمر أقل من 18 أو التاريخ غير صالح)") }
        if performers.contains(where: { norm($0.name) == norm(c.name) }) { return (false, "موجودة في مكتبتك مسبقًا") }
        let id = "p-" + UUID().uuidString.lowercased(), tag = (c.source == "stash" ? "s:" : "t:") + c.id
        var r: JSONObject = ["id": .string(id), "name": .string(c.name), "aliases": .string(c.aliases), "birth": .string(c.birth), "country": .string(c.country),
                             "source": .string(c.source == "stash" ? "StashDB" : "ThePornDB"), "added": .double(Date().timeIntervalSince1970 * 1000)]
        r[c.source == "stash" ? "stashId" : "pdbId"] = .string(c.id)
        if let h = c.height { r["height"] = .int(Int64(h)) }
        if !c.image.isEmpty { r["photos"] = [.string(c.image)]; r["thumb"] = .string(c.image); r["photoSrc"] = .object([c.image: .string(tag)]) }
        r["herIds"] = [.string(tag)]
        guard save(Performer(r)), let p = performer(id) else { return (false, "رُفضت (العمر أقل من 18 أو التاريخ غير صالح)") }
        return (true, await refreshFromSources(p))
    }
}
