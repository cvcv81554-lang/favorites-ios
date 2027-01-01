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
    /// v2: موجود (حتى لو "") = التلفزيون يدعم المزامنة الحيّة والمقاطع والتشغيل عن بعد.
    var clipsRev: String?
    /// v3: اللي يدعمه التلفزيون (remote، alerts، tvBackup، smart…). فاضي = تلفزيون أقدم.
    var feat: Set<String> = []
    private enum K: String, CodingKey { case tvId, name, tvVersion, libraryRev, photos, pendingEdits, clipsRev, feat }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        tvId = (try? c.decodeIfPresent(String.self, forKey: .tvId)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        tvVersion = (try? c.decodeIfPresent(String.self, forKey: .tvVersion)) ?? ""
        libraryRev = (try? c.decodeIfPresent(Int64.self, forKey: .libraryRev)) ?? 0
        photos = (try? c.decodeIfPresent(Int.self, forKey: .photos)) ?? 0
        pendingEdits = (try? c.decodeIfPresent(Int.self, forKey: .pendingEdits)) ?? 0
        clipsRev = try? c.decodeIfPresent(String.self, forKey: .clipsRev)
        feat = Set((try? c.decodeIfPresent([String].self, forKey: .feat)) ?? [])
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
    /// مراجعة البيانات (اختياري، للعرض فقط): مصدر الحالة («معتزلة حسب StashDB (2019)») وأعلام الملاحظات (ReviewKind.rawValue).
    var careerSrc = "", flags: [String] = []
    /// v10: وين وجهها في الغلاف [الوسط أفقي، رأسي، ارتفاعه، نسبة الصورة]. ما ينرسل إلا لو نعرفه.
    var face: [Double]?
}

struct TVWorkOut: Encodable, Sendable {
    var key = "", t = "", s = "", d = "", y = "", p = "", u = "", ds = ""
    var du = 0, r = 0
    var seen = false
    var wd = ""
    /// v5 «شفته من زمان»: ما ينرسل إلا لو فيه (rev المكتبات القديمة ما يتغيّر).
    var wo: String?
    var q = false, upc = false, fav = false
    var tg: [String] = [], who: [String] = []
    /// رابط الإعلان (https فقط) — التلفزيون يبني منه «مقاطع» الإعلانات (v2).
    var tr = ""
}

struct TVListOut: Encodable, Sendable { var id: String; var name: String }

/// الجزء اللي يُحسب منه `rev` (ترتيب ثابت + مفاتيح مرتبة).
private struct TVSuggestion: Encodable, Sendable, Hashable {
    let id, name, birth, image, why: String
    let young: Bool
    // اكتشف v2 (إضافية — التلفزيون القديم يتجاهلها)
    var reasons: [String] = []
    var warn: [String] = []
    /// نسبة التطابق 0…100، و‎-1 = بلا دليل كافٍ.
    var match = -1
    var country = ""
    var src = ""
    var facts: [String] = []
    var lane = ""
}

/// «ذوقك» للتلفزيون: أقوى ما تحبه وما تقيّمه أقل (الوزن −100…100).
private struct TVTasteItem: Encodable, Sendable, Hashable { let label: String; let w: Int }
private struct TVTaste: Encodable, Sendable, Hashable {
    var likes: [TVTasteItem] = []
    var dislikes: [TVTasteItem] = []
    var performers = 0
    var works = 0
    var sufficient = false
    /// مفتاح مصدر واحد على الأقل في الجوال (وإلا التلفزيون يشرح وين ينضاف).
    var hasKeys = false
    var updated: Int64 = 0
    var errors: [String] = []
}

private struct TVLibraryCore: Encodable {
    let performers: [TVPerformerOut]
    let works: [TVWorkOut]
    let studios: [String]
    let lists: [TVListOut]
    let suggestions: [TVSuggestion]
    var taste: TVTaste? = nil
    var smart: [TVSmartList] = []
}

