import Foundation
import EarKit

// تجربة على ماك: eartry <ملف خام s16le 16k> …  يطبع الكلمات ووقتها.
let hf = CommandLine.arguments.contains("--hf")
let files = CommandLine.arguments.dropFirst().filter { $0 != "--hf" }
let t0 = Date()
try await SpeechEar.shared.prepare(elsewhere: hf) { p in if Int(p * 1000) % 100 == 0 { print("\(Int(p * 100))%") } }
print("ready in \(Int(Date().timeIntervalSince(t0))) s")
for f in files {
    let d = try Data(contentsOf: URL(fileURLWithPath: f))
    var x = [Float](repeating: 0, count: d.count / 2)
    d.withUnsafeBytes { raw in for i in x.indices { x[i] = Float(raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) / 32768 } }
    let t = Date()
    let w = try await SpeechEar.shared.words(x)
    print("== \(URL(fileURLWithPath: f).lastPathComponent): \(x.count / 16000) s of sound in \(String(format: "%.2f", Date().timeIntervalSince(t))) s")
    print(w.map { "\($0.text)[\(String(format: "%.1f", $0.start))-\(String(format: "%.1f", $0.end))]" }.joined(separator: " "))
}
