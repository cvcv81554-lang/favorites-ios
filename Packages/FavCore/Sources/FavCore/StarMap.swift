import Foundation

// «خريطة اللي اشتغلوا مع بعض»: نقاط (ممثلات المكتبة) وخطوط (أعمالهن مع بعض). التوزيع ثابت: نفس المكتبة = نفس الخريطة.

public struct StarMap: Sendable {
    public struct Node: Identifiable, Sendable {
        public let id: String, name: String
        public let fav: Bool
        /// مجموع أعمالها مع اللي في الخريطة.
        public var works = 0
        /// 0…1 داخل مربع الخريطة.
        public var x = 0.5, y = 0.5
    }
    public struct Edge: Identifiable, Sendable {
        public let a: Int, b: Int
        public let count: Int
        public let works: [String]
        public var id: String { "\(a)-\(b)" }
    }
    public var nodes: [Node] = []
    public var edges: [Edge] = []
    /// ثنائيات تنطبق عليها الفلترة وما كفتها النقاط.
    public var hidden = 0
    public init() {}

    public static let maxNodes = 70

    /// يختار الثنائيات (اللي فيها مفضلات أول، ثم الأكثر أعمالًا) لين تكفي النقاط. [focus]: خريطة ممثلة وحدة.
    public init(_ pairs: [Pairing], min: Int = 1, focus: String? = nil, cap: Int = StarMap.maxNodes) {
        func favs(_ p: Pairing) -> Int { (p.a.fav ? 1 : 0) + (p.b.fav ? 1 : 0) }
        let ok = pairs.filter { $0.count >= min }
        var ranked = ok.sorted {
            (p: Pairing, q: Pairing) -> Bool in
            if let focus {
                let m = p.a.id == focus || p.b.id == focus, n = q.a.id == focus || q.b.id == focus
                if m != n { return m }
            }
            if favs(p) != favs(q) { return favs(p) > favs(q) }
            return p.count != q.count ? p.count > q.count : p.id < q.id
        }
        if let focus {
            // هي واللي اشتغلوا معها، والخطوط اللي بينهن
            let near = Set(ok.filter { $0.a.id == focus || $0.b.id == focus }.flatMap { [$0.a.id, $0.b.id] })
            ranked = ranked.filter { near.contains($0.a.id) && near.contains($0.b.id) }
        }
        var at: [String: Int] = [:]
        for p in ranked {
            let new = [p.a, p.b].filter { at[$0.id] == nil }
            if nodes.count + new.count > cap { continue }
            for x in new { at[x.id] = nodes.count; nodes.append(Node(id: x.id, name: x.name, fav: x.fav)) }
        }
        for p in ranked {
            guard let a = at[p.a.id], let b = at[p.b.id] else { continue }
            edges.append(Edge(a: a, b: b, count: p.count, works: p.works))
            nodes[a].works += p.count; nodes[b].works += p.count
        }
        hidden = ranked.count - edges.count
    }

