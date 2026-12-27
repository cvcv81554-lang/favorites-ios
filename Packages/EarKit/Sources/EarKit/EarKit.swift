import Foundation
import FluidAudio

/// كلمة ووقتها بالثواني من أول الصوت المعطى.
public struct HeardWord: Sendable, Equatable {
    public let text: String
    public let start: Double
    public let end: Double
}

/// يسمع 25 لغة أوروبية ويعرف اللغة لحاله. الملف (~470 م.ب) ينزل مرة وحدة.
public actor SpeechEar {
    public static let shared = SpeechEar()
    public static let rate = 16_000
    private var manager: AsrManager?

    public init() {}

    /// يجهّز النموذج: ينزّله لو ما هو موجود. [progress] من 0 إلى 1، من أي خيط.
    public func prepare(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        if manager != nil { return }
        let models = try await AsrModels.downloadAndLoad(version: .v3, progressHandler: { progress($0.fractionCompleted) })
        manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 2), models: models)
    }

    /// صوت 16 ألف، قناة وحدة، من −1 إلى 1.
    public func words(_ samples: [Float]) async throws -> [HeardWord] {
        guard let manager else { throw ASRError.notInitialized }
        guard samples.count >= Self.rate else { return [] }
        var state = try TdtDecoderState()
        let r = try await manager.transcribe(samples, decoderState: &state)
        return buildWordTimings(from: r.tokenTimings ?? []).map { HeardWord(text: $0.word, start: $0.startTime, end: $0.endTime) }
    }

    /// يفضّي الذاكرة بعد ما نخلص.
    public func rest() { manager = nil }
}
