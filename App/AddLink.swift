import SwiftUI
import UniformTypeIdentifiers
import FavCore

// رابط من سفاري (زر المشاركة «المفضلة») أو «الصق رابط»: نعرف وش هو ونعرض اللي ينفع معه. القراءة في FavCore/SharedLink.swift.

@MainActor @Observable final class LinkInbox {
    static let shared = LinkInbox()
    struct Item: Identifiable { let id = UUID(); var text = ""; var image: Data? }
    /// ينتظر جذر التطبيق يعرضه (ورا القفل يبقى هنا).
    var pending: Item?
    @ObservationIgnored private var last: (text: String, at: Date)?
    private init() {}

    /// فتحنا رابط التطبيق الخاص. الرابط داخله، وإلا (صورة) في المجلد المشترك.
    func take(_ u: URL) {
        guard u.scheme?.lowercased() == SharedLink.scheme else { return }
        guard let t = SharedLink.incoming(u), !t.isEmpty else { checkShared(); return }
        // الإطلاق من الصفر ممكن يوصّل نفس الرابط من مكانين
        if let l = last, l.text == t, Date().timeIntervalSince(l.at) < 5 { return }
        last = (t, Date())
        pending = Item(text: t)
        clearShared()
    }
    /// اللي حفظته الإضافة وما قدرت تفتح التطبيق: الأحدث بس.
    func checkShared() {
        guard pending == nil else { return }   // للحين ما شاف اللي قبله: الملف يبقى للمرة الجاية
        guard let dir = SharedFolder.inbox, let l = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil), let f = l.max(by: { $0.lastPathComponent < $1.lastPathComponent }) else { return }
        let d = try? Data(contentsOf: f)
        clearShared()
        guard let d, !d.isEmpty else { return }
        if f.pathExtension == "jpg" { pending = Item(image: d) }
        else {
            let t = String(decoding: d.prefix(4000), as: UTF8.self)
            if let l = last, l.text == t, Date().timeIntervalSince(l.at) < 30 { return }
            last = (t, Date()); pending = Item(text: t)
        }
    }
    private func clearShared() { if let dir = SharedFolder.inbox { try? FileManager.default.removeItem(at: dir) } }

    /// زر «الصق رابط». iOS ممكن يسأل عن السماح باللصق.
    func paste() {
        let b = UIPasteboard.general
        if let t = b.url?.absoluteString ?? b.string, !t.isEmpty { pending = Item(text: t) }
        else if let d = b.image?.jpegData(compressionQuality: 0.88) { pending = Item(image: d) }
        else { pending = Item() }
    }
}

/// القسم في الفهرس: نفس الشاشة بخانة فاضية.
struct AddLinkPage: View {
    var body: some View { LinkBody(start: "", image: nil).navigationTitle("الصق رابط").navigationBarTitleDisplayMode(.inline) }
}

struct AddLinkView: View {
    @Environment(\.dismiss) private var dismiss
    let item: LinkInbox.Item
    var body: some View {
        NavigationStack {
            LinkBody(start: item.text, image: item.image)
                .themedScreen()
                .navigationTitle(item.image == nil ? "رابط" : "صورة").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
                .routes()
        }
    }
}

private struct LinkBody: View {
    @Environment(AppModel.self) private var model
    let start: String
    let image: Data?
    @State private var text = ""
    @State private var link = SharedLink.none
    @State private var ready = false
    var body: some View {
        ThemedList {
            if let image { ImageTarget(data: image) }
            else {
                SwiftUI.Section {
                    HStack(spacing: Space.s) {
                        TextField("https://…", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).environment(\.layoutDirection, .leftToRight).onSubmit(read).fieldFace()
                        PasteButton(payloadType: String.self) { l in Task { @MainActor in if let t = l.first { text = t; read() } } }.labelStyle(.iconOnly).tint(Theme.wine).buttonBorderShape(.capsule).controlSize(.large)
                    }
                } footer: { if link == .none { Text(text.isEmpty ? "ممثلة أو عمل من StashDB وThePornDB، أو فيديو من أي موقع عندك، أو موقع جديد." : "هذا مو رابط صحيح").font(Theme.font(TextSize.small)) } }
                result
            }
        }
        .onAppear { if !ready { ready = true; text = start; read() } }
    }
    private func read() { link = SharedLink(text) }

