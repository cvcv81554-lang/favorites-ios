import SwiftUI
import AVKit
import FavCore

// واجهات «المشاهدة» — مرتبة حول ممثلاتك ومكتبتك.

func httpsRef(_ s: String) -> String { s.hasPrefix("http://") ? "https://" + s.dropFirst(7) : s }
func fmtTime(_ s: Double) -> String { let t = Int(max(0, s)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }
func fmtLeft(_ s: Double) -> String { let m = Int(s / 60); return m >= 60 ? "باقي \(m / 60) س \(m % 60) د" : "باقي \(max(1, m)) د" }

struct PlayItem: Identifiable {
    let url: String
    let title: String
    var headers: [String: String] = [:]
    var start: Double = 0
    var watch: WatchItem? = nil
    var native = false
    var id: String { url }
}

// MARK: الشاشة الرئيسية

struct WatchHomeView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    @State private var feed = WatchFeed.shared
    @State private var hist = WatchHistory.shared
    @AppStorage("watch_all") private var showAll = false
    @State private var items: [WatchItem] = []
    @State private var q = ""
    @State private var searchFor: String?
    @State private var manage = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if store.entries.isEmpty {
                    EmptyStateView(icon: "play.tv", title: "أضف إضافاتك", message: "استورد ملف إضافات Nuvio (VKTE-addons.json) أو الصق رابط إضافة Stremio — بعدها تشوف أعمال ممثلاتك هنا.")
                        .frame(height: 260)
                    Button { manage = true } label: { Label("إدارة الإضافات والاستيراد", systemImage: "puzzlepiece.extension") }
                        .buttonStyle(.borderedProminent).tint(Theme.gold).frame(maxWidth: .infinity)
                } else {
                    ContinueWatchingRow()
                    performersRow
                    newGrid
                    queueRow
                    recentRow
                    if items.isEmpty {
                        if feed.loading { HStack { ProgressView(); Text("أجمع أعمال ممثلاتك من إضافاتك…").font(Theme.font(13)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity).padding(.top, 30) }
                        else {
                            EmptyStateView(icon: "person.2.wave.2", title: "ما لقيت أعمال لممثلاتك في الجديد",
                                           message: "اضغط على ممثلة فوق أو ابحث باسمها — أبحث لك في كل إضافاتك.").frame(height: 200)
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .background(Theme.bg)
        .navigationTitle("المشاهدة")
        .searchable(text: $q, prompt: "ابحث باسم ممثلة أو عمل")
        .onSubmit(of: .search) { let t = q.trimmingCharacters(in: .whitespaces); if !t.isEmpty { searchFor = t } }
        .navigationDestination(item: $searchFor) { t in WatchResultsView(query: t).themedScreen() }
        .refreshable { await feed.load(store, force: true); rebuild() }
        .toolbar {
            Menu {
                Toggle(isOn: $showAll) { Label("اعرض كل الأعمال (مو بس ممثلاتي)", systemImage: "line.3.horizontal.decrease.circle") }
                Button { Task { await feed.load(store, force: true); rebuild() } } label: { Label("حدّث", systemImage: "arrow.clockwise") }
                Button { manage = true } label: { Label("إدارة الإضافات", systemImage: "puzzlepiece.extension") }
            } label: { Image(systemName: "slider.horizontal.3") }
        }
        .sheet(isPresented: $manage, onDismiss: { Task { await feed.load(store, force: true); rebuild() } }) { NavigationStack { AddonsManagerView().themedScreen() } }
        .task { rebuild(); await feed.load(store); rebuild() }
        .onChange(of: showAll) { rebuild() }
        .onChange(of: model.works.count) { rebuild() }
    }

    func rebuild() { items = sortedByDate(WatchBuilder(model).items(feed.metas, all: showAll)) }

    // ممثلاتك: الموجودات في الجديد أولًا، ثم مفضلاتك
    var performersRow: some View {
        let counts = Dictionary(items.flatMap(\.performerIds).map { ($0, 1) }, uniquingKeysWith: +)
        let present = model.performers.filter { counts[$0.id] != nil }.sorted { (counts[$0.id] ?? 0, $0.rating) > (counts[$1.id] ?? 0, $1.rating) }
        let favs = model.performers.filter { counts[$0.id] == nil && ($0.fav || $0.rating >= 4) }.sorted { $0.rating > $1.rating }
        let list = Array((present + favs).prefix(24))
        return Group {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    WatchHeader(title: "ممثلاتك", sub: "اضغط على أي وحدة تشوف كل أعمالها المتاحة")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 14) {
                            ForEach(list) { p in
                                NavigationLink(value: Route.watchPerformer(p.id)) {
                                    VStack(spacing: 6) {
                                        Avatar(p: p, size: 62).overlay(alignment: .topTrailing) {
                                            if let n = counts[p.id] { Text("\(n)").font(Theme.font(10, .bold)).padding(.horizontal, 5).padding(.vertical, 2).background(Theme.gold, in: Capsule()).foregroundStyle(.black) }
                                        }
                                        Text(p.name).font(Theme.font(11.5, .semibold)).lineLimit(1).frame(width: 74)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    var newGrid: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        WatchHeader(title: showAll ? "الجديد في إضافاتك" : "جديد ممثلاتك", sub: "\(items.count) عمل · مدموج من كل الإضافات")
                        Spacer()
                        if items.count > 10 { NavigationLink { WatchGridView(title: "جديد ممثلاتك", items: items).themedScreen() } label: { Text("الكل").font(Theme.font(13, .semibold)) }.padding(.trailing, 16) }
                    }
                    WatchGrid(items: Array(items.prefix(10)))
                }
            }
        }
    }

    // «للمشاهدة» من مكتبتك
    var queueRow: some View {
        let ws = model.works.filter { $0.q && !$0.seen && !$0.who.isEmpty }.prefix(15)
        return Group {
            if !ws.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    WatchHeader(title: "قائمتك «للمشاهدة»", sub: "من مكتبتك — اضغط وأدوّره لك في الإضافات")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(Array(ws)) { g in
                                NavigationLink(value: Route.watchWork(g.key)) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        PhotoView(ref: g.p, whole: true).frame(width: 200, height: 112).clipShape(RoundedRectangle(cornerRadius: 12))
                                        Text(g.t).font(Theme.font(12.5, .semibold)).lineLimit(2).frame(width: 200, alignment: .leading)
                                        Text(g.who.prefix(2).map(\.name).joined(separator: "، ")).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(1)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    var recentRow: some View {
        let l = hist.finished.prefix(12)
        return Group {
            if !l.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    WatchHeader(title: "شفتها مؤخرًا", sub: nil)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(Array(l), id: \.item.key) { e in
                                NavigationLink(value: Route.watchItem(e.item)) { WatchCard(item: e.item, width: 180) }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 16)
                    }
                }
            }
        }
    }
}

struct WatchHeader: View {
    let title: String; let sub: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.font(19, .bold))
            if let sub { Text(sub).font(Theme.font(11.5)).foregroundStyle(Theme.muted) }
        }.padding(.horizontal, 16)
    }
}

