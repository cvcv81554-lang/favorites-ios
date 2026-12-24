import Foundation

/// الوضع التجريبي (صور الاختبار) ما يسأل أي موقع حقيقي أبدًا. نفس tv/.../data/DemoWall.kt.
public enum DemoWall {
    private static let open: Set<String> = ["127.0.0.1", "localhost", "demo.invalid"]
    public static func allows(_ url: URL?, demo: Bool) -> Bool {
        if !demo { return true }
        guard let url else { return false }
        if url.isFileURL || url.scheme == "about" || url.scheme == "data" { return true }
        return open.contains(url.host?.lowercased() ?? "")
    }
}

/// نتايج مخترعة لأي بحث في الوضع التجريبي. نفس tv/.../ui/sites/DemoSites.kt.
public enum SiteDemo {
    public static let sites = ["eporner", "redtube", "xvideos", "hqporner"]
    public static let tags = [["blonde", "outdoor"], ["massage", "romantic"], ["office", "brunette"], ["romantic", "natural"], ["outdoor", "story"]]
    private static let names = ["Morning Light", "City Lights Weekend", "Golden Hour by the Sea", "Blue Room Afternoon", "Garden House Story"]

    /// وش «يرد» موقع واحد على بحث.
    public static func hits(_ text: String, site: String) -> [SiteHit] {
        let key = SiteMatch.words(text).joined(separator: "-")
        return (0..<12).compactMap { i in
            guard let at = sites.firstIndex(of: site), (i + at) % 4 != 3 else { return nil }
            let q = [1080, 720, 2160, 0, 480][(i + at) % 5]
            return SiteHit(siteId: site, title: "\(text) \(names[i % 5]) \(i + 1)", page: "https://demo.invalid/\(key)/\(i)/\(site)", thumb: "", durSec: i % 4 == 3 ? 480 : 1500 + i * 130, names: [text], q: q, tags: tags[i % 5])
        }
    }
}
