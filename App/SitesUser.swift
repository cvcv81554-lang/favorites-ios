import Foundation
import Observation
import FavCore

/// «أضف موقع» و«افحص المواقع»: المواقع المضافة، فحصها، وتوقيف اللي يموت ورجعته. نفس tv/.../sites/UserSites.kt.
@MainActor @Observable final class UserSites {
    static let shared = UserSites()
    struct Check: Equatable { var done: Int; var total: Int; var ok: Int; var running: Bool }

    private(set) var sites: [UserSite] = []
    private(set) var check: Check?
    /// اللي ينفحص الحين.
    private(set) var testing: Set<String> = []
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var later: Task<Void, Never>?
    @ObservationIgnored private var fails: [String: (n: Int, since: Date)] = [:]
    private static let file = "user_sites.json", triedKey = "sites_ready_tried2"
    nonisolated private static let gate = AsyncGate(2)

    private init() {
        for s in WatchFiles.read(Self.fixedFile, [UserSite].self) ?? [] { fixed[s.name] = s }
        SiteCatalog.setFixed(fixed)
        sites = WatchFiles.read(Self.file, [UserSite].self) ?? []
        SiteCatalog.setExtra(sites.compactMap(\.def))
    }
    private func store(_ l: [UserSite]) {
        sites = l
        SiteCatalog.setExtra(l.compactMap(\.def))
        WatchFiles.write(Self.file, l)
    }
    /// من نسخة احتياطية: المواقع اللي مو عندنا تنضاف.
    func restore(_ v: JSONValue) {
        guard let d = try? v.encoded(), let l = try? JSONDecoder().decode([UserSite].self, from: d) else { return }
        let have = Set(sites.map(\.host)), new = l.filter { !have.contains($0.host) }
        if !new.isEmpty { store(sites + new) }
    }
    private func put(_ s: UserSite) { store(sites.filter { $0.host != s.host } + [s]) }

    /// يضيف كل عنوان في النص ويفحصه. يرجّع وش نقول له.
    func add(_ text: String) -> String {
        let hosts = SiteFinder.hosts(text)
        if hosts.isEmpty { return "ما لقيت رابط صحيح. اكتبه مثل: example.com" }
        var fresh = 0
        for h in hosts {
            if let known = SiteCatalog.byHost(h), !known.id.hasPrefix("u.") { SitesPrefs.shared.set(known.id, on: true); continue }
            let have = sites.contains { $0.host == h }
            if !have, sites.filter({ !$0.ready }).count >= UserSite.maxAdded { return "وصلت الحد (\(UserSite.maxAdded) موقع). احذف موقع وأضف غيره." }
            fresh += 1
            if !have { put(UserSite(host: h)) }
            test(h)
        }
        return fresh == 0 ? "الموقع موجود عندنا، وشغّلته لك" : fresh == 1 ? "وصل، وأفحصه الحين" : "وصلت \(fresh) مواقع، وأفحصها الحين"
    }
    func test(_ host: String) {
        Task {
            guard await Self.gate.enter() else { return }
            defer { Self.gate.leave() }
            _ = await run(host, ready: sites.first { $0.host == host }?.ready == true)
        }
    }
    func remove(_ host: String) {
        store(sites.filter { $0.host != host })
        SitesPrefs.shared.forget("u." + host)
    }

    @discardableResult private func run(_ host: String, ready: Bool) async -> UserSite? {
        testing.insert(host)
        defer { testing.remove(host) }
        let names = searchNames()
        guard let r = try? await withTimeout(100, { try await SiteExaminer.examine(host, names: names) }) else {
            if Task.isCancelled { return nil }
            var off = UserSite(host: host); off.test = .offline
            return finish(off, host: host, ready: ready)
        }
        return Task.isCancelled ? nil : finish(r, host: host, ready: ready)
    }
    private func finish(_ r: UserSite, host: String, ready: Bool) -> UserSite {
        let old = sites.first { $0.host == host }
        if old == nil && !ready { return r }   // انحذف وهو ينفحص
        let s = UserSite.settle(old: old, new: r, ready: ready, now: nowMs())
        if ready && old == nil && !s.test.searchable { return s }   // من الجاهزة نبقي اللي يشتغل بس
        put(s)
        if s.def != nil, old == nil || old?.test.searchable == false || old?.paused == true { SitesPrefs.shared.set(s.id, on: true, his: false) }
        return s
    }

    /// أسماء نجرب فيها البحث: الأعلى تقييمًا من المؤكدات فوق 18، ثم كلمة عادية.
    private func searchNames() -> [String] {
        let ps = (AppModel.shared?.performers ?? []).filter { !$0.isMinor && SiteMatch.words($0.name).count >= 2 }
        return ps.sorted { ($0.rating, $0.fav ? 1 : 0) > ($1.rating, $1.fav ? 1 : 0) }.prefix(3).map(\.name) + ["blonde"]
    }

