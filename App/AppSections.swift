import SwiftUI
import FavCore

/// فهرس واحد لكل أقسام التطبيق — تستخدمه «المزيد» (مجمّعة في فئات) و«بحث في كل شي» (يجد القسم باسمه أو بكلمة منه).
/// أي قسم جديد يُضاف هنا مرة واحدة فيظهر في المكانين، فلا يضيع قسم ولا يتكرر.
enum SectionGroup: String, CaseIterable, Identifiable {
    case browse = "تصفّح واكتشف"
    case library = "مكتبتي وترتيبي"
    case clips = "المقاطع والمصادر"
    case insights = "تحليلات وذكاء"
    case data = "بياناتك والنسخ الاحتياطي"
    case settings = "الإعدادات والخصوصية"
    case tools = "أدوات وصيانة"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .browse: return "safari"
        case .library: return "books.vertical"
        case .clips: return "play.rectangle.on.rectangle"
        case .insights: return "chart.xyaxis.line"
        case .data: return "externaldrive.badge.timemachine"
        case .settings: return "gearshape"
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

struct AppSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let group: SectionGroup
    /// كلمات إضافية يجدها البحث (مرادفات وأسماء قديمة).
    let keys: String
    let route: Route?
    let view: (() -> AnyView)?

    init(_ id: String, _ title: String, _ icon: String, _ group: SectionGroup, keys: String = "", route: Route) {
        self.id = id; self.title = title; self.icon = icon; self.group = group; self.keys = keys; self.route = route; self.view = nil
    }
    init(_ id: String, _ title: String, _ icon: String, _ group: SectionGroup, keys: String = "", view: @escaping () -> AnyView) {
        self.id = id; self.title = title; self.icon = icon; self.group = group; self.keys = keys; self.route = nil; self.view = view
    }

    func matches(_ nq: String) -> Bool { !nq.isEmpty && (norm(title).contains(nq) || norm(keys).contains(nq) || norm(group.rawValue).contains(nq)) }

    @ViewBuilder var link: some View {
        Group {
            if let route { NavigationLink(value: route) { Label(title, systemImage: icon) } }
            else if let view { NavigationLink { view().themedScreen().onAppear { SectionMemory.noteOpened(id) } } label: { Label(title, systemImage: icon) } }
        }
        .swipeActions(edge: .leading) {
            let pinned = SectionMemory.list(SectionMemory.pinsKey).contains(id)
            Button { SectionMemory.togglePin(id) } label: { Label(pinned ? "إلغاء التثبيت" : "ثبّت", systemImage: pinned ? "pin.slash" : "pin") }.tint(Theme.gold)
        }
        .contextMenu {
            let pinned = SectionMemory.list(SectionMemory.pinsKey).contains(id)
            Button { SectionMemory.togglePin(id) } label: { Label(pinned ? "إلغاء التثبيت" : "ثبّت فوق", systemImage: pinned ? "pin.slash" : "pin") }
        }
    }