/// «أكمل المشاهدة» — يُستخدم في المشاهدة وفي الرئيسية.
struct ContinueWatchingRow: View {
    @Environment(AppModel.self) private var model
    @State private var hist = WatchHistory.shared
    var title = "أكمل المشاهدة"
    var body: some View {
        let l = hist.inProgress
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                WatchHeader(title: title, sub: "تكمل من نفس المكان اللي وقفت فيه")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(l, id: \.item.key) { e in
                            NavigationLink(value: Route.watchItem(e.item)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .bottomLeading) {
                                        PhotoView(ref: httpsRef(e.item.poster), whole: true, trusted: true).frame(width: 240, height: 135)
                                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                                        Image(systemName: "play.circle.fill").font(.system(size: 38)).foregroundStyle(.white.opacity(0.92)).frame(maxWidth: .infinity, maxHeight: .infinity)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(fmtLeft(e.remaining)).font(Theme.font(11, .semibold)).foregroundStyle(.white)
                                            ProgressView(value: e.fraction).tint(Theme.gold).environment(\.layoutDirection, .leftToRight)
                                        }.padding(10)
                                    }
                                    .frame(width: 240, height: 135).clipShape(RoundedRectangle(cornerRadius: 14))
                                    Text(e.item.title).font(Theme.font(12.5, .semibold)).lineLimit(1).frame(width: 240, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { WatchHistory.shared.markDone(e.item); WatchLink.markSeen(e.item, model) } label: { Label("خلصته — سجّله شاهدته", systemImage: "checkmark.circle") }
                                Button(role: .destructive) { WatchHistory.shared.remove(e.item.key) } label: { Label("شيله من القائمة", systemImage: "xmark") }
                            }
                        }
                    }.padding(.horizontal, 16)
                }
            }
        }
    }
}

