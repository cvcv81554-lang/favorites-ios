import SwiftUI
import UIKit
import Network
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import FavCore

// «ربط التلفزيون» — الجوال يزامن مكتبته وبيانات المشاهدة مع «المفضلة TV» مباشرة على شبكة البيت.
// البروتوكول في tv/SYNC.md: التلفزيون خادم، والجوال عميل. كل جسم: JSON ← gzip ← AES-256-GCM.
// مفتاح الربط ومفتاح الريل ديبريد ما ينكتبون في أي سجل.

// MARK: - الربط (يُحفظ في Keychain)

struct TVPair: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    /// base64 لمفتاح 32 بايت.
    var key: String
    var host: String
    var port: Int
    /// آخر مزامنة ناجحة (ثواني منذ 1970، 0 = ما صارت).
    var lastSync: Double = 0

    var symmetricKey: SymmetricKey? {
        guard let d = Data(base64Encoded: key), d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }
}

private struct TVPairQR: Decodable {
    var app = "", id = "", n = "", h = "", k = ""
    var v = 1, p = 0
    private enum K: String, CodingKey { case app, v, id, n, h, p, k }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        app = try c.decodeIfPresent(String.self, forKey: .app) ?? ""
        v = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 1
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        n = try c.decodeIfPresent(String.self, forKey: .n) ?? ""
        h = try c.decodeIfPresent(String.self, forKey: .h) ?? ""
        p = (try? c.decodeIfPresent(Int.self, forKey: .p)) ?? 0
        k = try c.decodeIfPresent(String.self, forKey: .k) ?? ""
    }
}

enum TVSyncError: LocalizedError {
    case notPairingCode, badKey, unauthorized, http(Int), badResponse, notFound
    var errorDescription: String? {
        switch self {
        case .notPairingCode: return "هذا مو رمز ربط «المفضلة TV»."
        case .badKey: return "رمز الربط ناقص — اعرضه من جديد في التلفزيون."
        case .unauthorized: return "التلفزيون رفض الاتصال — اربطه من جديد (يمكن انلغى الربط من التلفزيون)."
        case .http(let c): return "التلفزيون رد بخطأ (\(c))."
        case .badResponse: return "رد غير مفهوم من التلفزيون."
        case .notFound: return "ما لقيت التلفزيون — تأكد إن «المفضلة TV» مفتوح وعلى نفس شبكة الواي فاي."
        }
    }
}

// MARK: - النقل: gzip + AES-GCM + HTTP

