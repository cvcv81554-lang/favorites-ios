import Foundation

// مناطق الصورة لكل معيار (وجه، شعر، صدر، خصر، أرداف، أرجل، القوام) من مفاصل الجسم اللي يكشفها Vision على الجهاز.
// هندسة بس: وين المنطقة وكم دقتها — بدون أي تقييم جمال وبدون تعرّف على الهوية.

/// مستطيل بنسب 0…1 من الصورة (الأصل أعلى اليسار).
public struct MediaBox: Sendable, Codable, Equatable {
    public var x, y, w, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
    public var area: Double { max(0, w) * max(0, h) }
    public var clamped: MediaBox {
        let x0 = min(1, max(0, x)), y0 = min(1, max(0, y)), x1 = min(1, max(0, x + w)), y1 = min(1, max(0, y + h))
        return MediaBox(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }
}

public struct MediaPoint: Sendable, Equatable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct BodyMap: Sendable, Equatable {
    /// face hair chest waist hips legs figure (اللي ظاهر منها بس).
    public var regions: [String: MediaBox] = [:]
    /// front | side | back | - (ما نعرف)
    public var view = "-"
    public var knees = false, ankles = false
}

/// يحسب المناطق واتجاه الجسم. المفاصل: nose lEye rEye lEar rEar neck lSh rSh lHip rHip root lKnee rKnee lAnkle rAnkle
/// (l/r = يسار/يمين صاحبة الصورة)، بنسب من أعلى اليسار. [aspect] = عرض الصورة ÷ ارتفاعها.
public func bodyMap(joints: [String: MediaPoint], face: MediaBox?, yaw: String, aspect: Double) -> BodyMap {
    var out = BodyMap()
    let asp = max(0.1, aspect)
    // نشتغل بوحدة «ارتفاع الصورة» في الاتجاهين عشان الزوايا والمسافات تكون صحيحة
    let j = joints.mapValues { MediaPoint($0.x * asp, $0.y) }
    func dist(_ a: MediaPoint, _ b: MediaPoint) -> Double { ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() }
    func mid(_ a: String, _ b: String) -> MediaPoint? {
        if let p = j[a], let q = j[b] { return MediaPoint((p.x + q.x) / 2, (p.y + q.y) / 2) }
        return j[a] ?? j[b]
    }
    func width(_ a: String, _ b: String) -> Double? { if let p = j[a], let q = j[b] { return dist(p, q) } else { return nil } }
    /// يقبل المنطقة لو أغلبها داخل الصورة.
    func keep(_ key: String, _ b: MediaBox) {
        let c = b.clamped
        if b.area > 0, c.area / b.area >= 0.6, c.w > 0.03, c.h > 0.03 { out.regions[key] = c }
    }
    func bounds(_ pts: [MediaPoint], pad: Double) -> MediaBox? {
        guard let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(), let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max() else { return nil }
        return MediaBox(x: (x0 - pad) / asp, y: y0 - pad, w: (x1 - x0 + 2 * pad) / asp, h: y1 - y0 + 2 * pad)
    }

    if let f = face {
        out.regions["face"] = MediaBox(x: f.x - 0.3 * f.w, y: f.y - 0.35 * f.h, w: 1.6 * f.w, h: 1.6 * f.h).clamped
        out.regions["hair"] = MediaBox(x: f.x - 0.9 * f.w, y: f.y - 0.8 * f.h, w: 2.8 * f.w, h: 2.8 * f.h).clamped
    }
    out.knees = j["lKnee"] != nil || j["rKnee"] != nil
    out.ankles = j["lAnkle"] != nil || j["rAnkle"] != nil
    let sh = mid("lSh", "rSh") ?? j["neck"], hip = mid("lHip", "rHip") ?? j["root"]
    let shW = width("lSh", "rSh"), hipW = width("lHip", "rHip")

    // طول الجذع: من المفاصل، وإلا تقدير من عرض الأكتاف أو الوجه
    var torso = 0.0
    var u = MediaPoint(0, 1)   // اتجاه الجسم من الكتف للحوض (يشتغل مع الاستلقاء بعد)
    let realTorso: Bool
    if let s = sh, let h = hip, dist(s, h) > 0.03 {
        torso = dist(s, h); u = MediaPoint((h.x - s.x) / torso, (h.y - s.y) / torso); realTorso = true
    } else {
        realTorso = false
        if let w = shW, w > 0.03 { torso = w * 1.35 } else if let f = face { torso = f.h * 2.4 }
    }
    guard torso > 0.03 else { return out }
    /// صندوق حول جزء من محور الجسم.
    func along(_ o: MediaPoint, _ a: Double, _ b: Double, half: Double) -> MediaBox? {
        let v = MediaPoint(-u.y * half, u.x * half)
        let p = MediaPoint(o.x + u.x * a, o.y + u.y * a), q = MediaPoint(o.x + u.x * b, o.y + u.y * b)
        return bounds([MediaPoint(p.x + v.x, p.y + v.y), MediaPoint(p.x - v.x, p.y - v.y), MediaPoint(q.x + v.x, q.y + v.y), MediaPoint(q.x - v.x, q.y - v.y)], pad: 0)
    }
    if let s = sh, let b = along(s, -0.1 * torso, 0.6 * torso, half: max(0.62 * (shW ?? 0), 0.42 * torso)) { keep("chest", b) }
    if realTorso, let s = sh, let b = along(s, 0.45 * torso, 1.1 * torso, half: 0.45 * torso) { keep("waist", b) }
    if let h = hip, let b = along(h, -0.35 * torso, 0.55 * torso, half: max(0.95 * (hipW ?? 0), 0.48 * torso)) { keep("hips", b) }
    if out.knees || out.ankles {
        var pts = ["lHip", "rHip", "lKnee", "rKnee", "lAnkle", "rAnkle"].compactMap { j[$0] }
        if pts.count == 1, let r = j["root"] { pts.append(r) }
        // الركبة بدون الكاحل: ننزل شوي تحت الركبة
        if !out.ankles, let k = mid("lKnee", "rKnee") { pts.append(MediaPoint(k.x, k.y + 0.3 * torso)) }
        if let b = bounds(pts, pad: 0.2 * torso) { keep("legs", b) }
    }
    if out.knees || out.ankles {
        var pts = Array(j.values)
        if let f = face { pts.append(MediaPoint(f.x * asp, f.y)); pts.append(MediaPoint((f.x + f.w) * asp, f.y + f.h)) }
        if let b = bounds(pts, pad: 0.2 * torso) { out.regions["figure"] = b.clamped }
    }

    // الاتجاه
    let noFaceParts = face == nil && j["nose"] == nil && j["lEye"] == nil && j["rEye"] == nil
    if realTorso, shW != nil || hipW != nil, max(shW ?? 0, hipW ?? 0) / torso < 0.32 { out.view = "side" }
    else if yaw == "F" { out.view = shW != nil ? "front" : "-" }
    else if noFaceParts && (j["lEar"] != nil || j["rEar"] != nil) { out.view = "back" }
    else if let l = j["lSh"], let r = j["rSh"] { out.view = l.x > r.x ? "front" : "back" }   // قدام: كتفها اليسار على يمين الصورة
    return out
}

/// مكان الصورة داخل إطار بحيث تظهر المنطقة كاملة وفي الوسط: مقياس (نقطة لكل بكسل) وإزاحة الزاوية العليا اليسرى.
/// ما تكبّر أكثر من [maxScale] (عشان ما تتشوش)، وما تصغّر عن الصورة كاملة، وما تترك فراغ لو الصورة أكبر من الإطار.
public func cropPlacement(imageW: Double, imageH: Double, frameW: Double, frameH: Double, box: MediaBox, maxScale: Double) -> (scale: Double, x: Double, y: Double) {
    guard imageW > 0, imageH > 0, frameW > 0, frameH > 0 else { return (1, 0, 0) }
    let b = box.clamped
    let whole = min(frameW / imageW, frameH / imageH)
    let want = b.w > 0 && b.h > 0 ? min(frameW / (b.w * imageW), frameH / (b.h * imageH)) : whole
    let s = max(whole, min(want, maxScale))
    func place(_ size: Double, _ frame: Double, _ center: Double) -> Double {
        size <= frame ? (frame - size) / 2 : min(0, max(frame - size, frame / 2 - center * size))
    }
    return (s, place(imageW * s, frameW, b.midX), place(imageH * s, frameH, b.midY))
}
