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