    // MARK: «افحص المواقع»

    /// يفحص اللي مع التطبيق والمضافة والدفعة الجاهزة، ويشغّل كل اللي يرد. الباقي يبقى كما هو.
    func checkAll() {
        guard job == nil else { return }
        let builtin = SiteCatalog.builtin.map { SiteCatalog.def($0.id) ?? $0 }.filter { !SiteCatalog.dead.contains($0.id) }, names = searchNames()
        var hosts: [String] = []
        for h in sites.map(\.host) + UserSite.readyHosts where !hosts.contains(h) && SiteCatalog.byHost(h)?.id.hasPrefix("u.") != false { hosts.append(h) }
        check = Check(done: 0, total: builtin.count + hosts.count, ok: 0, running: true)
        job = Task {
            await withTaskGroup(of: Bool.self) { g in
                for d in builtin { g.addTask { await self.gated { await self.answers(d, names) } } }
                for h in hosts { g.addTask { await self.gated { await self.run(h, ready: self.isReady(h))?.def != nil } } }
                for await ok in g where !Task.isCancelled { check?.done += 1; if ok { check?.ok += 1 } }
            }
            check?.running = false
            job = nil
        }
    }
    func stopCheck() { job?.cancel() }
    private func isReady(_ h: String) -> Bool { !sites.contains { $0.host == h && !$0.ready } }

