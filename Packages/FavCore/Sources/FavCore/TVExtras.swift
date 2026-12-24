import Foundation

// إضافات مزامنة التلفزيون v3 (docs/PLAN-NEXT.md): نسخة إعداداته عند الجوال، القوائم الذكية، تنبيهاته، والريموت.
// كلها اختيارية: الطرف القديم يتجاهلها. هنا القراءة والتنقية بلا شبكة.

/// إعدادات التلفزيون المحفوظة عند الجوال. الأسماء من قائمة محددة: لا مفاتيح ولا VPN ولا رمز سري.
public struct TVBackup: Equatable, Sendable {
    public static let names: Set<String> = ["userSites", "siteOrder", "siteEnabled", "watchLocal", "siteNews", "rows", "glimpse"]
    static let maxText = 1_000_000
    public var updated: Int64
    public var data: [String: String]

    public init?(json: JSONValue?) {
        guard let o = json?.object, let u = o["updated"]?.int64, u > 0 else { return nil }
        updated = u
        data = (o["data"]?.object ?? [:]).filter { Self.names.contains($0.key) }.compactMapValues { $0.string }.filter { $0.value.utf8.count <= Self.maxText }
        if data.isEmpty { return nil }
    }
    public var json: JSONValue { ["updated": .int(updated), "data": .object(data.mapValues { .string($0) })] }
}

/// نسخة لكل تلفزيون (معرّفه ⇒ نسخته). تلفزيون انمسح ورجع جديد له معرّف جديد، فياخذ أحدث نسخة عندنا.
public struct TVBackups: Equatable, Sendable {
    public private(set) var byTV: [String: TVBackup] = [:]
    public init(json: JSONValue?) { for (k, v) in json?.object ?? [:] { if let b = TVBackup(json: v) { byTV[k] = b } } }
    public var json: JSONValue { .object(byTV.mapValues(\.json)) }
    public func have(_ tv: String) -> Int64 { byTV[tv]?.updated ?? 0 }
    /// اللي ينفع لهذا التلفزيون: نسخته، وإلا أحدث نسخة. تلفزيون جديد يسمع 0 فيبدأ من الصفر وما يطلب شي (tv/SYNC.md v3).
    public func copy(for tv: String) -> TVBackup? { byTV[tv] ?? newest }
    public var newest: TVBackup? { byTV.values.max { $0.updated < $1.updated } }
    /// true إذا تغيّر شي. آخر 4 تلفزيونات تكفي.
    @discardableResult public mutating func keep(_ tv: String, _ b: TVBackup) -> Bool {
        guard !tv.isEmpty, b.updated > have(tv) else { return false }
        byTV[tv] = b
        if byTV.count > 4 { byTV = Dictionary(uniqueKeysWithValues: byTV.sorted { $0.value.updated > $1.value.updated }.prefix(4).map { ($0.key, $0.value) }) }
        return true
    }
    /// من نسخة احتياطية: الأحدث لكل تلفزيون.
    public func merged(_ o: TVBackups) -> TVBackups { var out = self; for (k, v) in o.byTV { out.keep(k, v) }; return out }
}

// MARK: القوائم

/// قائمة جاهزة للتلفزيون (الجوال يحسب أعضاءها).
public struct TVSmartList: Codable, Equatable, Sendable {
    public var id: String, name: String, kind: String, ids: [String], count: Int
    public static let maxLists = 40, maxIds = 400
}

/// معرّف ثابت لقائمة ذكية (ما لها معرّف محفوظ): من اسمها وشرطها.
public func smartListId(name: String, rule: String) -> String {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for b in (name + "|" + rule).utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
    return "smart:" + String(h, radix: 16)
}

/// قوائمه الذكية ثم قوائم الممثلات ثم قوائم الأعمال. بالغات فقط، والعمل اللي فيه قاصر ما يدخل. الفاضية ما تنرسل.
public func tvSmartLists(performers: [Performer], works: [WorkGroup], feats: [String: Features], smart: [(name: String, rule: String)],
                         lists: [JSONObject], wlists: [JSONObject]) -> [TVSmartList] {
    var out: [TVSmartList] = []
    let adults = performers.filter { !$0.isMinor }
    func add(_ id: String, _ name: String, _ kind: String, _ ids: [String]) {
        guard !id.isEmpty, !name.isEmpty, !ids.isEmpty, out.count < TVSmartList.maxLists else { return }
        out.append(TVSmartList(id: id, name: name, kind: kind, ids: Array(ids.prefix(TVSmartList.maxIds)), count: ids.count))
    }
    for s in smart {
        let q = parseQuery(s.rule)
        guard !q.isEmpty else { continue }
        add(smartListId(name: s.name, rule: s.rule), s.name, "performers", nlSort(q, adults.filter { nlMatch(q, $0, feats[$0.id] ?? [:]) }).map(\.id))
    }
    for l in lists {
        guard let id = l["id"]?.string else { continue }
        add("list:" + id, l["name"]?.text ?? "", "performers", adults.filter { $0.lists.contains(id) }.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.id < $1.id }.map(\.id))
    }
    let shown = works.filter { !$0.who.isEmpty && !$0.who.contains(where: \.isMinor) }
    for l in wlists {
        guard let id = l["id"]?.string else { continue }
        add("wlist:" + id, l["name"]?.text ?? "", "works", shown.filter { $0.ls.contains(id) }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.key < $1.key }.map(\.key))
    }
    return out
}

