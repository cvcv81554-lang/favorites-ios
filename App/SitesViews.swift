import SwiftUI
import FavCore

// «من المواقع» على الآيفون: النتائج، صفوف «فلانة من المواقع»، الإعدادات، وسؤال التشغيل.
// المشغّلات (صفحة الموقع + مشغّل الآيفون) في App/SitesPlayer.swift، والشبكة في App/SitesNet.swift.

// MARK: بناء البحث (بوابة +18)

enum SitesQuery {
    /// مدة العمل بالدقايق في المكتبة، والمواقع بالثواني.
    static func seconds(_ du: Int) -> Int { du > 0 && du <= 400 ? du * 60 : du }

    /// nil لو ما فيه ممثلات أو وحدة منهن مو مؤكد إنها فوق 18 — ما ندوّر في المواقع أبدًا.
    static func forWork(_ g: FavCore.WorkGroup) -> SiteQuery? {
        guard !g.who.isEmpty, g.who.allSatisfy({ !$0.isMinor }) else { return nil }
        return SiteQuery(title: g.t, performers: g.who.map(\.name), studio: g.s, durSec: seconds(g.du))
    }

    @MainActor static func forWatch(_ item: WatchItem, model: AppModel) -> SiteQuery? {
        let ps = item.performerIds.compactMap { model.performer($0) }
        guard !ps.isEmpty, ps.count == item.performerIds.count, ps.allSatisfy({ !$0.isMinor }) else { return nil }
        let g = WatchLink.work(item)
        return SiteQuery(title: item.title.isEmpty ? (g?.t ?? "") : item.title, performers: ps.map(\.name),
                         studio: item.studio.isEmpty ? (g?.s ?? "") : item.studio, durSec: seconds(g?.du ?? 0))
    }

    @MainActor static func forPerformer(_ p: Performer) -> SiteQuery? {
        p.isMinor || p.name.isEmpty ? nil : SiteQuery(title: "", performers: [p.name])
    }
}

// MARK: البحث

@MainActor @Observable final class SitesSearch {
    var hits: [SiteHit]?
    var perSite: [String: SiteResult] = [:]

    func run(_ q: SiteQuery, sites: [SiteDef]) async {
        hits = nil
        perSite = [:]
        let found = await SitesNet.searchAll(q, sites: sites, deep: q.performerOnly) { [weak self] id, r in self?.perSite[id] = r }
        if !Task.isCancelled { hits = Array(found.prefix(200)); SitePlayQueue.offer(q, found) }
    }
}

struct SitePlayItem: Identifiable, Hashable {
    let page: String
    let title: String
    /// صفحة بحث الموقع (تصفّح بنفسك): تفتح بالمتصفح مباشرة.
    var browse = false
    /// صورة العمل (لـ«كمّل المشاهدة»).
    var thumb = ""
    var id: String { page }
}

/// نتائج عمل واحد (أو ممثلة) من كل المواقع المفعّلة، الأقرب أول.
struct SitesResultsView: View {
    let query: SiteQuery
    @State private var prefs = SitesPrefs.shared
    @State private var search = SitesSearch()
    @State private var round = 0
    @State private var playing: SitePlayItem?
    @State private var settings = false

