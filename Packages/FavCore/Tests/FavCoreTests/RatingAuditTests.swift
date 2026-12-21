import XCTest
@testable import FavCore

/// قياس فقط: كم تتكرر الصور والمقاطع بين الـ16 معيار في جلسة تقييم كاملة (صور تجريبية بلا روابط حقيقية).
final class RatingAuditTests: XCTestCase {
    struct RNG { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }

    func pool(face: Int, half: Int, full: Int, yt: Int, trailers: Int, seed: UInt64) -> ([MediaItem], [String: MediaAnalysis]) {
        var r = RNG(s: seed), items: [MediaItem] = [], an: [String: MediaAnalysis] = [:]
        let sides = ["front", "side", "back"]
        for (f, n) in [("face", face), ("half", half), ("full", full)] {
            for i in 0..<n {
                let id = "\(f)\(i)"
                var m = MediaItem(id: id, url: "https://example.com/\(id).jpg", source: "stash")
                m.date = "20\(15 + i % 9)-0\(1 + i % 9)-11"
                m.types = f == "face" ? ["headshot"] : f == "half" ? ["bust"] : ["full_body", sides[i % 3]]
                items.append(m)
                var a = MediaAnalysis(); a.frame = f; a.people = 1
                let noFace = f == "full" && i % 3 == 2
                a.faces = noFace ? 0 : 1; a.faceSize = noFace ? 0 : (f == "face" ? 0.4 : f == "half" ? 0.16 : 0.07)
                a.faceQ = 0.5; a.sharp = 300 + Double(r.next() % 500); a.w = 1000; a.h = 1500
                let h = r.next(); a.dh = String(h, radix: 16); a.dhm = String(r.next(), radix: 16); a.yaw = ["F", "T", "P"][i % 3]
                an[id] = a
            }
        }
        for i in 0..<yt { var m = MediaItem(id: "yt\(i)", url: "https://example.com/yt\(i)", source: "youtube"); m.kind = .youtube; m.date = "2020"; items.append(m) }
        for i in 0..<trailers { var m = MediaItem(id: "tr\(i)", url: "https://example.com/tr\(i)", source: "trailer"); m.kind = .video; m.date = "2020-01-01"; items.append(m) }
        return (items, an)
    }

    func testMeasure() {
        let subj = MediaSubject(id: "p", birth: "1990-01-01", careerStart: 2012)
        for (label, face, half, full, wm) in [("قليلة 6/6/6", 6, 6, 6, false), ("متوسطة 12/12/12", 12, 12, 12, false), ("كثيرة 40/40/60", 40, 40, 60, false), ("متوسطة+معاينات", 12, 12, 12, true)] {
            var st = RatingSettings(); st.workMedia = wm
            let (items, an) = pool(face: face, half: half, full: full, yt: 5, trailers: 6, seed: 42)
            var used = Set<String>(), ph: [String: [String]] = [:], vd: [String: [String]] = [:]
            for c in ratingCriteriaOrder {
                let g = selectGallery(items: items, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: c, settings: st, used: used)
                ph[c] = g.photos.map(\.id); vd[c] = g.videos.map(\.id)
                used.formUnion(ph[c]!)   // المستخدم شاف كل صور المعيار (نفس CriterionGalleryView)
            }
            print("AUDIT == \(label)")
            for c in ratingCriteriaOrder {
                let before = Set(ratingCriteriaOrder.prefix { $0 != c }.flatMap { ph[$0]! })
                let rep = ph[c]!.filter { before.contains($0) }.count
                print("AUDIT \(c) photos=\(ph[c]!.count) repeated=\(rep) videos=\(vd[c]!.joined(separator: ",")) backs=\(ph[c]!.filter { an[$0]!.faces == 0 }.count)")
            }
            let b = ["figure", "waist", "hips", "legs"]
            for i in 0..<4 { for j in (i + 1)..<4 { print("AUDIT pair \(b[i])/\(b[j]) shared=\(Set(ph[b[i]]!).intersection(ph[b[j]]!).count) of \(ph[b[i]]!.count)") } }
            // كل معيار لحاله (بدون عقوبة «انعرضت»): هل القاعدة نفسها تفرّق؟
            let alone = b.map { c in selectGallery(items: items, analyses: an, subject: subj, feedback: MediaFeedback(), criterion: c, settings: st).photos.map(\.id) }
            print("AUDIT alone identical figure/waist/hips/legs = \(alone.allSatisfy { $0 == alone[0] })")
        }
        // المعايير اللي ما تقبل أي مقطع
        print("AUDIT novideo = \(ratingCriteriaOrder.filter { CriterionProfile.of($0).videos.isEmpty })")
    }
}
