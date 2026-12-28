import SwiftUI
import FavCore

/// المترجم الذكي: نموذج مفتوح على حساب Cloudflare حقه (Workers AI). يروح له نص الكلام بس.
/// المفتاح في سلسلة مفاتيح الجهاز، وينرسل للتلفزيون المربوط مشفّر داخل المزامنة، وما يدخل النسخ الاحتياطية ولا أي سجل.
@MainActor @Observable final class CaptionCloud {
    static let shared = CaptionCloud()
    enum Model: String, CaseIterable, Identifiable {
        case mistral = "@cf/mistralai/mistral-small-3.1-24b-instruct"
        case qwen = "@cf/qwen/qwen3-30b-a3b-fp8"
        case qwenBig = "@cf/qwen/qwen3.8-27b"
        var id: String { rawValue }
        var title: String { switch self { case .mistral: return "Mistral"; case .qwen: return "Qwen"; case .qwenBig: return "Qwen الكبير" } }
    }
    struct Trouble: LocalizedError { let why: String; var errorDescription: String? { why } }

    private(set) var account = Keychain.get("cf_account")
    private var token = Keychain.get("cf_ai_token")
    var model = Model(rawValue: UserDefaults.standard.string(forKey: "cap_model") ?? "") ?? .mistral { didSet { UserDefaults.standard.set(model.rawValue, forKey: "cap_model") } }
    /// اللي يراجع الترجمة بعدها (في التلفزيون).
    var review = Model(rawValue: UserDefaults.standard.string(forKey: "cap_review") ?? "") ?? .mistral { didSet { UserDefaults.standard.set(review.rawValue, forKey: "cap_review") } }
    /// آخر شي صار غلط، وإلى متى نرتاح منه.
    private(set) var trouble = ""
    @ObservationIgnored private var rest = Date.distantPast

    var installed: Bool { !account.isEmpty && !token.isEmpty }
    var ready: Bool { installed && Date() >= rest }
    var line: String { !installed ? "بترجمة النظام" : ready ? "بالمترجم الذكي (\(model.title))" : trouble + "، والحين بترجمة النظام" }

    func save(account a: String, token t: String) {
        account = a.trimmingCharacters(in: .whitespacesAndNewlines); token = t.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set("cf_account", account); Keychain.set("cf_ai_token", token)
        rest = .distantPast; trouble = ""
    }

    /// رقم الجملة ← ترجمتها. الناقص يرجع بدونه.
    func translate(_ lines: [String], before: [String], with m: Model? = nil) async throws -> [Int: String] {
        var out: [Int: String] = [:]
        var from = 0, context = before
        while from < lines.count {
            let part = Array(lines[from..<min(lines.count, from + 30)])
            var got = CaptionPrompt.read(try await ask(part, context, m ?? model), count: part.count)
            if got.count < part.count {   // مرة ثانية للي نقص
                let left = part.indices.filter { got[$0] == nil }
                if let more = try? await ask(left.map { part[$0] }, context, m ?? model) {
                    for (n, t) in CaptionPrompt.read(more, count: left.count) { got[left[n]] = t }
                }
            }
            for (i, t) in got { out[from + i] = t }
            context = Array(part.suffix(6)); from += part.count
        }
        return out
    }

    private struct Msg: Codable { var role: String; var content: String }
    private struct Body: Encodable { var model: String; var messages: [Msg]; var temperature = 0.2; var max_tokens = 4096; var chat_template_kwargs: [String: Bool]? }
    private struct Answer: Decodable {
        struct Choice: Decodable { struct M: Decodable { var content: String? }; var message: M? }
        var choices: [Choice]?
    }