    @ViewBuilder private var result: some View {
        switch link {
        case .none: EmptyView()
        case .refused: SwiftUI.Section { Label("هذا النوع من المواقع ما نقبله في التطبيق", systemImage: "hand.raised").foregroundStyle(Theme.rose) }
        case .performer(let s, let id): PersonResult(source: s, id: id).id(text)
        case .scene(let s, let id): SceneResult(source: s, id: id).id(text)
        case .video(_, let page): VideoResult(page: page, known: true).id(page)
        case .unknown(let host, let page): UnknownSite(host: host, page: page).id(page)
        case .site(let id): KnownSite(id: id).id(id)
        }
    }
}

/// «ينتظر / خطأ / النتيجة» لطلب واحد.
private enum Loaded<T> { case waiting, failed(String), got(T) }
private func reason(_ e: Error) -> String { (e as? SourceError)?.msg ?? "ما وصلت للمصدر. تأكد من الإنترنت وجرّب مرة ثانية" }

private struct Waiting: View { let text: String; var body: some View { HStack(spacing: Space.m) { ProgressView(); Text(text).foregroundStyle(Theme.muted) } } }

// MARK: ممثلة

private struct PersonResult: View {
    @Environment(AppModel.self) private var model
    let source: String, id: String
    @State private var state = Loaded<Candidate>.waiting
    var body: some View {
        PageSection(source == "stash" ? "StashDB" : "ThePornDB") {
            if let p = model.performers.first(where: { source == "stash" ? $0.stashIds.contains(id) : $0.pdbIds.contains(id) }) { mine(p) }
            else {
                switch state {
                case .waiting: Waiting(text: "أجيب بياناتها…")
                case .failed(let t): Text(t).foregroundStyle(Theme.rose)
                case .got(let c): PersonRow(c: c)
                }
            }
        }
        .task {
            guard case .waiting = state else { return }
            do {
                if let c = try await SourcePage.performer(source, id) { state = .got(c) } else { state = .failed("ما لقيتها في المصدر") }
            } catch { if !Task.isCancelled { state = .failed(reason(error)) } }
        }
    }
    private func mine(_ p: Performer) -> some View {
        NavigationLink(value: Route.performer(p.id)) { HStack(spacing: Space.m) { Avatar(p: p); VStack(alignment: .leading) { Text(p.name); Text("في مكتبتك").font(Theme.font(TextSize.small)).foregroundStyle(Theme.ok) } } }
    }
}

/// سطر ممثلة من المصدر: في مكتبتك تفتحها، وإلا تضيفها. عمرها مو مؤكد = ما تنضاف ولا تنعرض صورتها.
private struct PersonRow: View {
    @Environment(AppModel.self) private var model
    let c: Candidate
    @State private var busy = false
    @State private var said = ""
    private var mine: Performer? { model.performers.first { (c.source == "stash" ? $0.stashIds : $0.pdbIds).contains(c.id) || norm($0.name) == norm(c.name) } }
    var body: some View {
        if let p = mine { NavigationLink(value: Route.performer(p.id)) { HStack(spacing: Space.m) { Avatar(p: p); Text(p.name); Spacer(); Text("في مكتبتك").font(Theme.font(TextSize.small)).foregroundStyle(Theme.ok) } } }
        else if !c.adult || c.country.uppercased() == "JP" {
            Label("\(c.name): ما تنضاف (\(c.adult ? "ما نضيف محتوى ياباني" : "تاريخ ميلادها ما يثبت إنها فوق 18"))", systemImage: "hand.raised").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
        } else {
            HStack(spacing: Space.m) {
                Group { if c.image.isEmpty { Theme.surface2 } else { PhotoView(ref: c.image) } }.frame(width: 60, height: 80).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.name).font(Theme.font(TextSize.body, .semibold))
                    Text(said.isEmpty ? [c.birth, c.country].facts("  ") : said).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                }
                Spacer()
                if busy { ProgressView() } else {
                    Button("أضفها") { busy = true; Task { let r = await model.addFromSource(c); busy = false; said = r.text; if r.added { Haptic.success() } else { Haptic.warn() } } }
                        .buttonStyle(.primary).controlSize(.small)
                }
            }
        }
    }
}

// MARK: عمل

