import Foundation

extension Array {
    /// بلا تكرار، أول ظهور يبقى.
    func uniq<K: Hashable>(_ key: (Element) -> K) -> [Element] { var s = Set<K>(); return filter { s.insert(key($0)).inserted } }
}

/// قاعدة كل قائمة يتصفّحها: اللي شافه ما يتحرك، والجديد بعده، لين يطلب هو ترتيب جديد. نفسها tv/.../watch/ListHold.kt.
public struct ListHold: Sendable {
    /// الاختيار اللي ترتّبت عليه القائمة (تبويب، فلاتر، نوع…): تغيّر = ترتيب جديد.
    public private(set) var key = ""
    public private(set) var shown: [BrowseEntry] = []
    /// كم وصلت بعد ما وقف الترتيب، ومكانها الأفضل فوق («نتايج جديدة»). 0 = الترتيب الجديد ما يغيّر شي يستاهل.
    public private(set) var fresh = 0
    private var seen = Set<String>()

    public init() {}

    /// [new]: أفضل ترتيب الحين. [moving]: نزل بين البطاقات أو دخلها. [all] و[hidden]: مثل [WatchBrowse.keepPlaces].
    public mutating func take(_ new: [BrowseEntry], key: String, moving: Bool, all: [BrowseEntry] = [], hidden: Set<String> = []) {
        guard moving, key == self.key, !shown.isEmpty else {
            self.key = key; shown = new; fresh = 0; seen = Set(new.map(\.id))
            return
        }
        shown = WatchBrowse.keepPlaces(shown, new, all: all, hidden: hidden)
        // وصل بعد آخر بطاقة كانت هنا وأفضل ترتيب يحطه قبلها
        let last = new.lastIndex { seen.contains($0.id) } ?? 0
        fresh = new.prefix(last).reduce(0) { $0 + (seen.contains($1.id) ? 0 : 1) }
    }
}

public enum Steady {
    /// [new] بترتيب [old]، والجديد آخرها، واللي راح يروح. لقوائم مكتبته (الأعمال، المكتبة، الأخبار) وصفوف البطاقات.
    public static func order<T, K: Hashable>(_ old: [T], _ new: [T], _ key: (T) -> K) -> [T] {
        if old.isEmpty { return new }
        var by = Dictionary(new.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        var out = old.compactMap { by.removeValue(forKey: key($0)) }
        for x in new { if let y = by.removeValue(forKey: key(x)) { out.append(y) } }
        return out
    }
}
