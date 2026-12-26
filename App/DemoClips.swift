import AVFoundation
import UIKit
import FavCore

/// مقاطع مخترعة للوضع التجريبي: مناظر مرسومة تتحرك، تنكتب ملفات على المحاكي أول ما تنفتح «المقاطع». بلا شبكة ولا أشخاص.
enum DemoClips {
    private static let count = 4, all = 16, size = CGSize(width: 540, height: 960), seconds = 5, fps = 8
    nonisolated(unsafe) private static var dir: URL?
    private static func file(_ i: Int) -> URL? { dir?.appendingPathComponent("demo-clip-\(i).mp4") }

    /// مقاطع حسابات لأول المفضلات، نفس المقطع من حسابين، وواحد يسمّي عمل واستديوه، وواحد يشبه عناوين.
    static func seed(_ store: Store, _ refs: [String]) {
        dir = store.photosDir
        guard !refs.isEmpty else { return }
        let now = Date().timeIntervalSince1970, platforms = SocialPlatform.allCases
        let texts = ["\(DemoData.title(0)) with @\(DemoData.studios[0].lowercased().replacingOccurrences(of: " ", with: "")) #romantic", "Quiet lights by the open water #outdoor", "Behind the window #solo", "Sunday walk #outdoor #romantic",
                     "New hair, who likes it? #tattoo", "Coffee first #solo", "Rainy evening #romantic", "Back from the coast #outdoor"]
        var cache: [String: [JSONValue]] = [:], hash: JSONObject = [:], saved: [JSONValue] = []
        for i in 0..<all {
            let who = (i / 2) % 4 * 5, id = "demo-\(who)", p = platforms[i % platforms.count]
            var c = SocialClip(key: "soc:\(p.rawValue):demo\(i)", platform: p, handle: "demo_\(who)", video: file(i)?.absoluteString ?? "", poster: refs[(i * 3 + 2) % refs.count], text: texts[i % texts.count],
                               link: "https://demo.invalid/post/\(i)", ts: now - Double(i) * 30_000 - 4000, dur: Double(seconds), w: Int(size.width), h: Int(size.height), name: DemoData.name(who))
            c.likes = 1200 + i * 733; c.views = c.likes * 14; c.following = i % 3 == 0
            cache[id, default: []].append(c.json)
            // 2 و3 نفس المقطع من حسابين
            hash[c.key] = .string(String(UInt64(i == 3 ? 2 : i) &* 0x9E37_79B9_7F4A_7C15 ^ 0x0F0F_33CC_55AA_F00F, radix: 16))
            if i >= 11 { saved.append(c.json) }
        }
        try? store.setKV("social_cache", .object(cache.mapValues { .array($0) })); try? store.setKV("social_hash", .object(hash)); try? store.setKV("social_saved", .array(saved))
        try? store.setKV("reels_cfg", ["hq": .bool(false), "snd": .bool(false)])
    }
    static func moment() -> URL? { file(3) }

    /// يكتب الملفات مرة، ومعها نسخة للمحفوظة.
    static func make() async {
        guard DemoData.enabled, let first = file(0), !FileManager.default.fileExists(atPath: first.path), let store = AppModel.shared?.store else { return }
        await Task.detached(priority: .userInitiated) {
            for i in 1..<count { if let u = file(i), let img = UIImage(contentsOfFile: store.photosDir.appendingPathComponent("demo-\(i * 7 + 2).jpg").path)?.cgImage { await write(img, to: u) } }
            if let u = file(0), let img = UIImage(contentsOfFile: store.photosDir.appendingPathComponent("demo-2.jpg").path)?.cgImage { await write(img, to: u) }
            for i in count..<all { if let a = file(i % count), let b = file(i) { try? FileManager.default.copyItem(at: a, to: b) } }
            for c in SocialSaved.entries(store) { if let u = URL(string: c.video) { try? FileManager.default.copyItem(at: u, to: SocialSaved.file(c.key)) } }
        }.value
    }

    private static func write(_ img: CGImage, to url: URL) async {
        let w = Int(size.width), h = Int(size.height)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: .zero)
        for f in 0..<(seconds * fps) {
            while !input.isReadyForMoreMediaData { if writer.status != .writing { return }; try? await Task.sleep(nanoseconds: 5_000_000) }
            guard let pool = feed.pixelBufferPool else { return }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let b = made else { return }
            CVPixelBufferLockBaseAddress(b, [])
            if let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let height = size.height * 1.05, width = height * CGFloat(img.width) / CGFloat(img.height), t = CGFloat(f) / CGFloat(seconds * fps)
                c.draw(img, in: CGRect(x: -(width - size.width) * t, y: -size.height * 0.02, width: width, height: height))
            }
            CVPixelBufferUnlockBaseAddress(b, [])
            feed.append(b, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }
}