private struct SceneResult: View {
    @Environment(AppModel.self) private var model
    let source: String, id: String
    @State private var state = Loaded<SourceScene>.waiting
    @State private var added = false
    var body: some View {
        Group {
            switch state {
            case .waiting: SwiftUI.Section { Waiting(text: "أجيب بيانات العمل…") }
            case .failed(let t): SwiftUI.Section { Text(t).foregroundStyle(Theme.rose) }
            case .got(let s): page(s)
            }
        }
        .task {
            guard case .waiting = state else { return }
            do {
                if let s = try await SourcePage.scene(source, id) { state = .got(s) } else { state = .failed("العمل مو موجود، أو فيه وحدة عمرها مو مؤكد فوق 18") }
            } catch { if !Task.isCancelled { state = .failed(reason(error)) } }
        }
    }
    @ViewBuilder private func page(_ s: SourceScene) -> some View {
        let title = s.work["t"]?.text ?? "", keys = sceneIdsOf(s.work), mine = keys.lazy.compactMap { model.work($0) }.first
        PageSection(source == "stash" ? "StashDB" : "ThePornDB") {
            if let p = s.work["p"]?.string { PhotoView(ref: p, whole: true).frame(height: 200).clipShape(RoundedRectangle(cornerRadius: Radius.m)) }
            Text(title).font(Theme.display(22))
            Text([s.work["s"]?.text ?? "", workDateLabel(s.work["d"]?.text ?? "")].facts("  ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            if let mine { NavigationLink(value: Route.work(mine.key)) { Label("في مكتبتك، افتحه", systemImage: "checkmark.circle").foregroundStyle(Theme.ok) } }
            else {
                let hers = people(s)
                if hers.isEmpty { Text("أضف وحدة من ممثلاته أول، وينضاف معها.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                else { Button { add(s, hers) } label: { Label("أضفه لأعمال \(hers.prefix(2).map(\.name).joined(separator: " و"))", systemImage: "plus") }.buttonStyle(.primary) }
            }
        }
        if !s.people.isEmpty { PageSection("ممثلاته") { ForEach(s.people) { PersonRow(c: $0) } } }
    }
    private func people(_ s: SourceScene) -> [Performer] {
        s.people.compactMap { c in model.performers.first { (c.source == "stash" ? $0.stashIds : $0.pdbIds).contains(c.id) || norm($0.name) == norm(c.name) } }
    }
    private func add(_ s: SourceScene, _ hers: [Performer]) {
        let clean = safeWorks(.array([.object(s.work)])).compactMap(\.object)
        guard !clean.isEmpty, model.save(hers.map { p in p.with(["works": .array(mergeWorks(p.works, clean).list.map { .object($0) })]) }) else { Haptic.warn(); return }
        Haptic.success()
    }
}

// MARK: فيديو

private struct VideoResult: View {
    @Environment(AppModel.self) private var model
    let page: String
    let known: Bool
    @State private var card: PageCard?
    @State private var who: [Performer] = []
    @State private var refused = false
    @State private var said = ""
    @State private var playing: SitePlayItem?
    @State private var store = SiteStore.shared
    private var host: String { URL(string: page)?.host ?? "" }
    private var site: SiteDef? { SiteCatalog.byHost(host) }
    private var title: String { card.map { HitRules.display($0.title) } ?? "" }

    var body: some View {
        PageSection(site?.name ?? host) {
            if refused { Label("ما أقدر أشغّله: فيه وحدة عمرها مو مؤكد فوق 18، أو محتوى ما نقبله", systemImage: "hand.raised").foregroundStyle(Theme.rose) }
            else if card == nil { Waiting(text: "أشوف وش فيه…") }
            else {
                HStack(spacing: Space.m) {
                    CardImage(ratio: 16 / 9, width: 128) { PhotoView(ref: card?.image ?? "", trusted: true) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title.isEmpty ? "فيديو من \(site?.name ?? host)" : title).font(Theme.font(TextSize.body, .semibold)).lineLimit(3)
                        if !who.isEmpty { Text(who.map(\.name).joined(separator: "، ")).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                    }
                }
                Button { play() } label: { Label(known ? "شغّله" : "جرّب تشغّله", systemImage: "play.fill") }.buttonStyle(.primary)
                if known { TVSiteButton(page: page, title: title, thumb: card?.image ?? "", who: who.map(\.id), said: { said = $0 }) }
                if !said.isEmpty { Text(said).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
                if let hit {
                    let on = store.marks.savedPages.contains(page)
                    Button { store.toggleSaved(hit, who: who.map(\.id)); Haptic.success() } label: { Label(on ? "محفوظ، شيله" : "احفظه", systemImage: on ? "bookmark.fill" : "bookmark") }
                }
            }
        }
        .task { if card == nil { await look() } }
        .fullScreenCover(item: $playing) { SitePlayerView(item: $0) }
    }
    private var hit: SiteHit? { site.map { SiteHit(siteId: $0.id, title: card?.title ?? "", page: page, thumb: card?.image ?? "", names: who.map(\.name)) } }

    /// عنوان الصفحة وصورتها، ونفس بوابات نتايج البحث. ما فتحت: نخليه يجرّب، والمشغّل يقول السبب.
    private func look() async {
        await store.load()
        let c = (try? await SitesNet.getFinal(page)).map { PageCard(html: $0.body) } ?? PageCard(html: "")
        // الموقع ما فتح أو حط صفحة تحقق: الأسماء اللي في الرابط نفسه تنفحص بعد
        let slug = (URL(string: page)?.path ?? "").split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        let probe = SiteHit(siteId: site?.id ?? "", title: c.title.isEmpty ? slug : c.title, page: page)
        let lib = model.performers, all = lib + model.unverified
        guard !SiteFinder.refused(SiteFinder.host(page) ?? host, probe.title), SiteGate.allows(probe.title), SiteGate.allows(slug), !SiteStranger.minor(slug),
              await Task.detached(priority: .userInitiated, operation: { SiteStranger(all).who(probe) != nil }).value else { refused = true; return }
        let ids = c.title.isEmpty ? [] : await Task.detached(priority: .userInitiated) { PerformerMatcher(lib).matchSite(c.title, []) }.value
        who = ids.compactMap { model.performer($0) }
        card = c
    }
    private func play() {
        if let hit { SitePlayQueue.note([hit]) }
        SitePlayQueue.setWho(page, who.map(\.id)); SitePlayQueue.setLine([])
        playing = SitePlayItem(page: page, title: title, thumb: card?.image ?? "")
    }
}

private struct UnknownSite: View {
    let host: String, page: String
    @State private var user = UserSites.shared
    @State private var said = ""
    var body: some View {
        SwiftUI.Section {
            Text(host).font(Theme.font(TextSize.body, .semibold)).environment(\.layoutDirection, .leftToRight)
            if let s = user.sites.first(where: { $0.host == host }) {
                if user.testing.contains(host) { Waiting(text: "أفحص الموقع…") }
                else if s.def != nil { Label("انضاف، وصار مع مواقعك", systemImage: "checkmark.circle").foregroundStyle(Theme.ok) }
                else { Text("ما قدرت أبحث فيه. تقدر تجرّب تشغّل الفيديو من تحت.").foregroundStyle(Theme.muted) }
            } else { Button { said = user.add(host); Haptic.tap() } label: { Label("أضف الموقع", systemImage: "plus") }.buttonStyle(.primary) }
            if !said.isEmpty { Text(said).font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
        } header: { ListHeader("موقع ما نعرفه") }
        if (URL(string: page)?.path.count ?? 0) > 1 { VideoResult(page: page, known: false) }
    }
}

private struct KnownSite: View {
    let id: String
    @State private var prefs = SitesPrefs.shared
    var body: some View {
        SwiftUI.Section {
            Text(SiteCatalog.def(id)?.name ?? id).font(Theme.font(TextSize.body, .semibold))
            if prefs.isOn(id) { Label("شغّال في بحثك", systemImage: "checkmark.circle").foregroundStyle(Theme.ok) }
            else { Button { prefs.set(id, on: true); Haptic.success() } label: { Label("شغّله في بحثي", systemImage: "plus") }.buttonStyle(.primary) }
        } footer: { Text("هذا الموقع عندنا، بس الرابط مو لفيديو. افتح الفيديو نفسه وشاركه.").font(Theme.font(TextSize.small)) }
    }
}

// MARK: صورة

private struct ImageTarget: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let data: Data
    @State private var q = ""
    var body: some View {
        let nq = norm(q), l = model.performers.filter { nq.isEmpty ? $0.fav : norm($0.name).contains(nq) || norm($0.aliases).contains(nq) }.prefix(40)
        SwiftUI.Section {
            if let i = UIImage(data: data) { Image(uiImage: i).resizable().scaledToFit().frame(maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)).frame(maxWidth: .infinity) }
            TextField("لمن هالصورة؟", text: $q).fieldFace()
        }
        PageSection(nq.isEmpty ? "مفضلاتك" : "النتايج") {
            ForEach(Array(l)) { p in Button { add(p) } label: { HStack(spacing: Space.m) { Avatar(p: p); Text(p.name).foregroundStyle(Theme.text) } } }
        }
    }
    private func add(_ p: Performer) {
        guard p.photos.count < 30 else { Haptic.warn(); model.toast = "عندها 30 صورة، احذف شي أول"; return }
        guard let ref = model.store.storeImage("data:image/jpeg;base64," + data.base64EncodedString(), id: p.id, index: 200 + p.photos.count),
              model.save(p.with(["photos": .array((p.photos + [ref]).map { .string($0) })])) else { Haptic.warn(); return }
        Haptic.success(); dismiss(); model.flash("انضافت لصور \(p.name)") { if let now = model.performer(p.id) { model.save(now.with(["photos": .array(now.photos.filter { $0 != ref }.map { .string($0) })]), by: .undo) } }
    }
}