    @MainActor static func catalog(_ m: AppModel) -> [AppSection] {
        var a: [AppSection] = [
            // تصفّح واكتشف
            .init("news", "آخر الأخبار", "newspaper", .browse, keys: "اخبار جديد تحديثات صحافة", route: .news),
            .init("calendar", "التقويم", "calendar", .browse, keys: "اصدارات قادمة مواعيد اعياد ميلاد", route: .calendar),
            .init("young", "18–21", "person.crop.circle.badge.plus", .browse, keys: "صغيرات جدد شابات", route: .young),
            .init("countries", "البلدان", "globe", .browse, keys: "دول جنسية", route: .countries),
            .init("cohorts", "الدفعات (سنة البداية)", "clock.arrow.circlepath", .browse, keys: "سنة بداية جيل", route: .cohorts),
            .init("tags", "تصفّح بالوسوم", "tag", .browse, keys: "تاغ وسم تصنيف", route: .tags),
            .init("studios", "استوديوهاتي", "building.2", .browse, keys: "شركات استديو", route: .myStudios),
            .init("fresh", "الجديد في مكتبتك", "sparkles.rectangle.stack", .browse, keys: "جديد رائج اصدارات حديثة هذا الاسبوع", route: .fresh),
            .init("career", "حالة المسيرة (رجعوا / متوقفات)", "arrow.uturn.backward.circle", .browse, keys: "اعتزلت رجعت نشطة متوقفة عودة مسيرة", route: .careerStatus),
            .init("records", "الأرقام القياسية", "trophy", .insights, keys: "ارقام قياسية اطول اكثر اصغر", route: .records),
            .init("studioMonth", "استوديو الشهر", "building.2.crop.circle", .browse, keys: "استوديو الشهر انشط", route: .studioMonth),
            .init("debuts", "البدايات (أول عمل لكل ممثلة)", "flag", .browse, keys: "بداية اول عمل بدايات", route: .debuts),
            .init("worldmap", "خريطة مكتبتك", "map", .browse, keys: "خريطة دول عالم بلد", route: .worldMap),
            .init("race", "سباق السنة", "flag.checkered", .browse, keys: "سباق انتاج الاكثر اعمال هالسنة", route: .race),
            .init("guess", "خمّن مين", "questionmark.circle", .browse, keys: "لعبة تخمين صور", view: { AnyView(GuessGameView()) }),
            .init("dreams", "ثنائيات تتمناها", "person.2.wave.2", .browse, keys: "ثنائي امنية مع بعض", view: { AnyView(DreamPairsView()) }),
            .init("directors", "المخرجون", "megaphone", .browse, keys: "مخرج اخراج", route: .directors),
            .init("journey", "رحلة اكتشاف", "point.topleft.down.to.point.bottomright.curvepath", .browse, keys: "رحلة اقتراح", route: .journey),
            // مكتبتي وترتيبي
            .init("gallery", "الاستديو (صورك)", "photo.on.rectangle.angled", .library, keys: "استديو صور البوم معرض", route: .gallery),
            .init("missed", "أعمال فاتتك", "exclamationmark.circle", .library, keys: "فاتني ما شفتها لم اشاهد ناقص", route: .missed),
            .init("series", "السلاسل (أجزاء الأعمال)", "square.stack.3d.up", .library, keys: "سلسلة اجزاء part جزء", route: .series),
            .init("movies", "الأفلام الكاملة", "film.stack", .library, keys: "افلام فيلم كامل dvd", route: .movies),
            .init("top", "ترتيبي", "list.number", .library, keys: "ترتيب افضل قائمة توب", route: .topList),
            .init("rating", "التقييم", "star.leadinghalf.filled", .library, keys: "تقييم جلسات قارن مقارنة مراجعة ثقة احصائيات ترتيب معايير", route: .ratingHub),
            .init("compare", "مقارنة", "rectangle.split.3x1", .library, keys: "قارن", route: .compare([])),
            .init("pairs", "الثنائيات", "person.2", .library, keys: "ثنائي مشترك", route: .pairings),
            .init("bracket", "البطولة", "trophy", .library, keys: "تحدي مواجهة", route: .bracket),
            .init("missing", "الأعمال الناقصة", "rectangle.badge.xmark", .library, keys: "ناقص مفقود", route: .missing(nil)),
            .init("journal", "يومياتي", "book", .library, keys: "مذكرات مشاهدة سجل", route: .journal),
            // المقاطع والمصادر
            .init("watch", "المشاهدة (إضافات Nuvio)", "play.tv", .clips, keys: "مشاهدة نوفيو nuvio stremio ستريميو ريل ديبريد real debrid افلام تشغيل", route: .watch),
            .init("tvsync", "ربط التلفزيون", "tv", .clips, keys: "تلفزيون تلفاز شاشة اندرويد android tv مزامنة ربط qr", route: .tvSync),
            .init("reels", "مقاطع", "play.rectangle.on.rectangle", .clips, keys: "ريلز فيديو مقاطع", route: .reels),
            .init("social", "حسابات X وانستقرام وRedGIFs وBluesky", "person.crop.square.badge.video", .clips, keys: "تويتر انستا حسابات سوشل تواصل", route: .social),
            .init("network", "الشبكة ومصادر المقاطع", "network", .clips, keys: "شبكة جودة مصادر", route: .network),
            .init("stash", "مكتبة Stash", "server.rack", .clips, keys: "ستاش خادم سيرفر", route: .stash),
            .init("sources", "بحث في StashDB وThePornDB", "magnifyingglass.circle", .clips, keys: "مصادر بحث اونلاين اضافة ممثلة", route: .sources(nil)),
            .init("faces", "ابحث بصورة (الوجه)", "face.smiling", .clips, keys: "وجه صورة تعرف", route: .faces),
            // تحليلات وذكاء
            .init("taste", "ملف ذوقك", "person.crop.circle.badge.checkmark", .insights, keys: "ذوقي تفضيلاتي ملف شكل عمر", route: .taste),
            .init("intel", "ذكاء المفضلة", "brain.head.profile", .insights, keys: "ذكاء اقتراحات توصيات", route: .intelligence),
            .init("stats", "الإحصائيات وملخص السنة", "chart.bar", .insights, keys: "احصائيات ارقام سنة", route: .stats),
            .init("recap", "ملخص الشهر", "calendar.badge.clock", .insights, keys: "شهر ملخص", route: .recap),
            // بياناتك
            .init("autobackup", "النسخ الاحتياطي التلقائي", "clock.arrow.2.circlepath", .data, keys: "نسخ احتياطي تلقائي اسبوعي icloud ملفات حفظ", view: { AnyView(AutoBackupView()) }),
            .init("import", "استيراد نسخة احتياطية", "square.and.arrow.down", .data, keys: "استيراد استرجاع نسخة", view: { AnyView(ImportView()) }),
            .init("export", "تصدير نسخة احتياطية", "square.and.arrow.up", .data, keys: "تصدير نسخة مشفرة", view: { AnyView(ExportView()) }),
            // الإعدادات
            .init("keys", "مفاتيح ThePornDB وStashDB", "key", .settings, keys: "مفتاح api توكن", view: { AnyView(KeysView()) }),
            .init("privacy", "القفل والإخفاء", "lock", .settings, keys: "رمز سري قفل face id تمويه خصوصية", view: { AnyView(PrivacySettingsView()) }),
            .init("appearance", "المظهر (لون التمييز)", "paintpalette", .settings, keys: "لون ثيم شكل", route: .appearance),
            .init("notify", "التنبيهات", "bell", .settings, keys: "اشعارات تنبيه", view: { AnyView(NotificationsView()) }),
            // أدوات وصيانة
            .init("find", "بحث في كل شي", "magnifyingglass", .tools, keys: "بحث شامل لغة طبيعية وصف", route: .find),
            .init("tools", "الأدوات", "wrench.and.screwdriver", .tools, keys: "ادوات تنظيف تكرار", route: .tools),
            .init("review", "مراجعة البيانات", "checkmark.shield", .tools, keys: "صور غلط مو لها معتزلة نشطة مسيرة هوية تصحيح مراجعة", view: { AnyView(DataReviewView()) }),
            .init("health", "اكتمال مكتبتك", "chart.pie", .tools, keys: "ناقص بيانات تكميل اكتمال مخرج صور ميلاد", view: { AnyView(DataHealthView()) }),
            .init("srchealth", "حالة مصادر المقاطع", "stethoscope", .clips, keys: "مصادر تويتر انستا جلب مشكلة جلسة", view: { AnyView(SourceHealthView()) }),
            .init("diag", "الأداء والأعطال", "stethoscope", .tools, keys: "اداء بطء تعليق اعطال كراش سجل", route: .diagnostics),
        ]
        for x in a { if let r = x.route { SectionMemory.routeIndex[r] = x.id } }
        if m.store.hasRollbackPoint {
            a.append(.init("rollback", "التراجع عن آخر استيراد", "arrow.uturn.backward", .data, keys: "تراجع استرجاع", view: { AnyView(RollbackView()) }))
        }
        return a
    }
}
