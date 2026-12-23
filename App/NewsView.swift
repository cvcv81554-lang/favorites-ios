import SwiftUI
import FavCore

// MARK: - «آخر الأخبار»: أخبار حقيقية عن ممثلاتك
// المصادر: خلاصات XBIZ وAVN الرسمية، بحث Google News العام باسم كل متابَعة، ومنشورات حساباتهن المجلوبة أصلًا في «مقاطع الحسابات».
// المطابقة بالاسم الكامل (كلمات كاملة)، والتصنيف بالقواعد (FavCore/Press.swift): إعلانات الأعمال الجديدة لا تظهر هنا — مكانها «الأعمال».

extension AppModel {
    /// يجلب الخلاصات + Google News (حتى 10 متابَعات في المرة، كل وحدة كل 12 ساعة)، يحفظ المقالات (press_cache، 60 يومًا)،
    /// ويسجّل في news_log ما يخص المتابَعات (للرئيسية وسجل الممثلة). يعيد عدد الأخبار الجديدة ورسالة المصادر المتعذّرة.
    @MainActor func refreshPress() async -> (added: Int, note: String) {
        let now = Date().timeIntervalSince1970
        var checked = (store.kv("gnews_checked")?.object ?? [:]).compactMapValues { $0.number }
        let targets = DemoData.enabled ? [] : googleNewsTargets(performers, checked: checked, now: now)
        var jobs: [(name: String, url: URL, pid: String?)] = pressSources.compactMap { s in URL(string: s.url).map { (s.name, $0, nil) } }
        for p in targets { if let u = googleNewsURL(p) { jobs.append(("Google News", u, p.id)) } }
        var items: [FeedItem] = []
        var failed: [String] = []
        var gnOK = 0, gnFail = 0
        await withTaskGroup(of: (String, String?, Data?, String).self) { g in
            for j in jobs {
                g.addTask {
                    var req = URLRequest(url: j.url, timeoutInterval: 20)
                    req.setValue("Favorites-iOS (RSS reader)", forHTTPHeaderField: "User-Agent")
                    do {
                        let (d, r) = try await URLSession.shared.data(for: req)
                        if let h = r as? HTTPURLResponse, h.statusCode >= 400 { return (j.name, j.pid, nil, "HTTP \(h.statusCode)") }
                        return (j.name, j.pid, d, "")
                    } catch { return (j.name, j.pid, nil, error.localizedDescription) }
                }
            }
            for await (name, pid, d, err) in g {
                if let pid {
                    // Google News: نفصل اسم الموقع عن العنوان، ونعلّم الممثلة «تم فحصها» فقط إذا رد
                    if let d { items += cleanGoogleNews(parseFeed(d, source: name)); checked[pid] = now; gnOK += 1 } else { gnFail += 1 }
                } else if let d {
                    let parsed = parseFeed(d, source: name)
                    if parsed.isEmpty { failed.append("\(name) ما رجّع أخبار") }
                    items += parsed
                } else { failed.append(looksBlocked(err) ? "\(name) محجوب على شبكتك" : "\(name) لم يستجب") }
            }
        }
        if gnFail > 0 && gnOK == 0 { failed.append("Google News لم يستجب") }
        let since = todayStr(Calendar.current.date(byAdding: .day, value: -60, to: Date()) ?? Date())
        let cache = mergePressCache(pressCacheItems(store.kv("press_cache")), items, since: since)
        try? store.setKV("press_cache", pressCacheJSON(cache))
        try? store.setKV("gnews_checked", .object(checked.mapValues { .double($0) }))
        // سجل الأخبار (المتابَعات فقط): أخبار حقيقية فقط، لا إعلانات أعمال
        var log = (store.kv("news_log")?.array ?? []).compactMap { $0.object }
        var seenKey = Set(log.filter { $0["kind"]?.string == "press" }.compactMap { e in e["p"]?.string.map { "\($0)|\(pressKey(e["txt"]?.string ?? ""))" } })
        var added = 0
        for (it, p) in matchPress(items, lib: performers, since: since) {
            guard let cat = classifyPress(it.title, summary: it.summary) else { continue }
            let k = "\(p.id)|\(pressKey(it.title))"
            if seenKey.contains(k) { continue }
            log.append(newsLogEntry(performerId: p.id, kind: .press, text: it.title, at: it.date.isEmpty ? todayStr() : it.date,
                                    url: it.link, source: it.source, category: cat))
            seenKey.insert(k); added += 1
        }
        if added > 0 { try? store.setKV("news_log", .array(trimNewsLog(log).map { .object($0) })) }
        if !items.isEmpty { try? store.setKV("press_at", .double(now)) }
        try? store.setKV("press_status", .string(failed.joined(separator: " · ")))
        if added > 0 { tasteRevision += 1 }
        return (added, failed.joined(separator: " · "))
    }

