import SwiftUI
import UserNotifications
import FavCore

// خدمات «المشاهدة»: الفحص اليومي لممثلاتك، والتحميل للمشاهدة بدون نت.

// MARK: الفحص اليومي

@MainActor @Observable final class WatchScan {
    static let shared = WatchScan()
    /// أعمال جديدة لقيتها آخر فحص (ما شفتها بعد في القسم).
    private(set) var fresh: [WatchItem] = []
    private(set) var running = false
    private var known: Set<String> = []

    init() {
        known = Set(WatchFiles.read("scan_known.json", [String].self) ?? [])
        fresh = WatchFiles.read("scan_fresh.json", [WatchItem].self) ?? []
    }

    func dismissFresh() { fresh = []; WatchFiles.write("scan_fresh.json", fresh) }

    /// مرة باليوم والتطبيق مفتوح: يدوّر على مفضلاتك (12 بالتناوب) في كل الإضافات.
    static func runIfDue(_ m: AppModel) async {
        let now = Date().timeIntervalSince1970
        guard !AddonStore.shared.enabled.isEmpty, !DataSaver.expensive, now - (m.store.kv("watch_scan_at")?.number ?? 0) > 86400 else { return }
        try? m.store.setKV("watch_scan_at", .double(now))
        await shared.run(m, notify: true)
    }

    func run(_ m: AppModel, notify: Bool) async {
        guard !running else { return }
        running = true; defer { running = false }
        await WatchIndex.shared.refresh(m)
        let favs = m.performers.filter { !$0.isMinor && ($0.fav || $0.rating >= 4) }.sorted { $0.rating > $1.rating }
        guard !favs.isEmpty else { return }
        let start = (m.store.kv("watch_scan_cursor")?.int ?? 0) % favs.count
        let batch = (0..<min(12, favs.count)).map { favs[(start + $0) % favs.count] }
        try? m.store.setKV("watch_scan_cursor", .int(Int64(start + batch.count)))
        var found: [WatchItem] = []
        for p in batch {
            if Task.isCancelled { break }
            let metas = await WatchFeed.shared.search(p.name, AddonStore.shared)
            let items = await WatchIndex.shared.build(metas, all: false).filter { $0.performerIds.contains(p.id) }
            found += items
        }
        WatchAvail.shared.note(found)
        let firstRun = known.isEmpty
        let new = found.filter { !known.contains($0.key) && WatchIndex.shared.work($0.workKey)?.seen != true }
        for it in found { known.insert(it.key) }
        WatchFiles.write("scan_known.json", Array(known))
        guard !firstRun, !new.isEmpty else { return }
        var seen = Set(fresh.map(\.key))
        fresh = (new.filter { seen.insert($0.key).inserted } + fresh).prefix(60).map { $0 }
        WatchFiles.write("scan_fresh.json", fresh)
        if notify { await Background.notify("المشاهدة", "\(new.count) عمل جديد لممثلاتك صار متاح") }
    }
}

// MARK: التحميل للمشاهدة بدون نت

struct WatchDownload: Codable, Identifiable, Hashable {
    var item: WatchItem
    var file: String = ""
    var bytes: Int64 = 0
    var state = 0        // 0 جاري، 1 جاهز، 2 فشل
    var progress = 0.0
    var id: String { item.key }
    var url: URL { WatchDownloads.folder.appendingPathComponent(file) }
}