    private nonisolated func gated(_ f: @Sendable () async -> Bool) async -> Bool {
        guard await Self.gate.enter() else { return false }
        defer { Self.gate.leave() }
        await Self.idle()
        return Task.isCancelled ? false : await f()
    }
    /// ما نفحص وفيه فيديو شغّال.
    private nonisolated static func idle() async {
        while await PlayerActivity.shared.playing, !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_500_000_000) }
    }

    private func answers(_ d: SiteDef, _ names: [String], again: Bool = true) async -> Bool {
        for n in names.prefix(2) + names.suffix(1) {
            guard let hits = (try? await withTimeout(22, { try await SitesNet.search(d, n) })) ?? nil else { break }
            let words = SiteMatch.words(n)
            if hits.filter({ SiteFinder.relevant($0.title + " " + $0.page.replacingOccurrences(of: "/", with: " ") + " " + $0.names.joined(separator: " "), words) }).count >= 2 {
                SitesPrefs.shared.set(d.id, on: true, his: false)
                return true
            }
        }
        // يرد وما يعطي شي لها: بحثه تغيّر
        guard again, !Task.isCancelled, await repair(d), let new = SiteCatalog.def(d.id) else { return false }
        return await answers(new, names, again: false)
    }

    // MARK: موقع من مواقعنا تغيّر

    /// رقم الموقع ← بحثه الجديد، انقرا من الموقع نفسه ([UserSite.name] = الرقم). محاولة ما لقت شي تبقى لوقتها.
    @ObservationIgnored private var fixed: [String: UserSite] = [:]
    /// بحث ورا بحث بلا نتيجة وغيره يلقى.
    @ObservationIgnored private var dry: [String: Int] = [:]
    @ObservationIgnored private var lastHit: (id: String, at: Date)?
    @ObservationIgnored private var fixing = false
    private static let fixedFile = "fixed_sites.json"

    private func keep(_ s: UserSite) { fixed[s.name] = s; WatchFiles.write(Self.fixedFile, Array(fixed.values)) }

    /// يدوّر بحث [d] في الموقع نفسه، مثل موقع مضاف. true = رجع يرد بالعنوان الجديد.
    @discardableResult private func repair(_ d: SiteDef) async -> Bool {
        guard !d.id.hasPrefix("u."), !SiteCatalog.dead.contains(d.id), !DemoData.enabled else { return false }
        let host = SiteCatalog.baseDomain(SiteCapture.host([d.base, d.browse, d.search].first { !$0.isEmpty } ?? "")), names = searchNames()
        // ما وصلنا له: ما يقول شي عن الموقع
        guard !host.isEmpty, var r = try? await withTimeout(100, { try await SiteExaminer.examine(host, names: names) }), r.test != .blocked, r.test != .offline else { return false }
        guard r.test.searchable else { return false }
        r.name = d.id; r.at = nowMs()
        keep(r)
        SiteCatalog.setFixed(fixed)
        dry[d.id] = nil
        return true
    }
    /// اللي يشغّلها وما عاد تلقى شي: تنصلح لحالها، كل موقع مرة في الأسبوع.
    private func mend() {
        guard !fixing, !DataSaver.expensive, !NetworkWatch.everUsedVPN || NetworkWatch.vpnActive() else { return }
        let week: Int64 = 7 * 24 * 3_600_000, now = nowMs()
        let todo = SiteCatalog.all.filter { (dry[$0.id] ?? 0) >= 6 && SitesPrefs.shared.isOn($0.id) && now - (fixed[$0.id]?.at ?? 0) > week }.prefix(3)
        guard !todo.isEmpty else { return }
        fixing = true
        Task {
            for d in todo where UIState.active {
                await Self.idle()
                guard await Self.gate.enter() else { break }
                if await !answers(d, searchNames()) {
                    var s = fixed[d.id] ?? UserSite(host: ""); s.name = d.id; s.at = nowMs()
                    keep(s)
                }
                Self.gate.leave()
            }
            fixing = false
        }
    }

    // MARK: موقع يموت

    /// رد كل موقع. مضاف يفشل ٦ مرات ورا بعض خلال ساعتين وغيره يرد: يوقف.
    func noted(_ id: String, failed: Bool, count: Int = 0) {
        guard id.hasPrefix("u.") else {
            if !failed, count > 0 { dry[id] = nil; lastHit = (id, Date()) }
            // غيره يلقى وهو لا: العيب منه مو من الشبكة
            else if let l = lastHit, l.id != id, Date().timeIntervalSince(l.at) < 600 {
                dry[id, default: 0] += 1
                if dry[id] == 6 { mend() }
            }
            return
        }
        if !failed { fails[id] = nil; return }
        let now = Date()
        // الشبكة نفسها طايحة
        guard SitesPrefs.shared.health.contains(where: { $0.key != id && !$0.value.failed && now.timeIntervalSince($0.value.at) < 600 }) else { return }
        let f = fails[id] ?? (0, now)
        fails[id] = (f.n + 1, f.since)
        guard f.n + 1 >= 6, now.timeIntervalSince(f.since) >= 7200, var s = sites.first(where: { $0.id == id }) else { return }
        fails[id] = nil
        s.paused = true; s.at = nowMs()
        put(s)
    }

    /// مع فتح «المشاهدة»: الموقوفة تنجرّب مرة كل يوم، وكم موقع من الدفعة الجاهزة على الواي فاي.
    func tick() {
        if DemoData.waves {
            Task {
                for _ in 0..<12 {
                    try? await Task.sleep(nanoseconds: 12_000_000_000)
                    if let s = SiteCatalog.optional.sorted().first(where: { !SiteCatalog.dead.contains($0) && !SitesPrefs.shared.isOn($0) }) { SitesPrefs.shared.set(s, on: true, his: false) }
                }
            }
        }
        guard !DemoData.enabled else { return }
        for s in sites where s.paused && nowMs() - s.at > 24 * 3_600_000 && !testing.contains(s.host) { test(s.host) }
        mend()
        catchUp()
    }

    /// لحاله، شوي مع كل فتحة وبدون ما يزاحم فيديو: الجاهزة اللي ما انجرّبت على هالجوال، والمضافة اللي نجحت في فحص أقدم.
    private func catchUp() {
        guard later == nil, job == nil, !DataSaver.expensive, !(AppModel.shared?.performers.isEmpty ?? true) else { return }
        let d = UserDefaults.standard
        // "host"، أو "host@يوم" للي ما فتح: يمكن من الشبكة، فينجرّب بعد أسبوعين
        let day = Int(nowMs() / 86_400_000)
        let tried = Set((d.stringArray(forKey: Self.triedKey) ?? []).compactMap { s -> String? in
            let p = s.split(separator: "@")
            return p.count < 2 || day - (Int(p[1]) ?? 0) < 14 ? String(p.first ?? "") : nil
        }), have = Set(sites.map(\.host))
        let fresh = UserSite.readyHosts.filter { !tried.contains($0) && !have.contains($0) && SiteCatalog.byHost($0) == nil }
        let old = sites.filter { $0.v < UserSite.testVersion && !$0.paused }.map(\.host)
        let todo = Array((fresh.map { ($0, true) } + old.map { ($0, false) }).prefix(8))
        guard !todo.isEmpty else { return }
        later = Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            for (h, isNew) in todo where !DataSaver.expensive && UIState.active {
                await Self.idle()
                guard await Self.gate.enter() else { break }
                let r = await run(h, ready: isNew || sites.first { $0.host == h }?.ready == true)
                Self.gate.leave()
                // ما وصل له ولا رد: يمكن الـVPN مطفي، ينجرّب مرة ثانية بعدين
                if isNew, let r, r.test != .offline || !NetworkWatch.everUsedVPN || NetworkWatch.vpnActive() {
                    let soft = r.test == .offline || r.test == .blocked
                    d.set((d.stringArray(forKey: Self.triedKey) ?? []).filter { $0 != h && !$0.hasPrefix(h + "@") } + [soft ? "\(h)@\(day)" : h], forKey: Self.triedKey)
                }
            }
            later = nil
        }
    }
}