    private static func hash(_ s: String) -> UInt64 { var h: UInt64 = 1469598103934665603; for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }; return h }

    /// يوزّع النقاط: المرتبطات يقربون والباقي يبعدون. [start]: أماكنها السابقة، فتغيير الفلتر ما يقلب الخريطة. nil = انلغى.
    public func laidOut(start: [String: (x: Double, y: Double)] = [:], rounds: Int = 260, cancelled: () -> Bool = { false }) -> StarMap? {
        let n = nodes.count
        guard n > 1 else { var o = self; if n == 1 { o.nodes[0].x = 0.5; o.nodes[0].y = 0.5 }; return o }
        var x = [Double](repeating: 0, count: n), y = x
        for (i, node) in nodes.enumerated() {
            if let s = start[node.id] { x[i] = s.x - 0.5; y[i] = s.y - 0.5; continue }
            let h = Self.hash(node.id), a = Double(h % 3600) / 3600 * 2 * .pi, r = 0.15 + Double((h >> 20) % 1000) / 1000 * 0.35
            x[i] = cos(a) * r; y[i] = sin(a) * r
        }
        let k = 0.9 * (1 / Double(n)).squareRoot()
        var heat = start.isEmpty ? 0.12 : 0.05
        for round in 0..<rounds {
            if round % 20 == 0, cancelled() { return nil }
            var dx = [Double](repeating: 0, count: n), dy = dx
            for i in 0..<n {
                for j in (i + 1)..<n {
                    var vx = x[i] - x[j], vy = y[i] - y[j]
                    if abs(vx) + abs(vy) < 1e-6 { vx = 1e-3 * Double(i - j); vy = 1e-3 }   // فوق بعض بالضبط
                    let d2 = max(1e-6, vx * vx + vy * vy), f = k * k / d2
                    dx[i] += vx * f; dy[i] += vy * f; dx[j] -= vx * f; dy[j] -= vy * f
                }
                // سحب خفيف للوسط: المجموعات المنفصلة ما تهرب
                dx[i] -= x[i] * 0.9; dy[i] -= y[i] * 0.9
            }
            for e in edges {
                let vx = x[e.a] - x[e.b], vy = y[e.a] - y[e.b], d = max(1e-4, (vx * vx + vy * vy).squareRoot())
                let f = d / k * (1 + min(3, Double(e.count - 1)) * 0.2)
                dx[e.a] -= vx * f; dy[e.a] -= vy * f; dx[e.b] += vx * f; dy[e.b] += vy * f
            }
            for i in 0..<n {
                let d = max(1e-9, (dx[i] * dx[i] + dy[i] * dy[i]).squareRoot()), s = min(d, heat) / d
                x[i] += dx[i] * s; y[i] += dy[i] * s
            }
            heat = max(0.002, heat * 0.98)
        }
        Self.fit(&x, &y)
        Self.spread(&x, &y)
        Self.fit(&x, &y)
        var o = self
        for i in 0..<n { o.nodes[i].x = x[i]; o.nodes[i].y = y[i] }
        return o
    }
    /// يعبّي المربع 0…1 بدون ما تتغيّر النسبة.
    private static func fit(_ x: inout [Double], _ y: inout [Double]) {
        let lx = x.min()!, hx = x.max()!, ly = y.min()!, hy = y.max()!, span = max(hx - lx, hy - ly, 1e-6)
        for i in x.indices { x[i] = 0.5 + (x[i] - (lx + hx) / 2) / span; y[i] = 0.5 + (y[i] - (ly + hy) / 2) / span }
    }
    /// المرتبطات بقوة يطلعن فوق بعض والخط بينهن يختفي: مسافة أقل شي بين كل نقطتين.
    private static func spread(_ x: inout [Double], _ y: inout [Double]) {
        let n = x.count, need = min(0.13, 0.86 / Double(n).squareRoot())
        for _ in 0..<120 {
            var moved = false
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let dx = x[i] - x[j], dy = y[i] - y[j], d = max(1e-6, (dx * dx + dy * dy).squareRoot())
                    guard d < need else { continue }
                    let push = (need - d) / 2 / d
                    x[i] += dx * push; y[i] += dy * push; x[j] -= dx * push; y[j] -= dy * push
                    moved = true
                }
            }
            if !moved { return }
        }
    }

    public var places: [String: (x: Double, y: Double)] { Dictionary(nodes.map { ($0.id, (x: $0.x, y: $0.y)) }, uniquingKeysWith: { a, _ in a }) }
    /// جاراتها بترتيب الأعمال.
    public func neighbours(_ i: Int) -> [(node: Int, edge: Edge)] {
        edges.compactMap { $0.a == i ? (node: $0.b, edge: $0) : $0.b == i ? (node: $0.a, edge: $0) : nil }.sorted { $0.edge.count != $1.edge.count ? $0.edge.count > $1.edge.count : $0.node < $1.node }
    }
}
