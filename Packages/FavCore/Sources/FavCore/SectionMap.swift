import Foundation

/// مكان كل قسم في التطبيق: كل معرّف له بيت واحد (تبويب) ومجموعة واحدة داخله، بنفس ترتيب العرض.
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

public struct SectionShelf: Sendable, Identifiable {
    public let home: SectionHome
    public let title: String
    public let ids: [String]
    public var id: String { home.rawValue + "/" + title }
}

public enum SectionMap {
    public static let shelves: [SectionShelf] = [
        .init(home: .library, title: "تصفّح الممثلات", ids: ["young", "countries", "cohorts", "career", "worldmap", "starmap"]),
        .init(home: .library, title: "التقييم والترتيب", ids: ["rating", "quickrate", "top", "compare", "duel", "bracket", "tiers", "pairs"]),
        .init(home: .library, title: "الصور والقوائم", ids: ["gallery", "photosearch", "covers", "looks", "lists", "smartlists", "wishlist"]),
        .init(home: .works, title: "الجديد والناقص", ids: ["fresh", "calendar", "missed", "missing", "debuts", "onthisday"]),
        .init(home: .works, title: "تصفّح الأعمال", ids: ["series", "movies", "studios", "studioMonth", "directors", "tags"]),
        .init(home: .works, title: "مشاهدتك", ids: ["journal", "moments", "mostplayed", "reminders", "worklists", "evening", "random"]),
        .init(home: .discover, title: "ذوقك والجديد عنهن", ids: ["taste", "intel", "journey", "news", "ignored"]),
        .init(home: .discover, title: "البحث في المصادر", ids: ["sources", "faces"]),
        .init(home: .discover, title: "ألعاب", ids: ["guess", "dreams", "race"]),
        .init(home: .more, title: "المشاهدة والمقاطع", ids: ["watch", "addlink", "tvremote", "reels", "social", "stash", "network", "srchealth"]),
        .init(home: .more, title: "الإحصائيات والإنجازات", ids: ["stats", "yearstory", "liststats", "recap", "records", "achievements"]),
        .init(home: .more, title: "بياناتك والنسخ الاحتياطي", ids: ["tvsync", "autobackup", "import", "export", "rollback"]),
        .init(home: .more, title: "الإعدادات والخصوصية", ids: ["privacy", "appearance", "tabbar", "notify", "keys"]),
        .init(home: .more, title: "أدوات وصيانة", ids: ["find", "tools", "review", "changes", "history", "health", "completeness", "duplicates", "care", "diag"]),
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

    public static let ids: [String] = shelves.flatMap(\.ids)
    private static let shelfOf: [String: SectionShelf] = Dictionary(shelves.flatMap { s in s.ids.map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
    private static let formerOf: [String: String] = Dictionary(formerGroups.flatMap { g in g.value.map { ($0, g.key) } }, uniquingKeysWith: { a, _ in a })

    public static func shelf(_ id: String) -> SectionShelf? { shelfOf[id] }
    public static func shelves(_ home: SectionHome) -> [SectionShelf] { shelves.filter { $0.home == home } }

    /// نص البحث الإضافي لقسم: تبويبه ومجموعته واسم فئته القديم.
    public static func searchWords(_ id: String) -> String {
        [shelfOf[id]?.home.title, shelfOf[id]?.title, formerOf[id]].compactMap { $0 }.joined(separator: " ")
    }
}