    /// روابط الأخبار المقروءة (kv: news_read، آخر 800).
    var newsRead: Set<String> { Set((store.kv("news_read")?.array ?? []).compactMap { $0.string }) }
    func markNewsRead(_ links: [String]) {
        var l = (store.kv("news_read")?.array ?? []).compactMap { $0.string }
        let have = Set(l)
        let new = links.filter { !have.contains($0) }
        guard !new.isEmpty else { return }
        l += new
        try? store.setKV("news_read", .array(l.suffix(800).map { .string($0) }))
    }
}

struct NewsView: View {
    @Environment(AppModel.self) private var model
    /// «ممثلاتي فقط» هو الافتراضي.
    @State private var mine = true
    @State private var who: String?
    @State private var stories: [PressStory] = []
    @State private var ready = false
    @State private var read: Set<String> = []
    @State private var msg = ""
    @State private var busy = false
    /// أحداث الملفات (اعتزال، اسم، عيد ميلاد…) من الخلفية.
    @State private var events: [NewsItem] = []
    @State private var builtRev = -1

    var body: some View {
        let personal = stories.filter { !$0.performerIds.isEmpty }
        let base = mine ? personal : stories
        let shown = who.map { id in base.filter { $0.performerIds.contains(id) } } ?? base
        let people = performerChips(personal)
        // من ملفاتهن الرسمية (اعتزال، اسم فني، مظهر، أعياد ميلاد) — بلا أخبار الصحافة (فوق) وبلا عدّاد الأعمال
        let profile = events.filter { who == nil || $0.performerId == who }
        let unread = shown.filter { !isRead($0) }.count
        List {
            Section {
                ChipRow {
                    Chip(text: "ممثلاتي فقط", on: mine) { mine = true }
                    Chip(text: "كل أخبار المجال", on: !mine) { mine = false; who = nil }
                }.listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                if !people.isEmpty {
                    ChipRow {
                        Chip(text: "الكل", on: who == nil) { who = nil }
                        ForEach(people) { c in
                            Chip(text: "\(model.performer(c.id)?.name ?? "") (\(c.n))", on: who == c.id) { who = who == c.id ? nil : c.id; if who != nil { mine = true } }
                        }
                    }.listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                }
                HStack {
                    Text(lastUpdate).font(Theme.font(12)).foregroundStyle(Theme.muted)
                    Spacer()
                    if unread > 0 {
                        Button("علّم الكل مقروء") { model.markNewsRead(shown.flatMap(\.links)); read = model.newsRead }.font(Theme.font(12.5))
                    }
                    Button { Task { await refreshAll() } } label: { busy || model.worksUpdating ? AnyView(ProgressView()) : AnyView(Image(systemName: "arrow.clockwise")) }
                        .disabled(busy || model.worksUpdating).accessibilityLabel("تحديث الآن")
                }.buttonStyle(.borderless)
                if !msg.isEmpty { Text(msg).font(Theme.font(12.5)).foregroundStyle(Theme.gold) }
                if let st = model.store.kv("press_status")?.string, !st.isEmpty { Text("مصادر الأخبار: \(st) — نعيد المحاولة تلقائيًا.").font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
            }.listRowBackground(Color.clear)
            if !shown.isEmpty {
                Section(unread > 0 ? "الأخبار · \(unread) جديد" : "الأخبار") {
                    ForEach(shown.prefix(150)) { s in
                        NavigationLink { NewsStoryView(story: s) } label: { storyRow(s) }
                            .contextMenu { ForEach(s.performerIds.prefix(3), id: \.self) { id in if let p = model.performer(id) { Button { model.dontSuggest(Ignored.performer(id), title: p.name) } label: { Label("لا تقترح لي \(p.name)", systemImage: "eye.slash") } } } }
                    }
                }.listRowBackground(Theme.surface)
            } else if ready {
                Section {
                    if mine {
                        EmptyStateView(icon: "newspaper", title: who == nil ? "ما فيه أخبار عن ممثلاتك الحين" : "ما فيه أخبار عنها الحين",
                                       message: "نتابع XBIZ وAVN وأخبار Google بأسماء مفضلاتك، ومنشورات حساباتهن. إعلانات الأعمال الجديدة ما تنعرض هنا — مكانها «الأعمال».",
                                       actionTitle: stories.isEmpty ? "حدّث الحين" : "اعرض كل أخبار المجال",
                                       action: { if stories.isEmpty { Task { await refreshAll() } } else { mine = false; who = nil } })
                    } else {
                        EmptyStateView(icon: "wifi.exclamationmark", title: "ما وصلت أخبار بعد", message: "تأكد من الإنترنت وحدّث. لو مصدر محجوب على شبكتك نكمل من الباقي.",
                                       actionTitle: "حدّث الحين", action: { Task { await refreshAll() } })
                    }
                }.listRowBackground(Color.clear)
            }
            if mine && !profile.isEmpty {
                Section("من ملفاتهن الرسمية") {
                    ForEach(profile.prefix(60)) { n in NavigationLink(value: Route.performer(n.performerId)) { profileRow(n) }.contextMenu { DontSuggestButton(key: Ignored.performer(n.performerId), title: n.name) } }
                }.listRowBackground(Theme.surface)
            }
        }
        .accessibilityIdentifier("news.list")
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle("آخر الأخبار")
        .onAppear { read = model.newsRead }
        .task(id: model.tasteRevision) { if builtRev != model.tasteRevision { await rebuild() } }
        .task {
            guard !DemoData.enabled else { return }
            while !Task.isCancelled {
                if Date().timeIntervalSince1970 - (model.store.kv("press_at")?.number ?? 0) > 1800 {
                    let r = await model.refreshPress()
                    msg = r.added > 0 ? "وصلتك \(r.added) أخبار جديدة عن ممثلاتك" : r.note
                    await rebuild()
                }
                do { try await Task.sleep(nanoseconds: 1_800_000_000_000) } catch { break }
            }
        }
        .refreshable { await refreshAll() }
    }

    /// يبني القصص بعيدًا عن الواجهة: المقالات المحفوظة + منشورات حساباتهن، مصنفة ومطابقة وبلا تكرار.
    @MainActor func rebuild() async {
        let ig = model.ignored
        let lib = model.performers.filter { !ig.hides($0) }, store = model.store, rev = model.tasteRevision
        let since = todayStr(Calendar.current.date(byAdding: .day, value: -60, to: Date()) ?? Date())
        let out = await Task.detached(priority: .userInitiated) { () -> ([PressStory], [NewsItem]) in
            let items = pressCacheItems(store.kv("press_cache"))
            var posts: [(performerId: String, clip: SocialClip)] = []
            for (pid, v) in store.kv("social_cache")?.object ?? [:] {
                for c in (v.array ?? []).compactMap(SocialClip.init) { posts.append((pid, c)) }
            }
            let log = (store.kv("news_log")?.array ?? []).compactMap { $0.object }
            return (dedupeStories(pressStories(items, lib: lib, since: since) + socialStories(posts, lib: lib, since: since)),
                    newsFeed(lib: lib, log: log).filter { $0.kind != .press && $0.kind != .milestone })
        }.value
        if Task.isCancelled { return }
        stories = out.0; events = out.1; builtRev = rev
        read = model.newsRead
        ready = true
    }

    @MainActor func refreshAll() async {
        busy = true
        defer { busy = false }
        let p = await model.refreshPress()
        msg = p.added > 0 ? "وصلتك \(p.added) أخبار جديدة عن ممثلاتك" : (p.note.isEmpty ? "ما فيه أخبار جديدة الحين" : p.note)
        await rebuild()
    }

    func isRead(_ s: PressStory) -> Bool { s.links.contains { read.contains($0) } }

    /// ممثلات عندهن أخبار، الأكثر أولًا (حد 20).
    struct PerformerChip: Identifiable { let id: String; let n: Int }
    func performerChips(_ l: [PressStory]) -> [PerformerChip] {
        var c: [String: Int] = [:]
        for s in l { for id in s.performerIds { c[id, default: 0] += 1 } }
        return Array(c.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(20).map { PerformerChip(id: $0.key, n: $0.value) })
    }

    var lastUpdate: String {
        let t = model.store.kv("press_at")?.number ?? 0
        if t == 0 { return "لم تُحدَّث بعد" }
        return "آخر تحديث: " + Date(timeIntervalSince1970: t).formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    func storyRow(_ s: PressStory) -> some View {
        let p = s.performerIds.first.flatMap { model.performer($0) }
        return HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                if let p { Avatar(p: p, size: 46) } else {
                    Image(systemName: s.social ? "person.crop.circle" : "newspaper.fill").font(.system(size: 20)).foregroundStyle(Theme.muted)
                        .frame(width: 46, height: 46).background(Theme.surface2, in: Circle())
                }
                if !isRead(s) { Circle().fill(Theme.gold).frame(width: 10, height: 10).overlay(Circle().stroke(Theme.bg, lineWidth: 2)) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if !s.names.isEmpty { Text(s.names.prefix(2).joined(separator: "، ")).font(Theme.font(14, .medium)).lineLimit(1) }
                    TagBadge(text: pressCategoryNames[s.category] ?? "خبر")
                }
                Text(s.title).font(Theme.font(13.5, isRead(s) ? .regular : .medium)).lineLimit(3)
                    .multilineTextAlignment(.leading).environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(([s.sources.prefix(2).joined(separator: " · ")] + (s.sources.count > 2 ? ["+\(s.sources.count - 2)"] : []) + [s.date]).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }.padding(.vertical, 2)
    }

    func profileRow(_ n: NewsItem) -> some View {
        HStack(spacing: 12) {
            Group { if n.image.isEmpty { Theme.surface } else { PhotoView(ref: n.image) } }
                .frame(width: 40, height: 40).clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(n.name).font(Theme.font(14, .medium))
                Text(n.text).font(Theme.font(13)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Text(n.date).font(Theme.font(11)).foregroundStyle(Theme.muted)
        }.padding(.vertical, 1)
    }
}

/// صفحة الخبر: النوع وسطر عربي، ملخص بالخليجي من نموذج Apple على الجهاز (إن توفر)، العنوان والنبذة، والمصادر الأصلية.
struct NewsStoryView: View {
    @Environment(AppModel.self) private var model
    let story: PressStory
    @State private var ai: String?
    @State private var aiBusy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    TagBadge(text: pressCategoryNames[story.category] ?? "خبر")
                    Text(story.date).font(Theme.font(12)).foregroundStyle(Theme.muted)
                    if story.social { Text("منشور من حسابها").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                }
                Text(pressLineAr(story.category, names: story.names)).font(Theme.font(16, .semibold))
                if let ai, !ai.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("الزبدة", systemImage: "text.alignright").font(Theme.font(12, .medium)).foregroundStyle(Theme.gold)
                        Text(ai).font(Theme.font(14.5))
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                } else if aiBusy {
                    HStack(spacing: 8) { ProgressView(); Text("يلخّص على جهازك…").font(Theme.font(12.5)).foregroundStyle(Theme.muted) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(story.title).font(Theme.font(18, .semibold))
                    if !story.summary.isEmpty { Text(story.summary).font(Theme.font(15)).foregroundStyle(.white.opacity(0.85)) }
                }
                .multilineTextAlignment(.leading).environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                VStack(alignment: .leading, spacing: 8) {
                    Text(story.links.count > 1 ? "المصادر (\(story.links.count))" : "المصدر").font(Theme.font(13, .medium)).foregroundStyle(Theme.muted)
                    ForEach(Array(story.links.enumerated()), id: \.offset) { i, l in
                        if let u = URL(string: l), u.scheme == "https" || u.scheme == "http" {
                            Link(destination: u) {
                                Label("اقرأ الخبر كامل في \(i < story.sources.count ? story.sources[i] : (u.host ?? "المصدر"))", systemImage: "arrow.up.forward.square")
                                    .font(Theme.font(14)).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
                ForEach(story.performerIds, id: \.self) { id in
                    if let p = model.performer(id) {
                        NavigationLink(value: Route.performer(id)) {
                            HStack(spacing: 10) { Avatar(p: p, size: 36); Text("ملف \(p.name)").font(Theme.font(14, .medium)); Spacer(); Image(systemName: "chevron.forward").foregroundStyle(Theme.muted) }
                                .padding(10).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg)
        .navigationTitle("الخبر").navigationBarTitleDisplayMode(.inline)
        .onAppear { model.markNewsRead(story.links) }
        .task {
            // ملخص بالخليجي فقط إذا نموذج Apple متوفر على الجهاز (لا يطلع شيء برا الجهاز)
            guard ai == nil, AppleAI.status == "available" else { return }
            aiBusy = true
            let text = story.title + (story.summary.isEmpty ? "" : "\n" + story.summary)
            let r = await AppleAI.ask(text, instructions: "لخّص هذا الخبر بجملة وحدة قصيرة باللهجة الخليجية السعودية. لا تضيف معلومة مو موجودة في النص. بدون مقدمات.")
            ai = r?.trimmingCharacters(in: .whitespacesAndNewlines)
            aiBusy = false
        }
    }
}