enum TVWire {
    // CRC-32 (IEEE 802.3، نفس gzip)
    static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }
    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        let t = crcTable
        d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            for x in b { c = t[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }
    private static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
    private static func readLE32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }

    /// gzip (RFC 1952): رأس 10 بايت + DEFLATE خام (Compression `.zlib` = RFC 1951) + CRC32 + الحجم.
    static func gzip(_ d: Data) throws -> Data {
        let deflated = try (d as NSData).compressed(using: .zlib) as Data
        var out = Data([0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0xFF])
        out.append(deflated.isEmpty ? Data([0x03, 0x00]) : deflated)
        out.append(contentsOf: le32(crc32(d)))
        out.append(contentsOf: le32(UInt32(truncatingIfNeeded: d.count)))
        return out
    }

    static func gunzip(_ d: Data) throws -> Data {
        let b = [UInt8](d)
        guard b.count >= 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 0x08 else { throw TVSyncError.badResponse }
        let flg = b[3]
        var i = 10
        if flg & 0x04 != 0 {   // FEXTRA
            guard i + 2 <= b.count else { throw TVSyncError.badResponse }
            i += 2 + (Int(b[i]) | Int(b[i + 1]) << 8)
        }
        if flg & 0x08 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 }   // FNAME
        if flg & 0x10 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 }   // FCOMMENT
        if flg & 0x02 != 0 { i += 2 }                                               // FHCRC
        let end = b.count - 8
        guard i <= end else { throw TVSyncError.badResponse }
        let body = Data(b[i..<end])
        let out: Data = try body.isEmpty ? Data() : ((body as NSData).decompressed(using: .zlib) as Data)
        guard readLE32(b, end) == crc32(out), readLE32(b, end + 4) == UInt32(truncatingIfNeeded: out.count) else { throw TVSyncError.badResponse }
        return out
    }

    /// nonce(12) || ciphertext || tag(16) — نفس `AES.GCM.SealedBox.combined`.
    static func seal(_ plain: Data, _ key: SymmetricKey) throws -> Data {
        guard let c = try AES.GCM.seal(gzip(plain), using: key).combined else { throw TVSyncError.badKey }
        return c
    }
    static func open(_ body: Data, _ key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: body)
        return try gunzip(AES.GCM.open(box, using: key))
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 120
        c.waitsForConnectivity = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    struct Endpoint: Hashable, Sendable { var host: String; var port: Int }

    /// طلب POST مختوم، ويرجع نص الرد بعد فتحه (يشتغل خارج خيط الواجهة).
    static func post(_ pair: TVPair, _ ep: Endpoint, _ path: String, _ json: Data, timeout: Double = 20) async throws -> Data {
        guard let key = pair.symmetricKey else { throw TVSyncError.badKey }
        let host = ep.host.contains(":") ? "[\(ep.host)]" : ep.host
        guard let url = URL(string: "http://\(host):\(ep.port)\(path)") else { throw TVSyncError.notFound }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        r.setValue(pair.id, forHTTPHeaderField: "X-Fav-Tv")
        r.httpBody = try seal(json, key)
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw TVSyncError.unauthorized }
        guard code == 200 else { throw TVSyncError.http(code) }
        do { return try open(d, key) } catch { throw TVSyncError.badResponse }
    }

    /// يطلّع سؤال iOS «الشبكة المحلية» بدري (أول ما تنفتح شاشة الربط) بمتصفّح قصير العمر،
    /// عشان ما يجي السؤال فوق أول مزامنة بعد تصوير الرمز ويفشّلها.
    static func primeLocalNetwork(seconds: Double = 4) {
        let browser = NWBrowser(for: .bonjour(type: "_favsync._tcp", domain: nil), using: .tcp)
        let q = DispatchQueue(label: "favorites.tvsync.prime")
        browser.browseResultsChangedHandler = { _, _ in }
        browser.stateUpdateHandler = { _ in }
        browser.start(queue: q)
        q.asyncAfter(deadline: .now() + seconds) { browser.cancel() }
    }

    /// يدوّر على التلفزيون بـ DNS-SD (`_favsync._tcp`) ويقرأ العنوان من TXT (id/h/p).
    static func browse(id: String, timeout: Double = 3) async -> Endpoint? {
        await withCheckedContinuation { (cont: CheckedContinuation<Endpoint?, Never>) in
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_favsync._tcp", domain: nil), using: .tcp)
            let once = TVOnce()
            let q = DispatchQueue(label: "favorites.tvsync.browse")
            let finish: @Sendable (Endpoint?) -> Void = { v in
                guard once.claim() else { return }
                browser.cancel()
                cont.resume(returning: v)
            }
            browser.browseResultsChangedHandler = { results, _ in
                for r in results {
                    guard case .bonjour(let txt) = r.metadata else { continue }
                    let d = txt.dictionary
                    guard d["id"] == id, let h = d["h"], !h.isEmpty, let ps = d["p"], let p = Int(ps), p > 0, p < 65536 else { continue }
                    finish(Endpoint(host: h, port: p))
                    return
                }
            }
            browser.stateUpdateHandler = { st in
                switch st {
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            browser.start(queue: q)
            q.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}

/// «مرة وحدة بس» — يحمي الـ continuation من الاستئناف مرتين.
private final class TVOnce: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

// MARK: - أشكال الرسائل (تطابق tv/SYNC.md)

private struct TVHelloOut: Encodable { let phone: String; let appVersion: String }

private struct TVHelloIn: Decodable {
    var tvId = "", name = "", tvVersion = ""
    var libraryRev: Int64 = 0
    var photos = 0, pendingEdits = 0
    private enum K: String, CodingKey { case tvId, name, tvVersion, libraryRev, photos, pendingEdits }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        tvId = (try? c.decodeIfPresent(String.self, forKey: .tvId)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        tvVersion = (try? c.decodeIfPresent(String.self, forKey: .tvVersion)) ?? ""
        libraryRev = (try? c.decodeIfPresent(Int64.self, forKey: .libraryRev)) ?? 0
        photos = (try? c.decodeIfPresent(Int.self, forKey: .photos)) ?? 0
        pendingEdits = (try? c.decodeIfPresent(Int.self, forKey: .pendingEdits)) ?? 0
    }
}

struct TVPerformerOut: Encodable, Sendable {
    var id = "", name = "", aliases = ""
    var rating: Double = 0
    var fav = false
    var photos: [String] = []
    var birth = "", country = ""
    var tags: [String] = [], lists: [String] = []
    var notes = ""
    var height: Double?
    var added: Int64 = 0
    // `views` ما ينرسل: فتح صفحة ممثلة يغيّره، وكان يغيّر rev ويعيد رفع المكتبة كاملة. (التلفزيون عنده قيمة افتراضية 0.)
    var stashId = "", pdbId = "", status = "unknown", statusLabel = ""
}

struct TVWorkOut: Encodable, Sendable {
    var key = "", t = "", s = "", d = "", y = "", p = "", u = "", ds = ""
    var du = 0, r = 0
    var seen = false
    var wd = ""
    var q = false, upc = false, fav = false
    var tg: [String] = [], who: [String] = []
}

struct TVListOut: Encodable, Sendable { var id: String; var name: String }

/// الجزء اللي يُحسب منه `rev` (ترتيب ثابت + مفاتيح مرتبة).
private struct TVLibraryCore: Encodable {
    let performers: [TVPerformerOut]
    let works: [TVWorkOut]
    let studios: [String]
    let lists: [TVListOut]
}

private struct TVLibraryOut: Encodable {
    let rev: Int64
    let generatedAt: Int64
    let performers: [TVPerformerOut]
    let works: [TVWorkOut]
    let studios: [String]
    let lists: [TVListOut]
}

private struct TVLibraryIn: Decodable {
    var missingPhotos: [String] = []
    private enum K: String, CodingKey { case missingPhotos }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        missingPhotos = (try? c.decodeIfPresent([String].self, forKey: .missingPhotos)) ?? []
    }
}

private struct TVPhotoOut: Encodable, Sendable { let ref: String; let jpeg: String }
private struct TVPhotosOut: Encodable { let photos: [TVPhotoOut] }

private struct TVPrefsOut: Encodable { let maxres: Int; let maxgb: Int; let cached: Bool; let autonext: Bool }
private struct TVQueueOut: Encodable { let updated: Int64; let items: [WatchItem] }
private struct TVStateOut: Encodable {
    let addons: [AddonEntry]
    let rdKey: String
    let watchPrefs: TVPrefsOut
    let history: [WatchProgress]
    let queue: TVQueueOut
    let fixes: [String: WatchFix]
    let appliedEdits: [String]
}

/// عنصر يُتجاهل لو ما انقرأ (بدل ما يرفض الرد كله).
private struct TVLossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct TVEdit: Decodable, Sendable {
    var id = "", kind = "", key = ""
    var ts: Int64 = 0
    var set: [String: JSONValue] = [:]
    private enum K: String, CodingKey { case id, ts, kind, key, set }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        if let i = try? c.decodeIfPresent(Int64.self, forKey: .ts) { ts = i }
        else if let d = try? c.decodeIfPresent(Double.self, forKey: .ts), d.isFinite, abs(d) < 9e18 { ts = Int64(d) }
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? ""
        set = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .set)) ?? [:]
    }
}

