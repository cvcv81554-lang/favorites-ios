import Foundation

// الترجمة اللي يسويها الجوال من كلام الفيديو (tv/SYNC.md «v7»): أسطر بوقتها، وأي أجزاء من الفيديو انسمعت.
// نفس القواعد في التلفزيون data/Captions.kt.

public struct CaptionCue: Codable, Equatable, Sendable {
    public var s: Double, e: Double
    public var t: String
    public init(_ s: Double, _ e: Double, _ t: String) { self.s = s; self.e = e; self.t = t }
}

/// كلمة ووقتها، من المستمع.
public struct CaptionWord: Equatable, Sendable {
    public var t: String
    public var s: Double, e: Double
    public init(_ t: String, _ s: Double, _ e: Double) { self.t = t; self.s = s; self.e = e }
}

public struct CaptionTrack: Codable, Equatable, Sendable {
    public var key: String
    /// طول الفيديو بالثواني: نسخة بطول ثاني كلامها في وقت ثاني.
    public var len: Double
    public var lang: String
    public private(set) var cues: [CaptionCue] = []
    /// الأجزاء اللي انسمعت، مرتبة وما تتداخل.
    public private(set) var heard: [[Double]] = []

    public init(key: String, len: Double, lang: String) { self.key = key; self.len = len; self.lang = lang }

    public func fits(_ key: String, _ len: Double) -> Bool { self.key == key && abs(self.len - len) <= 3 }

    /// السطر اللي ينقال عند [t].
    public func line(_ t: Double) -> String? {
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].s <= t { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return nil }
        let c = cues[lo - 1]
        return t < c.e ? c.t : nil
    }

    /// أول مكان ما انسمع من [from]، ووين يبدأ اللي بعده مسموع. nil = كله انسمع.
    public func gap(from: Double) -> (from: Double, to: Double)? {
        var a = max(0, from)
        for h in heard where h.count == 2 {
            if h[1] <= a + 0.5 { continue }
            if h[0] > a + 0.5 { return (a, min(h[0], len)) }
            a = h[1]
        }
        return a < len - 2 ? (a, len) : nil
    }

    /// أسطر جزء انسمع الحين: تاخذ مكان أي أسطر قديمة فيه.
    public mutating func add(_ new: [CaptionCue], from a: Double, to b: Double) {
        guard b > a, a.isFinite, b.isFinite else { return }
        var all = cues.filter { $0.s < a || $0.s >= b }
        for c in new where !c.t.isEmpty && c.e > c.s && c.s.isFinite && c.e.isFinite { all.append(c) }
        all.sort { $0.s < $1.s }
        cues = all
        var spans = heard.filter { $0.count == 2 }
        spans.append([a, b])
        spans.sort { $0[0] < $1[0] }
        var out: [[Double]] = []
        for x in spans {
            if let last = out.last, x[0] <= last[1] + 0.5 { out[out.count - 1][1] = max(last[1], x[1]) } else { out.append(x) }
        }
        heard = out
    }
    /// كم انسمع منه، 0…1.
    public var share: Double {
        guard len > 0 else { return 0 }
        var n = 0.0
        for h in heard where h.count == 2 { n += h[1] - h[0] }
        return min(1, n / len)
    }
}

public enum CaptionCut {
    static let sounds: Set<String> = ["oh", "ooh", "ah", "aah", "uh", "um", "mm", "mmm", "hmm", "hm", "huh", "ha", "eh", "ohh", "ahh", "uhh", "mhm"]

