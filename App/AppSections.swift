import SwiftUI
import FavCore

/// فهرس واحد لكل أقسام التطبيق. المكان والترتيب في `SectionMap` (FavCore)، وهنا العنوان والأيقونة والشاشة.
/// يقرؤه: «المزيد»، أزرار «أقسام» في التبويبات، «الأدوات»، البحث، الشريط السفلي، واختصارات الرئيسية.
struct AppSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    /// كلمات إضافية يجدها البحث (مرادفات وأسماء قديمة).
    let keys: String
    /// كل قسم يُفتح بوجهة تنقل: مساره الخاص، أو `.section(id)` للأقسام اللي ما لها مسار.
    let route: Route
    let view: (() -> AnyView)?

    init(_ id: String, _ title: String, _ icon: String, keys: String = "", route: Route) {
        self.id = id; self.title = title; self.icon = icon; self.keys = keys; self.route = route; self.view = nil
    }
    init(_ id: String, _ title: String, _ icon: String, keys: String = "", view: @escaping () -> AnyView) {
        self.id = id; self.title = title; self.icon = icon; self.keys = keys; self.route = .section(id); self.view = view
    }

    func matches(_ nq: String) -> Bool { !nq.isEmpty && (norm(title).contains(nq) || norm(keys).contains(nq) || norm(SectionMap.searchWords(id)).contains(nq)) }

    var link: some View { NavigationLink(value: route) { SectionRowFace(title: title, icon: icon) }.sectionPinning(id) }

    /// كل الأقسام بترتيب عرضها.
    @MainActor static let all: [AppSection] = [
        // تصفّح الممثلات
        .init("young", "من 18 إلى 21", "person.crop.circle.badge.plus", keys: "صغيرات جدد شابات", route: .young),
        .init("countries", "البلدان", "globe", keys: "دول جنسية", route: .countries),
        .init("cohorts", "سنة البداية", "clock.arrow.circlepath", keys: "سنة بداية جيل", route: .cohorts),
        .init("career", "حالة المسيرة", "arrow.uturn.backward.circle", keys: "اعتزلت رجعت نشطة متوقفة عودة مسيرة", route: .careerStatus),
        .init("starmap", "خريطة الثنائيات", "point.3.connected.trianglepath.dotted", keys: "علاقات شبكة ثنائي مع بعض مشتركة عملت معها", view: { AnyView(StarMapView()) }),
        .init("worldmap", "خريطة البلدان", "map", keys: "خريطة دول عالم بلد", route: .worldMap),
        // التقييم والترتيب
        .init("rating", "التقييم", "star.leadinghalf.filled", keys: "تقييم جلسات قارن مقارنة مراجعة ثقة احصائيات ترتيب معايير", route: .ratingHub),
        .init("quickrate", "تقييم سريع", "star", keys: "تقييم سريع جلسة نجوم", view: { AnyView(RatingSessionView()) }),
        .init("top", "ترتيبي", "list.number", keys: "ترتيب افضل قائمة توب", route: .topList),
        .init("compare", "مقارنة", "rectangle.split.3x1", keys: "قارن جنبا الى جنب", route: .compare([])),
        .init("duel", "المواجهة", "bolt", keys: "مواجهة تحدي elo نقاط", view: { AnyView(DuelView()) }),
        .init("bracket", "البطولة", "trophy", keys: "اقصائية تحدي مواجهة", route: .bracket),
        .init("tiers", "المستويات", "square.stack.3d.down.right", keys: "مستوى تير tier", view: { AnyView(TiersView()) }),
        .init("pairs", "الثنائيات", "person.2", keys: "ثنائي مشترك", route: .pairings),
        // الصور والقوائم
        .init("gallery", "صورك", "photo.on.rectangle.angled", keys: "استديو صور البوم معرض", route: .gallery),
        .init("photosearch", "ابحث في صورك", "text.magnifyingglass", keys: "صور وصف بحث فستان شاطئ clip", view: { AnyView(PhotoSearchView()) }),
        .init("covers", "أغلفة وصور ضعيفة", "photo.badge.checkmark", keys: "غلاف صورة واضحة مغبشة مكررة تنظيف صور جودة", view: { AnyView(CoversView()) }),
        .init("looks", "شكلها عبر السنين", "hourglass", keys: "شكل عمر سنين قبل بعد تغير صور قديمة", view: { AnyView(LooksView()) }),
        .init("lists", "قوائم الممثلات", "folder", keys: "قوائم مجموعات ممثلات", view: { AnyView(ListsManager(pushed: true)) }),
        .init("smartlists", "قوائم ذكية", "line.3.horizontal.decrease.circle", keys: "قائمة ذكية فلتر شرط", view: { AnyView(SmartListsView()) }),
        .init("wishlist", "قائمة الأمنيات", "wand.and.rays", keys: "امنية امنيات اسماء لاحقا", view: { AnyView(WishListView()) }),
        // الجديد والناقص
        .init("fresh", "الجديد في مكتبتك", "sparkles", keys: "جديد رائج اصدارات حديثة هذا الاسبوع", route: .fresh),
        .init("calendar", "التقويم", "calendar", keys: "اصدارات قادمة مواعيد اعياد ميلاد", route: .calendar),
        .init("missed", "أعمال فاتتك", "exclamationmark.circle", keys: "فاتني ما شفتها لم اشاهد ناقص", route: .missed),
        .init("missing", "ناقصة من خادمك", "rectangle.badge.xmark", keys: "ناقص مفقود", route: .missing(nil)),
        .init("debuts", "أول أعمالهن", "flag", keys: "بداية اول عمل بدايات", route: .debuts),
        .init("onthisday", "مثل هذا اليوم", "calendar.circle", keys: "ذكرى ذكريات مثل اليوم", view: { AnyView(OnThisDayView()) }),
        // تصفّح الأعمال
        .init("series", "السلاسل", "square.stack.3d.up", keys: "سلسلة اجزاء part جزء", route: .series),
        .init("movies", "الأفلام الكاملة", "film.stack", keys: "افلام فيلم كامل dvd", route: .movies),
        .init("studios", "استديوهاتي", "building.2", keys: "شركات استديو", route: .myStudios),
        .init("studioMonth", "استديو الشهر", "building.2.crop.circle", keys: "استوديو الشهر انشط", route: .studioMonth),
        .init("directors", "المخرجون", "megaphone", keys: "مخرج اخراج", route: .directors),
        .init("tags", "الوسوم", "tag", keys: "تاغ وسم تصنيف", route: .tags),
        // مشاهدتك
        .init("journal", "يومياتي", "book", keys: "مذكرات مشاهدة سجل", route: .journal),
        .init("moments", "لحظاتي", "mappin.and.ellipse", keys: "لحظة لقطة دبوس محفوظة وقت", view: { AnyView(MomentsView()) }),
        .init("mostplayed", "أكثر شي تعيده", "repeat", keys: "كم مرة تكرار اعادة مرات مشاهدة", view: { AnyView(MostPlayedView()) }),
        .init("fx", "خلّصت عليها", "checkmark.seal", keys: "خلصت خاص علامة", view: { AnyView(FxView()) }),
        .init("reminders", "تذكيراتي", "bell.badge", keys: "ذكرني تذكير موعد الليلة بكرة", view: { AnyView(RemindersView()) }),
        .init("worklists", "قوائم الأعمال", "list.and.film", keys: "قائمة اعمال مجموعات", view: { AnyView(WorkListsManager()) }),
        .init("evening", "سهرة الليلة", "moon.stars", keys: "سهرة مزاج ليلة اقتراح", view: { AnyView(EveningView()) }),
        .init("random", "سحب عشوائي", "dice", keys: "عشوائي حظ قرعة", view: { AnyView(RandomPickView()) }),
        // ذوقك والجديد عنهن
        .init("taste", "ملف ذوقك", "person.crop.circle.badge.checkmark", keys: "ذوقي تفضيلاتي ملف شكل عمر", route: .taste),
        .init("intel", "ذكاء المفضلة", "brain.head.profile", keys: "ذكاء اقتراحات توصيات", route: .intelligence),
        .init("journey", "رحلة اكتشاف", "point.topleft.down.to.point.bottomright.curvepath", keys: "رحلة اقتراح", route: .journey),
        .init("news", "الأخبار", "newspaper", keys: "اخبار جديد تحديثات صحافة", route: .news),
        .init("ignored", "ما يُقترح عليك", "eye.slash", keys: "لا تقترح مخفي تراجع تجاهل", view: { AnyView(IgnoredView()) }),
        // البحث في المصادر
        .init("sources", "بحث في المصادر", "magnifyingglass.circle", keys: "مصادر بحث اونلاين اضافة ممثلة", route: .sources(nil)),
        .init("faces", "ابحث بصورة", "face.smiling", keys: "وجه صورة تعرف", route: .faces),
        // ألعاب
        .init("guess", "خمّن مين", "questionmark.circle", keys: "لعبة تخمين صور", view: { AnyView(GuessGameView()) }),
        .init("dreams", "ثنائيات تتمناها", "person.2.wave.2", keys: "ثنائي امنية مع بعض", view: { AnyView(DreamPairsView()) }),
        .init("race", "سباق السنة", "flag.checkered", keys: "سباق انتاج الاكثر اعمال هالسنة", route: .race),
        // المشاهدة والمقاطع
        .init("watch", "المشاهدة", "play.tv", keys: "مشاهدة نوفيو nuvio stremio ستريميو ريل ديبريد real debrid افلام تشغيل", route: .watch),
        .init("saved", "للمشاهدة", "bookmark", keys: "محفوظاتي محفوظات محفوظة لاحقا بعدين قائمة الليلة للمشاهدة", view: { AnyView(SavedHubPage(start: "saved")) }),
        .init("addlink", "الصق رابط", "doc.on.clipboard", keys: "رابط لصق سفاري مشاركة اضافة فيديو موقع stashdb", view: { AnyView(AddLinkPage()) }),
        .init("tvremote", "ريموت التلفزيون", "appletvremote.gen4", keys: "ريموت تحكم تلفزيون شاشة اسهم كيبورد", view: { AnyView(TVRemoteView()) }),
        .init("reels", "المقاطع", "play.rectangle.on.rectangle", keys: "ريلز فيديو مقاطع", route: .reels),
        .init("social", "حسابات المقاطع", "person.crop.square.badge.video", keys: "تويتر انستا حسابات سوشل تواصل", route: .social),
        .init("stash", "مكتبة ستاش", "server.rack", keys: "ستاش خادم سيرفر", route: .stash),
        .init("network", "شبكة المقاطع", "network", keys: "شبكة جودة مصادر", route: .network),
        .init("srchealth", "حالة المصادر", "waveform.path.ecg", keys: "مصادر تويتر انستا جلب مشكلة جلسة", view: { AnyView(SourceHealthView()) }),
        .init("downloads", "التحميلات", "arrow.down.circle", keys: "تحميل بدون نت محمل تنزيل", view: { AnyView(WatchDownloadsView()) }),
        .init("addons", "إدارة الإضافات", "puzzlepiece.extension", keys: "اضافات نوفيو nuvio stremio ريل ديبريد real debrid جودة حجم تشغيل روابط", view: { AnyView(AddonsManagerView(pushed: true)) }),
        .init("sitesettings", "إدارة المواقع", "slider.horizontal.3", keys: "مواقع اضافة موقع فحص تجهيز لمحة مخفي", view: { AnyView(SitesSettingsView(pushed: true)) }),
        // الإحصائيات والإنجازات
        .init("watchstats", "إحصائيات المشاهدة", "chart.bar.xaxis", keys: "وقت مشاهدة ساعات اسبوع", view: { AnyView(WatchStatsView()) }),
        .init("stats", "إحصائيات السنة", "chart.bar", keys: "احصائيات ارقام سنة", route: .stats),
        .init("yearstory", "سنتك قصة", "play.rectangle", keys: "قصة سنة ملخص اوسمة wrapped", view: { AnyView(YearStoriesView()) }),
        .init("recap", "ملخص الشهر", "calendar.badge.clock", keys: "شهر ملخص", route: .recap),
        .init("liststats", "إحصائيات القوائم", "chart.pie", keys: "احصائيات قائمة ذكية ارقام", view: { AnyView(ListStatsPicker()) }),
        .init("records", "الأرقام القياسية", "rosette", keys: "ارقام قياسية اطول اكثر اصغر", route: .records),
        .init("achievements", "الإنجازات", "medal", keys: "انجاز جوائز اوسمة", view: { AnyView(AchievementsView()) }),
        // بياناتك والنسخ الاحتياطي
        .init("tvsync", "ربط التلفزيون", "tv", keys: "تلفزيون تلفاز شاشة اندرويد android tv مزامنة ربط qr", route: .tvSync),
        .init("autobackup", "النسخ التلقائي", "clock.arrow.2.circlepath", keys: "نسخ احتياطي تلقائي اسبوعي icloud ملفات حفظ", view: { AnyView(AutoBackupView()) }),
        .init("import", "استيراد نسخة", "square.and.arrow.down", keys: "استيراد استرجاع نسخة", view: { AnyView(ImportView()) }),
        .init("export", "تصدير نسخة", "square.and.arrow.up", keys: "تصدير نسخة مشفرة", view: { AnyView(ExportView()) }),
        .init("rollback", "التراجع عن الاستيراد", "arrow.uturn.backward", keys: "تراجع استرجاع", view: { AnyView(RollbackView()) }),
        // الإعدادات والخصوصية
        .init("privacy", "القفل والإخفاء", "lock", keys: "رمز سري قفل face id تمويه خصوصية", view: { AnyView(PrivacySettingsView()) }),
        .init("appearance", "المظهر", "paintpalette", keys: "لون ثيم شكل", route: .appearance),
        .init("homelayout", "ترتيب الرئيسية", "rectangle.grid.1x2", keys: "رتب الرئيسية كتل اخفاء اقسام", view: { AnyView(HomeLayoutView()) }),
        .init("tabbar", "الشريط السفلي", "dock.rectangle", keys: "تبويبات شريط سفلي ترتيب", view: { AnyView(TabsEditorView()) }),
        .init("notify", "التنبيهات", "bell", keys: "اشعارات تنبيه", view: { AnyView(NotificationsView()) }),
        .init("keys", "مفاتيح المصادر", "key", keys: "مفتاح api توكن", view: { AnyView(KeysView()) }),
        // أدوات وصيانة
        .init("find", "بحث شامل", "magnifyingglass", keys: "بحث شامل لغة طبيعية وصف", route: .find),
        .init("tools", "كل الأدوات", "wrench.and.screwdriver", keys: "ادوات تنظيف تكرار", route: .tools),
        .init("review", "مراجعة البيانات", "checkmark.shield", keys: "صور غلط مو لها معتزلة نشطة مسيرة هوية تصحيح مراجعة", view: { AnyView(DataReviewView()) }),
        .init("changes", "فروق المصادر", "arrow.left.arrow.right.square", keys: "فروق مصدر stashdb theporndb اختلاف تحديث بيانات", view: { AnyView(ChangeWatchView()) }),
        .init("history", "سجل التغييرات", "clock.badge.checkmark", keys: "سجل تاريخ تراجع وش تغير", view: { AnyView(HistoryView()) }),
        .init("health", "اكتمال مكتبتك", "chart.pie.fill", keys: "ناقص بيانات تكميل اكتمال مخرج صور ميلاد", view: { AnyView(DataHealthView()) }),
        .init("completeness", "الأقل اكتمالًا", "checkmark.seal", keys: "اكتمال المكتبة ناقص صحة", view: { AnyView(CompletenessView()) }),
        .init("duplicates", "دمج المكرر", "person.2.badge.gearshape", keys: "السجلات المكررة تكرار دمج", view: { AnyView(DuplicatesView()) }),
        .init("care", "المحذوفات والصور", "trash.slash", keys: "محذوفات استرجاع صيانة المكتبة صور", view: { AnyView(LibraryCareView()) }),
        .init("diag", "الأداء والأعطال", "stethoscope", keys: "اداء بطء تعليق اعطال كراش سجل", route: .diagnostics),
    ]
    @MainActor static let byId: [String: AppSection] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// المتاح الآن («التراجع عن آخر استيراد» يظهر فقط إذا فيه نقطة رجوع، و«الريموت» إذا التلفزيون يدعمه).
    @MainActor static func catalog(_ m: AppModel) -> [AppSection] {
        all.filter { ($0.id != "rollback" || m.store.hasRollbackPoint) && ($0.id != "tvremote" || TVSync.shared.remotePair != nil) && ($0.id != "fx" || FxStore.shared.shown) }
    }
}