    var body: some View {
        let active = prefs.enabled
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(active)
                if let hits = search.hits {
                    if hits.isEmpty && !active.isEmpty { empty }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12)], spacing: 16) {
                        ForEach(hits) { h in
                            Button { playing = SitePlayItem(page: h.page, title: h.title, thumb: h.thumb) } label: { SiteHitCard(h: h) }.buttonStyle(.plain)
                        }
                    }
                    browse(active)
                } else if !active.isEmpty {
                    HStack(spacing: 10) { ProgressView(); Text("أدوّر في \(active.count) موقع…").foregroundStyle(Theme.muted) }
                        .font(Theme.font(13)).frame(maxWidth: .infinity).padding(.vertical, 30)
                }
            }.padding(16)
        }
        .background(Theme.bg)
        .navigationTitle("من المواقع").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button { settings = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("إعدادات المواقع") }
        .sheet(isPresented: $settings) { NavigationStack { SitesSettingsView() }.presentationDetents([.medium, .large]) }
        .fullScreenCover(item: $playing) { p in SitePlayerView(item: p) }
        .task(id: "\(round)|" + prefs.off.sorted().joined(separator: ",")) { await search.run(query, sites: prefs.enabled) }
    }

    func header(_ active: [SiteDef]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(query.performerOnly ? "\(query.performers.first ?? "") من المواقع" : query.title)
                .font(Theme.font(18, .bold)).lineLimit(2)
            if !query.performerOnly && !query.performers.isEmpty {
                Text(query.performers.joined(separator: "، ")).font(Theme.font(12.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SiteCatalog.all) { s in chip(s) }
                }.padding(.vertical, 2)
            }
            status(active)
        }
    }

    func chip(_ s: SiteDef) -> some View {
        let on = prefs.isOn(s.id)
        let r = search.perSite[s.id]
        let text = !on ? s.name : r.map { "\(s.name) · \($0.label)" } ?? (search.hits == nil ? "\(s.name) …" : s.name)
        let tint: Color = !on ? Theme.muted : (r?.failed == true ? Theme.rose : (r?.state == .ok ? Theme.gold : Theme.muted))
        return Button { prefs.set(s.id, on: !on) } label: {
            HStack(spacing: 4) {
                if s.official { Image(systemName: "checkmark.seal.fill").font(.system(size: 10)) }
                Text(text).font(Theme.font(12, .semibold))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(on ? Theme.surface : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(on ? 0.6 : 0.3), lineWidth: 1))
            .foregroundStyle(tint)
        }.buttonStyle(.plain)
    }

    @ViewBuilder func status(_ active: [SiteDef]) -> some View {
        let failed = search.perSite.values.filter(\.failed).count
        let unreachable = search.perSite.values.filter { $0.state == .offline || $0.state == .blocked }.count
        if active.isEmpty {
            Text("فعّل موقع واحد على الأقل").font(Theme.font(13)).foregroundStyle(Theme.gold)
        } else if let hits = search.hits {
            HStack {
                Text("\(hits.count) نتيجة · الأقرب للعمل أول").font(Theme.font(12.5)).foregroundStyle(Theme.muted)
                Spacer()
                if failed > 0 { Button { round += 1 } label: { Label("جرّب مرة ثانية", systemImage: "arrow.clockwise") }.font(Theme.font(12.5, .semibold)).tint(Theme.gold) }
            }
            if unreachable >= 3 {
                Label("\(unreachable) مواقع ما فتحت — غالبًا محجوبة عن الشبكة. شغّل الـVPN وجرّب مرة ثانية.", systemImage: "exclamationmark.shield")
                    .font(Theme.font(12.5)).foregroundStyle(Theme.gold)
            }
        }
    }

    var empty: some View {
        let manyFailed = search.perSite.values.filter(\.failed).count >= 3
        return VStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 34)).foregroundStyle(Theme.gold)
            Text("ما لقيت شي").font(Theme.font(16, .bold))
            Text(manyFailed ? "أغلب المواقع ما فتحت. تأكد من الـVPN، أو افتح بحث أي موقع وتصفّحه بنفسك."
                 : "ما لقيت هالعمل في المواقع المفعّلة. يمكن الاسم مكتوب بطريقة ثانية — جرّب تصفّح موقع بنفسك.")
                .font(Theme.font(13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 24)
    }

    func browse(_ active: [SiteDef]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("تصفّح بنفسك").font(Theme.font(15, .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(active) { s in
                        if let u = s.browseURL(query.text) {
                            Button { playing = SitePlayItem(page: u.absoluteString, title: "بحث \(s.name)", browse: true) } label: {
                                Label(s.name, systemImage: "safari").font(Theme.font(12.5, .semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7).background(Theme.surface, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.padding(.top, 10)
    }
}

/// بطاقة نتيجة: الصورة، اسم الموقع، المدة، العنوان، ودرجة التطابق.
struct SiteHitCard: View {
    let h: SiteHit
    var width: CGFloat? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
                .overlay { PhotoView(ref: h.thumb, trusted: true) }
                .overlay(alignment: .topLeading) {
                    Text(h.site?.name ?? h.siteId).font(Theme.font(10.5, .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white).padding(6)
                }
                .overlay(alignment: .bottomTrailing) {
                    if h.durSec > 0 {
                        Text(fmtClock(h.durSec)).font(Theme.font(10.5, .semibold)).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white).padding(6)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(h.title.isEmpty ? "بدون عنوان" : h.title).font(Theme.font(12.5, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
            let label = SiteMatch.label(h.score)
            if !label.isEmpty { Label(label, systemImage: "checkmark.seal.fill").font(Theme.font(11, .semibold)).foregroundStyle(Theme.gold) }
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
    func fmtClock(_ s: Int) -> String { s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
}

// MARK: «فلانة من المواقع»

/// صف أعمالها من المواقع؛ يختفي لو أقل من 3 نتايج.
struct SitePerformerRow: View {
    let name: String
    var aliases = ""
    @State private var hits: [SiteHit]?
    @State private var playing: SitePlayItem?
    var body: some View {
        Group {
            if let hits, hits.count >= 3 {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("\(name) من المواقع").font(Theme.font(16, .bold))
                        Spacer()
                        NavigationLink(value: Route.sites(SiteQuery(title: "", performers: [name]))) { Text("كل نتايجها").font(Theme.font(12.5, .semibold)) }
                            .tint(Theme.gold)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(hits) { h in
                                Button { playing = SitePlayItem(page: h.page, title: h.title, thumb: h.thumb) } label: { SiteHitCard(h: h, width: 190) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .fullScreenCover(item: $playing) { p in SitePlayerView(item: p) }
            } else { Color.clear.frame(height: 0) }
        }
        .task(id: name) {
            let prefs = SitesPrefs.shared
            let sites = prefs.enabled.filter { SiteCatalog.homeSet.contains($0.id) && !prefs.recentlyFailed($0.id) }
            guard !sites.isEmpty else { hits = []; return }
            hits = await SitesRowCache.shared.hits(for: name, aliases: aliases, sites: sites)
        }
    }
}

/// صفوف الصفحة الرئيسية للمشاهدة: أعلى 3 مفضّلات (فوق 18 مؤكد).
struct SitesWatchHomeRows: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let favs = model.performers.filter { $0.fav && !$0.isMinor && !$0.name.isEmpty }.sorted { $0.rating > $1.rating }.prefix(3)
        ForEach(Array(favs)) { p in SitePerformerRow(name: p.name, aliases: p.aliases).padding(.horizontal, 16) }
    }
}

// MARK: الإعدادات

struct SitesSettingsView: View {
    @State private var prefs = SitesPrefs.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            Section {
                Toggle("جرّب مشغّل الآيفون أول", isOn: Binding(get: { prefs.preferNative }, set: { prefs.preferNative = $0 }))
            } footer: { Text("يقرا رابط الفيديو المباشر من صفحة الموقع ويشغّله بمشغّل الآيفون (أوضح، بدون إعلانات، صورة داخل صورة). لو ما ضبط يفتح صفحة الموقع.") }
            SwiftUI.Section {
                ForEach(SiteCatalog.all) { s in
                    Toggle(isOn: Binding(get: { prefs.isOn(s.id) }, set: { prefs.set(s.id, on: $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) { Text(s.name); if s.official { Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(Theme.gold) } }
                            if let r = prefs.health[s.id] { Text("آخر بحث: " + r.label).font(Theme.font(11.5)).foregroundStyle(r.failed ? Theme.rose : Theme.muted) }
                        }
                    }
                }
            } header: { Text("المواقع") } footer: { Text("العلامة = واجهة رسمية. الباقي من صفحة البحث العامة للموقع.") }
        }
        .navigationTitle("المواقع").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("تم") { dismiss() } }
        .themedScreen()
    }
}

// MARK: سؤال التشغيل

/// «من وين تبغى تشغّل؟» — ريل ديبريد والإضافات، أو من المواقع (يفتح النتائج).
struct SitesPlayChoice: ViewModifier {
    @Binding var isPresented: Bool
    let query: SiteQuery?
    let onAddons: () -> Void
    @State private var openSites = false
    func body(content: Content) -> some View {
        content
            .confirmationDialog("من وين تبغى تشغّل؟", isPresented: $isPresented, titleVisibility: .visible) {
                Button("ريل ديبريد والإضافات") { SitesPrefs.shared.lastChoice = "rd"; onAddons() }
                if query != nil { Button("من المواقع") { SitesPrefs.shared.lastChoice = "sites"; openSites = true } }
                Button("إلغاء", role: .cancel) {}
            }
            .navigationDestination(isPresented: $openSites) {
                if let query { SitesResultsView(query: query).themedScreen() }
            }
    }
}

extension View {
    /// يربط سؤال التشغيل بزر: [isPresented] يظهره، [onAddons] التشغيل المعتاد.
    func sitesPlayChoice(_ isPresented: Binding<Bool>, query: SiteQuery?, onAddons: @escaping () -> Void) -> some View {
        modifier(SitesPlayChoice(isPresented: isPresented, query: query, onAddons: onAddons))
    }
}

/// زر «من المواقع» لصفحة العمل وصفحة المشاهدة (يختفي لو البوابة ما سمحت).
struct SitesLinkButton: View {
    let query: SiteQuery?
    var title = "شغّل من المواقع"
    var body: some View {
        if let query {
            NavigationLink(value: Route.sites(query)) { Label(title, systemImage: "globe").font(Theme.font(14, .semibold)) }
                .buttonStyle(.borderless).tint(Theme.gold)
        }
    }
}