private struct TVLibraryOut: Encodable {
    let rev: Int64
    let generatedAt: Int64
    let performers: [TVPerformerOut]
    let works: [TVWorkOut]
    let studios: [String]
    let lists: [TVListOut]
    let suggestions: [TVSuggestion]
    var taste: TVTaste? = nil
    var smart: [TVSmartList] = []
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
private struct TVPhotoReceipt: Decodable { let ok: Bool; let stored: Int }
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
    /// مفاتيح اكتشف (tv/SYNC.md): "" = ما فيه، nil = ما ينرسل (التلفزيون يخلي مفتاحه — مثلًا لو تعذّرت قراءة الـKeychain).
    /// تُرسل مشفّرة داخل الجولة فقط، ولا تُسجّل أبدًا.
    var stashdbKey: String?
    var tpdbKey: String?
    /// المترجم الذكي: التلفزيون يسمع ويترجم لحاله. نفس القواعد.
    var cfAccount: String?
    var cfToken: String?
    var cfModel: String?
    var cfReview: String?
    // v2 (nil ⇒ ما ينرسل)
    var clipMarks: [String: TVClipMark]?
    var prefsUpdated: Int64?
    var addonsUpdated: Int64?
    // v3: علامات فيديوهات المواقع (App/SitesStore.swift)
    var siteData: SiteData?
    /// ما عندنا شي: التلفزيون يعطينا كل اللي عنده.
    var siteDataEmpty: Bool?
    // v3
    /// وقت نسخة إعدادات هذا التلفزيون عندنا (0 = ما عندنا).
    var tvBackupHave: Int64?
    /// نسختنا، مرة وحدة بعد ما يطلبها تلفزيون جديد.
    var tvBackupRestore: JSONValue?
    // v4 (tv/SYNC.md): لحظاته، وكم مرة شاف. تنرسل كاملة لمن يتغيّر شي، والدمج اتحاد.
    var moments: JSONValue?
    var plays: JSONValue?
    /// «أعمالها بالترتيب»: وين وصل مع كل وحدة.
    var runs: JSONValue?
    // v6: «التالي» و«موعد الليلة»
    var playQueue: JSONValue?
    var tonight: JSONValue?
    /// v5: بس لو التلفزيون قال `fx` في feat (شغّلها هو هناك).
    var fx: JSONValue?
    var takes: JSONValue?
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
    // v2
    var clipMarks: [String: TVClipMark]?
    var prefs: TVPrefsIn?
    var prefsUpdated: Int64 = 0
    var addons: [TVAddonIn]?
    var addonsUpdated: Int64 = 0
    var nowPlaying: TVNowPlaying?
    /// v7: التلفزيون يبي ترجمة اللي يشتغل عليه.
    var captions: TVCaptionWant?
    /// v9: فيديوهات ترجمها التلفزيون: ناخذها منه.
    var captionsMade: [TVCaptionMade] = []
    var change: Int64?
    var siteData: SiteData?
    var siteDataEmpty = false
    // v3
    var tvBackup: TVBackup?
    var tvBackupWant = false
    var alerts: [TVAlert] = []
    // v4
    var moments: JSONValue?
    var plays: JSONValue?
    var runs: JSONValue?
    // v6
    var playQueue: JSONValue?
    var tonight: JSONValue?
    /// v5: بس لو التلفزيون قال `fx` في feat (شغّلها هو هناك).
    var fx: JSONValue?
    var takes: JSONValue?
    private enum K: String, CodingKey { case captions, captionsMade, runs, playQueue, tonight, fx, takes, moments, plays, history, queue, fixes, edits, clipMarks, prefs, prefsUpdated, addons, addonsUpdated, nowPlaying, change, tvBackup, tvBackupWant, alerts, siteData, siteDataEmpty }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        history = ((try? c.decodeIfPresent([TVLossy<WatchProgress>].self, forKey: .history)) ?? []).compactMap(\.value)
        queue = try? c.decodeIfPresent(TVQueueIn.self, forKey: .queue)
        fixes = ((try? c.decodeIfPresent([String: TVLossy<WatchFix>].self, forKey: .fixes)) ?? [:]).compactMapValues(\.value)
        edits = ((try? c.decodeIfPresent([TVLossy<TVEdit>].self, forKey: .edits)) ?? []).compactMap(\.value)
        if let d = try? c.decodeIfPresent([String: TVLossy<TVClipMark>].self, forKey: .clipMarks) { clipMarks = d.compactMapValues(\.value) }
        prefs = try? c.decodeIfPresent(TVPrefsIn.self, forKey: .prefs)
        prefsUpdated = TVNum.int64(c, .prefsUpdated)
        if let d = try? c.decodeIfPresent([TVLossy<TVAddonIn>].self, forKey: .addons) { addons = d.compactMap(\.value) }
        addonsUpdated = TVNum.int64(c, .addonsUpdated)
        nowPlaying = (try? c.decodeIfPresent(TVNowPlaying.self, forKey: .nowPlaying)) ?? nil
        captions = (try? c.decodeIfPresent(TVCaptionWant.self, forKey: .captions)) ?? nil
        captionsMade = ((try? c.decodeIfPresent([TVCaptionMade].self, forKey: .captionsMade)) ?? nil) ?? []
        if c.contains(.change) { change = TVNum.int64(c, .change) }
        siteData = (try? c.decodeIfPresent(SiteData.self, forKey: .siteData)) ?? nil
        siteDataEmpty = ((try? c.decodeIfPresent(Bool.self, forKey: .siteDataEmpty)) ?? nil) ?? false
        tvBackup = TVBackup(json: try? c.decodeIfPresent(JSONValue.self, forKey: .tvBackup))
        tvBackupWant = (try? c.decodeIfPresent(Bool.self, forKey: .tvBackupWant)) ?? false
        alerts = ((try? c.decodeIfPresent(JSONValue.self, forKey: .alerts))?.array ?? []).prefix(60).compactMap(TVAlert.init(json:))
        moments = (try? c.decodeIfPresent(JSONValue.self, forKey: .moments)) ?? nil
        plays = (try? c.decodeIfPresent(JSONValue.self, forKey: .plays)) ?? nil
        runs = (try? c.decodeIfPresent(JSONValue.self, forKey: .runs)) ?? nil
        playQueue = (try? c.decodeIfPresent(JSONValue.self, forKey: .playQueue)) ?? nil
        tonight = (try? c.decodeIfPresent(JSONValue.self, forKey: .tonight)) ?? nil
        fx = (try? c.decodeIfPresent(JSONValue.self, forKey: .fx)) ?? nil
        takes = (try? c.decodeIfPresent(JSONValue.self, forKey: .takes)) ?? nil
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
    static func library(_ ps: [Performer], _ ws: [FavCore.WorkGroup], _ feats: [String: Features], studios: [String], lists: [JSONObject], suggestions: [TVSuggestion], taste: TVTaste? = nil, faceOdd: [String: [String]] = [:],
                        smartRules: [(name: String, rule: String)] = [], wlists: [JSONObject] = []) -> TVLibraryBuilt? {
        var refs = Set<String>()
        func note(_ r: String) { if r.hasPrefix("file:") { refs.insert(r) } }
        let reviewFlagMap = reviewFlags(reviewIssues(ps, faceOdd: faceOdd))   // مراجعة البيانات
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
            o.careerSrc = careerSourceText(p); o.flags = reviewFlagMap[p.id] ?? []
            if let c = photos.first, let s = FaceFocus.sent[c], s.h > 0 { o.face = [s.x, s.y, s.h, s.r].map { ($0 * 1000).rounded() / 1000 } }
            return o
        }
        let ids = Set(perf.map(\.id))
        let works: [TVWorkOut] = ws.sorted { $0.key < $1.key }.compactMap { g in
            let who = g.who.map(\.id).filter { ids.contains($0) }
            guard !who.isEmpty, who.count == g.who.count else { return nil }   // بوابة +18: عمل بلا ممثلة معروضة ما يطلع
            var o = TVWorkOut()
            o.key = g.key; o.t = g.t; o.s = g.s; o.d = g.d; o.y = g.y; o.p = g.p; o.u = g.u; o.ds = g.ds
            o.du = g.du; o.r = g.r; o.seen = g.seen; o.wd = g.wd; o.wo = g.isOldWatch ? g.wo : nil; o.q = g.q; o.upc = g.upc; o.fav = g.fav
            o.tg = g.tg; o.who = who
            o.tr = g.tr.hasPrefix("https://") ? g.tr : ""
            note(g.p)
            return o
        }
        let ls = lists.compactMap { l -> TVListOut? in
            guard let id = l["id"]?.string, !id.isEmpty else { return nil }
            return TVListOut(id: id, name: l["name"]?.text ?? "")
        }
        let smart = tvSmartLists(performers: ps, works: ws, feats: feats, smart: smartRules, lists: lists, wlists: wlists)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let core = try? enc.encode(TVLibraryCore(performers: perf, works: works, studios: studios, lists: ls, suggestions: suggestions, taste: taste, smart: smart)) else { return nil }
        let digest = Array(SHA256.hash(data: core))
        var rev: Int64 = 0
        for b in digest.prefix(8) { rev = (rev << 8) | Int64(b) }
        if rev == 0 { rev = 1 }   // 0 عند التلفزيون = «ما عندي مكتبة»
        let out = TVLibraryOut(rev: rev, generatedAt: Int64(Date().timeIntervalSince1970 * 1000), performers: perf, works: works, studios: studios, lists: ls, suggestions: suggestions, taste: taste, smart: smart)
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

    // MARK: v2 — المزامنة الحيّة (tv/SYNC.md «v2»)

    /// سبب آخر فشل في «شغّل على التلفزيون» (نص للمستخدم)، "" إذا نجح.
    private(set) var lastPlayError = ""
    /// آخر ما وصل عن التشغيل في التلفزيون.
    private var nowPlayingTV = ""
    private var nowPlayingRaw: TVNowPlaying?
    @ObservationIgnored private var nowPlayingAt = Date.distantPast
    /// تلفزيونات تدعم v2 (ردّت hello بـ clipsRev).
    @ObservationIgnored private var v2: [String: Bool] = [:]
    /// اللي يدعمه كل تلفزيون من v3 (من آخر hello).
    private(set) var feats: [String: Set<String>] = [:]
    /// تلفزيون جديد طلب نسخة إعداداته: تروح له الجولة الجاية مرة وحدة.
    @ObservationIgnored private var wantsBackup: Set<String> = []
    /// آخر نسخة من اللحظات والمرات وصلت كل تلفزيون (بالذاكرة: أول جولة بعد الفتح ترسلها كاملة).
    @ObservationIgnored private var momentsSent: [String: Int] = [:]
    @ObservationIgnored private var playsSent: [String: Int] = [:]
    /// عدّاد التغييرات عند التلفزيون (لـ /v1/wait).
    @ObservationIgnored private var since: [String: Int64] = [:]
    @ObservationIgnored private var lastHeard: [String: Date] = [:]
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    /// طُلبت جولة وفيه جولة شغّالة ⇒ جولة ثانية بعدها.
    @ObservationIgnored private var again = false
    /// جولة حيّة: بلا رسائل «يدوّر…» في الواجهة، وتبدأ بآخر عنوان معروف.
    @ObservationIgnored private var quiet = false
    @ObservationIgnored private var liveBase: Int?
    /// بصمة علامات المقاطع (إعجاب/حفظ/مشاهدة) آخر مرة ختمناها في الفحص الدوري.
    @ObservationIgnored private var markStampBase: Int?
    /// تلفزيونات ردّت 401 على /v1/wait: ما نعيد الانتظار الطويل معها لين تنربط من جديد أو تنجح جولة.
    @ObservationIgnored private var waitRefused: Set<String> = []
    @ObservationIgnored private var clipsCache: (at: Date, built: TVClipsBuilt)?
    /// تعديلات من التلفزيون على سجل ما هو في المكتبة (محذوفة مثلًا): تبقى معلّقة عنده بلا ما تشغّل جولة كل دقيقة.
    /// أي تغيير في المكتبة يسوي جولة عادية ويجرّبها من جديد.
    @ObservationIgnored private var unknownEdits: [String: Int] = [:]
    @ObservationIgnored private var stampCache: (key: Int, stamp: Int)?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?

