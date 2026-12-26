import SwiftUI
import AVFoundation
import FavCore

// نسخة أحسن للي حفظه وهو أقل من 1080، ولقطة حقيقية من كل نسخة في «كل المصادر».
// القواعد في FavCore/WatchPlus.swift (UpgradeRules)، ونفسها على التلفزيون: tv/.../sites/Upgrades.kt و ui/sites/CopyFrames.kt.

/// المحفوظ والمقيّم واللي وقف في نصه: كل كم يوم والجوال مرتاح ([SitePrep]) ندوّر له نسخة 1080 وفوق. ما تتبدّل إلا إذا هي نفس الفيديو أكيد
/// وصفحتها تقول جودتها. يبقى مكانه ونجومه وعلاماته ولحظاته، و«رجّع القديمة» في قائمة البطاقة يوم كامل.
@MainActor final class SiteUpgrader {
    static let shared = SiteUpgrader()
    private var marks: [String: UpgradeMark] = [:]
    private var loaded = false
    nonisolated private static let file = "site_upgrade.json"
    private init() {}

    private func load() async {
        if loaded { return }
        let m = await Task.detached(priority: .utility) { WatchFiles.read(Self.file, [String: UpgradeMark].self) }.value
        if loaded { return }
        loaded = true
        marks = m ?? [:]
    }

    /// تلفزيون يسويها ونسمع منه (آخر ثلاث أيام): يكفي واحد يسأل المواقع، والثاني يعرف من المزامنة.
    private var byTV: Bool {
        let now = Date().timeIntervalSince1970
        return TVSync.shared.pairs.contains { TVSync.shared.feats[$0.id]?.contains("upgrade") == true && now - $0.lastSync < 3 * 86_400 }
    }

    /// كل مرشح مرة: المحفوظة، ثم اللي في نصها، ثم المقيّمة.
    private func waiting() -> [(page: String, hit: SiteHit)] {
        let store = SiteStore.shared, d = store.data
        var out: [(page: String, hit: SiteHit)] = [], seen = Set<String>()
        func add(_ page: String, _ h: SiteHit?) {
            guard var h, SitesPrefs.shared.isOn(h.siteId), !store.marks.hidden.contains(page), !d.keepsOld(page), seen.insert(page).inserted else { return }
            if let f = SiteFacts.shared.get(page) { if f.h > 0 { h.q = f.h }; if f.d > 0 { h.durSec = f.d } }
            if h.q == 0 || UpgradeRules.low(h.q) { out.append((page, h)) }
        }
        for k in store.marks.saved { add(k.page, k.hit) }
        for e in WatchHistory.shared.inProgress {
            guard let page = e.item.sitePage, let def = SiteCatalog.byHost(SiteCapture.host(page)) else { continue }
            add(page, SiteHit(siteId: def.id, title: e.item.title, page: page, thumb: e.item.poster, durSec: safeInt(e.len)))
        }
        for (page, r) in d.rated.sorted(by: { ($0.value.ts, $1.key) > ($1.value.ts, $0.key) }) where r.on {
            guard let m = d.works[page], m.on else { continue }
            add(page, SiteHit(siteId: m.site ?? "", title: m.title ?? "", page: page, thumb: m.thumb ?? "", durSec: m.dur ?? 0))
        }
        return out
    }

    /// يدوّر لواحد. false = ما فيه شي جا دوره.
    func step(_ m: AppModel) async -> Bool {
        guard !byTV else { return false }
        await load()
        let all = waiting(), now = nowMs(), open = all.filter { !SitesPrefs.shared.recentlyFailed($0.hit.siteId) }
        guard let page = UpgradeRules.next(open.map(\.page), marks, now: now), let had = all.first(where: { $0.page == page })?.hit else { return false }
        let keep = Set(all.map(\.page))
        marks = marks.filter { keep.contains($0.key) || now - $0.value.at < 86_400_000 }   // عدّاد اليوم ما ينقص لمن يتبدّل واحد
        marks[page] = UpgradeMark(at: now, tries: (marks[page]?.tries ?? 0) + 1)
        WatchFiles.write(Self.file, marks, delay: 1)
        await look(had, m)
        return true
    }