    /// كلمات ورا بعض ← جمل كاملة بوقتها، عشان تتترجم بمعناها. الآهات لحالها ما تنكتب.
    public static func sentences(_ words: [CaptionWord], maxLetters: Int = 240, gap: Double = 1.5) -> [CaptionCue] {
        var out: [CaptionCue] = []
        var now: [CaptionWord] = []
        var letters = 0
        func close() {
            defer { now = []; letters = 0 }
            guard let a = now.first, let b = now.last else { return }
            let text = now.map { $0.t.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
            let bare = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
            if bare.isEmpty || bare.allSatisfy({ sounds.contains($0) }) { return }
            out.append(CaptionCue(a.s, max(b.e, a.s + 0.4), text))
        }
        for w in words {
            if let b = now.last {
                // المستمع ينسى النقطة أحيانًا: سكتة وبعدها حرف كبير = جملة جديدة
                let bare = w.t.trimmingCharacters(in: .whitespaces)
                let capital = bare.first?.isUppercase == true && bare != "I" && !bare.hasPrefix("I'")
                if w.s - b.e > gap || letters + w.t.count > maxLetters || (capital && w.s - b.e > 0.3) { close() }
            }
            now.append(w); letters += w.t.count + 1
            if let last = w.t.trimmingCharacters(in: .whitespaces).last, ".?!…".contains(last) { close() }
        }
        close()
        return out
    }

    /// جملة مترجمة طويلة ← أسطر ورا بعض، وقت كل سطر على قد طوله. القصيرة تبقى ثانية ونص لو ما وراها شي.
    public static func spread(_ all: [CaptionCue], maxLetters: Int = 70) -> [CaptionCue] {
        var out: [CaptionCue] = []
        for c in all {
            let words = c.t.split(whereSeparator: \.isWhitespace).map(String.init)
            let total = words.reduce(0) { $0 + $1.count + 1 }
            guard total > 0, c.e > c.s else { continue }
            let parts = (total + maxLetters - 1) / maxLetters, goal = Double(total) / Double(parts)
            var line: [String] = [], n = 0, done = 0, at = c.s
            for (i, w) in words.enumerated() {
                line.append(w); n += w.count + 1
                if i == words.count - 1 || Double(n) >= goal {
                    done += n
                    let end = i == words.count - 1 ? c.e : c.s + (c.e - c.s) * Double(done) / Double(total)
                    out.append(CaptionCue(at, end, line.joined(separator: " ")))
                    at = end; line = []; n = 0
                }
            }
        }
        for i in out.indices {
            let limit = i + 1 < out.count ? max(out[i + 1].s, out[i].e) : out[i].s + 10
            out[i].e = min(max(out[i].e + 0.3, out[i].s + max(1.5, Double(out[i].t.count) / 15)), limit)
        }
        return out.filter { $0.e > $0.s }
    }

    /// كلمات ورا بعض ← أسطر تنقرا: السطر جملة، وما يطول عن ست ثواني أو 80 حرف. الآهات لحالها ما تنكتب.
    public static func cues(_ words: [CaptionWord], maxLetters: Int = 80, maxSeconds: Double = 6) -> [CaptionCue] {
        var out: [CaptionCue] = []
        var now: [CaptionWord] = []
        func close() {
            defer { now = [] }
            guard let a = now.first, let b = now.last else { return }
            let text = now.map(\.t).joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let bare = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
            if bare.isEmpty || bare.allSatisfy({ sounds.contains($0) }) { return }
            out.append(CaptionCue(a.s, max(b.e, a.s + 0.4), text))
        }
        for w in words {
            if let a = now.first, let b = now.last {
                let letters = now.reduce(0) { $0 + $1.t.count } + w.t.count
                if w.s - b.e > 0.9 || letters > maxLetters || w.e - a.s > maxSeconds { close() }
            }
            now.append(w)
            if let last = w.t.trimmingCharacters(in: .whitespaces).last, ".?!…".contains(last) { close() }
        }
        close()
        // السطر القصير يبقى ثانية ونص لو ما وراه شي
        for i in out.indices {
            let limit = i + 1 < out.count ? out[i + 1].s : out[i].s + 10
            out[i].e = min(max(out[i].e + 0.3, out[i].s + max(1.5, Double(out[i].t.count) / 15)), limit)
        }
        return out.filter { $0.e > $0.s }
    }
}