    /// «نبذة»: سطرين عن القصة من كلامه. فاضي = ما طلع شي زين.
    func about(_ lines: [String]) async -> String {
        guard ready, let a = try? await ask(CaptionPrompt.about, CaptionPrompt.dialogue(lines), model) else { return "" }
        return CaptionPrompt.goodAbout(a)
    }
    private func ask(_ lines: [String], _ before: [String], _ m: Model) async throws -> String { try await ask(CaptionPrompt.system, CaptionPrompt.user(lines, before: before), m) }
    private func ask(_ system: String, _ text: String, _ m: Model) async throws -> String {
        guard account.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), let url = URL(string: "https://api.cloudflare.com/client/v4/accounts/\(account)/ai/v1/chat/completions") else { throw Trouble(why: "رقم الحساب مو مضبوط") }
        var r = URLRequest(url: url, timeoutInterval: 90)
        r.httpMethod = "POST"
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let user = text + (m == .qwen ? "\n/no_think" : "")
        r.httpBody = try JSONEncoder().encode(Body(model: m.rawValue, messages: [Msg(role: "system", content: system), Msg(role: "user", content: user)], chat_template_kwargs: m == .qwenBig ? ["enable_thinking": false] : nil))
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200, let t = (try? JSONDecoder().decode(Answer.self, from: d))?.choices?.first?.message?.content { trouble = ""; return t }
        let text = String(decoding: d.prefix(600), as: UTF8.self)
        switch code {
        case 401, 403: hold("المفتاح ما يفتح الحساب", 3600)
        case 404: hold("رقم الحساب غلط، أو النموذج ما هو موجود", 3600)
        case 429 where text.contains("4006") || text.localizedCaseInsensitiveContains("neurons"): hold("خلص رصيد اليوم المجاني", Self.toMidnight())
        case 429: hold("الخدمة مشغولة", 30)
        default: hold("المترجم الذكي ما رد (\(code))", 60)
        }
        throw Trouble(why: trouble)
    }
    private func hold(_ why: String, _ seconds: TimeInterval) { trouble = why; rest = Date().addingTimeInterval(seconds) }
    /// الرصيد يتجدد منتصف الليل بتوقيت غرينتش.
    private static func toMidnight() -> TimeInterval { 86_400 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400) + 60 }
}

/// في «المفاتيح»: تركيب المترجم الذكي، وتجربته على نفس الكلام.
struct CaptionCloudSection: View {
    @State private var cloud = CaptionCloud.shared
    @State private var account = CaptionCloud.shared.account
    @State private var token = Keychain.get("cf_ai_token")
    @State private var sample = "You're home early. I wasn't expecting you.\nI couldn't stop thinking about you all day.\nCome here, don't be shy.\nAre you sure about this?\nQuit playing around, I mean it."
    @State private var results: [String: String] = [:]
    @State private var busy = false

    var body: some View {
        @Bindable var cloud = cloud
        Section("المترجم الذكي للأفلام (Cloudflare)") {
            TextField("Account ID", text: $account).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("API Token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("حفظ وتجربة") { cloud.save(account: account, token: token); Task { await compare() } }.disabled(busy || account.isEmpty || token.isEmpty)
            if cloud.installed {
                Picker("اللي يترجم", selection: $cloud.model) { ForEach(CaptionCloud.Model.allCases) { Text($0.title).tag($0) } }
                Picker("اللي يراجع بعده", selection: $cloud.review) { ForEach(CaptionCloud.Model.allCases) { Text($0.title).tag($0) } }
                Text("المراجعة في التلفزيون. «Qwen الكبير» ياخذ من الرصيد أكثر من Mistral بكثير.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            Text("من dash.cloudflare.com ← Workers AI ← Use REST API: تلقى فيها Account ID وزر يسوي لك API Token. من الجوال يروح لهم نص الكلام بس. ولو عندك تلفزيون مربوط ينرسل له المفتاح مشفّر، ويسمع ويترجم لحاله: يروح لهم صوت الفيديو، بدون اسمه ولا رابطه.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
        }
        if cloud.installed {
            Section("جرّب بنفسك") {
                TextField("اكتب أو الصق كلام بأي لغة", text: $sample, axis: .vertical).lineLimit(2...10).environment(\.layoutDirection, .leftToRight)
                Button(busy ? "يترجم…" : "ترجم بالثلاثة") { Task { await compare() } }.disabled(busy)
                ForEach(CaptionCloud.Model.allCases) { m in
                    if let t = results[m.rawValue] {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(m.title).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.muted)
                            Text(t).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }
    @MainActor private func compare() async {
        guard !busy else { return }
        busy = true; results = [:]
        let lines = sample.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for m in CaptionCloud.Model.allCases where !lines.isEmpty {
            do {
                let got = try await cloud.translate(Array(lines.prefix(30)), before: [], with: m)
                results[m.rawValue] = lines.prefix(30).indices.map { got[$0] ?? "— ما ترجم هالسطر" }.joined(separator: "\n")
            } catch { results[m.rawValue] = error.localizedDescription }
        }
        busy = false
    }
}
