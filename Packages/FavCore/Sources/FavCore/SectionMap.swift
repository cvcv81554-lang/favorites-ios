import Foundation

/// مكان كل قسم في التطبيق: كل معرّف له مكان واحد، بنفس ترتيب العرض.
/// أقسام التبويبات تنفتح من زر «أقسام» فيها، والباقي في «المزيد»: ثمان صفحات بعناوين.
/// العناوين والأيقونات والشاشات في App/AppSections.swift. المعرّفات محفوظة عند المستخدم (تثبيت، شريط سفلي) فلا تتغيّر.
public enum SectionHome: String, CaseIterable, Sendable, Identifiable {
    case library, works, discover, more
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .library: return "المكتبة"
        case .works: return "الأعمال"
        case .discover: return "اكتشف"
        case .more: return "المزيد"
        }
    }
}

/// صفوف «المزيد»: كل صف صفحة.
public enum SectionHub: String, CaseIterable, Sendable, Identifiable {
    case watch, stats, rate, lists, tv, look, data, care
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .watch: return "المشاهدة والمقاطع"
        case .stats: return "يومياتك وإحصائياتك"
        case .rate: return "التقييم والألعاب"
        case .lists: return "قوائمك وصورك"
        case .tv: return "التلفزيون"
        case .look: return "المظهر والتنبيهات"
        case .data: return "الخصوصية والبيانات"
        case .care: return "الصيانة"
        }
    }
}

/// أقسام في صفحة وحدة بتبويبات: كل معرّف يفتح تبويبه.
public struct SectionFamily: Sendable, Identifiable {
    public let title: String
    /// (المعرّف، اسم التبويب) بالترتيب.
    public let tabs: [(id: String, title: String)]
    public var id: String { tabs[0].id }
    public var ids: [String] { tabs.map(\.id) }
}

public struct SectionShelf: Sendable, Identifiable {
    public let home: SectionHome
    /// صفحته في «المزيد»؛ nil لأقسام التبويبات.
    public let hub: SectionHub?
    public let title: String
    /// صف لكل قسم، أو لكل صفحة بتبويبات (معرّف أول تبويب).
    public let rows: [String]
    public var ids: [String] { rows.flatMap { SectionMap.family($0)?.ids ?? [$0] } }
    public var id: String { [home.rawValue, hub?.rawValue ?? "", title].joined(separator: "/") }

    init(home: SectionHome, title: String, rows: [String]) { self.home = home; hub = nil; self.title = title; self.rows = rows }
    init(_ hub: SectionHub, _ title: String, _ rows: [String]) { home = .more; self.hub = hub; self.title = title; self.rows = rows }
}

public enum SectionMap {
    /// أكثر عدد صفوف تحت عنوان واحد.
    public static let maxRows = 6

    public static let families: [SectionFamily] = [
        .init(title: "المسيرة", tabs: [("career", "حالتهن"), ("cohorts", "سنة البداية")]),
        .init(title: "البلدان", tabs: [("countries", "القائمة"), ("worldmap", "الخريطة")]),
        .init(title: "الثنائيات", tabs: [("pairs", "اشتغلوا مع بعض"), ("starmap", "الخريطة"), ("dreams", "تتمناها")]),
        .init(title: "أعمال فاتتك", tabs: [("missed", "ما شفتها"), ("missing", "مو في خادمك")]),
        .init(title: "استديوهاتي", tabs: [("studios", "أتابعها"), ("studioMonth", "استديو الشهر")]),
        .init(title: "وش أشوف", tabs: [("evening", "حسب مزاجك"), ("random", "سحب عشوائي")]),
        .init(title: "محفوظاتي", tabs: [("saved", "للمشاهدة"), ("worklists", "القوائم"), ("moments", "اللحظات")]),
        .init(title: "إعدادات المقاطع", tabs: [("social", "الحسابات"), ("network", "الشبكة والتحميل"), ("srchealth", "حالة المصادر")]),
        .init(title: "إحصائياتك", tabs: [("stats", "السنة"), ("recap", "الشهر"), ("watchstats", "المشاهدة"), ("records", "أرقام قياسية"), ("achievements", "إنجازات"), ("liststats", "أي قائمة")]),
        .init(title: "رتّبهن", tabs: [("top", "ترتيبي"), ("tiers", "المستويات"), ("duel", "المواجهة"), ("bracket", "البطولة")]),
        .init(title: "قوائمك", tabs: [("lists", "ممثلات"), ("smartlists", "ذكية"), ("wishlist", "أمنيات")]),
        .init(title: "النسخة الاحتياطية", tabs: [("autobackup", "تلقائية"), ("export", "تصدير"), ("import", "استيراد")]),
        .init(title: "اكتمال مكتبتك", tabs: [("health", "الملخص"), ("completeness", "الأقل اكتمالًا")]),
        .init(title: "مراجعة البيانات", tabs: [("review", "تحتاج نظرة"), ("changes", "فروق المصادر")]),
    ]