/// شاشة قسم ما له مسار خاص.
struct SectionScreen: View {
    let id: String
    var body: some View {
        if let view = AppSection.byId[id]?.view { view() }
        else { EmptyStateView(icon: "questionmark.folder", title: "القسم مو موجود", message: "ارجع وافتحه من «المزيد».") }
    }
}

private struct SectionPinning: ViewModifier {
    let id: String
    @AppStorage(SectionMemory.pinsKey) private var pinsRaw = ""
    func body(content: Content) -> some View {
        let pinned = pinsRaw.split(separator: "|").contains { $0 == id }
        content
            .swipeActions(edge: .leading) { button(pinned).tint(Theme.wine) }
            .contextMenu { button(pinned) }
    }
    func button(_ pinned: Bool) -> some View {
        Button { SectionMemory.togglePin(id) } label: { Label(pinned ? "إلغاء التثبيت" : "ثبّت فوق", systemImage: pinned ? "pin.slash" : "pin") }
    }
}
extension View { func sectionPinning(_ id: String) -> some View { modifier(SectionPinning(id: id)) } }

// MARK: - صفوف الأقسام وصفحاتها

/// صف قسم أو صفحة: أيقونة هادية، اسم، سطر وش داخلها، ورقم في الطرف.
struct SectionRowFace: View {
    let title: String, icon: String
    var note = ""
    var badge: String? = nil
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Theme.muted).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.text)
                if !note.isEmpty { Text(note).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: Space.s)
            if let badge { Text(badge).foregroundStyle(Theme.muted) }
        }
        .frame(minHeight: 32).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// مجموعات صفوف: لصفحة من «المزيد» أو لزر «أقسام» في تبويب. الأقسام المجموعة في صفحة وحدة لها صف واحد.