// MARK: البطاقات

struct WatchCard: View {
    @Environment(AppModel.self) private var model
    @State private var hist = WatchHistory.shared
    let item: WatchItem
    var width: CGFloat? = nil
    var body: some View {
        let g = item.workKey.flatMap { k in model.works.first { $0.key == k } }
        let pr = hist.entry(item.key)
        let names = item.performerIds.compactMap { id in model.performers.first { $0.id == id }?.name }
        VStack(alignment: .leading, spacing: 5) {
            PhotoView(ref: httpsRef(item.poster), whole: true, trusted: true)
                .aspectRatio(16 / 10, contentMode: .fit)
                .frame(width: width)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        if g?.seen == true || pr?.done == true { badge("شفته", "checkmark", Theme.ok) }
                        else if isNew { badge("جديد", "sparkle", Theme.gold) }
                        if item.metas.count > 1 { badge("\(item.metas.count)", "square.stack", .black) }
                    }.padding(6)
                }
                .overlay(alignment: .bottom) {
                    if let pr, !pr.done, pr.fraction > 0.02 {
                        ProgressView(value: pr.fraction).tint(Theme.gold).environment(\.layoutDirection, .leftToRight).padding(.horizontal, 6).padding(.bottom, 5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(item.title).font(Theme.font(12.5, .semibold)).lineLimit(2).frame(width: width, alignment: .leading)
            Text([names.prefix(2).joined(separator: "، "), item.date].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(Theme.font(10.5)).foregroundStyle(Theme.muted).lineLimit(1).frame(width: width, alignment: .leading)
            if let r = g?.r, r > 0 { Stars(value: Double(r), size: 8) }
        }
    }
    var isNew: Bool { guard let d = daysUntil(item.date) else { return false }; return d <= 0 && d >= -7 }
    func badge(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t, systemImage: icon).font(Theme.font(9.5, .bold)).labelStyle(.titleAndIcon)
            .padding(.horizontal, 6).padding(.vertical, 3).background(c.opacity(0.85), in: Capsule()).foregroundStyle(c == Theme.gold ? .black : .white)
    }
}

struct WatchGrid: View {
    let items: [WatchItem]
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(items) { it in NavigationLink(value: Route.watchItem(it)) { WatchCard(item: it) }.buttonStyle(.plain) }
        }.padding(.horizontal, 16)
    }
}