    public static let shelves: [SectionShelf] = [
        .init(home: .library, title: "تصفّحهن", rows: ["young", "countries", "career", "pairs"]),
        .init(home: .works, title: "الجديد والقادم", rows: ["fresh", "calendar", "missed", "debuts"]),
        .init(home: .works, title: "تصفّحها", rows: ["studios", "series", "movies", "directors", "tags"]),
        .init(home: .works, title: "الليلة", rows: ["evening", "onthisday"]),
        .init(home: .discover, title: "ذوقك", rows: ["taste", "intel", "journey", "news", "ignored"]),
        .init(home: .discover, title: "دوّر", rows: ["find", "sources", "faces"]),

        .init(.watch, "المشاهدة", ["watch", "saved", "addlink", "downloads"]),
        .init(.watch, "المقاطع", ["reels", "stash", "social"]),
        .init(.watch, "من وين نجيبها", ["addons", "sitesettings"]),
        .init(.stats, "يومياتك", ["journal", "mostplayed", "fx"]),
        .init(.stats, "أرقامك", ["stats", "yearstory"]),
        .init(.rate, "قيّم", ["rating", "quickrate", "compare"]),
        .init(.rate, "العب", ["top", "guess", "race"]),
        .init(.lists, "القوائم", ["lists"]),
        .init(.lists, "الصور", ["gallery", "photosearch", "looks", "covers"]),
        .init(.tv, "التلفزيون", ["tvremote", "tvsync"]),
        .init(.look, "المظهر", ["appearance", "homelayout", "tabbar"]),
        .init(.look, "التنبيهات", ["notify", "reminders"]),
        .init(.data, "الخصوصية", ["privacy", "keys"]),
        .init(.data, "بياناتك", ["autobackup", "rollback"]),
        .init(.care, "بيانات مكتبتك", ["health", "review", "duplicates", "care", "history"]),
        .init(.care, "التطبيق", ["diag", "tools"]),
    ]

    /// أسماء الفئات القديمة: اللي تعوّد يبحث بها يلقى نفس الأقسام.
    static let formerGroups: [String: [String]] = [
        "تصفّح واكتشف": ["news", "calendar", "young", "countries", "cohorts", "tags", "studios", "fresh", "career", "studioMonth", "debuts", "worldmap", "race", "guess", "dreams", "directors", "journey"],
        "مكتبتي وترتيبي": ["gallery", "missed", "series", "movies", "top", "rating", "compare", "pairs", "bracket", "missing", "journal"],
        "المقاطع والمصادر": ["watch", "tvsync", "reels", "social", "network", "stash", "sources", "faces", "srchealth"],
        "تحليلات وذكاء": ["records", "taste", "intel", "stats", "recap"],
        "بياناتك والنسخ الاحتياطي": ["autobackup", "import", "export", "rollback"],
        "الإعدادات والخصوصية": ["keys", "privacy", "appearance", "notify"],
        "أدوات وصيانة": ["find", "tools", "review", "health", "diag"],
    ]

    /// مجموعات ترتيب v3 (قبل 2026-12-26)، للبحث.
    static let formerShelves: [String: [String]] = [
        "تصفّح الممثلات": ["young", "countries", "cohorts", "career", "worldmap", "starmap"],
        "التقييم والترتيب": ["rating", "quickrate", "top", "compare", "duel", "bracket", "tiers", "pairs"],
        "الصور والقوائم": ["gallery", "photosearch", "covers", "looks", "lists", "smartlists", "wishlist"],
        "الجديد والناقص": ["fresh", "calendar", "missed", "missing", "debuts", "onthisday"],
        "تصفّح الأعمال": ["series", "movies", "studios", "studioMonth", "directors", "tags"],
        "مشاهدتك": ["journal", "moments", "mostplayed", "reminders", "worklists", "evening", "random"],
        "ذوقك والجديد عنهن": ["taste", "intel", "journey", "news", "ignored"],
        "البحث في المصادر": ["sources", "faces"],
        "ألعاب": ["guess", "dreams", "race", "duel", "bracket"],
        "المشاهدة والمقاطع": ["watch", "addlink", "tvremote", "reels", "social", "stash", "network", "srchealth"],
        "الإحصائيات والإنجازات": ["stats", "yearstory", "liststats", "recap", "records", "achievements"],
        "بياناتك والنسخ الاحتياطي": ["tvsync", "autobackup", "import", "export", "rollback"],
        "الإعدادات والخصوصية": ["privacy", "appearance", "tabbar", "notify", "keys"],
        "أدوات وصيانة": ["find", "tools", "review", "changes", "history", "health", "completeness", "duplicates", "care", "diag"],
    ]