    static let openTVMessage = "افتح «المفضلة TV» على الشاشة وجرّب"

    init() {
        loadPairs()
        changeObserver = NotificationCenter.default.addObserver(forName: .tvLocalChange, object: nil, queue: .main) { _ in
            Task { @MainActor in TVSync.shared.noteLocalChange() }
        }
    }

    /// فيه تلفزيون مربوط يدعم v2 ردّ خلال آخر دقيقتين (أو متصل الحين). تلفزيون v1 ما يعرف /v1/play.
    var canPlayOnTV: Bool {
        let now = Date()
        return pairs.contains { p in
            v2[p.id] == true && (reachable.contains(p.id) || (lastHeard[p.id].map { now.timeIntervalSince($0) < 120 } ?? false))
        }
    }

    /// اللي يشتغل على التلفزيون الحين — nil إذا ما فيه شي أو المعلومة أقدم من 10 دقايق.
    var tvNowPlaying: TVNowPlaying? {
        guard let n = nowPlayingRaw, Date().timeIntervalSince(nowPlayingAt) < 600 else { return nil }
        if n.updated > 0, Date().timeIntervalSince1970 * 1000 - Double(n.updated) > 600_000 { return nil }
        return n
    }

    /// متى وصلت معلومة التشغيل (لتكملة العدّ بين رد ورد).
    var nowPlayingReceived: Date { nowPlayingAt }
    /// نتيجة أمر نجح (إيقاف، تقديم، تعتيم): تبان على طول بدل انتظار رد الجولة.
    func adjustNowPlaying(_ f: (inout TVNowPlaying) -> Void) {
        guard var n = tvNowPlaying else { return }
        n.pos = livePosition(pos: n.pos, len: n.len, playing: n.playing, receivedAt: nowPlayingAt)
        f(&n)
        nowPlayingRaw = n; nowPlayingAt = Date()
        TVActivityCenter.shared.follow()
    }
    var nowPlayingPair: TVPair? { pairs.first { $0.id == nowPlayingTV } }

    // MARK: v3

    private func note(_ h: TVHelloIn, _ id: String) {
        if feats[id] != h.feat { feats[id] = h.feat; UserDefaults.standard.set(h.feat.sorted(), forKey: "tv_feat_" + id) }
        if !h.tvVersion.isEmpty, Self.knownVersion(id) != h.tvVersion { UserDefaults.standard.set(h.tvVersion, forKey: "tv_version_" + id) }
    }
    /// آخر نسخة قالها التلفزيون عن نفسه.
    static func knownVersion(_ id: String) -> String? { UserDefaults.standard.string(forKey: "tv_version_" + id) }
    /// التلفزيون اللي يشتغل معه الريموت: اللي يشغّل الحين أول، وإلا الأقرب ردًّا.
    var remotePair: TVPair? {
        func can(_ p: TVPair) -> Bool { feats[p.id]?.contains("remote") == true }
        if let p = nowPlayingPair, can(p), tvNowPlaying != nil { return p }
        return pairs.filter(can).max { (lastHeard[$0.id] ?? .distantPast) < (lastHeard[$1.id] ?? .distantPast) }
    }
    /// الريموت ما رد عليه التلفزيون (404): تلفزيون أقدم، ينخفي.
    func dropRemote(_ id: String) { feats[id]?.remove("remote"); UserDefaults.standard.set((feats[id] ?? []).sorted(), forKey: "tv_feat_" + id) }
    func endpoint(_ p: TVPair) -> TVWire.Endpoint? {
        let e = endpoints[p.id] ?? TVWire.Endpoint(host: p.host, port: p.port)
        return e.host.isEmpty || e.port <= 0 ? nil : e
    }
    /// التلفزيون غيّر عنوانه: يندوّر عليه مرة.
    func findAgain(_ p: TVPair) async -> TVWire.Endpoint? {
        guard let ep = await TVWire.browse(id: p.id, timeout: 3) else { return nil }
        endpoints[p.id] = ep
        return ep
    }
    /// من مهمة الخلفية: جولة وحدة بحد 12 ثانية، عشان أخبار التلفزيون توصل بدون ما تفتح التطبيق.
    func backgroundRound() async {
        guard !pairs.isEmpty, !running else { return }
        let work = Task { await run(auto: true, quiet: true) }
        let limit = Task { try? await Task.sleep(nanoseconds: 12_000_000_000); work.cancel() }
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        limit.cancel()
    }
    func resync() { Task { await run(auto: true, quiet: true) } }

    private func loadPairs() {
        let raw = Keychain.get(Self.pairsKey)
        pairs = raw.isEmpty ? [] : ((try? JSONDecoder().decode([TVPair].self, from: Data(raw.utf8))) ?? [])
        for p in pairs { if let f = UserDefaults.standard.stringArray(forKey: "tv_feat_" + p.id) { feats[p.id] = Set(f) } }   // الريموت ما يختفي لين يرد التلفزيون
    }
    private func savePairs() {
        guard let d = try? JSONEncoder().encode(pairs), let s = String(data: d, encoding: .utf8) else { return }
        Keychain.set(Self.pairsKey, pairs.isEmpty ? "" : s)
    }
    private func update(_ p: TVPair) {
        if let i = pairs.firstIndex(where: { $0.id == p.id }) { pairs[i] = p } else { pairs.append(p) }
        savePairs()
    }

    func transferSummary(_ id: String) -> String {
        _ = status.phase
        let state = local(id)
        return "صور باقية: \(state.missing.count) · تأكيدات بانتظار الإرسال: \(state.pendingAcks.count)"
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
        waitRefused.remove(p.id)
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
        feats[id] = nil; wantsBackup.remove(id)
        v2[id] = nil; since[id] = nil; unknownEdits[id] = nil; lastHeard[id] = nil; waitRefused.remove(id)
        try? FileManager.default.removeItem(at: WatchFiles.dir.appendingPathComponent("tvsync_\(id).json"))
        if pairs.isEmpty { stopAuto(); status = Status() }
    }

    // MARK: التلقائي

    /// عند فتح التطبيق: يزامن إن وجد التلفزيون، وبعدها كل 60 ثانية — فقط إذا تغيّر شي أو التلفزيون عنده تعديلات.
    func startAuto() {
        guard !DemoData.enabled, !pairs.isEmpty else { return }
        startLive()
        guard autoTask == nil else { return }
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
        liveTask?.cancel(); liveTask = nil
        watchTask?.cancel(); watchTask = nil
        debounceTask?.cancel(); debounceTask = nil
    }

    func syncNow() async { await run(auto: false) }

    private func tick() async {
        guard let m = AppModel.shared, !running else { return }
        if localSig(m) != lastSig { await run(auto: true, quiet: true); return }
        // ما تغيّر شي عندنا: نسأل التلفزيون بس (hello) إذا عنده تعديلات أو صور ناقصة
        for p in pairs {
            let ep = endpoints[p.id] ?? TVWire.Endpoint(host: p.host, port: p.port)
            var found: TVHelloIn?
            if !ep.host.isEmpty, ep.port > 0 { found = try? await hello(p, ep, timeout: 6) }
            // ما رد على العنوان المعروف (يمكن تغيّر IP التلفزيون): ندوّر عليه من جديد بـ DNS-SD
            if found == nil, !Task.isCancelled, let c = try? await connect(p) { found = c.1 }
            guard let h = found else { reachable.remove(p.id); continue }
            heard(p.id)
            v2[p.id] = h.clipsRev != nil
            note(h, p.id)
            let revDiffers = libCache.map { $0.built.rev != h.libraryRev } ?? true
            if h.pendingEdits > (unknownEdits[p.id] ?? 0) || revDiffers || !local(p.id).missing.isEmpty { await run(auto: true); return }
        }
    }