struct SectionRows: View {
    @Environment(AppModel.self) private var model
    let shelves: [SectionShelf]
    /// رقم جنب قسم («اكتمال مكتبتك» ٩٨٪).
    var badges: [String: String] = [:]
    /// nil = روابط تنقل عادية.
    var pick: ((Route) -> Void)? = nil
    var body: some View {
        let catalog = Dictionary(AppSection.catalog(model).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        ForEach(shelves) { shelf in
            let rows = shelf.rows.compactMap { catalog[$0] }
            if !rows.isEmpty { PageSection(shelf.title) { ForEach(rows) { row($0) } } }
        }
    }
    @ViewBuilder private func row(_ s: AppSection) -> some View {
        let family = SectionMap.family(s.id)
        let face = SectionRowFace(title: family?.title ?? s.title, icon: s.icon, note: family.map { $0.tabs.map(\.title).joined(separator: "، ") } ?? "", badge: badges[s.id])
        Group {
            if let pick { Button { pick(s.route) } label: { face } } else { NavigationLink(value: s.route) { face } }
        }.sectionPinning(s.id).accessibilityIdentifier("section.\(s.id)")
    }
}

/// صفحة صف من «المزيد».
struct SectionHubPage: View {
    @Environment(AppModel.self) private var model
    let hub: SectionHub
    @State private var health: Int?
    @State private var healthRev = -1
    var body: some View {
        ThemedList {
            SectionRows(shelves: SectionMap.shelves(hub), badges: health.map { ["health": "\($0)٪"] } ?? [:])
            if hub == .data {
                PageSection("كيف نحميها") {
                    fact("بوابة +18", "أي سجل عمره أقل من 18 أو تاريخ ميلاده ناقص بالكامل أو غير صالح يُرفض في الحفظ والاستيراد والعرض والبحث.")
                    fact("بياناتك على جهازك", "لا حسابات ولا خوادم. القاعدة والصور داخل التطبيق وخارج نسخ iCloud.")
                }
            }
        }
        .themedScreen()
        .navigationTitle(hub.title).navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) {
            guard hub == .care, healthRev != model.revision else { return }
            health = LibraryHealth.compute(model).score; healthRev = model.revision
        }
    }
    private func fact(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(t).font(Theme.font(TextSize.body, .semibold)); Text(s).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineSpacing(3) }
    }
}