/// يفتح رئيسية الموقع، يلقى بحثه، يجربه، ثم يقرا صفحة فيديو وحدة. ~١٦ طلب بالكثير.
enum SiteExaminer {
    private static func page(_ u: String) async throws -> (code: Int, body: String, url: String) {
        let r = try await SitesNet.fetchRaw(u); try SitesNet.checkCode(r); return r
    }

    static func examine(_ host: String, names: [String]) async throws -> UserSite {
        var out = UserSite(host: host)
        if DemoData.enabled { out.test = .offline; return out }
        func done(_ t: SiteTest) -> UserSite { out.test = t; return out }
        if SiteFinder.refused(host, "") { return done(.refused) }
        var home: (code: Int, body: String, url: String)?
        for u in ["https://\(host)/", "https://www.\(host)/"] where home == nil {
            do { home = try await page(u) } catch is SiteBlockedError { return done(.blocked) } catch { try Task.checkCancellation() }
        }
        guard let home, (200...299).contains(home.code) else { return done(.offline) }
        let real = SiteCapture.host(home.url).isEmpty ? host : SiteCapture.host(home.url)
        if SiteCapture.looksLikeBlockHost(real) { return done(.blocked) }
        if SiteFinder.refused(real, SiteExtract.pageTitle(home.body)) { return done(.refused) }
        if SiteParse.wall(asked: "https://\(real)/", final: home.url, body: home.body) != nil { return done(.blocked) }

        let base = "https://" + real, domains = Array(Set([SiteCatalog.baseDomain(host), SiteCatalog.baseDomain(real)])).sorted()
        let own: (String) -> Bool = { domains.contains(SiteCatalog.baseDomain($0)) }
        let label = host.components(separatedBy: ".").dropLast().last ?? host
        out.name = label.prefix(1).uppercased() + label.dropFirst()
        out.base = base; out.domains = domains; out.test = .page

        var forms: [String] = []
        if let u = SiteFinder.openSearchURL(home.body, base: base), own(SiteCapture.host(u)), let r = try? await page(u), let f = SiteFinder.openSearchForm(r.body, base: base) { forms.append(f) }
        for f in SiteFinder.forms(home.body, base: base) + SiteFinder.guesses(base) where !forms.contains(f) { forms.append(f) }
        forms = Array(forms.prefix(9))
        var requests = 0, blocked = false
        for name in names {
            let words = SiteMatch.words(name)
            var alive: [String] = []
            for form in forms where requests < 16 {
                try Task.checkCancellation()
                requests += 1
                let asked = SiteDef.fill(form, name)
                let r: (code: Int, body: String, url: String)
                do { r = try await page(asked) } catch is SiteBlockedError { blocked = true; continue } catch { continue }
                guard (200...299).contains(r.code), SiteParse.wall(asked: asked, final: r.url, body: r.body) == nil else { continue }
                alive.append(form)
                guard let link = SiteFinder.linkPattern(r.body, words: words, own: own) else { continue }
                var found = out
                found.search = form; found.link = link; found.test = .search
                guard let def = found.def else { continue }
                let hits = SiteParse.html(def, r.body).filter { SiteFinder.relevant($0.title + " " + $0.page.replacingOccurrences(of: "/", with: " "), words) && !SiteMatch.isExcluded($0.title) }
                guard hits.count >= 2 else { continue }
                guard let video = try? await page(hits[0].page) else { return found }
                if words.count >= 2 { found.performer = await performer(def, name, r.body + "\n" + video.body, base, own) }
                found.kvs = SiteFinder.isKvs(video.body)
                if let c = try? await SitesNet.candidates(found.def, watch: video.url, html: video.body), SiteExtract.pick(c.cands) != nil { found.test = .works }
                return found
            }
            if alive.isEmpty { break }
            forms = Array(alive.prefix(4))
        }
        if blocked { out.test = .blocked }
        return out
    }

    /// صفحات ممثلاته: رابطها في الصفحات اللي انقرت، وإلا العناوين المعتادة؛ تنحفظ بس لو الصفحة لها وفيها فيديوهات.
    private static func performer(_ def: SiteDef, _ name: String, _ html: String, _ base: String, _ own: (String) -> Bool) async -> String {
        var l = SiteFinder.performerPath(html, name: name, base: base, own: own).map { [$0] } ?? []
        for g in SiteFinder.performerGuesses(base) where !l.contains(g) { l.append(g) }
        for t in l {
            let d = SiteDef(def.id, def.name, .html, def.search, link: def.link, base: def.base, performer: t, media: def.media, domains: def.domains)
            if ((try? await SitesNet.performerPage(d, name)) ?? []).filter(\.credited).count >= 4 { return t }
        }
        return ""
    }
}
