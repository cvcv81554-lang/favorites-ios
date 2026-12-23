import Foundation
import SQLite3

/// التخزين المحلي: قاعدة SQLite (السجلات كـ JSON كاملة حتى لا يضيع حقل) + مخزن مفاتيح/قيم + الصور ملفات.
/// كل شيء داخل مجلد التطبيق (Application Support) ولا شيء يغادر الجهاز.
/// نقطة كتابة واحدة: `save` — ترفض القاصر دائمًا (بوابة +18) وتعيد ما حُفظ فعلًا.
public final class Store: @unchecked Sendable {
    public let dir: URL
    public var photosDir: URL { dir.appendingPathComponent("photos", isDirectory: true) }
    var dbURL: URL { dir.appendingPathComponent("library.sqlite") }
    private var db: OpaquePointer?
    private let lock = NSLock()
    /// نسخة محلولة من جدول kv في الذاكرة — الشاشات تقرأ منه عشرات المرات في الثانية.
    private var kvCache: [String: JSONValue?] = [:]

    public init(directory: URL) throws {
        dir = directory
        try FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        try open()
    }

    private func open() throws {
        if sqlite3_open(dbURL.path, &db) != SQLITE_OK { throw StoreError.open }
        sqlite3_busy_timeout(db, 5000)   // مهمة الخلفية تفتح نفس القاعدة: ننتظرها بدل ما يفشل الحفظ
        try exec("PRAGMA journal_mode=WAL")
        try exec("CREATE TABLE IF NOT EXISTS recs(id TEXT PRIMARY KEY, json TEXT NOT NULL, updated INTEGER NOT NULL DEFAULT 0)")
        try exec("CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, json TEXT NOT NULL)")
        try exec("CREATE TABLE IF NOT EXISTS hist(id INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER NOT NULL, pid TEXT NOT NULL, wid TEXT NOT NULL DEFAULT '', json TEXT NOT NULL)")
        try exec("CREATE INDEX IF NOT EXISTS hist_pid ON hist(pid, at)")
        try exec("CREATE INDEX IF NOT EXISTS hist_wid ON hist(wid)")
    }
    deinit { sqlite3_close(db) }