struct WatchGridView: View {
    let title: String
    let items: [WatchItem]
    var body: some View {
        ScrollView { WatchGrid(items: items).padding(.vertical, 12) }.background(Theme.bg).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: نتائج (ممثلة / عمل من المكتبة / بحث)

struct WatchResultsView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    @State private var feed = WatchFeed.shared
    var query: String? = nil
    var performerId: String? = nil
    var workKey: String? = nil
    @State private var items: [WatchItem]?
    @State private var filter = 0
    @State private var all = false

    var performer: Performer? {
        let id = performerId ?? workKey.flatMap { k in model.works.first { $0.key == k }?.who.first?.id }
        return id.flatMap { i in model.performers.first { $0.id == i } }
    }
    var work: FavCore.WorkGroup? { workKey.flatMap { k in model.works.first { $0.key == k } } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if store.entries.isEmpty { EmptyStateView(icon: "puzzlepiece.extension", title: "لا إضافات", message: "أضف إضافاتك من «المشاهدة» أولًا.") }
                else if let items {
                    let focus = work.flatMap { w in items.first { $0.workKey == w.key } }
                    if let w = work {
                        if let focus {
                            VStack(alignment: .leading, spacing: 8) {
                                WatchHeader(title: "لقيته ✓", sub: nil)
                                NavigationLink(value: Route.watchItem(focus)) { WatchCard(item: focus) }.buttonStyle(.plain).padding(.horizontal, 16)
                            }
                        } else {
                            Text("ما لقيت «\(w.t)» بالاسم في إضافاتك — هذي أعمالها المتاحة، يمكن يكون بينها باسم ثاني.").font(Theme.font(12.5)).foregroundStyle(Theme.muted).padding(.horizontal, 16)
                        }
                    }
                    let shown = filtered(items.filter { $0.key != focus?.key })
                    if performer != nil || query != nil {
                        Picker("", selection: $filter) { Text("الكل (\(items.count))").tag(0); Text("ما شفته").tag(1); Text("شفته").tag(2) }
                            .pickerStyle(.segmented).padding(.horizontal, 16)
                    }
                    if shown.isEmpty && focus == nil { Text("ما فيه نتائج").foregroundStyle(Theme.muted).padding(16) }
                    WatchGrid(items: shown)
                } else {
                    HStack { ProgressView(); Text("أدوّر في كل إضافاتك…").font(Theme.font(13)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity).padding(.top, 40)
                }
            }.padding(.vertical, 12)
        }
        .background(Theme.bg)
        .navigationTitle(performer?.name ?? query ?? "المشاهدة").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if performerId == nil && workKey == nil {
                Toggle(isOn: $all) { Image(systemName: all ? "person.2.slash" : "person.2") }
            }
        }
        .task { if items == nil { await load() } }
        .onChange(of: all) { items = nil; Task { await load() } }
    }

    @ViewBuilder var header: some View {
        if let p = performer, workKey == nil {
            HStack(spacing: 12) {
                Avatar(p: p, size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).font(Theme.font(18, .bold))
                    if let items { Text("\(items.count) عمل متاح · شفت \(items.filter { seen($0) }.count)").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                }
                Spacer()
                NavigationLink(value: Route.performer(p.id)) { Image(systemName: "person.crop.circle").font(.system(size: 22)) }
            }.padding(.horizontal, 16)
        }
    }

    func seen(_ it: WatchItem) -> Bool {
        if WatchHistory.shared.entry(it.key)?.done == true { return true }
        return it.workKey.flatMap { k in model.works.first { $0.key == k }?.seen } ?? false
    }
    func filtered(_ l: [WatchItem]) -> [WatchItem] { filter == 1 ? l.filter { !seen($0) } : filter == 2 ? l.filter(seen) : l }

    func load() async {
        let q = query ?? performer?.name ?? ""
        guard !q.isEmpty else { items = []; return }
        let found = await feed.search(q, store)
        let builder = WatchBuilder(model)
        var l = builder.items(found + feed.metas, all: all && performerId == nil && workKey == nil)
        if let id = performer?.id, query == nil { l = l.filter { $0.performerIds.contains(id) } }
        else if query != nil && !all {
            // بحث نصي: لازم فيه ممثلة من مكتبتك، والنص المكتوب موجود في العنوان أو اسم الممثلة
            let nq = normTitle(q)
            l = l.filter { it in
                normTitle(it.title + " " + it.metas.map(\.name).joined(separator: " ")).contains(nq) ||
                it.performerIds.contains { id in model.performers.first { $0.id == id }.map { normTitle($0.name).contains(nq) || nq.contains(normTitle($0.name)) } ?? false }
            }
        }
        items = sortedByDate(l)
    }
}

// MARK: صفحة العمل

struct WatchItemView: View {
    @Environment(AppModel.self) private var model
    @State private var store = AddonStore.shared
    @State private var hist = WatchHistory.shared
    let item: WatchItem
    @State private var streams: [AddonStream]?
    @State private var addonNames: [String: String] = [:]
    @State private var playing: PlayItem?
    @State private var showStreams = false
    @State private var desc = ""