private struct TVQueueIn: Decodable {
    var updated: Int64 = 0
    var items: [WatchItem] = []
    private enum K: String, CodingKey { case updated, items }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        if let i = try? c.decodeIfPresent(Int64.self, forKey: .updated) { updated = i }
        else if let d = try? c.decodeIfPresent(Double.self, forKey: .updated), d.isFinite, abs(d) < 9e18 { updated = Int64(d) }
        items = ((try? c.decodeIfPresent([TVLossy<WatchItem>].self, forKey: .items)) ?? []).compactMap(\.value)
    }
}

private struct TVStateIn: Decodable {
    var history: [WatchProgress] = []
    var queue: TVQueueIn?
    var fixes: [String: WatchFix] = [:]
    var edits: [TVEdit] = []
    private enum K: String, CodingKey { case history, queue, fixes, edits }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        history = ((try? c.decodeIfPresent([TVLossy<WatchProgress>].self, forKey: .history)) ?? []).compactMap(\.value)
        queue = try? c.decodeIfPresent(TVQueueIn.self, forKey: .queue)
        fixes = ((try? c.decodeIfPresent([String: TVLossy<WatchFix>].self, forKey: .fixes)) ?? [:]).compactMapValues(\.value)
        edits = ((try? c.decodeIfPresent([TVLossy<TVEdit>].self, forKey: .edits)) ?? []).compactMap(\.value)
    }
}

/// حالة محلية لكل تلفزيون (على الجهاز فقط): الصور الناقصة، والتعديلات اللي طبقناها وننتظر نبلّغ عنها.
private struct TVLocal: Codable {
    var missing: [String] = []
    var pendingAcks: [String] = []
    var recentEdits: [String] = []
}

// MARK: - بناء اللقطة (خارج خيط الواجهة)

private struct TVLibraryBuilt: Sendable {
    let rev: Int64
    let json: Data
    /// مراجع "file:" الموجودة في اللقطة — ما نرسل للتلفزيون إلا منها.
    let fileRefs: Set<String>
}