    public enum StoreError: Error { case open, sql(String) }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK { let m = err.map { String(cString: $0) } ?? "?"; sqlite3_free(err); throw StoreError.sql(m) }
    }
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    // MARK: السجلات
    public func loadAll() -> [Performer] {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?; var out: [Performer] = []
        guard sqlite3_prepare_v2(db, "SELECT json FROM recs ORDER BY updated DESC", -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        while sqlite3_step(st) == SQLITE_ROW {
            if let c = sqlite3_column_text(st, 0), let o = (try? JSONValue.parse(String(cString: c)))?.object { out.append(Performer(o)) }
        }
        return out
    }

    /// حفظ دفعة: يرفض أي سجل قاصر أو بمعرّف غير صالح. يعيد السجلات المحفوظة.
    @discardableResult
    public func save(_ items: [Performer], now: Date = Date()) throws -> [Performer] {
        try persist(items, now: now, restoring: false)
    }

    private func persist(_ items: [Performer], now: Date, restoring: Bool) throws -> [Performer] {
        let ok = items.filter { storable($0, now: now, restoring: restoring) }
        if ok.isEmpty { return [] }
        lock.lock(); defer { lock.unlock() }
        return try transaction { try write(ok, now: now) }
    }

    private func storable(_ p: Performer, now: Date, restoring: Bool) -> Bool {
        safeId(p.raw["id"]) && !p.name.isEmpty &&
            (!minorRec(p.raw, now: now) || (restoring && sdAge(p.raw["birth"], now: now).isNone))
    }

    /// أي خطأ (كتابة، ترميز، COMMIT) ⇒ ROLLBACK. بدونه تبقى المعاملة مفتوحة وكل حفظ بعدها يفشل لين يُقفل التطبيق.
    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do { let r = try body(); try exec("COMMIT"); return r }
        catch { try? exec("ROLLBACK"); throw error }
    }

    /// داخل القفل والمعاملة.
    private func write(_ ok: [Performer], now: Date) throws -> [Performer] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO recs(id,json,updated) VALUES(?,?,?)", -1, &st, nil) == SQLITE_OK else { throw StoreError.sql("prepare") }
        defer { sqlite3_finalize(st) }
        var stored: [Performer] = []   // كما حُفظت فعلًا (مع added/updated) — للذاكرة دون إعادة قراءة
        for p in ok {
            var raw = p.raw
            if raw["added"] == nil { raw["added"] = raw["updated"] ?? .int(Int64(now.timeIntervalSince1970 * 1000)) }
            if raw["updated"] == nil { raw["updated"] = .int(Int64(now.timeIntervalSince1970 * 1000)) }
            let json = String(decoding: try JSONValue.object(raw).encoded(), as: UTF8.self)
            sqlite3_reset(st)
            sqlite3_bind_text(st, 1, p.id, -1, transient)
            sqlite3_bind_text(st, 2, json, -1, transient)
            sqlite3_bind_int64(st, 3, Performer(raw).updated)
            if sqlite3_step(st) != SQLITE_DONE { throw StoreError.sql("insert \(p.id)") }
            stored.append(Performer(raw))
        }
        return stored
    }

    /// قراءة ثم تعديل ثم كتابة في معاملة وحدة، على النسخة الموجودة الآن في القاعدة. لمهام الخلفية اللي تنتظر الشبكة:
    /// حفظ نسخة قديمة كان يمسح تقييمًا أو ملاحظة انكتبت أثناء الانتظار. المحذوفة ما ترجع، و[change] = nil ⇒ بلا تغيير.
    @discardableResult
    public func update(_ ids: [String], now: Date = Date(), _ change: (Performer) -> Performer?) throws -> [Performer] {
        guard !ids.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        return try transaction {
            var out: [Performer] = []
            for id in ids {
                guard let cur = try record(id), let n = change(cur), n.id == id, storable(n, now: now, restoring: false) else { continue }
                out.append(n)
            }
            return try write(out, now: now)
        }
    }

    private func record(_ id: String) throws -> Performer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT json FROM recs WHERE id=?", -1, &st, nil) == SQLITE_OK else { throw StoreError.sql("read") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, id, -1, transient)
        guard sqlite3_step(st) == SQLITE_ROW, let c = sqlite3_column_text(st, 0) else { return nil }
        return (try? JSONValue.parse(String(cString: c)))?.object.map { Performer($0) }
    }

    public func delete(_ id: String) throws {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM recs WHERE id=?", -1, &st, nil) == SQLITE_OK else { throw StoreError.sql("delete") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, id, -1, transient)
        guard sqlite3_step(st) == SQLITE_DONE else { throw StoreError.sql("delete step") }
    }

    // MARK: مفاتيح/قيم (الإعدادات، القوائم، ذاكرات المحركات…)
    public func kv(_ k: String) -> JSONValue? {
        lock.lock(); defer { lock.unlock() }
        if let hit = kvCache[k] { return hit }
        // خطأ قراءة غير «ما فيه قيمة»: لا نحفظه في الذاكرة، وإلا تنكتب فوق بياناتك قائمة فارغة
        do { let v = try kvFromDB(k); kvCache[k] = .some(v); return v } catch { return nil }
    }
    /// يُفرغ الذاكرة (بعد كتابة نسخة أخرى من القاعدة، مثل مهمة الخلفية).
    public func clearCache() { lock.lock(); kvCache = [:]; lock.unlock() }
    private func kvFromDB(_ k: String) throws -> JSONValue? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT json FROM kv WHERE k=?", -1, &st, nil) == SQLITE_OK else { throw StoreError.sql("kv read") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, k, -1, transient)
        let r = sqlite3_step(st)
        if r == SQLITE_DONE { return nil }
        guard r == SQLITE_ROW, let c = sqlite3_column_text(st, 0) else { throw StoreError.sql("kv step") }
        return try? JSONValue.parse(String(cString: c))
    }
    public func setKV(_ k: String, _ v: JSONValue) throws {
        let json = String(decoding: try v.encoded(), as: UTF8.self)
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO kv(k,json) VALUES(?,?)", -1, &st, nil) == SQLITE_OK else { throw StoreError.sql("kv") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, k, -1, transient); sqlite3_bind_text(st, 2, json, -1, transient)
        if sqlite3_step(st) != SQLITE_DONE { throw StoreError.sql("kv step") }
        kvCache[k] = .some(v)
    }

    // MARK: سجل التغييرات (المنطق في History.swift)
    func histWrite(_ l: [ChangeEntry]) throws {
        guard !l.isEmpty else { return }
        let rows = try l.map { ($0, String(decoding: try $0.json.encoded(), as: UTF8.self)) }
        lock.lock(); defer { lock.unlock() }
        try transaction {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO hist(at,pid,wid,json) VALUES(?,?,?,?)", -1, &st, nil) == SQLITE_OK else { throw StoreError.sql("hist") }
            defer { sqlite3_finalize(st) }
            for (e, json) in rows {
                sqlite3_reset(st)
                sqlite3_bind_int64(st, 1, e.at)
                sqlite3_bind_text(st, 2, e.pid, -1, transient); sqlite3_bind_text(st, 3, e.work, -1, transient); sqlite3_bind_text(st, 4, json, -1, transient)
                if sqlite3_step(st) != SQLITE_DONE { throw StoreError.sql("hist insert") }
            }
            var del: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM hist WHERE pid=?1 AND id NOT IN (SELECT id FROM hist WHERE pid=?1 ORDER BY at DESC, id DESC LIMIT \(History.maxPerPerformer))", -1, &del, nil) == SQLITE_OK else { throw StoreError.sql("hist trim") }
            defer { sqlite3_finalize(del) }
            for id in Set(l.map(\.pid)) {
                sqlite3_reset(del); sqlite3_bind_text(del, 1, id, -1, transient)
                if sqlite3_step(del) != SQLITE_DONE { throw StoreError.sql("hist trim step") }
            }
            try exec("DELETE FROM hist WHERE id NOT IN (SELECT id FROM hist ORDER BY at DESC, id DESC LIMIT \(History.maxRows))")
        }
    }
    func histRead(_ tail: String, _ args: [String]) -> [ChangeEntry] {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?; var out: [ChangeEntry] = []
        guard sqlite3_prepare_v2(db, "SELECT id,json FROM hist " + tail, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() { sqlite3_bind_text(st, Int32(i + 1), a, -1, transient) }
        while sqlite3_step(st) == SQLITE_ROW {
            guard let c = sqlite3_column_text(st, 1), let j = try? JSONValue.parse(String(cString: c)), var e = ChangeEntry(json: j) else { continue }
            e.id = sqlite3_column_int64(st, 0)
            out.append(e)
        }
        return out
    }

    // MARK: ملفات صغيرة جنب القاعدة (داخل النسخة الاحتياطية بمفتاحها)
    /// ملفات عند التطبيق (علامات المواقع والمواقع اللي أضافها): مفتاحها في النسخة ⇒ مكانها. ينضبط مرة عند التشغيل.
    nonisolated(unsafe) public static var sideFiles: [String: URL] = [:]
    var tvBackupURL: URL { dir.appendingPathComponent("tv_backup.json") }
    /// إعدادات التلفزيون المحفوظة عندنا (TVExtras.swift).
    public var tvBackups: TVBackups { TVBackups(json: (try? Data(contentsOf: tvBackupURL)).flatMap { try? JSONValue.parse($0) }) }
    public func setTVBackups(_ b: TVBackups) throws { try b.json.encoded().write(to: tvBackupURL, options: .atomic) }

    // MARK: الصور
    /// يحفظ صورة data URI ملفًا ويعيد مرجعها «file:<اسم>». روابط http(s) تبقى كما هي. غير الصالح ⇒ nil.
    public func storeImage(_ src: String, id: String, index: Int) -> String? {
        if src.hasPrefix("file:") { return src }
        if src.hasPrefix("https://") || src.hasPrefix("http://") { return src }
        guard src.hasPrefix("data:image/"), let comma = src.firstIndex(of: ","),
              let data = Data(base64Encoded: String(src[src.index(after: comma)...]), options: .ignoreUnknownCharacters), !data.isEmpty else { return nil }
        let mime = String(src[src.index(src.startIndex, offsetBy: 11)..<(src.firstIndex(of: ";") ?? comma)]).lowercased()
        let ext = ["jpeg": "jpg", "jpg": "jpg", "png": "png", "webp": "webp", "gif": "gif", "avif": "avif"][mime] ?? "jpg"
        let safe = id.replacingOccurrences(of: #"[^A-Za-z0-9_-]"#, with: "_", options: .regularExpression)
        let name = "\(safe)-\(index)-\(data.count).\(ext)"
        do { try data.write(to: photosDir.appendingPathComponent(name), options: .atomic); return "file:\(name)" } catch { return nil }
    }

    public func photoURL(_ ref: String) -> URL? {
        if ref.hasPrefix("file:") { return photosDir.appendingPathComponent(String(ref.dropFirst(5))) }
        return URL(string: ref)
    }

    /// مرجع صورة ⇒ data URI (للتصدير).
    public func photoDataURI(_ ref: String) -> String? {
        if ref.hasPrefix("https://") || ref.hasPrefix("http://") || ref.hasPrefix("data:") { return ref }
        guard let u = photoURL(ref), let d = try? Data(contentsOf: u) else { return nil }
        let ext = u.pathExtension.lowercased()
        let mime = ["jpg": "jpeg", "jpeg": "jpeg", "png": "png", "webp": "webp", "gif": "gif", "avif": "avif"][ext] ?? "jpeg"
        return "data:image/\(mime);base64,\(d.base64EncodedString())"
    }

    // MARK: نقطة استرجاع (قبل الاستيراد الكبير)
    var snapshotURL: URL { dir.appendingPathComponent("library.before-import.sqlite") }
    /// نسخة كاملة من القاعدة قبل الاستيراد (VACUUM INTO آمن أثناء الاستخدام).
    public func makeRollbackPoint() throws {
        lock.lock(); defer { lock.unlock() }
        // النقطة القديمة تبقى لين تنجح الجديدة
        let tmp = dir.appendingPathComponent("library.before-import.tmp")
        try? FileManager.default.removeItem(at: tmp)
        try exec("VACUUM INTO '\(tmp.path.replacingOccurrences(of: "'", with: "''"))'")
        try? FileManager.default.removeItem(at: snapshotURL)
        try FileManager.default.moveItem(at: tmp, to: snapshotURL)
    }
    public var hasRollbackPoint: Bool { FileManager.default.fileExists(atPath: snapshotURL.path) }
    /// يعيد القاعدة لما كانت عليه قبل آخر استيراد (الصور الإضافية تبقى ملفات غير مستخدمة — لا ضرر).
    public func rollback() throws {
        lock.lock(); defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else { return }
        // نسخ النقطة أولًا: لو فشل (مساحة ممتلئة) تبقى مكتبتك الحالية كما هي
        let tmp = dir.appendingPathComponent("library.rollback.tmp")
        try? FileManager.default.removeItem(at: tmp)
        try FileManager.default.copyItem(at: snapshotURL, to: tmp)
        sqlite3_close(db); db = nil
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: URL(fileURLWithPath: dbURL.path + suffix)) }
        kvCache = [:]
        do { try FileManager.default.moveItem(at: tmp, to: dbURL) } catch { try? open(); throw error }
        try open()
        NotificationCenter.default.post(name: Store.didRestore, object: nil)
    }
    /// بعد الاستيراد أو التراجع: ما هو محمّل في الذاكرة (إشارات المقاطع، الاكتشاف) يُقرأ من جديد، وإلا يكتب فوق المسترجع.
    public static let didRestore = Notification.Name("favorites.store.didRestore")

    /// تنفيذ خطة استيراد: نقطة استرجاع ⇒ الصور ملفات ⇒ حفظ على دفعات ⇒ القوائم والتفضيلات ⇒ تقرير تحقق.
    /// بيانات التقييم العامة للنسخة الاحتياطية.
    public func backupKV() -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for k in Backup.kvKeys { if let v = kv(k), !v.isNull { out[k] = v } }
        if let h = historyBackup { out["history"] = h }
        let tv = tvBackups
        if !tv.byTV.isEmpty { out["tv_backup"] = tv.json }
        for (k, u) in Store.sideFiles { if let d = try? Data(contentsOf: u), let v = try? JSONValue.parse(d), !v.isNull { out[k] = v } }
        return out
    }

    public func apply(_ preview: Backup.Plan, progress: ((Int, Int) -> Void)? = nil) throws -> MigrationReport {
        let live = Dictionary(loadAll().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let before = Set(live.keys), startedAt = nowMs()
        // الخطة تُحسب من جديد على المكتبة الآن: ما عدّلته بعد فتح المعاينة لا يُستبدل بنسخة أقدم
        var plan = Backup.plan(preview.file, current: live)
        plan.newLists = preview.newLists; plan.newWlists = preview.newWlists
        try makeRollbackPoint()
        var batch: [Performer] = []
        let todo = plan.items.filter { $0.action != .keep }
        for (i, it) in todo.enumerated() {
            progress?(i, todo.count)
            var r = it.record
            let id = r["id"]!.string!
            let photos = (r["photos"]?.array ?? []).compactMap { $0.string }
            r["photos"] = .array(photos.enumerated().compactMap { storeImage($1, id: id, index: $0) }.map { .string($0) })
            if let th = r["thumb"]?.string {
                if let ref = storeImage(th, id: id, index: 99) { r["thumb"] = .string(ref) } else { r["thumb"] = nil }
            }
            batch.append(Performer(r))
            if batch.count >= 25 { _ = try persist(batch, now: Date(), restoring: true); batch.removeAll() }
        }
        _ = try persist(batch, now: Date(), restoring: true)
        let lists = (kv("lists")?.array ?? []).compactMap { $0.object }, wlists = (kv("wlists")?.array ?? []).compactMap { $0.object }
        try setKV("lists", .array(Backup.mergeLists(lists, plan.file.lists).map { .object($0) }))
        try setKV("wlists", .array(Backup.mergeLists(wlists, plan.file.wlists).map { .object($0) }))
        let prefs = (kv("prefs")?.object ?? [:]).compactMapValues { $0.string }
        try setKV("prefs", .object(Backup.mergePrefs(prefs, plan.file.prefs).mapValues { .string($0) }))
        var cur: [String: JSONValue] = [:]
        for k in Backup.kvKeys { if let v = kv(k) { cur[k] = v } }
        for (k, v) in Backup.mergeKV(cur, plan.file.kv.filter { !Backup.fileKeys.contains($0.key) }) { try setKV(k, v) }
        if let h = plan.file.kv["history"] { try importHistory(h) }
        if let t = plan.file.kv["tv_backup"] { try setTVBackups(tvBackups.merged(TVBackups(json: t))) }
        // التطبيق ماسكها في الذاكرة: ياخذها بعد didRestore ويدمجها بنفسه
        for k in Store.sideFiles.keys { if let v = plan.file.kv[k] { try setKV("in_" + k, v) } }
        progress?(todo.count, todo.count)
        NotificationCenter.default.post(name: Store.didRestore, object: nil)
        let after = Dictionary(loadAll().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // السجل ما يوقف استيراد نجح
        try? logChanges(todo.compactMap { it in it.record["id"]?.string.flatMap { after[$0] } }.flatMap { History.diff(live[$0.id], $0, by: .imported, at: startedAt) })
        return MigrationReport.verify(plan: plan, before: before, after: after)
    }
}