    var body: some View {
        let g = WatchLink.work(item, model)
        let pr = hist.entry(item.key)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    PhotoView(ref: httpsRef(item.poster), whole: true, trusted: true).frame(height: 230).frame(maxWidth: .infinity)
                    LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom)
                }.frame(height: 230).clipped()

                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(Theme.font(20, .bold))
                    Text([item.date, item.metas.count > 1 ? "من \(item.metas.count) مصادر" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Theme.font(12.5)).foregroundStyle(Theme.muted)
                    performers
                }.padding(.horizontal, 16)

                actions(g, pr).padding(.horizontal, 16)
                libraryCard(g, pr).padding(.horizontal, 16)
                if !desc.isEmpty { Text(desc).font(Theme.font(13)).foregroundStyle(Theme.muted).lineLimit(8).padding(.horizontal, 16) }
                streamsSection.padding(.horizontal, 16)
            }.padding(.bottom, 30)
        }
        .background(Theme.bg)
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $playing) { p in
            if p.native { FullVideoView(url: p.url, title: p.title) } else { VLCPlayerView(play: p) }
        }
        .task { await load() }
    }

    var performers: some View {
        let ps = item.performerIds.compactMap { id in model.performers.first { $0.id == id } }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(ps) { p in
                    NavigationLink(value: Route.performer(p.id)) {
                        HStack(spacing: 6) { Avatar(p: p, size: 28); Text(p.name).font(Theme.font(12.5, .semibold)) }
                            .padding(.trailing, 10).padding(4).background(Theme.surface, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder func actions(_ g: FavCore.WorkGroup?, _ pr: WatchProgress?) -> some View {
        let best = streams?.first(where: \.playable)
        let resumable = pr.map { !$0.done && $0.pos >= 20 } ?? false
        VStack(spacing: 10) {
            if resumable, let pr {
                Button { resume(pr, best) } label: {
                    VStack(spacing: 6) {
                        Label("أكمل من \(fmtTime(pr.pos))", systemImage: "play.fill").font(Theme.font(16, .bold))
                        ProgressView(value: pr.fraction).tint(.black.opacity(0.6)).environment(\.layoutDirection, .leftToRight)
                    }.frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 16)
                }
                .buttonStyle(.borderedProminent).tint(Theme.gold).foregroundStyle(.black)
                .disabled(pr.streamURL.isEmpty && best == nil)
                Button { if let best { play(best, from: 0) } } label: { Label("من البداية", systemImage: "backward.end.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).disabled(best == nil)
            } else {
                Button { if let best { play(best, from: 0) } } label: {
                    HStack {
                        if streams == nil { ProgressView().tint(.black) } else { Image(systemName: "play.fill") }
                        Text(streams == nil ? "أجهّز الروابط…" : best == nil ? "ما فيه رابط يشتغل" : "شغّل · \(quality(best!))")
                    }.font(Theme.font(16, .bold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent).tint(Theme.gold).foregroundStyle(.black).disabled(best == nil)
            }
        }
    }

    @ViewBuilder func libraryCard(_ g: FavCore.WorkGroup?, _ pr: WatchProgress?) -> some View {
        let seen = g?.seen == true || pr?.done == true
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: g == nil ? "tray.and.arrow.down" : "books.vertical").foregroundStyle(Theme.gold)
                Text(g == nil ? "مو في مكتبتك — بينضاف لأعمالها لما تخلصه" : "في مكتبتك").font(Theme.font(13, .semibold))
                Spacer()
                if let g { NavigationLink(value: Route.work(g.key)) { Text("صفحة العمل").font(Theme.font(12)) } }
            }
            HStack {
                Button {
                    Haptic.tap()
                    if seen { hist.markDone(item, false); WatchLink.unmark(item, model) } else { hist.markDone(item); WatchLink.markSeen(item, model) }
                } label: { Label(seen ? "شفته" : "سجّله شاهدته", systemImage: seen ? "checkmark.circle.fill" : "circle") }
                    .buttonStyle(.bordered).tint(seen ? Theme.ok : Theme.muted)
                Spacer()
                RateStars(value: g?.r ?? 0) { v in Haptic.success(); hist.markDone(item); WatchLink.rate(item, model, v) }
            }
        }
        .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    var streamsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation { showStreams.toggle() } } label: {
                HStack {
                    Text("اختر رابط" + (streams.map { " (\($0.count))" } ?? "")).font(Theme.font(15, .bold))
                    Spacer()
                    Image(systemName: showStreams ? "chevron.up" : "chevron.down")
                }
            }.buttonStyle(.plain)
            if showStreams, let streams {
                if streams.isEmpty { Text("لا روابط من إضافاتك لهذا العمل").foregroundStyle(Theme.muted) }
                ForEach(streams) { s in
                    StreamRow(s: s, addon: addonNames[s.addon] ?? "") { play(s, from: 0) } native: { play(s, from: 0, native: true) }
                    Divider()
                }
            }
        }
        .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    func quality(_ s: AddonStream) -> String {
        [s.resolution >= 2160 ? "4K" : s.resolution > 0 ? "\(s.resolution)p" : "", s.bytes > 0 ? ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func resume(_ pr: WatchProgress, _ best: AddonStream?) {
        if !pr.streamURL.isEmpty { playing = PlayItem(url: pr.streamURL, title: item.title, headers: pr.headers, start: pr.pos, watch: item) }
        else if let best { play(best, from: pr.pos) }
    }

    func play(_ s: AddonStream, from: Double, native: Bool = false) {
        if !s.playable, let u = URL(string: s.externalUrl) { UIApplication.shared.open(u); return }
        playing = PlayItem(url: s.url, title: item.title, headers: s.headers, start: from, watch: item, native: native)
    }

    func load() async {
        await store.refresh()
        for e in store.enabled { addonNames[e.id] = store.name(e) }
        desc = item.metas.first { !$0.description.isEmpty }?.description ?? ""
        var all: [AddonStream] = []
        await withTaskGroup(of: [AddonStream].self) { g in
            for m in item.metas {
                for e in store.enabled where store.manifests[e.id]?.supports("stream", type: m.type, id: m.id) ?? false {
                    g.addTask { ((try? await AddonClient.json(addonStreamURL(e.base, type: m.type, id: m.id)))?["streams"]?.array ?? []).compactMap { AddonStream($0, addon: e.id) } }
                }
            }
            for await l in g { all += l; streams = dedupStreams(all) }
        }
        streams = dedupStreams(all)
        if desc.isEmpty, let m = item.metas.first,
           let e = store.enabled.first(where: { store.manifests[$0.id]?.supports("meta", type: m.type, id: m.id) == true }),
           let d = try? await AddonClient.json(addonMetaURL(e.base, type: m.type, id: m.id)), let mm = d["meta"].flatMap(AddonMeta.init) { desc = mm.description }
    }
    func dedupStreams(_ l: [AddonStream]) -> [AddonStream] {
        var seen = Set<String>()
        return rankStreams(l).filter { seen.insert($0.url.isEmpty ? $0.id : $0.url).inserted }
    }
}

struct RateStars: View {
    let value: Int
    let set: (Int) -> Void
    var size: CGFloat = 22
    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { i in
                Button { set(i) } label: { Image(systemName: i <= value ? "star.fill" : "star").font(.system(size: size)).foregroundStyle(Theme.gold) }.buttonStyle(.plain)
            }
        }.environment(\.layoutDirection, .leftToRight)
    }
}

struct StreamRow: View {
    let s: AddonStream
    let addon: String
    let play: () -> Void
    let native: () -> Void
    var body: some View {
        Button(action: play) {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 4) {
                    Text(s.resolution >= 2160 ? "4K" : s.resolution > 0 ? "\(s.resolution)p" : "—").font(Theme.font(12, .bold))
                        .padding(.horizontal, 7).padding(.vertical, 3).background((s.resolution >= 1080 ? Theme.gold : Theme.muted).opacity(0.2), in: Capsule())
                    if s.cached { Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundStyle(Theme.ok) }
                }.frame(width: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name.replacingOccurrences(of: "\n", with: " ")).font(Theme.font(13, .semibold)).lineLimit(2)
                    if !s.title.isEmpty { Text(s.title).font(Theme.font(11.5)).foregroundStyle(Theme.muted).lineLimit(3) }
                    Text([addon, s.bytes > 0 ? ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file) : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Theme.font(10.5)).foregroundStyle(Theme.muted.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: s.playable ? "play.circle.fill" : "arrow.up.forward.app").font(.system(size: 24)).foregroundStyle(Theme.gold)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if s.playable && s.nativePlayable && s.headers.isEmpty { Button { native() } label: { Label("شغّل بمشغّل الآيفون", systemImage: "play.rectangle") } }
            if s.playable { Button { UIPasteboard.general.string = s.url } label: { Label("انسخ الرابط", systemImage: "doc.on.doc") } }
        }
    }
}

// MARK: المشغّل (VLC — كل الصيغ) مع تتبع التقدم والتقييم عند النهاية

struct VLCPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let play: PlayItem
    @State private var c = VLCController()
    @State private var controls = true
    @State private var scrub: Double?
    @State private var hide: Task<Void, Never>?
    @State private var finished = false
    @State private var rating = false
    let ticker = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCSurface(c: c, item: play, from: play.start).ignoresSafeArea()
            Color.clear.contentShape(Rectangle()).onTapGesture { withAnimation { controls.toggle() }; autoHide() }
            if c.buffering && !c.failed && !rating { ProgressView().tint(.white).scaleEffect(1.4) }
            if c.failed && !rating {
                VStack(spacing: 10) {
                    Text("تعذّر تشغيل الرابط").font(Theme.font(15, .bold)).foregroundStyle(.white)
                    Text("يمكن الرابط انتهى أو مو جاهز على الديبريد — ارجع واختر رابط ثاني من «اختر رابط».").font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                    Button("رجوع") { dismiss() }.buttonStyle(.borderedProminent).tint(Theme.gold)
                }.padding(30)
            }
            if controls && !c.failed && !rating { overlay.transition(.opacity) }
            if rating { rateCard.transition(.opacity) }
        }
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            Orientation.allow(.allButUpsideDown); autoHide()
            if let w = play.watch, WatchHistory.shared.entry(w.key)?.done == true { WatchHistory.shared.markDone(w, false) }
        }
        .onReceive(ticker) { _ in save(); checkFinish() }
        .onChange(of: c.ended) { _, e in if e { checkFinish(force: true); if play.watch != nil { withAnimation { rating = true } } } }
        .onDisappear { save(); c.stop(); Orientation.allow(.portrait) }
    }

    func save() {
        guard let w = play.watch, !finished, c.time > 5 else { return }
        WatchHistory.shared.progress(w, pos: c.time, len: c.length, stream: play)
    }
    /// وصلت 90% (أو انتهى) ⇒ تُسجَّل «شاهدته» في المكتبة مرة واحدة.
    func checkFinish(force: Bool = false) {
        guard let w = play.watch, !finished else { return }
        if force || (c.length > 120 && c.time / c.length >= 0.9) {
            finished = true
            WatchHistory.shared.markDone(w)
            WatchLink.markSeen(w, model)
        }
    }
    func close() {
        if finished && play.watch != nil && !rating { c.player.pause(); withAnimation { rating = true } } else { dismiss() }
    }

    var rateCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 40)).foregroundStyle(Theme.ok)
            Text("خلصته! سجّلته «شاهدته» في مكتبتك").font(Theme.font(15, .bold)).multilineTextAlignment(.center)
            Text(play.title).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(2).multilineTextAlignment(.center)
            Text("كم تعطيه؟").font(Theme.font(13, .semibold))
            RateStars(value: 0, set: { v in
                if let w = play.watch { WatchLink.rate(w, model, v) }
                Haptic.success(); dismiss()
            }, size: 34)
            Button("بعدين") { dismiss() }.font(Theme.font(13)).foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white).padding(26).frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .environment(\.colorScheme, .dark)
    }

    var overlay: some View {
        VStack {
            HStack(spacing: 12) {
                Button { close() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
                Text(play.title).font(Theme.font(14, .semibold)).lineLimit(1)
                Spacer()
                if !c.audio.isEmpty || !c.subs.isEmpty {
                    Menu {
                        if !c.audio.isEmpty { Section("الصوت") { ForEach(c.audio, id: \.0) { a in Button(a.1) { c.player.currentAudioTrackIndex = a.0 } } } }
                        if !c.subs.isEmpty { Section("الترجمة") { ForEach(c.subs, id: \.0) { s in Button(s.1) { c.player.currentVideoSubTitleIndex = s.0 } } } }
                    } label: { Image(systemName: "captions.bubble").font(.system(size: 16)).frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()) }
                }
            }.padding(.horizontal).padding(.top, 8).foregroundStyle(.white)
            Spacer()
            HStack(spacing: 44) {
                Button { c.seek(c.time - 10); autoHide() } label: { Image(systemName: "gobackward.10").font(.system(size: 26)) }
                Button { c.toggle(); autoHide() } label: { Image(systemName: c.playing ? "pause.fill" : "play.fill").font(.system(size: 36)) }
                Button { c.seek(c.time + 10); autoHide() } label: { Image(systemName: "goforward.10").font(.system(size: 26)) }
            }.foregroundStyle(.white).environment(\.layoutDirection, .leftToRight)
            Spacer()
            VStack(spacing: 4) {
                Slider(value: Binding(get: { scrub ?? c.time }, set: { scrub = $0 }), in: 0...max(1, c.length)) { on in if !on, let s = scrub { c.seek(s); scrub = nil; autoHide() } }
                    .tint(Theme.gold)
                HStack { Text(fmtTime(scrub ?? c.time)); Spacer(); Text(c.length > 0 ? "-" + fmtTime(c.length - (scrub ?? c.time)) : "") }.font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.8))
            }.environment(\.layoutDirection, .leftToRight).padding(.horizontal, 18).padding(.bottom, 14)
        }
        .background(LinearGradient(colors: [.black.opacity(0.6), .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }
    func autoHide() { hide?.cancel(); hide = Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if !Task.isCancelled, c.playing { withAnimation { controls = false } } } }
}
