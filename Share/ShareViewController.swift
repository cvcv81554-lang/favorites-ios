import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// زر «المفضلة» في مشاركة سفاري: ياخذ الرابط (أو الصورة) ويفتح التطبيق عليه. لو النظام ما فتحه، ينحفظ في المجلد المشترك أو ينسخ.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        state.open = { [weak self] in self?.openApp() }
        state.close = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: ShareSheet(state: state))
        host.view.backgroundColor = .clear
        addChild(host); view.addSubview(host.view)
        host.view.frame = view.bounds; host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.didMove(toParent: self)
        Task { await read() }
    }

    private func read() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        for p in items where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, u.scheme?.hasPrefix("http") == true { state.text = u.absoluteString; break }
        }
        if state.text.isEmpty {
            for p in items where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let t = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String, t.contains("http") { state.text = String(t.prefix(4000)); break }
            }
        }
        if state.text.isEmpty, let p = items.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            let raw = try? await p.loadItem(forTypeIdentifier: UTType.image.identifier)
            state.image = (raw as? URL).flatMap { small(at: $0) } ?? (raw as? UIImage)?.jpegData(compressionQuality: 0.9) ?? (raw as? Data)
        }
        state.ready = true
    }
    /// الإضافة لها ذاكرة قليلة: الصورة تنصغّر وهي تنقرا.
    private func small(at u: URL) -> Data? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2000] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.88)
    }

    private func openApp() {
        let kept = store()
        var c = URLComponents(); c.scheme = "vktefav"; c.host = "add"
        if !state.text.isEmpty { c.queryItems = [URLQueryItem(name: "u", value: state.text)] }
        guard let u = c.url else { return }
        // ما فيه طريقة رسمية من إضافة مشاركة: نوصل للتطبيق من سلسلة المستجيبين. ما اشتغلت: نقول له وش يسوي.
        var r: UIResponder? = self
        while let x = r {
            if let app = x as? UIApplication {
                app.open(u, options: [:]) { [weak self] ok in
                    if ok { self?.extensionContext?.completeRequest(returningItems: nil) } else { self?.stuck(kept) }
                }
                return
            }
            r = x.next
        }
        stuck(kept)
    }
    private func stuck(_ kept: Bool) {
        if !kept {
            if !state.text.isEmpty { UIPasteboard.general.string = state.text } else if let d = state.image { UIPasteboard.general.setData(d, forPasteboardType: UTType.jpeg.identifier) }
        }
        state.failed = kept ? "انحفظ. افتح «المفضلة» ويطلع لك." : "نسخته لك. افتح «المفضلة» واضغط «الصق رابط»."
    }
    /// true = وصل المجلد المشترك.
    private func store() -> Bool {
        guard let dir = SharedFolder.inbox else { return false }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = String(Int(Date().timeIntervalSince1970 * 1000))
        if let d = state.image { return (try? d.write(to: dir.appendingPathComponent(name + ".jpg"), options: .atomic)) != nil }
        return !state.text.isEmpty && (try? Data(state.text.utf8).write(to: dir.appendingPathComponent(name + ".txt"), options: .atomic)) != nil
    }
}

@MainActor final class ShareState: ObservableObject {
    @Published var text = ""
    @Published var image: Data?
    @Published var ready = false
    @Published var failed = ""
    var open: () -> Void = {}
    var close: () -> Void = {}
}

private struct ShareSheet: View {
    @ObservedObject var state: ShareState
    private let light = Color(red: 0.96, green: 0.94, blue: 0.92)
    private var empty: Bool { state.text.isEmpty && state.image == nil }
    var body: some View {
        VStack(spacing: 16) {
            Text("المفضلة").font(.title3.weight(.bold))
            if !state.ready { ProgressView() }
            else if empty { Text("ما فيه رابط ولا صورة هنا").foregroundStyle(.secondary) }
            else {
                if let d = state.image, let i = UIImage(data: d) { Image(uiImage: i).resizable().scaledToFit().frame(maxHeight: 180).clipShape(RoundedRectangle(cornerRadius: 12)) }
                else { Text(state.text).font(.footnote).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle).environment(\.layoutDirection, .leftToRight) }
                if state.failed.isEmpty { Button { state.open() } label: { Text("افتحه في المفضلة").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48).background(light, in: Capsule()).foregroundStyle(.black) } }
                else { Text(state.failed).multilineTextAlignment(.center) }
            }
            Button(state.failed.isEmpty ? "إلغاء" : "تمام") { state.close() }.frame(minWidth: 88, minHeight: 44)
        }
        .tint(light).padding(24).frame(maxWidth: 420)
        .background(Color(red: 0.08, green: 0.04, blue: 0.06), in: RoundedRectangle(cornerRadius: 24))
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.4))
        .environment(\.layoutDirection, .rightToLeft).preferredColorScheme(.dark)
    }
}