extension EnvironmentValues {
    /// اسم القسم المفتوح من الفهرس: صفحته تاخذه عنوان، فالاسم واحد في كل مكان.
    @Entry var sectionTitle: String? = nil
}
private struct PageTitle: ViewModifier {
    @Environment(\.sectionTitle) private var fromMap
    let title: String
    func body(content: Content) -> some View { content.navigationTitle(fromMap ?? title) }
}
extension View {
    /// عنوان صفحة قسم: اسمه في الفهرس، و[title] لو انفتحت من مكان ثاني.
    func pageTitle(_ title: String) -> some View { modifier(PageTitle(title: title)) }
}

/// أقسام متقاربة في صفحة وحدة: كل معرّف يفتح تبويبه، ومحتواه نفس محتوى القسم.
struct SectionFamilyPage: View {
    let family: SectionFamily
    let start: String
    @State private var picked: String?
    var body: some View {
        let on = picked ?? start
        VStack(spacing: 0) {
            Color.clear.frame(height: 1)   // iOS 26: أول صف أفقي ملاصق لشريط البحث ينرسم فاضي
            ScrollViewReader { row in
                ChipRow {
                    ForEach(family.tabs, id: \.id) { t in Chip(text: t.title, on: t.id == on) { picked = t.id }.accessibilityIdentifier("family.\(t.id)").id(t.id) }
                }.onAppear { row.scrollTo(on) }   // آخر تبويب يكون برا الشاشة
            }
            Group { if let s = AppSection.byId[on] { RoutePage(r: s.route) } }
                .id(on).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.sectionTitle, family.title)
    }
}