private enum TVBuild {
    static func library(_ ps: [Performer], _ ws: [FavCore.WorkGroup], _ feats: [String: Features], studios: [String], lists: [JSONObject]) -> TVLibraryBuilt? {
        var refs = Set<String>()
        func note(_ r: String) { if r.hasPrefix("file:") { refs.insert(r) } }
        let perf: [TVPerformerOut] = ps.filter { !$0.isMinor && !$0.id.isEmpty }.sorted { $0.id < $1.id }.map { p in
            var o = TVPerformerOut()
            o.id = p.id; o.name = p.name; o.aliases = p.aliases; o.rating = p.rating; o.fav = p.fav
            var photos = Array(p.photos.prefix(8))
            if photos.isEmpty, !p.thumb.isEmpty { photos = [p.thumb] }
            photos.forEach(note)
            o.photos = photos
            o.birth = p.birth; o.country = p.country; o.tags = p.tags; o.lists = p.lists; o.notes = p.notes
            o.height = p.height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            o.added = p.added; o.stashId = p.stashId; o.pdbId = p.pdbId
            let f = feats[p.id]
            let cs = careerStatus(p, activeFlag: f?["active"]?.str, endYear: f?["career_end_year"]?.num.map { Int($0) })
            switch cs {
            case .active, .quiet: o.status = "active"
            case .stopped: o.status = "retired"
            case .returned: o.status = "returned"
            case .unknown: o.status = "unknown"
            }
            o.statusLabel = cs.label
            return o
        }
        let ids = Set(perf.map(\.id))
        let works: [TVWorkOut] = ws.sorted { $0.key < $1.key }.compactMap { g in
            let who = g.who.map(\.id).filter { ids.contains($0) }
            guard !who.isEmpty else { return nil }   // بوابة +18: عمل بلا ممثلة معروضة ما يطلع
            var o = TVWorkOut()
            o.key = g.key; o.t = g.t; o.s = g.s; o.d = g.d; o.y = g.y; o.p = g.p; o.u = g.u; o.ds = g.ds
            o.du = g.du; o.r = g.r; o.seen = g.seen; o.wd = g.wd; o.q = g.q; o.upc = g.upc; o.fav = g.fav
            o.tg = g.tg; o.who = who
            note(g.p)
            return o
        }
        let ls = lists.compactMap { l -> TVListOut? in
            guard let id = l["id"]?.string, !id.isEmpty else { return nil }
            return TVListOut(id: id, name: l["name"]?.text ?? "")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let core = try? enc.encode(TVLibraryCore(performers: perf, works: works, studios: studios, lists: ls)) else { return nil }
        let digest = Array(SHA256.hash(data: core))
        var rev: Int64 = 0
        for b in digest.prefix(8) { rev = (rev << 8) | Int64(b) }
        if rev == 0 { rev = 1 }   // 0 عند التلفزيون = «ما عندي مكتبة»
        let out = TVLibraryOut(rev: rev, generatedAt: Int64(Date().timeIntervalSince1970 * 1000), performers: perf, works: works, studios: studios, lists: ls)
        guard let json = try? enc.encode(out) else { return nil }
        return TVLibraryBuilt(rev: rev, json: json, fileRefs: refs)
    }

    /// صورة من الجهاز ⇒ JPEG أطول ضلع 900 بجودة 0.8.
    static func jpeg900(_ url: URL) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return nil }
        return out as Data
    }

    static func photos(_ refs: [String], dir: URL) -> [TVPhotoOut] {
        refs.compactMap { ref in
            guard ref.hasPrefix("file:") else { return nil }
            let name = String(ref.dropFirst(5))
            // اسم ملف فقط — ما نطلع برا مجلد الصور
            guard !name.isEmpty, !name.contains("/"), !name.contains("..") else { return nil }
            guard let d = jpeg900(dir.appendingPathComponent(name)) else { return nil }
            return TVPhotoOut(ref: ref, jpeg: d.base64EncodedString())
        }
    }
}

// MARK: - المزامنة

@MainActor @Observable final class TVSync {
    static let shared = TVSync()

    struct Status: Equatable {
        enum Phase: Equatable { case idle, syncing, done, error }
        var phase: Phase = .idle
        var message = ""
        var photosDone = 0
        var photosTotal = 0
    }

    private(set) var pairs: [TVPair] = []
    private(set) var status = Status()
    /// التلفزيونات اللي ردّت في آخر محاولة.
    private(set) var reachable: Set<String> = []

