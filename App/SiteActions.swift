import SwiftUI
import FavCore

// أوامر مشتركة لفيديو موقع أو عمل في القوائم المطوّلة: التلفزيون، ذكّرني، وكم مرة شافه.

/// «شغّله على التلفزيون» لفيديو موقع. تلفزيون قديم: الزر يقول وش يحتاج بدل ما يختفي.
struct TVSiteButton: View {
    @Environment(AppModel.self) private var model
    let page: String, title: String, thumb: String, who: [String]
    /// داخل شيت: رسالة التطبيق تحته ما تنشاف، فالنتيجة تنعرض فيه.
    var said: ((String) -> Void)? = nil
    var body: some View {
        if let ready = TVSync.shared.tvPlaysSites {
            Button {
                Task {
                    let ok = await TVSync.shared.playSiteOnTV(page: page, title: title, thumb: thumb, who: who)
                    guard let said else { TVPlay.report(ok, model); return }
                    if ok { Haptic.success() } else { Haptic.warn() }
                    said(ok ? "اشتغل على التلفزيون" : TVSync.shared.lastPlayError)
                }
            } label: {
                Label("شغّله على التلفزيون", systemImage: "tv")
                if !ready { Text("يحتاج تحديث «المفضلة TV»") }
            }
        }
    }
}

/// صفوف القائمة المطوّلة على بطاقات «المشاهدة» و«من المواقع».
struct CardExtras: View {
    @Environment(AppModel.self) private var model
    let e: BrowseEntry
    private var page: String? { e.siteHit?.page ?? e.page ?? e.itemKey.flatMap { $0.hasPrefix("site:") ? String($0.dropFirst(5)) : nil } }
    var body: some View {
        let work = e.workKey.flatMap { model.work($0) } ?? (e.full ? e.link.flatMap { model.work($0) } : nil)
        SwiftUI.Section {
            if let page {
                TVSiteButton(page: page, title: e.title, thumb: thumb, who: e.performerIds)
                RemindMenu(page: page, title: e.title, thumb: thumb)
                PlaysMenu(history: PlayStore.shared.history(page: page, work: work), keys: ["site:" + page] + (work.map(playKeys) ?? []))
            } else if let work {
                if TVSync.shared.canPlayOnTV {
                    Button { Task { TVPlay.report(await TVSync.shared.playWorkOnTV(key: work.key), model) } } label: { Label("شغّله على التلفزيون", systemImage: "tv") }
                }
                RemindMenu(work: work)
                PlaysMenu(history: PlayStore.shared.history(work), keys: playKeys(work))
            }
        }
    }
    private var thumb: String { e.poster.isEmpty ? e.siteHit?.thumb ?? "" : e.poster }
}

/// «شفته ٣ مرات» وتواريخها؛ الضغط على وقت يشيله (مع تراجع).
struct PlaysMenu: View {
    @Environment(AppModel.self) private var model
    let history: PlayHistory
    let keys: [String]
    var body: some View {
        if history.count > 0 {
            Menu {
                ForEach(history.times.prefix(12)) { t in
                    if t.at > 0 {
                        Button(role: .destructive) { PlayStore.shared.remove(keys, at: t.at, model) } label: {
                            Label(Date(timeIntervalSince1970: Double(t.at) / 1000).formatted(date: .abbreviated, time: .shortened), systemImage: "trash")
                        }
                    } else { Text(workDateLabel(t.day)) }
                }
            } label: { Label(history.label, systemImage: "repeat") }
        }
    }
}

/// نسخة في «كل المصادر»: على التلفزيون بدل الجوال (ضغطة مطوّلة أو سحب).
private struct SourceActions: ViewModifier {
    let h: SiteHit, e: BrowseEntry
    @State private var said = ""
    func body(content: Content) -> some View {
        content.contextMenu { button }.swipeActions(edge: .leading) { button.tint(Theme.wine) }
            .alert(said, isPresented: Binding(get: { !said.isEmpty }, set: { if !$0 { said = "" } })) { Button("تمام", role: .cancel) {} }
    }
    private var button: some View { TVSiteButton(page: h.page, title: e.title, thumb: h.thumb.isEmpty ? e.poster : h.thumb, who: e.performerIds, said: { said = $0 }) }
}
extension View {
    func sourceActions(_ h: SiteHit, _ e: BrowseEntry) -> some View { modifier(SourceActions(h: h, e: e)) }
}
