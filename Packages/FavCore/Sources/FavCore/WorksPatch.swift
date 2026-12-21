import Foundation

/// تحديث سريع لأعمال مجمّعة (نتيجة `groupWorks`) بعد تعديل سجلات موجودة: مفضلة، تقييم، «شاهدته»، قائمة، ملاحظة…
/// يعيد بناء المجموعات المتأثرة فقط بنفس `absorb`، بدل تجميع المكتبة كلها مع كل ضغطة.
/// nil = تغيّر شيء يؤثر في التجميع نفسه (عمل جديد/محذوف، معرّف، عنوان، استوديو، تاريخ) ⇒ نادِ `groupWorks`.
public func patchWorks(_ groups: [WorkGroup], old: [String: Performer], changed: [Performer], library: [Performer]) -> [WorkGroup]? {
    var new: [String: Performer] = [:]
    var dirty: [String: Set<Int>] = [:]   // معرّف الممثلة ⇒ أرقام أعمالها التي تغيّرت
    for p in changed {
        guard let o = old[p.id], new[p.id] == nil else { return nil }
        new[p.id] = p
        guard o.raw["works"] != p.raw["works"] else { continue }
        let a = o.works, b = p.works
        guard a.count == b.count else { return nil }
        var d = Set<Int>()
        for i in b.indices where a[i] != b[i] {
            for k in ["is", "ip", "t", "s", "d", "y"] where (a[i][k]?.text ?? "") != (b[i][k]?.text ?? "") { return nil }
            d.insert(i)
        }
        dirty[p.id] = d
    }
    var lib: [String: Performer]?
    var works: [String: [JSONObject]] = [:]   // `works` تُبنى من JSON في كل قراءة — مرة لكل ممثلة تكفي
    var out = groups
    for gi in out.indices {
        guard out[gi].refs.contains(where: { new[$0.performerId] != nil }) else { continue }
        if !out[gi].refs.contains(where: { dirty[$0.performerId]?.contains($0.index) == true }) {
            for k in out[gi].who.indices { if let p = new[out[gi].who[k].id] { out[gi].who[k] = p } }
            continue
        }
        var g = WorkGroup(key: out[gi].key)
        for r in out[gi].refs {
            if lib == nil { lib = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
            guard let p = new[r.performerId] ?? lib?[r.performerId] else { return nil }
            let ws = works[p.id] ?? p.works
            works[p.id] = ws
            guard r.index < ws.count else { return nil }
            g.absorb(ws[r.index], p, r.index)
        }
        out[gi] = g
    }
    return out
}