    private func look(_ had: SiteHit, _ m: AppModel) async {
        // صفحته هو أول: وش جودته الحين، وهل هو باقي (المحذوف شغل [SiteRescue])
        guard let f = await SitesNet.openPage(had).fact, f.d >= 0, !Task.isCancelled else { return }
        var have = had
        if f.h > 0 { have.q = f.h }
        if f.d > 0 { have.durSec = f.d }
        guard UpgradeRules.low(have.q), let (people, hers) = await SiteRescue.people(have, m) else { return }
        let q = SiteQuery(title: HitRules.display(have.title), performers: people.prefix(2).map(\.name), durSec: have.durSec)
        let hits = await SitesNet.searchAll(q, sites: SitesPrefs.shared.enabled)
        if Task.isCancelled { return }
        let s = SiteStore.shared, hidden = s.marks.hidden, not = s.marks.notHer, ids = people.map(\.id)
        let g = s.data.works[have.page]?.wk.flatMap { m.work($0) }
        let best = UpgradeRules.better(have, SiteGate.clean(hits), work: g, hers: { x in hers.contains { $0.isFirm(x.title, x.names) } },
                                       dead: { p in hidden.contains(p) || ids.contains { not.contains($0 + "|" + p) } })
        for b in best {
            guard let f = await SitesNet.openPage(b).fact, !Task.isCancelled else { continue }
            guard UpgradeRules.proven(have, f, hers: { cast in hers.contains { $0.isFirm("", cast) } }) else { continue }
            var n = b
            n.q = f.h
            if f.d > 0 { n.durSec = f.d }
            if let e = WatchHistory.shared.entry("site:" + have.page), PlayerActivity.shared.playing || Date().timeIntervalSince1970 - e.updated < 300 { return }   // توه عنده
            s.upgrade(have, who: ids, with: n)
            move(have.page, n)
            return
        }
    }

    private func move(_ old: String, _ n: SiteHit) {
        SitePlayQueue.note([n]); SitePlayQueue.setWho(n.page, SiteStore.shared.who(n.page))
        SiteRescue.moveProgress(old, n)
        MomentStore.shared.move("site:" + old, to: "site:" + n.page, poster: n.thumb)
    }

    /// «صار 1080» على البطاقة أسبوعين.
    static var notes: [String: String] {
        let from = nowMs() - UpgradeRules.note
        return SiteStore.shared.marks.upgraded.filter { $0.value.at > from }.mapValues { "صار " + WatchBrowse.qualityLabel($0.q).replacingOccurrences(of: "p", with: "") }
    }
    static func canUndo(_ page: String) -> Bool { SiteStore.shared.marks.upgraded[page].map { nowMs() - $0.at < UpgradeRules.undo } ?? false }
    static func undo(_ page: String, _ m: AppModel) {
        guard let old = SiteStore.shared.undoUpgrade(page) else { return }
        shared.move(page, old)
        m.flash("رجّعت القديمة، وما راح أبدّلها")
    }
}

extension SiteStore {
    func upgrade(_ old: SiteHit, who: [String], with h: SiteHit) { edit { $0.upgrade(old, who: who, with: h, q: h.q, now: nowMs()) } }
    func undoUpgrade(_ page: String) -> SiteHit? {
        var old: SiteHit?
        edit { d in let r = d.undoUpgrade(page, now: nowMs()); old = r.old; return r.keys }
        return old
    }
}

extension MomentStore {
    /// الفيديو نفسه صار بصفحة ثانية: لحظاته معه.
    func move(_ from: String, to key: String, poster: String) {
        guard let e = data.shown.first(where: { $0.key == from }), var it = fromJSON(e.entry.item, WatchItem.self) else { return }
        it.key = key
        if !poster.isEmpty { it.poster = poster }
        for s in e.entry.seconds { let label = data.label(from, s); if add(it, Double(s), label: label) { remove(from, Double(s)) } }
    }
}

// MARK: «كل المصادر»: لقطة من كل نسخة

/// لقطة حقيقية من نفس اللحظة في كل نسخة، وحجمها. تنجاب بعد ما تنفتح الورقة بس: ثنتين مع بعض، لين ثمان، صغيرة، وتوقف لو تقفلت.
@MainActor @Observable final class CopyFrames {
    struct Frame { var image: UIImage?; var height = 0; var bytes: Int64 = 0; var done = false }
    private(set) var frames: [String: Frame] = [:]
    static let most = 8

    func load(_ l: [SiteHit]) async {
        guard !DemoData.enabled else { for h in l.prefix(Self.most) { frames[h.page] = Frame(image: nil, height: h.q, bytes: Int64(h.q) * Int64(max(60, h.durSec)) * 320, done: true) }; return }
        let todo = l.prefix(Self.most).filter { frames[$0.page] == nil }
        await withTaskGroup(of: (String, Frame).self) { g in
            var it = todo.makeIterator()
            for _ in 0..<2 { if let h = it.next() { g.addTask { (h.page, await Self.read(h)) } } }
            while let (p, f) = await g.next() {
                if Task.isCancelled { g.cancelAll(); return }
                frames[p] = f
                if f.height > 0, let h = l.first(where: { $0.page == p }) { SiteFacts.shared.played(p, height: f.height, sec: h.durSec) }
                if let h = it.next() { g.addTask { (h.page, await Self.read(h)) } }
            }
        }
    }

