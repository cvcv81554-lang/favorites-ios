import Foundation
import CoreML
import CoreGraphics
import CryptoKit

/// نموذج الوصف: MobileCLIP-S0 من Apple بصيغة Core ML (apple/coreml-mobileclip، رخصة Apple Sample Code: استخدام شخصي مسموح)
/// + ملف الدمج حق CLIP من OpenAI (MIT). نسخة مثبّتة، وكل ملف ينفحص حجمه وبصمته قبل ما يتركّب. الصور ما تطلع من الجهاز.
public enum ClipFiles {
    public struct File: Sendable {
        /// المسار داخل مجلد التنزيل.
        public let path: String
        public let url: URL
        public let size: Int
        let sha256: String
    }
    private static let apple = "https://huggingface.co/apple/coreml-mobileclip/resolve/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947/"
    private static func model(_ p: String, _ size: Int, _ sha: String) -> File { File(path: p, url: URL(string: apple + p)!, size: size, sha256: sha) }
    public static let all: [File] = [
        model("mobileclip_s0_image.mlpackage/Manifest.json", 617, "fe07dde983dae92c1799132816ce55f9ff8487f2681b530abf7222025aa27fa4"),
        model("mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/model.mlmodel", 153_260, "2c1afa132c41c6535817cc67894bd7484bc2cbd084ed5e2f12b24f611af17591"),
        model("mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 22_717_696, "87d8f63997bbd2f38ba7defeaaa2c571928bdece56aa9629542198b3ce906ed6"),
        model("mobileclip_s0_text.mlpackage/Manifest.json", 617, "a7cb0864a627468a953afd107262097ad74a0fcf82e49df7e00b9c86385bb7db"),
        model("mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/model.mlmodel", 57_953, "81eba836ff4dbc8ae021d70006288b533ba7eed3c2973d245b0d5ea047305bfd"),
        model("mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 84_871_616, "34723e51445b2630106e94e1fdbebed80e7676b404fb839f4eb9bec97bdcad68"),
        File(path: "merges.txt", url: URL(string: "https://huggingface.co/openai/clip-vit-base-patch32/resolve/3d74acf9a28c67741b2f4f2ea7635f0aaf6f0268/merges.txt")!,
             size: 524_657, sha256: "f526393189112391ce6f9795d4695f704121ce452c3aad1f5335cc41337eba85"),
    ]
    public static let bytes = all.reduce(0) { $0 + $1.size }

    /// الملف هو اللي نبيه بالضبط.
    public static func check(_ f: File, at u: URL) -> Bool {
        guard let d = try? Data(contentsOf: u, options: .mappedIfSafe), d.count == f.size else { return false }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() == f.sha256
    }

    /// يركّب النموذجين من مجلد التنزيل في [dir].
    public static func compile(from src: URL, into dir: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in ["image", "text"] {
            let c = try await MLModel.compileModel(at: src.appendingPathComponent("mobileclip_s0_\(n).mlpackage"))
            let to = dir.appendingPathComponent("\(n).mlmodelc")
            try? fm.removeItem(at: to)
            try fm.moveItem(at: c, to: to)
        }
        let to = dir.appendingPathComponent("merges.txt")
        try? fm.removeItem(at: to)
        try fm.copyItem(at: src.appendingPathComponent("merges.txt"), to: to)
    }
    public static func ready(_ dir: URL) -> Bool { ["image.mlmodelc", "text.mlmodelc", "merges.txt"].allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) } }
}

/// كل برج يُحمّل وقت الحاجة: الفهرسة تحتاج برج الصور (23 م.ب) والبحث برج النص (85 م.ب).
public final class ClipModel: @unchecked Sendable {
    public static let dim = 512
    private static let side = 256
    private let dir: URL
    private let lock = NSLock()
    private var image: MLModel?, text: MLModel?, tokens: ClipTokenizer?
    public init(dir: URL) { self.dir = dir }

    public func unload() { lock.lock(); image = nil; text = nil; lock.unlock() }

    private func model(_ name: String, _ cached: inout MLModel?) throws -> MLModel {
        if let m = cached { return m }
        let c = MLModelConfiguration(); c.computeUnits = .all
        let m = try MLModel(contentsOf: dir.appendingPathComponent("\(name).mlmodelc"), configuration: c)
        cached = m
        return m
    }
    private static func vector(_ out: MLFeatureProvider) -> [Float]? {
        guard let a = out.featureValue(for: "final_emb_1")?.multiArrayValue, a.count == dim else { return nil }
        let v = (0..<dim).map { a[$0].floatValue }
        let n = v.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        return n > 0 && n.isFinite ? v.map { $0 / n } : nil
    }

    /// تجربة البرجين بصورة ونص صغيرين: النموذج يتحمّل ويطلّع متجه صحيح على هذا الجهاز.
    public func works() -> Bool {
        guard let c = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        c.setFillColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let img = c.makeImage(), let i = try? embed(img), let t = try? embed("a photo of a red wall") else { return false }
        return i != t
    }

    public func embed(_ cg: CGImage) throws -> [Float]? {
        guard let buf = Self.square(cg) else { return nil }
        lock.lock(); defer { lock.unlock() }
        let m = try model("image", &image)
        return Self.vector(try m.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buf)])))
    }

    public func embed(_ s: String) throws -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        if tokens == nil { tokens = ClipTokenizer(merges: try String(contentsOf: dir.appendingPathComponent("merges.txt"), encoding: .utf8)) }
        guard let ids = tokens?.encode(s) else { return nil }
        let a = try MLMultiArray(shape: [1, NSNumber(value: ids.count)], dataType: .int32)
        for (i, x) in ids.enumerated() { a[i] = NSNumber(value: x) }
        let m = try model("text", &text)
        return Self.vector(try m.prediction(from: MLDictionaryFeatureProvider(dictionary: ["text": MLFeatureValue(multiArray: a)])))
    }

    /// أقصر ضلع 256 ثم قص من الوسط — نفس تجهيز النموذج.
    static func square(_ cg: CGImage) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, side, side, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
        guard let buf = pb, cg.width > 0, cg.height > 0 else { return nil }
        CVPixelBufferLockBaseAddress(buf, []); defer { CVPixelBufferUnlockBaseAddress(buf, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: side, height: side, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buf), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let k = CGFloat(side) / CGFloat(min(cg.width, cg.height)), w = CGFloat(cg.width) * k, h = CGFloat(cg.height) * k
        ctx.draw(cg, in: CGRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h))
        return buf
    }
}
