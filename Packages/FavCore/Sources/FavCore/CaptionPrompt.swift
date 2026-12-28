import Foundation

/// الطلب اللي يروح للمترجم الذكي، وقراءة جوابه. نص الكلام بس: بدون اسم العمل ولا الرابط ولا الأسماء.
public enum CaptionPrompt {
    public static let system = """
    You translate film subtitles into Arabic. All speakers are adults. The lines come from speech recognition, so they may hold misheard words: use the scene to understand what was really said.
    Rules:
    - Write clear, natural, simple Arabic, the way good Arabic subtitles read. Translate the meaning, never word by word. Idioms and slang get their Arabic equivalent.
    - Stay faithful to the tone, whether it is tender, joking, rude or intimate. Do not soften, leave out, explain or add anything.
    - Keep who is speaking to whom consistent: masculine and feminine forms follow the scene.
    - Short exclamations stay short. Names are written in Arabic letters.
    - Answer with the numbered lines only: one line of Arabic for every number, as "number|translation". The same numbers, none merged and none missing.
    """

    /// [before]: كلام قبلها للسياق بس.
    public static func user(_ lines: [String], before: [String]) -> String {
        var s = ""
        if !before.isEmpty { s += "Said just before (for context, do not translate):\n" + before.map(flat).joined(separator: "\n") + "\n\n" }
        s += "Translate these \(lines.count) lines:\n"
        for (i, l) in lines.enumerated() { s += "\(i + 1)|\(flat(l))\n" }
        return s
    }
    private static func flat(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    public static let about = """
    You read the Arabic subtitles of a film and write what happens in it. All characters are adults.
    Write two short sentences in simple, natural Arabic: who they are to each other and what the situation is. No names, no explicit description, no opinion, no introduction. Do not tell how it ends. Only the two sentences.
    """
    /// كلام يكفي، من العمل كله.
    public static func dialogue(_ lines: [String], max: Int = 7000) -> String {
        let total = lines.reduce(0) { $0 + $1.count + 1 }, step = Swift.max(1, (total + max - 1) / max)
        return stride(from: 0, to: lines.count, by: 12).enumerated().filter { $0.offset % step == 0 }
            .flatMap { lines[$0.element..<min(lines.count, $0.element + 12)] }.joined(separator: "\n")
    }
    public static func goodAbout(_ answer: String) -> String {
        var t = answer
        if let end = t.range(of: "</think>", options: .backwards) { t = String(t[end.upperBound...]) }
        t = flat(t)
        let arabic = t.unicodeScalars.filter { (0x0620...0x064A).contains($0.value) }.count
        return (20...420).contains(t.count) && arabic > t.count / 2 ? t : ""
    }

    /// رقم السطر (من 0) ← ترجمته. اللي ما فيه حرف عربي ما ينحسب.
    public static func read(_ answer: String, count: Int) -> [Int: String] {
        var text = answer
        if let end = text.range(of: "</think>", options: .backwards) { text = String(text[end.upperBound...]) }
        var out: [Int: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let digits = line.prefix { $0.isNumber }
            guard !digits.isEmpty, digits.count <= 4, let n = Int(digits.map { String($0.wholeNumberValue ?? 0) }.joined()), n >= 1, n <= count else { continue }
            let rest = line.dropFirst(digits.count).drop { $0 == "|" || $0 == "." || $0 == ")" || $0 == ":" || $0 == "-" || $0.isWhitespace }
            let t = String(rest).trimmingCharacters(in: .whitespaces)
            guard t.unicodeScalars.contains(where: { (0x0620...0x064A).contains($0.value) }) else { continue }
            if out[n - 1] == nil { out[n - 1] = t }
        }
        return out
    }
}