@MainActor @Observable final class WatchDownloads {
    static let shared = WatchDownloads()
    nonisolated static let folder: URL = {
        let d = WatchFiles.dir.appendingPathComponent("downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private(set) var list: [WatchDownload] = []
    nonisolated(unsafe) static var backgroundDone: (() -> Void)?
    @ObservationIgnored private var session: URLSession?

    init() {
        list = (WatchFiles.read("downloads.json", [WatchDownload].self) ?? []).map { var d = $0; d.item = d.item.migrated; return d }
        // ما كان جاري قبل إغلاق التطبيق: الجلسة الخلفية تكمله وتبلغنا
        let c = URLSessionConfiguration.background(withIdentifier: "com.favlib.favoritesnative.watchdl")
        c.isDiscretionary = false; c.sessionSendsLaunchEvents = true
        session = URLSession(configuration: c, delegate: WatchDLDelegate.shared, delegateQueue: nil)
        // تحميلات علقت «جارية» بدون مهمة فعلية (من خلل قديم): الملف موجود → جاهز، وإلا → فشل تقدر تعيده.
        session?.getAllTasks { tasks in
            let live = Set(tasks.compactMap { $0.taskDescription.map { WatchDownloads.split($0).key } })
            Task { @MainActor in WatchDownloads.shared.reconcile(live: live) }
        }
    }
    /// مفتاح المهمة قد يكون بالصيغة القديمة (قبل إضافة الاستديو).
    private func same(_ key: String, _ it: WatchItem) -> Bool { key == it.key || WatchItem.stableKey(key, studio: it.studio) == it.key }
    func reconcile(live: Set<String>) {
        var changed = false
        for i in list.indices where list[i].state == 0 && !live.contains(where: { same($0, list[i].item) }) {
            let size = Int64((try? list[i].url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if size > 0 { list[i].state = 1; list[i].bytes = size; list[i].progress = 1 } else { list[i].state = 2 }
            changed = true
        }
        if changed { save() }
    }
    private func save() { WatchFiles.write("downloads.json", list) }
    func entry(_ key: String) -> WatchDownload? { list.first { $0.item.key == key } }
    var usedBytes: Int64 { list.filter { $0.state == 1 }.reduce(0) { $0 + $1.bytes } }

    func start(_ item: WatchItem, url: String, headers: [String: String], ext: String) {
        guard let u = URL(string: url), let session else { return }
        var r = URLRequest(url: u)
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let t = session.downloadTask(with: r)
        let file = "\(addonHash(item.key)).\(ext.isEmpty ? "mp4" : ext)"
        list.removeAll { $0.item.key == item.key }
        list.insert(WatchDownload(item: item, file: file), at: 0)
        t.taskDescription = item.key + "|" + file
        t.resume(); save()
    }
    func delete(_ key: String) {
        if let d = entry(key) { try? FileManager.default.removeItem(at: d.url) }
        session?.getAllTasks { l in for t in l where (t.taskDescription ?? "").hasPrefix(key + "|") { t.cancel() } }
        list.removeAll { $0.item.key == key }; save()
    }
    func progress(_ key: String, _ p: Double) {
        if let i = list.firstIndex(where: { same(key, $0.item) }), list[i].state == 0 { list[i].progress = p }
    }
    func finished(_ key: String, ok: Bool, bytes: Int64) {
        guard let i = list.firstIndex(where: { same(key, $0.item) }) else { return }
        list[i].state = ok ? 1 : 2; list[i].bytes = bytes; if ok { list[i].progress = 1 }
        save()
    }

    /// ينقل الملف المكتمل لمكانه (لازم قبل ما ترجع دالة الجلسة).
    /// «مفتاح|ملف» — المفتاح نفسه ممكن فيه «|» (تاريخ|ممثلات|استديو)، فنقسم على آخر واحد.
    nonisolated static func split(_ desc: String) -> (key: String, file: String) {
        guard let r = desc.range(of: "|", options: .backwards) else { return (desc, "") }
        return (String(desc[..<r.lowerBound]), String(desc[r.upperBound...]))
    }

    nonisolated static func place(_ desc: String, tmp: URL) -> (String, Bool, Int64) {
        let parts = split(desc)
        guard !parts.key.isEmpty, !parts.file.isEmpty, !parts.file.contains("/") else { return (parts.key, false, 0) }
        let dest = folder.appendingPathComponent(parts.file)
        try? FileManager.default.removeItem(at: dest)
        let ok = (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil
        let bytes = Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        return (parts.key, ok, bytes)
    }
}

final class WatchDLDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = WatchDLDelegate()
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let desc = downloadTask.taskDescription ?? ""
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        let key = WatchDownloads.split(desc).key
        if status >= 400 { Task { @MainActor in WatchDownloads.shared.finished(key, ok: false, bytes: 0) }; return }
        let r = WatchDownloads.place(desc, tmp: location)
        Task { @MainActor in WatchDownloads.shared.finished(r.0, ok: r.1, bytes: r.2) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let key = WatchDownloads.split(downloadTask.taskDescription ?? "").key
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in WatchDownloads.shared.progress(key, p) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        let key = WatchDownloads.split(task.taskDescription ?? "").key
        Task { @MainActor in WatchDownloads.shared.finished(key, ok: false, bytes: 0) }
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { WatchDownloads.backgroundDone?(); WatchDownloads.backgroundDone = nil }
    }
}
