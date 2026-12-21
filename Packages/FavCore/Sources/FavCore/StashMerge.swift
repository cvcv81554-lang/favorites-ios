import Foundation

// StashDB يدمج السجلات المكررة: القديم يبقى مقروءًا (deleted) وفيه merged_into_id، ومشاهده تنتقل للجديد.
// الربط القديم كان يوقف بصمت: لا أعمال ولا صور جديدة. هنا نتبع السجل الجديد بلا لمس تقييمك وملاحظاتك وقوائمك وحساباتها،
// ونحفظ القديم في stashMerged {قديم: جديد}. لا يصير تلقائيًا إن كان الجديد مربوطًا بممثلة ثانية عندك، أو ما يطابقها ⇒ «مراجعة البيانات».

/// سجل ما تبعناه تلقائيًا. to = "" ⇒ انحذف بلا بديل. why = "" ⇒ تعارض مع ممثلة عندك (تُعرف من المكتبة وقت العرض).
public struct StashMove: Sendable, Equatable {
    public let from, to, why: String
    public init(from: String, to: String, why: String) { self.from = from; self.to = to; self.why = why }
}

/// نتيجة قراءة سجل: السجل المطلوب نفسه، والسجل اللي انتهى إليه الدمج (nil ⇒ ما اندمج).
public struct StashLookup: Sendable {
    public let id: String
    public let record: JSONObject
    public var target: JSONObject?
    public init(id: String, record: JSONObject, target: JSONObject? = nil) { self.id = id; self.record = record; self.target = target }
    public var targetId: String { target?["id"]?.text ?? "" }
    /// انحذف من StashDB وما له بديل مقروء.
    public var gone: Bool { target == nil && record["deleted"]?.bool == true }
}

public extension StashDB {
    static func mergedInto(_ r: JSONObject) -> String? {
        guard let s = r["merged_into_id"]?.string, validId(s) else { return nil }
        return s
    }

    /// سجل مع تتبّع الدمج (دمج فوق دمج حتى 5، بلا دوران). خطأ الشبكة في أي خطوة يُرمى: لا نحكم على نصف معلومة.
    static func lookup(_ id: String, fetch: (String) async throws -> JSONObject? = { try await StashDB.performer($0) }) async throws -> StashLookup? {
        guard let first = try await fetch(id) else { return nil }
        var out = StashLookup(id: id, record: first), seen: Set<String> = [id], cur = first
        for _ in 0..<5 {
            guard let next = mergedInto(cur), seen.insert(next).inserted, let r = try await fetch(next) else { break }
            cur = r
        }
        if cur["id"]?.text != first["id"]?.text, cur["deleted"]?.bool != true { out.target = cur }
        return out
    }
}

/// يتبع سجلًا مدموجًا أو يقول ليش لا. [library]: مكتبتك الآن (كل السجلات). يرجّع (السجل بعد التتبع، nil) أو (nil, سبب التوقف) أو (nil, nil) = لا شيء.
/// «آخر تعديل» ما يتغير: هذا تحديث ربط مو تعديل منك.
public func followStashMerge(_ p: Performer, _ l: StashLookup, library: [Performer], now: Date = Date()) -> (performer: Performer?, blocked: StashMove?) {
    guard p.stashIds.contains(l.id), !p.isMinor else { return (nil, nil) }
    if l.gone { return (nil, StashMove(from: l.id, to: "", why: "سجلها انحذف من StashDB وما له بديل. بياناتها عندك باقية، واربطها بسجل ثاني لو لقيته")) }
    guard let t = l.target, !l.targetId.isEmpty else { return (nil, nil) }
    let to = l.targetId
    if library.contains(where: { $0.id != p.id && $0.stashIds.contains(to) }) { return (nil, StashMove(from: l.id, to: to, why: "")) }
    func stop(_ why: String) -> (performer: Performer?, blocked: StashMove?) {
        (nil, StashMove(from: l.id, to: to, why: "StashDB دمج سجلها في سجل ثاني وما تبعناه: " + why))
    }
    if p.notHer.contains("s:" + to) { return stop("سبق وفكّيت ربطه منها") }
    let idn = recordIdentity(tag: "s:" + to, t)
    if !adultOk(["birth": .string(idn.birth)], now: now) { return stop("السجل الجديد ما يؤكد إن عمرها 18 أو أكثر") }
    let v = recordVerdict(p, name: idn.name, aliases: idn.aliases, birth: idn.birth, now: now)
    if !v.ok { return stop(v.why) }

    var seen = Set<String>()
    var ch: JSONObject = ["stashIds": .array(p.stashIds.map { $0 == l.id ? to : $0 }.filter { seen.insert($0).inserted }.map { .string($0) })]
    if p.stashId == l.id { ch["stashId"] = .string(to) }
    var old = p.raw["stashMerged"]?.object ?? [:]
    old[l.id] = .string(to)
    ch["stashMerged"] = .object(old)
    let a = "s:" + l.id, b = "s:" + to
    if p.herIds.contains(a), !p.herIds.contains(b) { ch["herIds"] = .array((p.strings("herIds") + [b]).map { .string($0) }) }
    let src = p.photoSources
    if src.values.contains(a) { ch["photoSrc"] = .object(src.mapValues { .string($0 == a ? b : $0) }) }
    return (p.with(ch, touch: false), nil)
}
