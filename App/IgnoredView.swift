import SwiftUI
import FavCore

// «لا تقترح لي هذا»: زر في كل قائمة سريعة، وقائمة للتراجع. المنطق والدمج مع التلفزيون في FavCore/Ignored.swift.

extension AppModel {
    /// يخفي من الاقتراحات مع «تراجع» على الشريط.
    @MainActor func dontSuggest(_ key: String, title: String) {
        setIgnored(key, true, title: title)
        Haptic.tap()
        flash("ما راح نقترح «\(title.prefix(40))»") { [weak self] in self?.setIgnored(key, false) }
    }
    @MainActor func suggestAgain(_ key: String) {
        setIgnored(key, false)
    }
}

/// سطر في القوائم السريعة لممثلة أو عمل.
struct DontSuggestButton: View {
    @Environment(AppModel.self) private var model
    let key: String
    let title: String
    var body: some View {
        if model.ignored.has(key) { Button { model.suggestAgain(key); model.flash("رجع للاقتراحات") } label: { Label("رجّعه للاقتراحات", systemImage: "eye") } }
        else { Button { model.dontSuggest(key, title: title) } label: { Label("لا تقترح لي هذا", systemImage: "eye.slash") } }
    }
}

struct IgnoredView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let l = model.ignored.active
        ThemedList {
            if l.isEmpty {
                Section { EmptyStateView(icon: "eye.slash", title: "ما أخفيت شي", message: "اضغط مطوّل على أي ممثلة أو عمل واختر «لا تقترح لي هذا». يبقى في مكتبتك وبحثك، وينشال من الاقتراحات والأخبار بس.") }.listRowBackground(Color.clear)
            }
            group("أعمال", l.filter { $0.key.hasPrefix("w:") })
            group("ممثلات", l.filter { $0.key.hasPrefix("p:") })
            group("مرشحات", l.filter { $0.key.hasPrefix("s:") })
        }
        .navigationTitle("اللي ما يُقترح عليك")
    }

    @ViewBuilder private func group(_ title: String, _ l: [(key: String, entry: Ignored.Entry)]) -> some View {
        if !l.isEmpty {
            PageSection("\(title) (\(l.count))") {
                ForEach(l.prefix(300), id: \.key) { x in
                    HStack {
                        Text(name(x.key, x.entry)).lineLimit(2)
                        Spacer()
                        Button("رجّعه") { withAnimation { model.suggestAgain(x.key) } }.buttonStyle(.borderless).font(Theme.font(TextSize.note, .semibold))
                    }
                }
            }
        }
    }
    private func name(_ k: String, _ e: Ignored.Entry) -> String {
        let id = String(k.dropFirst(2))
        let known = k.hasPrefix("w:") ? model.work(id)?.t : k.hasPrefix("p:") ? model.performer(id)?.name : model.discover.pool.first { $0.id == id }?.name
        return known ?? (!e.title.isEmpty ? e.title : id.hasPrefix("site:") ? "فيديو من المواقع" : "ما عاد موجود")
    }
}