    private static let pairsKey = "tv_pairs"
    @ObservationIgnored private var locals: [String: TVLocal] = [:]
    @ObservationIgnored private var endpoints: [String: TVWire.Endpoint] = [:]
    @ObservationIgnored private var running = false
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private var lastSig: Int?
    @ObservationIgnored private var lastRoundAt = Date.distantPast
    @ObservationIgnored private var libCache: (key: Int, built: TVLibraryBuilt)?
    /// خطأ آخر جولة ما نجح فيها ولا تلفزيون (nil إذا نجحت).
    @ObservationIgnored private var lastRunError: Error?

    init() { loadPairs() }

    private func loadPairs() {
        let raw = Keychain.get(Self.pairsKey)
        pairs = raw.isEmpty ? [] : ((try? JSONDecoder().decode([TVPair].self, from: Data(raw.utf8))) ?? [])
    }
    private func savePairs() {
        guard let d = try? JSONEncoder().encode(pairs), let s = String(data: d, encoding: .utf8) else { return }
        Keychain.set(Self.pairsKey, pairs.isEmpty ? "" : s)
    }
    private func update(_ p: TVPair) {
        if let i = pairs.firstIndex(where: { $0.id == p.id }) { pairs[i] = p } else { pairs.append(p) }
        savePairs()
    }

    private func local(_ id: String) -> TVLocal {
        if let l = locals[id] { return l }
        let l = WatchFiles.read("tvsync_\(id).json", TVLocal.self) ?? TVLocal()
        locals[id] = l
        return l
    }
    private func setLocal(_ id: String, _ l: TVLocal) {
        locals[id] = l
        WatchFiles.write("tvsync_\(id).json", l, delay: 0)
    }

    // MARK: الربط

    /// يقرأ نص رمز QR من التلفزيون، يحفظ الربط، ويزامن فورًا.
    func pair(from qrText: String) async throws {
        guard let qr = try? JSONDecoder().decode(TVPairQR.self, from: Data(qrText.trimmingCharacters(in: .whitespacesAndNewlines).utf8)),
              qr.app == "favtv", !qr.id.isEmpty, qr.id.count <= 64,
              qr.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { throw TVSyncError.notPairingCode }
        guard qr.v == 1 else { throw TVSyncError.notPairingCode }
        guard let kd = Data(base64Encoded: qr.k), kd.count == 32 else { throw TVSyncError.badKey }
        let name = qr.n.isEmpty ? "التلفزيون" : String(qr.n.prefix(60))
        var p = pairs.first(where: { $0.id == qr.id }) ?? TVPair(id: qr.id, name: name, key: qr.k, host: qr.h, port: qr.p)
        p.name = name; p.key = qr.k
        if !qr.h.isEmpty, qr.p > 0, qr.p < 65536 { p.host = qr.h; p.port = qr.p }
        // مفتاح جديد = تعديلات التلفزيون القديمة ما عادت تهمنا
        if let old = pairs.first(where: { $0.id == qr.id }), old.key != qr.k { setLocal(qr.id, TVLocal()) }
        update(p)
        if !qr.h.isEmpty, qr.p > 0 { endpoints[p.id] = TVWire.Endpoint(host: qr.h, port: qr.p) }
        lastSig = nil
        await syncNow()
        // أول ربط: سؤال «الشبكة المحلية» ممكن يفشّل أول اتصال — نعيد مرة وحدة بعد ثانيتين
        if status.phase == .error, let e = lastRunError, Self.isNetwork(e) {
            status = Status(phase: .syncing, message: "يحاول مرة ثانية…")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await syncNow()
        }
        startAuto()
    }

    func unpair(id: String) {
        pairs.removeAll { $0.id == id }
        savePairs()
        locals[id] = nil; endpoints[id] = nil; reachable.remove(id)
        try? FileManager.default.removeItem(at: WatchFiles.dir.appendingPathComponent("tvsync_\(id).json"))
        if pairs.isEmpty { stopAuto(); status = Status() }
    }

    // MARK: التلقائي

