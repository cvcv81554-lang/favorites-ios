import Foundation

/// المجلد المشترك بين التطبيق والويدجت وإضافة المشاركة. AltStore يغيّر اسم المجموعة وقت التوقيع ويكتب الاسم الجديد في Info.plist
/// (ALTAppGroups)؛ وممكن ما تكون موجودة أصلًا، فكل من يستخدمه يمشي بدونه.
enum SharedFolder {
    static let group = "group.com.favlib.favoritesnative"
    static let url: URL? = {
        let signed = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []).filter { $0.contains(group) }
        for g in signed + [group] { if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) { return u } }
        return nil
    }()
    /// اللي وصل من زر المشاركة وينتظر التطبيق.
    static var inbox: URL? { url?.appendingPathComponent("inbox", isDirectory: true) }
}
