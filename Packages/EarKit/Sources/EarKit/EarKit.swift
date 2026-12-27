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
    private var making: Task<AsrModels, Error>?
    private let hear = EarProgress()

    public init() {}

    /// يجهّز النموذج: ينزّله لو ما هو موجود. [progress] من 0 إلى 1، من أي خيط.
    /// التنزيل واحد ويكمل لو اللي طلبه راح (قفل المشغّل): الثاني ينتظر نفسه.
    /// [elsewhere]: من مصدره الأصلي (Hugging Face) بدل نسختنا على GitHub.
    public func prepare(elsewhere: Bool = false, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        if manager != nil { return }
        hear.set(progress)
        let hear = hear
        let task = making ?? Task.detached(priority: .userInitiated) {
            let tell: @Sendable (Double) -> Void = { hear.tell($0) }
            if !elsewhere {
                do {
                    let dir = try await EarFiles.fetch(tell)
                    return try AsrModels.loadLocal(from: dir, version: .v3)
                } catch { /* نجرب المصدر الأصلي */ }
            }
            return try await AsrModels.downloadAndLoad(version: .v3, progressHandler: { tell($0.fractionCompleted) })
        }
        making = task
        do {
            let models = try await task.value
            making = nil
            if manager == nil { manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 2), models: models) }
        } catch { making = nil; throw error }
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

/// آخر واحد يسأل عن التقدم هو اللي يوصله.
private final class EarProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var to: (@Sendable (Double) -> Void)?
    private var last = 0.0
    func set(_ f: @escaping @Sendable (Double) -> Void) { lock.lock(); to = f; let v = last; lock.unlock(); f(v) }
    func tell(_ v: Double) { lock.lock(); last = v; let f = to; lock.unlock(); f?(v) }
}

/// ملفات النموذج من إصدار `ear-model` في مستودع التطبيق (نفس مكان التحديثات). كل ملف يخلص يبقى، واللي انقطع يكمل من مكانه.
enum EarFiles {
    struct File: Codable, Sendable { var path: String; var asset: String; var size: Int }
    static let base = "https://github.com/cvcv81554-lang/favorites-ios/releases/download/ear-model/"

    static func fetch(_ progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let dir = AsrModels.defaultCacheDirectory(for: .v3)
        let listFile = dir.appendingPathComponent("ear-files.json")
        let list: [File]
        if let d = try? Data(contentsOf: listFile), let l = try? JSONDecoder().decode([File].self, from: d), !l.isEmpty { list = l } else {
            let (d, r) = try await URLSession.shared.data(from: URL(string: base + "ear-files.json")!)
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            list = try JSONDecoder().decode([File].self, from: d)
            guard !list.isEmpty, list.allSatisfy({ !$0.path.contains("..") && !$0.path.hasPrefix("/") }) else { throw URLError(.cannotParseResponse) }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try d.write(to: listFile, options: .atomic)
        }
        let total = Double(max(1, list.reduce(0) { $0 + $1.size }))
        var done = 0
        for f in list {
            let to = dir.appendingPathComponent(f.path)
            let have = (try? FileManager.default.attributesOfItem(atPath: to.path)[.size] as? Int) ?? nil
            if have != f.size {
                let before = done
                let got = try await download(URL(string: base + f.asset)!) { progress((Double(before) + Double($0)) / total * 0.99) }
                let size = (try? FileManager.default.attributesOfItem(atPath: got.path)[.size] as? Int) ?? nil
                guard size == f.size else { try? FileManager.default.removeItem(at: got); throw URLError(.cannotDecodeRawData) }
                try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: to.path) { try FileManager.default.removeItem(at: to) }
                try FileManager.default.moveItem(at: got, to: to)
            }
            done += f.size
            progress(Double(done) / total * 0.99)
        }
        progress(1)
        return dir
    }

    private static func download(_ url: URL, _ bytes: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        var resume: Data?
        var last: Error = URLError(.unknown)
        for turn in 0..<6 {
            do { return try await once(url, resume, bytes) } catch {
                last = error
                resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                try? await Task.sleep(nanoseconds: UInt64(turn + 1) * 2_000_000_000)
            }
        }
        throw last
    }
    private static func once(_ url: URL, _ resume: Data?, _ bytes: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<URL, Error>) in
            let done: @Sendable (URL?, URLResponse?, Error?) -> Void = { file, r, error in
                if let error { return k.resume(throwing: error) }
                guard let file, let code = (r as? HTTPURLResponse)?.statusCode, code == 200 || code == 206 else { return k.resume(throwing: URLError(.badServerResponse)) }
                // الملف المؤقت ينمسح بعد هالدالة
                let keep = FileManager.default.temporaryDirectory.appendingPathComponent("earfile-" + UUID().uuidString)
                do { try FileManager.default.moveItem(at: file, to: keep); k.resume(returning: keep) } catch { k.resume(throwing: error) }
            }
            let t = resume.map { URLSession.shared.downloadTask(withResumeData: $0, completionHandler: done) } ?? URLSession.shared.downloadTask(with: url, completionHandler: done)
            t.resume()
            Task.detached {
                while t.state == .running || t.state == .suspended {
                    bytes(t.countOfBytesReceived)
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
    }
}