    // MARK: جولة واحدة

    private func run(auto: Bool, quiet q: Bool = false) async {
        if running { again = true; return }
        guard !pairs.isEmpty, !DemoData.enabled, let m = AppModel.shared else { return }
        running = true
        quiet = q
        // البصمات من بداية الجولة: تغيير في الجوال أثناءها يبان فرق بعدها ويسوي جولة ثانية بدل ما يضيع.
        // (اللي يدمجه الرد نفسه يسوي جولة إضافية وحدة رخيصة.)
        let startLive = liveSig(m), startSig = localSig(m)
        defer {
            running = false; quiet = false
            if !Task.isCancelled { lastRoundAt = Date() }
            liveBase = startLive
            if again {
                again = false
                if !Task.isCancelled, UIApplication.shared.applicationState == .active {
                    Task { [weak self] in await self?.run(auto: true, quiet: true) }
                }
            }
        }
        if !q { status = Status(phase: .syncing, message: "يدوّر على التلفزيون…") }
        var okCount = 0
        var lastError: Error?
        for p in pairs {
            if Task.isCancelled { break }
            do {
                try await syncRound(p, m)
                okCount += 1
                heard(p.id)
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                reachable.remove(p.id)
                if let t = error as? TVSyncError, case .unauthorized = t { waitRefused.insert(p.id) }
                lastError = error
            }
        }
        // فشل تلفزيون: التغيير ما وصله ⇒ البصمة ما تُعتمد، والدقيقة الجاية تعيد (كان سجل المشاهدة يعلّق لين تغيّر شي ثاني)
        if !Task.isCancelled, lastError == nil { lastSig = startSig }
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

    /// جولة حيّة: آخر عنوان معروف أولًا (بلا انتظار DNS-SD)، وإلا البحث العادي.
    private func reach(_ p: TVPair) async throws -> (TVWire.Endpoint, TVHelloIn) {
        if quiet, let ep = endpoints[p.id], let h = try? await hello(p, ep, timeout: 6) { return (ep, h) }
        return try await connect(p)
    }

    private func syncRound(_ p: TVPair, _ m: AppModel) async throws {
        let (ep, h) = try await reach(p)
        let isV2 = h.clipsRev != nil
        v2[p.id] = isV2
        note(h, p.id)
        heard(p.id)
        waitRefused.remove(p.id)
        if !quiet { status.message = "يزامن مع \(p.name)…" }

        // 1) المكتبة (إذا تغيّرت) ثم الصور الناقصة
        var lib = await library(m)
        if let built = lib, h.libraryRev != built.rev { try await sendLibrary(p, ep, built) }
        if let built = lib { try await sendPhotos(p, ep, allowed: built.fileRefs, m) }

        // 1ب) مقاطع الحسابات وStash (v2) إذا تغيّرت عن اللي عند التلفزيون
        var social: [String: SocialClip] = [:]
        if let tvRev = h.clipsRev {
            let built = await clipsNow(m)
            social = built.social
            if built.rev != tvRev && !(built.clips.isEmpty && tvRev.isEmpty) {
                if let body = try? JSONEncoder().encode(TVClipsOut(rev: built.rev, clips: built.clips)) {
                    _ = try? await TVWire.post(p, ep, "/v1/clips", body, timeout: 60)
                }
            }
        }

        // 2) الحالة: ترسل حالتنا وتدمج رد التلفزيون
        var loc = local(p.id)
        let acks = loc.pendingAcks
        var out = stateOut(m, acks: acks)
        let prefsStamp = TVLive.stamp("prefs", Self.sortedJSON(out.watchPrefs))
        let addonsStamp = TVLive.stamp("addons", Self.sortedJSON(out.addons))
        out.prefsUpdated = prefsStamp
        out.addonsUpdated = addonsStamp
        if isV2 { out.clipMarks = TVLive.phoneMarks(m) }
        let marksSync = h.feat.contains("siteData")
        if marksSync { out.siteData = await SiteStore.shared.outgoing(for: p.id); if SiteStore.shared.data.isEmpty { out.siteDataEmpty = true } }
        let sendsBackup = wantsBackup.contains(p.id)
        if h.feat.contains("tvBackup") {
            let copy = m.store.tvBackups.copy(for: p.id)
            out.tvBackupHave = copy?.updated ?? 0
            if sendsBackup { out.tvBackupRestore = copy?.json }
        }
        if h.libraryRev == 0 { momentsSent[p.id] = nil; playsSent[p.id] = nil }   // تلفزيون بدا من الصفر
        let momentsRev = MomentStore.shared.rev, playsRev = PlayStore.shared.rev
        if h.feat.contains("moments"), momentsSent[p.id] != momentsRev { out.moments = MomentStore.shared.data.wire }
        let hisMarks = h.feat.contains("fx")   // شغّلها على التلفزيون بنفسه
        if hisMarks { out.fx = await FxStore.shared.wire(m) }
        if h.feat.contains("takes") { out.takes = hisMarks ? TakeStore.shared.data.json : TakeStore.shared.data.open.json }
        if h.feat.contains("plays"), playsSent[p.id] != playsRev { out.plays = PlayStore.shared.data.wire }
        if h.feat.contains("runs") { out.runs = SeriesRunStore.shared.data.wire }
        if h.feat.contains("queue") { out.playQueue = PlayQueue.shared.line.wire; out.tonight = PlayQueue.tonight.line.wire }
        let d = try await TVWire.post(p, ep, "/v1/state", JSONEncoder().encode(out))
        let res = try JSONDecoder().decode(TVStateIn.self, from: d)
        heard(p.id)
        if let c = res.change { since[p.id] = c }
        if marksSync { SiteStore.shared.received(res.siteData, empty: res.siteDataEmpty, from: p.id) }
        takeMarks(res, p.id, h.feat, momentsRev, playsRev)
        if let r = res.runs { SeriesRunStore.shared.merge(SeriesRuns(wire: r)) }
        if let q = res.playQueue { PlayQueue.shared.merge(PlayLine(wire: q)) }
        if let q = res.tonight { PlayQueue.tonight.merge(PlayLine(wire: q)) }
        if sendsBackup { wantsBackup.remove(p.id) }
        if let b = res.tvBackup, !res.tvBackupWant { var all = m.store.tvBackups; if all.keep(p.id, b) { try? m.store.setTVBackups(all) } }
        if res.tvBackupWant, !sendsBackup, m.store.tvBackups.newest != nil { wantsBackup.insert(p.id); again = true }   // الجولة الجاية على طول
        if !res.alerts.isEmpty { Task { await AlertCenter.shared.fromTV(res.alerts, m) } }
        if isV2 {
            if res.nowPlaying != nil || nowPlayingTV == p.id {
                nowPlayingTV = p.id
                if res.nowPlaying != nowPlayingRaw { nowPlayingRaw = res.nowPlaying }
            }
            if p.id == nowPlayingTV { nowPlayingAt = Date(); TVActivityCenter.shared.follow() }
            TVCaptions.shared.want(res.captions, p)
            TVCaptions.shared.deliver(p)
            TVCaptions.shared.take(res.captionsMade, p)
            if let marks = res.clipMarks { TVLive.applyMarks(marks, m, social: social) }
            // الإعدادات والإضافات: الأحدث يفوز (التلفزيون يرسلها بس إذا وقته أحدث)
            if let pr = res.prefs, res.prefsUpdated > prefsStamp {
                TVLive.applyPrefs(pr)
                TVLive.adopt("prefs", Self.sortedJSON(Self.prefsNow()), stamp: res.prefsUpdated)
            }
            if let ad = res.addons, res.addonsUpdated > addonsStamp {
                TVLive.applyAddons(ad)
                TVLive.adopt("addons", Self.sortedJSON(AddonStore.shared.entries), stamp: res.addonsUpdated)
            }
        }
        loc = local(p.id)
        loc.pendingAcks.removeAll { acks.contains($0) }
        WatchHistory.shared.mergeRemote(res.history)
        if let q = res.queue { WatchQueue.shared.applyRemote(q.items, updated: q.updated) }
        if !res.fixes.isEmpty { await WatchIndex.shared.mergeRemote(res.fixes, m) }

        // 3) تعديلات التلفزيون على المكتبة
        let skip = Set(loc.recentEdits).union(acks)
        let fresh = res.edits.filter { !$0.id.isEmpty && !skip.contains($0.id) }.sorted { $0.ts < $1.ts }
        var saved = Set<String>()
        let changed = apply(fresh, m, saved: &saved)
        unknownEdits[p.id] = fresh.filter { e in
            if saved.contains(e.id) { return false }
            if e.kind == "work" { return !m.works.contains(where: { $0.key == e.key }) }
            return e.kind == "performer" && m.performer(e.key) == nil
        }.count
        let doneIds = res.edits.map(\.id).filter { saved.contains($0) || loc.recentEdits.contains($0) }
        for id in doneIds where !loc.pendingAcks.contains(id) { loc.pendingAcks.append(id) }
        loc.recentEdits = Array((loc.recentEdits + fresh.map(\.id).filter { saved.contains($0) }).suffix(400))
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

    /// اللحظات والمرات من رد التلفزيون. اللي جا منه ما يرجع ينرسل له، إلا لو تغيّر شي عندنا والطلب في الطريق.
    private func takeMarks(_ r: TVStateIn, _ tv: String, _ feat: Set<String>, _ momentsRev: Int, _ playsRev: Int) {
        if feat.contains("moments") {
            let same = MomentStore.shared.rev == momentsRev
            if let m = r.moments { MomentStore.shared.merge(Moments(wire: m)) }
            if same { momentsSent[tv] = MomentStore.shared.rev }
        }
        if feat.contains("plays") {
            let same = PlayStore.shared.rev == playsRev
            if let p = r.plays { PlayStore.shared.merge(Plays(wire: p)) }
            if same { playsSent[tv] = PlayStore.shared.rev }
        }
        if feat.contains("fx"), let v = r.fx { FxStore.shared.merge(FxMarks(v)) }
        if feat.contains("takes"), let v = r.takes { TakeStore.shared.merge(Takes(v)) }
    }

    private func sendLibrary(_ p: TVPair, _ ep: TVWire.Endpoint, _ built: TVLibraryBuilt) async throws {
        if !quiet { status.message = "يرسل المكتبة إلى \(p.name)…" }
        let d = try await TVWire.post(p, ep, "/v1/library", built.json, timeout: 60)
        let res = try JSONDecoder().decode(TVLibraryIn.self, from: d)
        var loc = local(p.id)
        var seen = Set<String>()
        loc.missing = res.missingPhotos.filter { built.fileRefs.contains($0) && seen.insert($0).inserted }
        setLocal(p.id, loc)
    }

    /// يرسل الصور الناقصة دفعات (20) ما دام التطبيق قدّام؛ اللي يبقى يكمل الجولة الجاية.
    private func sendPhotos(_ p: TVPair, _ ep: TVWire.Endpoint, allowed: Set<String>, _ m: AppModel) async throws {
        var deferred: [String] = []
        var queue = local(p.id).missing.filter { allowed.contains($0) }
        guard !queue.isEmpty else { return }
        let dir = m.store.photosDir
        status.photosTotal = queue.count; status.photosDone = 0
        defer { status.photosTotal = 0; status.photosDone = 0 }
        while !queue.isEmpty {
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { break }
            let batch = Array(queue.prefix(20))
            if !quiet { status.message = "يرسل الصور (\(status.photosDone)/\(status.photosTotal))…" }
            let items = await Task.detached(priority: .utility) { TVBuild.photos(batch, dir: dir) }.value
            var accepted = Set<String>()
            if !items.isEmpty {
                guard let body = try? JSONEncoder().encode(TVPhotosOut(photos: items)) else { break }
                let data = try await TVWire.post(p, ep, "/v1/photos", body, timeout: 60)
                let receipt = try JSONDecoder().decode(TVPhotoReceipt.self, from: data)
                // v1 returns a count only. Retry a partial batch on the next round.
                if receipt.ok && receipt.stored == items.count { accepted = Set(items.map(\.ref)) }
            }
            // صورة ملفها ناقص أو تالف عندنا ما تنرسل أبدًا: ما تبقى في الطابور (كانت تعيد جولة كل دقيقة بلا نهاية)
            deferred.append(contentsOf: items.map(\.ref).filter { !accepted.contains($0) })
            queue.removeFirst(batch.count)
            status.photosDone += accepted.count
            var loc = local(p.id); loc.missing = queue + deferred; setLocal(p.id, loc)
        }
    }

    /// لقطة المكتبة — تُبنى في الخلفية، ومحفوظة ما دامت المكتبة ما تغيّرت.
    private func suggestions(_ m: AppModel) -> [TVSuggestion] {
        var seen = Set<String>()
        var young = 0, other = 0
        var result: [TVSuggestion] = []
        let mine = Set(m.performers.map { norm($0.name) })
        for s in m.derived.scored {
            if young >= 20 && other >= 40 { break }
            let c = s.c
            guard !m.discover.hidden.contains(c.id), m.discover.youngVerify[c.id] != "x",
                  c.country.uppercased() != "JP", !c.name.isEmpty, c.adult, !mine.contains(norm(c.name)), seen.insert(c.id).inserted else { continue }
            let verified = c.young18to21
            if verified { if young >= 20 { continue }; young += 1 }
            else { if other >= 40 { continue }; other += 1 }
            var image = ""
            if let u = URLComponents(string: c.image), u.scheme == "https", u.host != nil,
               u.query == nil, u.fragment == nil, u.user == nil, u.password == nil { image = c.image }
            var reasons = Set<String>()
            let reason = (s.why + c.reasons).filter { reasons.insert($0).inserted }.prefix(2).joined(separator: " · ")
            var pick = TVSuggestion(id: c.id, name: c.name, birth: c.birth, image: image,
                                    why: String(reason.prefix(200)), young: verified)
            pick.reasons = s.why.prefix(4).map { String($0.prefix(160)) }
            pick.warn = s.diff.prefix(3).map { String($0.prefix(160)) }
            pick.match = s.match < 0 ? -1 : Int((s.match * 100).rounded())
            pick.country = c.country
            pick.src = c.id.hasPrefix("tp:") ? "ThePornDB" : "StashDB"
            let f = m.discover.candFeats[c.id] ?? [:]
            var facts: [String] = []
            if let a = c.age { facts.append("\(a) سنة") }
            if !c.country.isEmpty { facts.append(countryNameAr(c.country)) }
            for k in ["hair_color", "ethnicity"] { if let v = f[k]?.str { facts.append(attrLabel(k, v)) } }
            if let h = f["height"]?.num { facts.append("\(Int(h)) سم") }
            if let cs = c.careerStart { facts.append("منذ \(cs)") }
            if let n = c.scenes { facts.append("\(n) مشهد") }
            pick.facts = facts
            pick.lane = s.why.contains { $0.hasPrefix("اشتغلت مع") } ? "costar" : ""
            result.append(pick)
        }
        return result
    }

    private func suggestionStamp(_ m: AppModel) -> Int {
        // يُستدعى كل 5 ثواني على خيط الواجهة: ما نبني القائمة من جديد إلا إذا تغيّر شي منها
        var k = Hasher()
        k.combine(Derived.key(m)); k.combine(m.derived.version); k.combine(m.revision)
        k.combine(m.discover.youngVerify); k.combine(m.discover.errors)
        k.combine(Keychain.get(APIKeyName.stash.rawValue).isEmpty); k.combine(Keychain.get(APIKeyName.tpdb.rawValue).isEmpty)
        let key = k.finalize()
        if let c = stampCache, c.key == key { return c.stamp }
        var h = Hasher()
        h.combine(m.discover.revision)
        h.combine(m.derived.scored.count)
        for pick in suggestions(m) { h.combine(pick) }
        h.combine(tasteOut(m))
        let stamp = h.finalize()
        stampCache = (key, stamp)
        return stamp
    }

    /// ملخص «ذوقك» للتلفزيون (أسماء الصفات فقط، بلا بيانات شخصية أخرى).
    private func tasteOut(_ m: AppModel) -> TVTaste {
        let t = m.derived.taste
        func label(_ x: TasteTrait) -> String { x.field == "st" ? "استديو \(x.label)" : x.field == "tg" ? "#\(x.label)" : x.label }
        var o = TVTaste()
        o.likes = t.likes.prefix(6).map { TVTasteItem(label: label($0), w: Int(($0.weight * 100).rounded())) }
        o.dislikes = t.dislikes.prefix(4).map { TVTasteItem(label: label($0), w: Int(($0.weight * 100).rounded())) }
        o.performers = t.performersUsed; o.works = t.worksUsed; o.sufficient = t.sufficient
        o.hasKeys = !Keychain.get(APIKeyName.stash.rawValue).isEmpty || !Keychain.get(APIKeyName.tpdb.rawValue).isEmpty
        o.updated = Int64(m.discover.at * 1000)
        var seen = Set<String>()
        o.errors = Array(m.discover.errors.map(Self.discoverErrorCategory).filter { seen.insert($0).inserted }.prefix(3))
        return o
    }

    /// أخطاء الاكتشاف للتلفزيون: فئات ثابتة بس (النص الخام ممكن فيه تفاصيل الشبكة أو ردّ الخادم).
    static func discoverErrorCategory(_ e: String) -> String {
        let src = e.contains("ThePornDB") || e.contains("TPDB") ? "ThePornDB" : e.contains("StashDB") ? "StashDB" : ""
        guard !src.isEmpty else { return "الاكتشاف: توقّف التحديث" }
        if e.contains("أضف مفتاح") { return "\(src): ما فيه مفتاح" }
        if e.contains("غير صالح") || e.contains("401") || e.contains("403") { return "\(src): المفتاح غير صالح" }
        if e.contains("محجوب") || e.contains("غير متاح على شبكتك") { return "\(src): محجوب على شبكتك" }
        return "\(src): ما وصل"
    }

    private func library(_ m: AppModel) async -> TVLibraryBuilt? {
        let studios = (m.store.kv("my_studios")?.array ?? []).compactMap(\.string)
        let faceOdd = loadFaceOdd(m)   // فحص الوجوه — عشان عدد «مراجعة البيانات» في التلفزيون يطابق الجوال
        var hs = Hasher(); hs.combine(m.revision); hs.combine(studios); hs.combine(suggestionStamp(m)); hs.combine(faceOdd); hs.combine(m.store.kv("smart_lists")); hs.combine(m.wlists)
        let key = hs.finalize()
        if let c = libCache, c.key == key { return c.built }
        let ps = m.performers, ws = m.works, feats = m.feats, lists = m.lists
        let picks = suggestions(m)
        let taste = tasteOut(m)
        let rules = (m.store.kv("smart_lists")?.array ?? []).compactMap { x in x["n"]?.string.map { (name: $0, rule: x["r"]?.text ?? "") } }, wlists = m.wlists
        let built = await Task.detached(priority: .utility) { TVBuild.library(ps, ws, feats, studios: studios, lists: lists, suggestions: picks, taste: taste, faceOdd: faceOdd, smartRules: rules, wlists: wlists) }.value
        if let built { libCache = (key, built) }
        return built
    }

    private func fixesNow(_ m: AppModel) -> [String: WatchFix] {
        (m.store.kv("watch_fix")?.object ?? [:]).compactMapValues { fromJSON($0, WatchFix.self) }
    }

    private static func prefsNow() -> TVPrefsOut {
        TVPrefsOut(maxres: WatchPrefs.maxRes, maxgb: WatchPrefs.maxGB, cached: WatchPrefs.cachedFirst, autonext: WatchPrefs.autoNext)
    }

    /// JSON بمفاتيح مرتبة — للبصمة فقط (ما يُسجّل).
    private static func sortedJSON<T: Encodable>(_ v: T) -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return (try? e.encode(v)) ?? Data()
    }

    private func clipsNow(_ m: AppModel) async -> TVClipsBuilt {
        if let c = clipsCache, Date().timeIntervalSince(c.at) < 120 { return c.built }
        let b = await TVLive.buildClips(m)
        clipsCache = (Date(), b)
        return b
    }

    private func stateOut(_ m: AppModel, acks: [String]) -> TVStateOut {
        var out = TVStateOut(addons: AddonStore.shared.entries,
                   rdKey: RealDebrid.shared.key,
                   watchPrefs: Self.prefsNow(),
                   // الروابط ما تطلع من الجوال (فيها مفتاح Stash وروابط الديبريد الشخصية) — tv/SYNC.md: "" و {}
                   history: WatchHistory.shared.entries.values.sorted { $0.updated > $1.updated }.map { e -> WatchProgress in
                       var x = e; x.streamURL = ""; x.headers = [:]; return x
                   },
                   queue: TVQueueOut(updated: WatchQueue.shared.updated, items: WatchQueue.shared.items),
                   fixes: fixesNow(m),
                   appliedEdits: acks)
        out.stashdbKey = Keychain.lookup(APIKeyName.stash.rawValue)
        out.tpdbKey = Keychain.lookup(APIKeyName.tpdb.rawValue)
        out.cfAccount = Keychain.lookup("cf_account"); out.cfToken = Keychain.lookup("cf_ai_token"); out.cfModel = CaptionCloud.shared.model.rawValue; out.cfReview = CaptionCloud.shared.review.rawValue
        return out
    }

    /// بصمة رخيصة لما يهم التلفزيون — إذا ما تغيّرت ما نسوي جولة كاملة.
    private func localSig(_ m: AppModel) -> Int {
        var h = Hasher()
        h.combine(m.revision)
        h.combine(suggestionStamp(m))
        h.combine((m.store.kv("my_studios")?.array ?? []).compactMap(\.string))
        h.combine(m.store.kv("smart_lists"))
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
        h.combine(Keychain.get(APIKeyName.stash.rawValue)); h.combine(Keychain.get(APIKeyName.tpdb.rawValue))
        h.combine(Keychain.get("cf_account")); h.combine(Keychain.get("cf_ai_token")); h.combine(CaptionCloud.shared.model.rawValue); h.combine(CaptionCloud.shared.review.rawValue)
        h.combine(WatchPrefs.maxRes); h.combine(WatchPrefs.maxGB); h.combine(WatchPrefs.cachedFirst); h.combine(WatchPrefs.autoNext)
        h.combine(SiteStore.shared.rev)
        h.combine(MomentStore.shared.rev); h.combine(PlayStore.shared.rev); h.combine(SeriesRunStore.shared.rev)
        h.combine(PlayQueue.shared.rev); h.combine(PlayQueue.tonight.rev)
        return h.finalize()
    }

    // MARK: v2 — المزامنة الحيّة

    private func heard(_ id: String) {
        lastHeard[id] = Date()
        if !reachable.contains(id) { reachable.insert(id) }
    }

    /// التلفزيون اللي نسوي معه الانتظار الطويل / التشغيل: الأقرب ردًّا.
    private func livePair(v2Only: Bool, excluding: Set<String> = []) -> TVPair? {
        pairs.filter { (!v2Only || v2[$0.id] == true) && !excluding.contains($0.id) }
            .max { (lastHeard[$0.id] ?? .distantPast, $0.lastSync) < (lastHeard[$1.id] ?? .distantPast, $1.lastSync) }
    }

    /// تغيّر محلي يهم التلفزيون: جولة بعد ~1.5 ث (التغييرات المتتالية تندمج).
    func noteLocalChange() {
        guard !pairs.isEmpty, !DemoData.enabled, autoTask != nil, UIApplication.shared.applicationState == .active else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.run(auto: true, quiet: true)
        }
    }