// MARK: - «أقسام» داخل المكتبة والأعمال واكتشف

extension EnvironmentValues {
    /// يفتح وجهة في مسار التبويب الحالي (للشيتات: تتقفل ثم تُفتح الشاشة خلفها).
    @Entry var openRoute: (Route) -> Void = { _ in }
}

/// أقسام تبويب واحد بمجموعاتها.
struct SectionShelves: View {
    let home: SectionHome
    var pick: ((Route) -> Void)? = nil
    var body: some View {
        ThemedList { SectionRows(shelves: SectionMap.shelves(home), pick: pick) }
            .themedScreen()
            .navigationTitle("أقسام \(home.title)")
    }
}

private struct SectionsEntry: ViewModifier {
    @Environment(\.openRoute) private var openRoute
    let home: SectionHome
    @State private var showing = false
    @State private var picked: Route?
    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("أقسام") { showing = true }.accessibilityLabel("أقسام \(home.title)").accessibilityIdentifier("sections.open")
                }
            }
            .sheet(isPresented: $showing, onDismiss: { if let r = picked { picked = nil; openRoute(r) } }) {
                NavigationStack {
                    SectionShelves(home: home) { picked = $0; showing = false }
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { showing = false } } }
                }
                .presentationDetents([.medium, .large])
            }
    }
}
extension View {
    /// زر «أقسام» في شريط التبويب.
    func sectionsEntry(_ home: SectionHome) -> some View { modifier(SectionsEntry(home: home)) }
}