    /// عناوين v3 للأقسام اللي تغيّر اسمها: تبقى كلمات بحث.
    public static let formerTitles: [String: String] = [
        "young": "18–21", "cohorts": "الدفعات (سنة البداية)", "career": "حالة المسيرة (رجعوا / متوقفات)", "starmap": "خريطة اللي اشتغلوا مع بعض", "worldmap": "خريطة مكتبتك",
        "quickrate": "جلسة تقييم سريعة (نجوم)", "duel": "المواجهة (Elo)", "tiers": "المستويات S·A·B·C·D",
        "gallery": "الاستديو (صورك)", "photosearch": "ابحث في صورك بالوصف", "covers": "أفضل غلاف وصور ضعيفة", "lists": "قوائمي", "smartlists": "قوائم ذكية وفلاتر محفوظة",
        "missing": "الأعمال الناقصة", "debuts": "البدايات (أول عمل لكل ممثلة)", "onthisday": "في مثل هذا اليوم",
        "series": "السلاسل (أجزاء الأعمال)", "studios": "استوديوهاتي", "studioMonth": "استوديو الشهر", "tags": "تصفّح بالوسوم",
        "evening": "مزاج الليلة (سهرة)", "news": "آخر الأخبار", "ignored": "اللي ما يُقترح عليك", "sources": "بحث في StashDB وThePornDB", "faces": "ابحث بصورة (الوجه)",
        "watch": "المشاهدة (إضافات Nuvio)", "reels": "مقاطع", "social": "حسابات X وانستقرام وRedGIFs وBluesky", "stash": "مكتبة Stash", "network": "الشبكة ومصادر المقاطع", "srchealth": "حالة مصادر المقاطع",
        "stats": "الإحصائيات وملخص السنة", "liststats": "إحصائيات أي قائمة",
        "autobackup": "النسخ الاحتياطي التلقائي", "import": "استيراد نسخة احتياطية", "export": "تصدير نسخة احتياطية", "rollback": "التراجع عن آخر استيراد",
        "appearance": "المظهر (لون التمييز)", "tabbar": "خصّص الشريط السفلي", "keys": "مفاتيح ThePornDB وStashDB",
        "find": "بحث في كل شي", "tools": "الأدوات", "changes": "تغيّرات المصادر", "completeness": "الأقل اكتمالًا (صحة المكتبة)", "care": "المحذوفات وفحص الصور",
    ]

    public static let ids: [String] = shelves.flatMap(\.ids)
    private static let familyOf: [String: SectionFamily] = Dictionary(families.flatMap { f in f.ids.map { ($0, f) } }, uniquingKeysWith: { a, _ in a })
    private static let shelfOf: [String: SectionShelf] = Dictionary(shelves.flatMap { s in s.ids.map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
    private static let formerOf: [String: String] = Dictionary((Array(formerGroups) + Array(formerShelves)).flatMap { g in g.value.map { ($0, g.key) } }, uniquingKeysWith: { $0 + " " + $1 })

    /// الصفحة اللي فيها هالقسم تبويب، إذا فيها أكثر من واحد.
    public static func family(_ id: String) -> SectionFamily? { familyOf[id] }
    public static func shelf(_ id: String) -> SectionShelf? { shelfOf[id] }
    public static func shelves(_ home: SectionHome) -> [SectionShelf] { shelves.filter { $0.home == home } }
    public static func shelves(_ hub: SectionHub) -> [SectionShelf] { shelves.filter { $0.hub == hub } }

    /// نص البحث الإضافي لقسم: مكانه الحين، واسمه ومجموعته القديمين.
    public static func searchWords(_ id: String) -> String {
        [shelfOf[id]?.home.title, shelfOf[id]?.hub?.title, shelfOf[id]?.title, familyOf[id]?.title, formerTitles[id], formerOf[id]].compactMap { $0 }.joined(separator: " ")
    }
}

/// ترتيب القوائم اللي تنفتح على العمل أو الفيديو، في كل مكان وبالتطبيقين (docs/MENUS.md).
public enum CardAction: String, CaseIterable, Sendable, Identifiable {
    case play, next, sources, tv, tonight, captions
    case queue, seen, rate, plays
    case page, similar, people, maker, remind
    case fix, oldCopy
    case dontSuggest, notHer, hide
    public var id: String { rawValue }

    /// المجموعات بالترتيب، وبين كل وحدة والثانية خط.
    public static let groups: [[CardAction]] = [
        [.play, .next, .sources, .tv, .tonight, .captions],
        [.queue, .seen, .rate, .plays],
        [.page, .similar, .people, .maker, .remind],
        [.fix, .oldCopy],
        [.dontSuggest, .notHer, .hide],
    ]
    /// اللي ينعرض من [has]، بنفس الترتيب وبدون مجموعات فاضية.
    public static func layout(_ has: Set<CardAction>) -> [[CardAction]] { groups.map { $0.filter(has.contains) }.filter { !$0.isEmpty } }
}

/// ترتيب جديد بعد ما سحب صف بين الظاهرة بس: المخفية تبقى في أماكنها.
public func reorderShown<T: Hashable>(_ all: [T], shown: [T]) -> [T] {
    let set = Set(shown)
    var next = shown.makeIterator()
    return all.map { set.contains($0) ? next.next() ?? $0 : $0 }
}