    private func startLive() {
        guard !DemoData.enabled, !pairs.isEmpty else { return }
        if liveTask == nil { liveTask = Task { [weak self] in await self?.liveLoop() } }
        if watchTask == nil {
            // المكتبة والإعجابات والإعدادات تتغيّر من شاشات كثيرة: فحص رخيص كل 5 ث بدل تعديل الواجهات
            watchTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    // «يشتغل على التلفزيون» القديم يختفي من الواجهة حتى لو ما وصل رد جديد
                    if self.nowPlayingRaw != nil, self.tvNowPlaying == nil { self.nowPlayingRaw = nil; TVActivityCenter.shared.follow() }
                    guard UIApplication.shared.applicationState == .active, let m = AppModel.shared, !self.running else { continue }
                    self.stampLocal(m)
                    let sig = self.liveSig(m)
                    if let base = self.liveBase, base != sig { self.liveBase = sig; self.noteLocalChange() }
                    else if self.liveBase == nil { self.liveBase = sig }
                }
            }
        }
    }

    /// يختم الإعدادات والإضافات وعلامات المقاطع وقت ما تتغيّر (سواء التلفزيون موجود أو لا)،
    /// عشان وقتها يكون وقت تعديلك أنت مو وقت الجولة الجاية — وإلا يغلب تعديل أحدث سويته في التلفزيون.
    private func stampLocal(_ m: AppModel) {
        _ = TVLive.stamp("prefs", Self.sortedJSON(Self.prefsNow()))
        _ = TVLive.stamp("addons", Self.sortedJSON(AddonStore.shared.entries))
        let ms = TVLive.markStampSig(m)
        if ms != markStampBase {
            markStampBase = ms
            _ = TVLive.phoneMarks(m)
        }
    }

    /// بصمة ما يتغيّر بدون إشعار: المكتبة، الاستوديوهات، الإضافات، مفتاح الديبريد، الإعدادات، الإعجابات/المحفوظات.
    private func liveSig(_ m: AppModel) -> Int {
        var h = Hasher()
        h.combine(m.revision)
        h.combine(suggestionStamp(m))
        h.combine((m.store.kv("my_studios")?.array ?? []).compactMap(\.string))
        h.combine(m.store.kv("smart_lists"))
        h.combine(AddonStore.shared.entries)
        h.combine(RealDebrid.shared.key)
        h.combine(Keychain.get(APIKeyName.stash.rawValue)); h.combine(Keychain.get(APIKeyName.tpdb.rawValue))
        h.combine(Keychain.get("cf_account")); h.combine(Keychain.get("cf_ai_token")); h.combine(CaptionCloud.shared.model.rawValue); h.combine(CaptionCloud.shared.review.rawValue)
        h.combine(WatchPrefs.maxRes); h.combine(WatchPrefs.maxGB); h.combine(WatchPrefs.cachedFirst); h.combine(WatchPrefs.autoNext)
        h.combine(TVLive.markSig(m))
        return h.finalize()
    }

    /// انتظار طويل واحد (/v1/wait) ما دام التطبيق قدّام: لمن يتغيّر شي في التلفزيون نسوي جولة على طول.
    /// الأخطاء: انتظار 2 ث ثم 5 ثم 15، وبعدها نرجع لفحص الدقيقة.
    private func liveLoop() async {
        var fails = 0
        while !Task.isCancelled {
            var target: (TVPair, TVWire.Endpoint)?
            if UIApplication.shared.applicationState == .active, !DemoData.enabled, let p = livePair(v2Only: true, excluding: waitRefused) {
                if let e = endpoints[p.id] { target = (p, e) } else if !p.host.isEmpty, p.port > 0 { target = (p, TVWire.Endpoint(host: p.host, port: p.port)) }
            }
            guard let t = target else {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                continue
            }
            let p = t.0, ep = t.1
            let started = Date()
            do {
                let body = try JSONEncoder().encode(TVWaitOut(since: since[p.id] ?? 0))
                let d = try await TVWire.post(p, ep, "/v1/wait", body, timeout: 35)
                let r = try JSONDecoder().decode(TVWaitIn.self, from: d)
                heard(p.id)
                if r.pending {
                    // `since` يتغيّر بس من رد /v1/state: لو فشلت الجولة يبقى القديم والانتظار الجاي يصحّينا من جديد
                    let before = since[p.id]
                    await run(auto: true, quiet: true)
                    if since[p.id] == before {
                        if running {
                            // اندمج في جولة شغّالة: ننتظر شوي بدل ما ندور بسرعة
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                        } else {
                            fails += 1
                            try? await Task.sleep(nanoseconds: Self.backoff(fails) * 1_000_000_000)
                        }
                    } else {
                        fails = 0
                    }
                } else {
                    fails = 0
                    since[p.id] = r.change
                    if Date().timeIntervalSince(started) < 3 {
                        try? await Task.sleep(nanoseconds: 5_000_000_000)   // التلفزيون رد فورًا (انتظارات كثيرة مفتوحة)
                    }
                }
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                if let t = error as? TVSyncError, case .http(404) = t { v2[p.id] = false; continue }   // تلفزيون v1
                // مفتاح ما يطابق: نوقف الانتظار مع هذا التلفزيون لين ينربط من جديد (كل محاولة تطلّع تنبيه في التلفزيون)
                if let t = error as? TVSyncError, case .unauthorized = t { waitRefused.insert(p.id); continue }
                fails += 1
                try? await Task.sleep(nanoseconds: Self.backoff(fails) * 1_000_000_000)
            }
        }
    }

    /// انتظار بعد الفشل: 2 ث ثم 5 ثم 15، وبعدها كل 60.
    private static func backoff(_ fails: Int) -> UInt64 { fails <= 1 ? 2 : fails == 2 ? 5 : fails == 3 ? 15 : 60 }

    // MARK: v2 — «شغّل على التلفزيون»

    /// يشغّل عنصر مشاهدة على التلفزيون. [seconds] = -1: يكمل من آخر موضع.
    func playItemOnTV(_ item: WatchItem, at seconds: Double = -1) async -> Bool {
        if item.key.hasPrefix("site:") {
            let page = String(item.key.dropFirst(5)), who = SitePlayQueue.who(page)
            return await playSiteOnTV(page: page, title: item.title, thumb: item.poster, who: who.isEmpty ? item.performerIds : who, at: seconds)
        }
        if let m = AppModel.shared, item.performerIds.contains(where: { m.performer($0)?.isMinor == true }) {
            lastPlayError = "هذا العمل ما ينعرض"
            return false
        }
        var start = seconds.isFinite ? seconds : -1
        if start < 0, let e = WatchHistory.shared.entry(item.key), !e.done, e.pos >= 20, e.remaining > 60 { start = e.pos }
        return await sendPlay(TVPlayOut(kind: "item", item: item, startAt: start))
    }

    /// التلفزيون اللي بنرسل له يعرف يشغّل فيديو موقع؟ nil = ما فيه تلفزيون موصول.
    var tvPlaysSites: Bool? { canPlayOnTV ? livePair(v2Only: true).map { feats[$0.id]?.contains("playSite") == true } : nil }

    /// فيديو من موقع: التلفزيون يفتحه في مشغّل المواقع عنده. [seconds] = -1: من آخر مكان وقف فيه.
    func playSiteOnTV(page: String, title: String, thumb: String, who: [String], at seconds: Double = -1) async -> Bool {
        guard let u = URL(string: page), u.scheme == "https", let host = u.host else { lastPlayError = "الرابط ما ينفع للتلفزيون"; return false }
        // نفس شرط التلفزيون: كل ممثلة معروفة وبالغة
        guard let m = AppModel.shared, who.allSatisfy({ m.performer($0)?.isMinor == false }) else { lastPlayError = "هذا الفيديو ما ينعرض"; return false }
        if canPlayOnTV, tvPlaysSites == false { lastPlayError = "حدّث «المفضلة TV» عشان يشغّل فيديوهات المواقع من الجوال"; return false }
        var start = seconds.isFinite ? seconds : -1
        if start < 0 { let p = SitesPrefs.shared.position(page); if p > 30 { start = p } }
        var out = TVPlayOut(kind: "site", startAt: start)
        out.page = page; out.title = String(title.prefix(300)); out.thumb = thumb.hasPrefix("https://") ? thumb : ""
        out.site = SiteCatalog.byHost(host)?.id ?? ""; out.who = who
        return await sendPlay(out)
    }

    /// يشغّل عمل من المكتبة (التلفزيون يدوّر رابطه بنفسه).
    func playWorkOnTV(key: String) async -> Bool {
        if let g = AppModel.shared?.works.first(where: { $0.key == key }), g.who.contains(where: \.isMinor) {
            lastPlayError = "هذا العمل ما ينعرض"
            return false
        }
        return await sendPlay(TVPlayOut(kind: "work", workKey: key))
    }

    /// يشغّل مقطع من «مقاطع» (الإعلان id = «tr:<مفتاح العمل>»)، وبعده [line] بنفس الترتيب لو التلفزيون يعرفها (`playClip`).
    func playReelOnTV(_ r: Reel, line: [Reel] = [], at seconds: Double = -1) async -> Bool {
        guard let m = AppModel.shared, let clip = TVLive.clip(from: r, m) else {
            lastPlayError = "هذا المقطع ما يشتغل على التلفزيون"
            return false
        }
        var out = TVPlayOut(kind: "clip", clip: clip, startAt: seconds > 1 && seconds.isFinite ? seconds : r.start > 0 ? Double(r.start) : -1)
        if livePair(v2Only: true).map({ feats[$0.id]?.contains("playClip") == true }) == true {
            var ids: Set<String> = [clip.id], after: [TVClip] = []
            for x in line where after.count < 30 { if let c = TVLive.clip(from: x, m), ids.insert(c.id).inserted { after.append(c) } }
            out.line = after
        }
        return await sendPlay(out)
    }

    func controlCurrent(_ key: String, play: Bool) async -> Bool {
        guard let target = nowPlayingPair, tvNowPlaying?.item.key == key else {
            lastPlayError = "تغيّر التشغيل، زامن وجرّب مرة ثانية"
            return false
        }
        let ok = await control(target, key, play: play)
        if ok { adjustNowPlaying { $0.playing = play } }
        return ok
    }
    /// بلا شرط إن معلومة التشغيل عندنا (زر النشاط المباشر يصحّي التطبيق من الصفر).
    func control(_ pair: TVPair, _ key: String, play: Bool) async -> Bool {
        await sendPlay(TVPlayOut(kind: play ? "resumeCurrent" : "pauseCurrent", workKey: key), target: pair)
    }

    private func sendPlay(_ out: TVPlayOut, target: TVPair? = nil) async -> Bool {
        lastPlayError = ""
        guard !DemoData.enabled, let p = target ?? livePair(v2Only: true), let body = try? JSONEncoder().encode(out) else {
            lastPlayError = Self.openTVMessage
            return false
        }
        func attempt(_ ep: TVWire.Endpoint) async throws -> TVPlayIn {
            let d = try await TVWire.post(p, ep, "/v1/play", body, timeout: 8)
            return try JSONDecoder().decode(TVPlayIn.self, from: d)
        }
        var res: TVPlayIn?
        do {
            let ep = endpoints[p.id] ?? TVWire.Endpoint(host: p.host, port: p.port)
            if ep.host.isEmpty || ep.port <= 0 { throw TVSyncError.notFound }
            res = try await attempt(ep)
        } catch {
            if let t = error as? TVSyncError, case .http(404) = t {
                lastPlayError = "حدّث «المفضلة TV» لآخر نسخة عشان يشتغل التشغيل من الجوال."
                return false
            }
            if let t = error as? TVSyncError, case .unauthorized = t {
                lastPlayError = TVSyncError.unauthorized.errorDescription ?? Self.openTVMessage
                return false
            }
            // يمكن تغيّر عنوان التلفزيون: ندوّر عليه ونجرب مرة ثانية
            if !Task.isCancelled, let found = try? await connect(p) {
                v2[p.id] = found.1.clipsRev != nil
                res = try? await attempt(found.0)
            }
        }
        guard let r = res else {
            reachable.remove(p.id)
            lastPlayError = Self.openTVMessage
            return false
        }
        heard(p.id)
        if r.ok { return true }
        switch r.reason {
        case "background": lastPlayError = Self.openTVMessage
        case "locked": lastPlayError = "افتح القفل على التلفزيون"
        case "bad": lastPlayError = "التلفزيون ما قدر يشغّل هذا"
        default: lastPlayError = "التلفزيون مشغول — جرّب بعد شوي"
        }
        return false
    }

    // MARK: تعديلات التلفزيون

    /// نفس منطق التعديل السريع (applyToGroup + save) بلا تراجع ولا اهتزاز ولا رسالة. يرجع true إذا تغيّرت المكتبة.
    private func apply(_ edits: [TVEdit], _ m: AppModel, saved: inout Set<String>) -> Bool {
        var changed = false
        for var e in edits {
            e.ts = saneEditTime(e.ts)
            switch e.kind {
            case "work":
                guard let g = m.works.first(where: { $0.key == e.key }) else { continue }
                let set = e.set
                func flag(_ k: String) -> Bool? { set[k].map { $0.bool ?? $0.isOn } }
                let seen = flag("seen"), q = flag("q")
                let r = set["r"]?.number.map { Int(max(0, min(5, $0.rounded()))) }
                let old = set["wo"]?.string.flatMap { SeenWhen(wo: $0) }
                guard seen != nil || q != nil || r != nil || old != nil else { continue }
                let today = todayStr(e.ts > 0 ? Date(timeIntervalSince1970: Double(e.ts) / 1000) : Date())
                let lib = Dictionary(m.performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let out = applyToGroup(g, in: lib) { w in
                    if let seen {
                        if seen { w["w"] = 1; w["wd"] = .string(today); w["q"] = nil } else { OldWatch.clear(&w) }
                    }
                    if let old { OldWatch.write(&w, old, today: today) }
                    if let q { w["q"] = q ? .int(1) : nil }
                    if let r { w["r"] = r > 0 ? .int(Int64(r)) : nil }
                }
                if !out.isEmpty, m.save(out, by: .tv) { saved.insert(e.id); changed = true }
            case "performer":
                guard var p = m.performer(e.key) else { continue }
                let orig = p
                if let v = e.set["fav"] { p = p.with(["fav": .bool(v.bool ?? v.isOn)]) }
                // التقييم يمشي من نفس طريقة الجوال (سجل + وقت التعديل). تعديل أقدم من آخر تقييم هنا يُقرّ به ويُتجاهل.
                var ratingSeen = false
                if let v = e.set["rating"]?.number, v.isFinite {
                    ratingSeen = true
                    if let n = rateFromTV(p, rating: v, ts: e.ts) { p = n }
                }
                guard e.set["fav"] != nil || ratingSeen else { continue }
                if p == orig { saved.insert(e.id); continue }
                if m.save(p, by: .tv) { saved.insert(e.id); changed = true }
            case "suggestion":
                // من «اكتشف» في التلفزيون: act = add | dismiss (tv/SYNC.md). مرشحة ما عادت موجودة ⇒ يُقرّ بالتعديل ويُتجاهل.
                let act = e.set["act"]?.string ?? ""
                saved.insert(e.id)
                guard let c = m.discover.pool.first(where: { $0.id == e.key }) else { continue }
                let f = m.discover.candFeats[c.id] ?? [:]
                if act == "dismiss" { m.rejectCandidate(c, feats: f); changed = true }
                else if act == "add" {
                    m.discover.hidden.insert(c.id); m.discover.persist(m.store)
                    Task { @MainActor in m.toast = await m.addCandidate(c, feats: f) }
                    changed = true
                }
            default:
                continue
            }
        }
        if changed { Task { await WatchIndex.shared.refresh(m) } }
        return changed
    }
}