// MARK: التنبيهات

/// خبر من التلفزيون: فيديو جديد لممثلة، أو عمل من المكتبة لقاه.
public struct TVAlert: Equatable, Sendable {
    public var id = "", kind = "", pid = "", workKey = "", page = "", title = "", thumb = ""
    public var at: Int64 = 0
    public init?(json: JSONValue) {
        guard let o = json.object, let i = o["id"]?.string, !i.isEmpty, i.count <= 300, let k = o["kind"]?.string, ["siteNew", "found"].contains(k) else { return nil }
        id = i; kind = k
        func s(_ k: String) -> String { String((o[k]?.string ?? "").prefix(600)) }
        pid = s("pid"); workKey = s("workKey"); page = s("page"); title = s("title"); thumb = s("thumb")
        at = o["at"]?.int64 ?? 0
    }
}

// MARK: الريموت

public enum TVRemoteKey: String, Sendable, CaseIterable { case up, down, left, right, ok, okLong, back, home, menu, playPause, next, rewind, forward }
public enum TVRemoteRoute: String, Sendable, CaseIterable {
    case home, library, watch, search
    public var title: String { switch self { case .home: "الرئيسية"; case .library: "المكتبة"; case .watch: "المشاهدة"; case .search: "البحث" } }
}

/// أمر لـ`POST /v1/remote`.
public enum TVRemoteCommand: Equatable, Sendable {
    case key(TVRemoteKey), text(String), seek(Double), blackout(Bool), open(TVRemoteRoute)
    /// يوقف الفيديو، الشاشة سودا، والقفل يطلع (`feat: lock`).
    case lock
    public var json: JSONValue {
        switch self {
        case .key(let k): ["cmd": "key", "key": .string(k.rawValue)]
        case .text(let t): ["cmd": "text", "text": .string(String(String.UnicodeScalarView(t.unicodeScalars.filter { $0.properties.generalCategory != .control }).prefix(200)))]
        case .seek(let s): ["cmd": "seek", "to": .int(Int64(max(0, s.isFinite ? min(s, 360_000) : 0).rounded()))]
        case .blackout(let on): ["cmd": "blackout", "on": .bool(on)]
        case .open(let r): ["cmd": "open", "route": .string(r.rawValue)]
        case .lock: ["cmd": "lock"]
        }
    }
}

/// سحبة على لوحة الريموت ⇒ اتجاه (كل [step] نقطة خطوة). الشاشة LTR للاتجاهات: يمين = يمين التلفزيون.
public struct SwipePad: Sendable {
    public var step: Double
    private var usedX = 0.0, usedY = 0.0
    public init(step: Double = 44) { self.step = step }
    public mutating func reset() { usedX = 0; usedY = 0 }
    /// الإزاحة الكلية من بداية اللمس ⇒ الخطوات الجديدة (المحور الأقوى فقط).
    public mutating func move(dx: Double, dy: Double) -> [TVRemoteKey] {
        let x = dx - usedX, y = dy - usedY
        if abs(x) >= abs(y) {
            let n = Int(x / step)
            guard n != 0 else { return [] }
            usedX += Double(n) * step; usedY = dy
            return Array(repeating: n > 0 ? .right : .left, count: min(4, abs(n)))
        }
        let n = Int(y / step)
        guard n != 0 else { return [] }
        usedY += Double(n) * step; usedX = dx
        return Array(repeating: n > 0 ? .down : .up, count: min(4, abs(n)))
    }
}

/// موضع التشغيل الآن: التلفزيون يرسله كل فترة، ونكمّل العد بينها وهو شغّال.
public func livePosition(pos: Double, len: Double, playing: Bool, receivedAt: Date, now: Date = Date()) -> Double {
    let p = playing ? pos + max(0, now.timeIntervalSince(receivedAt)) : pos
    return len > 0 ? min(len, max(0, p)) : max(0, p)
}