    /// عند فتح التطبيق: يزامن إن وجد التلفزيون، وبعدها كل 60 ثانية — فقط إذا تغيّر شي أو التلفزيون عنده تعديلات.
    func startAuto() {
        guard !DemoData.enabled, !pairs.isEmpty, autoTask == nil else { return }
        autoTask = Task { [weak self] in
            guard let self else { return }
            if Date().timeIntervalSince(self.lastRoundAt) > 20 { await self.run(auto: true) }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { break }
                guard UIApplication.shared.applicationState == .active else { continue }
                await self.tick()
            }
        }
    }

    func stopAuto() {
        autoTask?.cancel(); autoTask = nil
    }

    func syncNow() async { await run(auto: false) }

    private func tick() async {
        guard let m = AppModel.shared, !running else { return }
        if localSig(m) != lastSig { await run(auto: true); return }
        // ما تغيّر شي عندنا: نسأل التلفزيون بس (hello) إذا عنده تعديلات أو صور ناقصة
        for p in pairs {
            let ep = endpoints[p.id] ?? TVWire.Endpoint(host: p.host, port: p.port)
            var found: TVHelloIn?
            if !ep.host.isEmpty, ep.port > 0 { found = try? await hello(p, ep, timeout: 6) }
            // ما رد على العنوان المعروف (يمكن تغيّر IP التلفزيون): ندوّر عليه من جديد بـ DNS-SD
            if found == nil, !Task.isCancelled, let c = try? await connect(p) { found = c.1 }
            guard let h = found else { reachable.remove(p.id); continue }
            reachable.insert(p.id)
            let revDiffers = libCache.map { $0.built.rev != h.libraryRev } ?? true
            if h.pendingEdits > 0 || revDiffers || !local(p.id).missing.isEmpty { await run(auto: true); return }
        }
    }

    // MARK: جولة واحدة

    private func run(auto: Bool) async {
        guard !running, !pairs.isEmpty, !DemoData.enabled, let m = AppModel.shared else { return }
        running = true
        defer { running = false; if !Task.isCancelled { lastRoundAt = Date() } }
        status = Status(phase: .syncing, message: "يدوّر على التلفزيون…")
        var okCount = 0
        var lastError: Error?
        for p in pairs {
            if Task.isCancelled { break }
            do {
                try await syncRound(p, m)
                okCount += 1
                reachable.insert(p.id)
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                reachable.remove(p.id)
                lastError = error
            }
        }
        if !Task.isCancelled { lastSig = localSig(m) }
        lastRunError = okCount > 0 ? nil : lastError
        if okCount > 0 {
            let t = Date().formatted(date: .omitted, time: .shortened)
            status = Status(phase: .done, message: "تمت المزامنة \(t)")
        } else if Task.isCancelled {
            status = Status()
        } else if let e = lastError {
            let msg = Self.describe(e)
            status = auto ? Status(phase: .idle, message: msg) : Status(phase: .error, message: msg)
        } else {
            status = Status()
        }
    }

    /// خطأ شبكة (مو رفض ولا رد غلط) — يستاهل إعادة محاولة.
    private static func isNetwork(_ e: Error) -> Bool {
        if e is URLError { return true }
        if let t = e as? TVSyncError, case .notFound = t { return true }
        return false
    }

    /// اسم الجوال اللي يطلع في التلفزيون. من iOS 16 `UIDevice.name` يرجع «iPhone» العام بدون صلاحية خاصة.
    private static var phoneName: String {
        let d = UIDevice.current
        let n = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty, n != d.model, n != "iPhone", n != "iPad" { return String(n.prefix(60)) }
        return d.userInterfaceIdiom == .pad ? "آيباد" : "آيفون"
    }

    private static func describe(_ e: Error) -> String {
        if let t = e as? TVSyncError { return t.errorDescription ?? "" }
        if e is URLError { return TVSyncError.notFound.errorDescription ?? "" }
        return "تعذّرت المزامنة: \(e.localizedDescription)"
    }

    private func hello(_ p: TVPair, _ ep: TVWire.Endpoint, timeout: Double = 20) async throws -> TVHelloIn {
        let out = TVHelloOut(phone: Self.phoneName, appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.0")
        let d = try await TVWire.post(p, ep, "/v1/hello", JSONEncoder().encode(out), timeout: timeout)
        return try JSONDecoder().decode(TVHelloIn.self, from: d)
    }

    /// يلقى عنوان التلفزيون: من DNS-SD أولًا، وإلا آخر عنوان معروف. يرجع العنوان ورد hello.
    private func connect(_ p: TVPair) async throws -> (TVWire.Endpoint, TVHelloIn) {
        var cands: [TVWire.Endpoint] = []
        if let found = await TVWire.browse(id: p.id, timeout: 3) { cands.append(found) }
        if let e = endpoints[p.id], !cands.contains(e) { cands.append(e) }
        let stored = TVWire.Endpoint(host: p.host, port: p.port)
        if !p.host.isEmpty, p.port > 0, !cands.contains(stored) { cands.append(stored) }
        var lastErr: Error = TVSyncError.notFound
        for ep in cands {
            do {
                let h = try await hello(p, ep, timeout: 8)
                endpoints[p.id] = ep
                if ep != stored, var cur = pairs.first(where: { $0.id == p.id }) { cur.host = ep.host; cur.port = ep.port; update(cur) }
                return (ep, h)
            } catch {
                if Task.isCancelled { throw error }
                // «رفض» أوضح للمستخدم من «ما لقيته» — نخليه لو صار مع أي عنوان
                if let t = lastErr as? TVSyncError, case .unauthorized = t { continue }
                lastErr = error
            }
        }
        throw lastErr
    }

    private func syncRound(_ p: TVPair, _ m: AppModel) async throws {
        let (ep, h) = try await connect(p)
        status.message = "يزامن مع \(p.name)…"

        // 1) المكتبة (إذا تغيّرت) ثم الصور الناقصة
        var lib = await library(m)
        if let built = lib, h.libraryRev != built.rev { try await sendLibrary(p, ep, built) }
        if let built = lib { try await sendPhotos(p, ep, allowed: built.fileRefs, m) }

        // 2) الحالة: ترسل حالتنا وتدمج رد التلفزيون
        var loc = local(p.id)
        let acks = loc.pendingAcks
        let out = stateOut(m, acks: acks)
        let d = try await TVWire.post(p, ep, "/v1/state", JSONEncoder().encode(out))
        let res = try JSONDecoder().decode(TVStateIn.self, from: d)
        loc = local(p.id)
        loc.pendingAcks.removeAll { acks.contains($0) }
        WatchHistory.shared.mergeRemote(res.history)
        if let q = res.queue { WatchQueue.shared.applyRemote(q.items, updated: q.updated) }
        if !res.fixes.isEmpty { await WatchIndex.shared.mergeRemote(res.fixes, m) }

        // 3) تعديلات التلفزيون على المكتبة
        let skip = Set(loc.recentEdits).union(acks)
        let fresh = res.edits.filter { !$0.id.isEmpty && !skip.contains($0.id) }.sorted { $0.ts < $1.ts }
        let changed = apply(fresh, m)
        let doneIds = res.edits.map(\.id).filter { !$0.isEmpty && !acks.contains($0) }
        for id in doneIds where !loc.pendingAcks.contains(id) { loc.pendingAcks.append(id) }
        loc.recentEdits = Array((loc.recentEdits + fresh.map(\.id)).suffix(400))
        setLocal(p.id, loc)

        // 4) المكتبة تغيّرت بسبب التعديلات: نرسلها من جديد
        if changed {
            lib = await library(m)
            if let built = lib {
                try await sendLibrary(p, ep, built)
                try await sendPhotos(p, ep, allowed: built.fileRefs, m)
            }
        }

        if var cur = pairs.first(where: { $0.id == p.id }) { cur.lastSync = Date().timeIntervalSince1970; update(cur) }
    }

    private func sendLibrary(_ p: TVPair, _ ep: TVWire.Endpoint, _ built: TVLibraryBuilt) async throws {
        status.message = "يرسل المكتبة إلى \(p.name)…"
        let d = try await TVWire.post(p, ep, "/v1/library", built.json, timeout: 60)
        let res = try JSONDecoder().decode(TVLibraryIn.self, from: d)
        var loc = local(p.id)
        var seen = Set<String>()
        loc.missing = res.missingPhotos.filter { built.fileRefs.contains($0) && seen.insert($0).inserted }
        setLocal(p.id, loc)
    }

    /// يرسل الصور الناقصة دفعات (20) ما دام التطبيق قدّام؛ اللي يبقى يكمل الجولة الجاية.
    private func sendPhotos(_ p: TVPair, _ ep: TVWire.Endpoint, allowed: Set<String>, _ m: AppModel) async throws {
        var queue = local(p.id).missing.filter { allowed.contains($0) }
        guard !queue.isEmpty else { return }
        let dir = m.store.photosDir
        status.photosTotal = queue.count; status.photosDone = 0
        defer { status.photosTotal = 0; status.photosDone = 0 }
        while !queue.isEmpty {
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { break }
            let batch = Array(queue.prefix(20))
            status.message = "يرسل الصور (\(status.photosDone)/\(status.photosTotal))…"
            let items = await Task.detached(priority: .utility) { TVBuild.photos(batch, dir: dir) }.value
            if !items.isEmpty {
                guard let body = try? JSONEncoder().encode(TVPhotosOut(photos: items)) else { break }
                _ = try await TVWire.post(p, ep, "/v1/photos", body, timeout: 60)
            }
            queue.removeFirst(batch.count)
            status.photosDone += batch.count
            var loc = local(p.id); loc.missing = queue; setLocal(p.id, loc)
        }
    }

    /// لقطة المكتبة — تُبنى في الخلفية، ومحفوظة ما دامت المكتبة ما تغيّرت.
    private func library(_ m: AppModel) async -> TVLibraryBuilt? {
        let studios = (m.store.kv("my_studios")?.array ?? []).compactMap(\.string)
        var hs = Hasher(); hs.combine(m.revision); hs.combine(studios)
        let key = hs.finalize()
        if let c = libCache, c.key == key { return c.built }
        let ps = m.performers, ws = m.works, feats = m.feats, lists = m.lists
        let built = await Task.detached(priority: .utility) { TVBuild.library(ps, ws, feats, studios: studios, lists: lists) }.value
        if let built { libCache = (key, built) }
        return built
    }

    private func fixesNow(_ m: AppModel) -> [String: WatchFix] {
        (m.store.kv("watch_fix")?.object ?? [:]).compactMapValues { fromJSON($0, WatchFix.self) }
    }

    private func stateOut(_ m: AppModel, acks: [String]) -> TVStateOut {
        TVStateOut(addons: AddonStore.shared.entries,
                   rdKey: RealDebrid.shared.key,
                   watchPrefs: TVPrefsOut(maxres: WatchPrefs.maxRes, maxgb: WatchPrefs.maxGB, cached: WatchPrefs.cachedFirst, autonext: WatchPrefs.autoNext),
                   history: WatchHistory.shared.entries.values.sorted { $0.updated > $1.updated },
                   queue: TVQueueOut(updated: WatchQueue.shared.updated, items: WatchQueue.shared.items),
                   fixes: fixesNow(m),
                   appliedEdits: acks)
    }

    /// بصمة رخيصة لما يهم التلفزيون — إذا ما تغيّرت ما نسوي جولة كاملة.
    private func localSig(_ m: AppModel) -> Int {
        var h = Hasher()
        h.combine(m.revision)
        h.combine((m.store.kv("my_studios")?.array ?? []).compactMap(\.string))
        let hist = WatchHistory.shared.entries
        h.combine(hist.count)
        h.combine(hist.values.reduce(0.0) { max($0, $1.updated) })
        h.combine(WatchQueue.shared.updated)
        h.combine(WatchQueue.shared.items.count)
        let fx = fixesNow(m)
        h.combine(fx.count)
        h.combine(fx.values.reduce(Int64(0)) { max($0, $1.updated) })
        h.combine(AddonStore.shared.entries)
        h.combine(RealDebrid.shared.key)
        h.combine(WatchPrefs.maxRes); h.combine(WatchPrefs.maxGB); h.combine(WatchPrefs.cachedFirst); h.combine(WatchPrefs.autoNext)
        return h.finalize()
    }

    // MARK: تعديلات التلفزيون

    /// نفس منطق التعديل السريع (applyToGroup + save) بلا تراجع ولا اهتزاز ولا رسالة. يرجع true إذا تغيّرت المكتبة.
    private func apply(_ edits: [TVEdit], _ m: AppModel) -> Bool {
        var changed = false
        for e in edits {
            switch e.kind {
            case "work":
                guard let g = m.works.first(where: { $0.key == e.key }) else { continue }
                let set = e.set
                func flag(_ k: String) -> Bool? { set[k].map { $0.bool ?? $0.isOn } }
                let seen = flag("seen"), q = flag("q")
                let r = set["r"]?.number.map { Int(max(0, min(5, $0.rounded()))) }
                guard seen != nil || q != nil || r != nil else { continue }
                let today = todayStr()
                let lib = Dictionary(m.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let out = applyToGroup(g, in: lib) { w in
                    if let seen {
                        if seen { w["w"] = 1; w["wd"] = .string(today); w["q"] = nil } else { w["w"] = nil; w["wd"] = nil }
                    }
                    if let q { w["q"] = q ? .int(1) : nil }
                    if let r { w["r"] = r > 0 ? .int(Int64(r)) : nil }
                }
                if !out.isEmpty, m.save(out) { changed = true }
            case "performer":
                guard let p = m.performer(e.key) else { continue }
                var ch: JSONObject = [:]
                if let v = e.set["fav"] { ch["fav"] = .bool(v.bool ?? v.isOn) }
                if let v = e.set["rating"]?.number, v.isFinite {
                    let x = max(0, min(5, (v * 2).rounded() / 2))
                    ch["rating"] = x > 0 ? .double(x) : .null
                }
                guard !ch.isEmpty else { continue }
                if m.save(p.with(ch)) { changed = true }
            default:
                continue
            }
        }
        if changed { Task { await WatchIndex.shared.refresh(m) } }
        return changed
    }
}