    /// ثلث الفيديو: بعد المقدمة، ونفس اللحظة تقريبًا في كل نسخة.
    nonisolated private static func read(_ h: SiteHit) async -> Frame {
        var out = Frame(done: true)
        guard let m = await SitesNet.resolve(h.page).media, !Task.isCancelled else { return out }
        let at = Double(max(30, h.durSec)) * 0.33
        if !m.hls {
            async let size = bytes(m)
            let asset = AVURLAsset(url: m.url, options: ["AVURLAssetHTTPHeaderFieldsKey": m.headers])
            let shot = try? await withTimeout(15) { () -> (CGImage, Int) in
                let g = AVAssetImageGenerator(asset: asset)
                g.maximumSize = CGSize(width: 640, height: 640)
                g.appliesPreferredTrackTransform = true
                g.requestedTimeToleranceBefore = CMTime(seconds: 12, preferredTimescale: 600); g.requestedTimeToleranceAfter = CMTime(seconds: 12, preferredTimescale: 600)
                let img = try await g.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
                let track = try await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)
                return (img, Int(min(track?.width ?? 0, track?.height ?? 0)))
            }
            asset.cancelLoading()
            if let s = shot { out.image = UIImage(cgImage: s.0); out.height = s.1 }
            out.bytes = await size
        }
        // HLS ما يعطي صورة وحدة بدون ما نشغّله: لقطة الموقع نفسه من هاللحظة
        if out.image == nil, let f = SiteStory.at(m.story, at), let img = await sheet(f, m.headers) { out.image = img }
        if out.height == 0 { out.height = m.quality }
        return out
    }
    nonisolated private static func sheet(_ f: StoryFrame, _ headers: [String: String]) async -> UIImage? {
        guard let u = URL(string: f.url) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 8)
        if let ref = headers["Referer"] { r.setValue(ref, forHTTPHeaderField: "Referer") }
        guard let (d, _) = try? await SitesNet.session.data(for: r), let img = UIImage(data: d) else { return nil }
        if f.w == 0 { return img }
        return img.cgImage?.cropping(to: CGRect(x: f.x, y: f.y, width: f.w, height: f.h)).map { UIImage(cgImage: $0) }
    }
    /// الحجم من رؤوس الرد، بدون تنزيل.
    nonisolated private static func bytes(_ m: SiteMedia) async -> Int64 {
        var r = URLRequest(url: m.url, timeoutInterval: 8)
        for (k, v) in m.headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        guard let res = try? await SitesNet.session.bytes(for: r) else { return 0 }
        res.0.task.cancel()
        guard let h = res.1 as? HTTPURLResponse, (200...299).contains(h.statusCode) else { return 0 }
        if let n = h.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int64($0) }) { return n }
        return h.statusCode == 200 ? max(0, h.expectedContentLength) : 0
    }
}

/// نسخة وحدة في «كل المصادر»: لقطتها، موقعها، جودتها وحجمها.
struct CopyFace: View {
    let h: SiteHit
    let frame: CopyFrames.Frame?
    /// من أول ثمان: لقطتها في الطريق.
    let waits: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CardImage(ratio: 16 / 9) {
                ZStack {
                    if let i = frame?.image { Image(uiImage: i).resizable().scaledToFill() } else { PhotoView(ref: h.thumb, trusted: true) }
                    if waits, frame == nil { ProgressView().tint(.white) }
                }
            }
            .overlay(alignment: .topTrailing) { let q = height; if q > 0 { ImageBadge(text: WatchBrowse.qualityLabel(q)) } }
            .overlay(alignment: .bottomLeading) { if h.durSec > 0 { ImageBadge(text: fmtTime(Double(h.durSec))).environment(\.layoutDirection, .leftToRight) } }
            Text(h.siteName).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text(note).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .contentShape(Rectangle()).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
    private var height: Int { (frame?.height ?? 0) > 0 ? frame!.height : SiteChoice.quality(h) }
    private var note: String {
        let size = (frame?.bytes ?? 0) > 0 ? ByteCountFormatter.string(fromByteCount: frame!.bytes, countStyle: .file) : ""
        let from = frame?.done == true && frame?.image == nil && !DemoData.enabled ? "صورة الموقع" : ""
        return [size, from].facts()
    }
}