// MARK: - فحص الأقسام (اختبار المحاكي فقط: ‎-UITestSections)

/// يفتح كل أقسام الفهرس واحدًا بعد الثاني؛ الزر يكتب «id:open» لما تظهر الشاشة فعلًا (من «آخر ما فتحت»).
struct SectionWalker: View {
    static var enabled: Bool { DemoData.enabled && ProcessInfo.processInfo.arguments.contains("-UITestSections") }
    @State private var path = NavigationPath()
    @State private var index = -1
    @AppStorage(SectionMemory.recentKey) private var recentRaw = ""
    private var label: String {
        guard index >= 0 else { return "start" }
        guard index < AppSection.all.count else { return "done:\(AppSection.all.count)" }
        let id = AppSection.all[index].id
        return recentRaw.split(separator: "|").first.map(String.init) == id ? id + ":open" : id + ":…"
    }
    var body: some View {
        NavigationStack(path: $path) { Theme.bg.ignoresSafeArea().routes() }
            .overlay(alignment: .bottom) {
                if !ProcessInfo.processInfo.arguments.contains("-UITestOpen") { Button {
                    index += 1
                    path = NavigationPath()
                    guard index < AppSection.all.count else { return }
                    let route = AppSection.all[index].route
                    Task { try? await Task.sleep(for: .milliseconds(300)); path.append(route) }
                } label: { Text(label).frame(width: 200, height: 44).background(.black) }
                .accessibilityIdentifier("sections.next").padding(.bottom, 40) }
            }
            .onAppear {
                recentRaw = ""
                let a = ProcessInfo.processInfo.arguments   // ‎-UITestOpen <id>: قسم واحد على طول
                if path.isEmpty, let i = a.firstIndex(of: "-UITestOpen"), i + 1 < a.count, let s = AppSection.all.first(where: { $0.id == a[i + 1] }) { path.append(s.route) }
            }
    }
}
