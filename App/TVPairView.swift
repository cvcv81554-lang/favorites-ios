import SwiftUI
import UIKit
import AVFoundation
import FavCore

// «ربط التلفزيون»: تصوير رمز QR من «المفضلة TV»، والتلفزيونات المربوطة ومزامنتها.

struct TVPairView: View {
    @Environment(AppModel.self) private var model
    @State private var sync = TVSync.shared
    @State private var live = true
    @State private var liveTitle = false
    @State private var remoteMessage = ""
    @State private var scanning = false
    @State private var camDenied = false
    @State private var pairing = false
    @State private var pairMsg: String?
    @State private var confirmUnpair: TVPair?

    var body: some View {
        FormList {
            if sync.remotePair != nil {
                Section {
                    NavigationLink(value: Route.section("tvremote")) { Label("الريموت", systemImage: "appletvremote.gen4") }
                    if let now = sync.tvNowPlaying { Text((now.playing ? "يشتغل الحين: " : "موقّف: ") + now.item.title).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(2) }
                }
            } else if let now = sync.tvNowPlaying {
                Section("ريموت التلفزيون") {
                    Text(now.item.title).lineLimit(2)
                    HStack {
                        Button("تشغيل") { control(now.item.key, true) }
                        Spacer()
                        Button("إيقاف مؤقت") { control(now.item.key, false) }
                    }.buttonStyle(.borderless)
                    if !remoteMessage.isEmpty { Text(remoteMessage).font(Theme.font(TextSize.note)) }
                }
            }
            if !sync.pairs.isEmpty {
                Section("التلفزيونات المربوطة") {
                    ForEach(sync.pairs) { p in row(p) }
                }
                Section {
                    statusRow
                    Button {
                        Haptic.tap()
                        Task { await sync.syncNow() }
                    } label: { Label("زامن الحين", systemImage: "arrow.triangle.2.circlepath") }
                        .font(Theme.font(TextSize.body, .semibold))
                        .disabled(sync.status.phase == .syncing)
                    let saved = model.store.tvBackups
                    if let at = saved.newest?.updated { Text("إعدادات التلفزيون محفوظة هنا من \(Date(timeIntervalSince1970: Double(at) / 1000).formatted(date: .abbreviated, time: .shortened))").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted) }
                } footer: {
                    Text("يتزامن تلقائيًا كل ما فتحت التطبيق، وكل دقيقة وهو مفتوح إذا تغيّر شي. الصور تنرسل على دفعات وتكمل المرة الجاية لو قفلت التطبيق.").font(Theme.font(TextSize.note))
                }
                Section {
                    Toggle("اعرض اللي يشتغل على شاشة القفل", isOn: $live).onChange(of: live) { _, v in TVActivityCenter.set(model.store, "on", v) }
                    if live { Toggle("مع عنوانه", isOn: $liveTitle).onChange(of: liveTitle) { _, v in TVActivityCenter.set(model.store, "title", v) } }
                } footer: {
                    Text("يبدأ لما تفتح التطبيق والتلفزيون شغّال. ما يتحدث والتطبيق مقفل، فلو وقفت من ريموت التلفزيون ما يدري لين تفتحه.").font(Theme.font(TextSize.note))
                }
            }
            Section {
                step(1, "افتح «المفضلة TV» على التلفزيون، وروح لـ«ربط الجوال».")
                step(2, "اضغط «صوّر رمز التلفزيون» تحت ووجّه الكاميرا على الرمز.")
                step(3, "خلاص، كل ما فتحت التطبيق والتلفزيون شغال على نفس الواي فاي، يتزامنون لحالهم.")
            } header: { Text(sync.pairs.isEmpty ? "كيف تربط" : "ربط تلفزيون ثاني") } footer: {
                Text("الاتصال مباشر بين جوالك والتلفزيون داخل البيت ومشفّر، بدون سيرفر ولا حساب.").font(Theme.font(TextSize.note))
            }
            Section {
                Button { startScan() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.onPrimary)
                            .frame(width: 44, height: 44).background(Theme.primary, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("صوّر رمز التلفزيون").font(Theme.font(TextSize.body, .semibold))
                            Text(sync.pairs.isEmpty ? "أول مرة بس" : "لربط تلفزيون ثاني أو تجديد الربط").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if pairing { ProgressView() }
                    }
                }
                .buttonStyle(PressScale())
                .disabled(pairing)
                if camDenied {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("الكاميرا مقفلة على «المفضلة». افتحها من الإعدادات عشان تصوّر الرمز.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                        Button {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        } label: { Label("افتح الإعدادات", systemImage: "gearshape") }.font(Theme.font(TextSize.body, .semibold))
                    }
                }
                if let pairMsg { Text(pairMsg).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            }
            if sync.pairs.isEmpty {
                Section {
                    EmptyStateView(icon: "tv", title: "ما فيه تلفزيون مربوط", message: "صوّر الرمز اللي يطلع في «المفضلة TV» وتنتقل مكتبتك وقائمة «للمشاهدة» وسجل المشاهدة للتلفزيون.")
                        .frame(minHeight: 220)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .pageTitle("ربط التلفزيون")
        .onAppear { live = TVActivityCenter.on(model.store); liveTitle = TVActivityCenter.showsTitle(model.store) }
        // يطلّع سؤال «الشبكة المحلية» قبل التصوير، عشان أول مزامنة بعد الربط ما تفشل بسببه
        .onAppear { TVWire.primeLocalNetwork() }
        .fullScreenCover(isPresented: $scanning) {
            TVScanSheet { code in
                scanning = false
                Task { await pair(code) }
            } onCancel: { scanning = false }
        }
        .confirmationDialog("إلغاء ربط «\(confirmUnpair?.name ?? "")»؟", isPresented: Binding(get: { confirmUnpair != nil }, set: { if !$0 { confirmUnpair = nil } }), titleVisibility: .visible) {
            Button("إلغاء الربط", role: .destructive) {
                if let p = confirmUnpair { sync.unpair(id: p.id); Haptic.success() }
                confirmUnpair = nil
            }
        } message: {
            Text("ما ينمسح شي من جوالك. التلفزيون يبقى فيه آخر نسخة لين تمسحها منه.")
        }
    }

    private func control(_ key: String, _ play: Bool) {
        Task {
            let sent = await sync.controlCurrent(key, play: play)
            remoteMessage = sent ? "أرسلنا الطلب للتلفزيون" : sync.lastPlayError
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(Theme.font(13, .bold)).foregroundStyle(Theme.muted)
                .frame(width: 24, height: 24)
            Text(text).font(Theme.font(14)).lineSpacing(3)
        }
    }

    private func row(_ p: TVPair) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "tv").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.muted)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.name).font(Theme.font(TextSize.body, .semibold)).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(sync.reachable.contains(p.id) ? Theme.ok : Theme.muted).frame(width: 7, height: 7)
                    Text(lastSyncText(p)).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
                Text(sync.transferSummary(p.id)).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            Spacer()
        }
        .swipeActions { Button("إلغاء الربط", role: .destructive) { confirmUnpair = p } }
        .contextMenu {
            Button { Task { await sync.syncNow() } } label: { Label("زامن الحين", systemImage: "arrow.triangle.2.circlepath") }
            Button(role: .destructive) { confirmUnpair = p } label: { Label("إلغاء الربط", systemImage: "xmark.circle") }
        }
    }

    private func lastSyncText(_ p: TVPair) -> String {
        guard p.lastSync > 0 else { return "ما تزامن بعد" }
        let d = Date(timeIntervalSince1970: p.lastSync)
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ar")
        f.unitsStyle = .full
        return "آخر مزامنة " + f.localizedString(for: d, relativeTo: Date())
    }

    @ViewBuilder private var statusRow: some View {
        let st = sync.status
        HStack(spacing: 10) {
            switch st.phase {
            case .syncing: ProgressView()
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
            case .error: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.rose)
            case .idle: Image(systemName: "pause.circle").foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(st.message.isEmpty ? "جاهز" : st.message).font(Theme.font(13.5)).lineLimit(3)
                if st.photosTotal > 0 {
                    ProgressView(value: Double(st.photosDone), total: Double(max(1, st.photosTotal))).tint(Theme.gold)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
    }

    private func startScan() {
        pairMsg = nil
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            camDenied = false; scanning = true
        case .notDetermined:
            Task {
                let ok = await AVCaptureDevice.requestAccess(for: .video)
                camDenied = !ok
                if ok { scanning = true }
            }
        default:
            camDenied = true
        }
    }

    private func pair(_ code: String) async {
        pairing = true; defer { pairing = false }
        do {
            try await sync.pair(from: code)
            Haptic.success()
            pairMsg = sync.status.phase == .done ? "انربط التلفزيون وتزامن ✓" : "انربط التلفزيون ✓ — " + sync.status.message
        } catch {
            Haptic.warn()
            pairMsg = error.localizedDescription
        }
    }
}

// MARK: - ماسح الرمز

private struct TVScanSheet: View {
    let onCode: (String) -> Void
    let onCancel: () -> Void
    var body: some View {
        ZStack {
            QRScannerView(onCode: onCode).ignoresSafeArea()
            VStack {
                HStack {
                    Spacer()
                    GlassButton(icon: "xmark", label: "إغلاق") { onCancel() }
                }
                .padding()
                Spacer()
                RoundedRectangle(cornerRadius: 22).stroke(Theme.gold, lineWidth: 3)
                    .frame(width: 240, height: 240)
                Spacer()
                Text("وجّه الكاميرا على الرمز اللي في شاشة التلفزيون").font(Theme.font(TextSize.body, .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10).background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 40)
            }
        }
        .background(Color.black)
    }
}

struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    func makeUIViewController(context: Context) -> QRScannerController {
        let c = QRScannerController()
        c.onCode = onCode
        return c
    }
    func updateUIViewController(_ vc: QRScannerController, context: Context) { vc.onCode = onCode }
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var fired = false
    private let sessionQueue = DispatchQueue(label: "favorites.qrscan")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let dev = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else { return }
        session.beginConfiguration()
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        if session.canAddOutput(out) {
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            if out.availableMetadataObjectTypes.contains(.qr) { out.metadataObjectTypes = [.qr] }
        }
        session.commitConfiguration()
        let pl = AVCaptureVideoPreviewLayer(session: session)
        pl.videoGravity = .resizeAspectFill
        view.layer.addSublayer(pl)
        preview = pl
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let s = session
        sessionQueue.async { if !s.isRunning { s.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let s = session
        sessionQueue.async { if s.isRunning { s.stopRunning() } }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first, !code.isEmpty else { return }
        // المندوب على الطابور الرئيسي (setMetadataObjectsDelegate queue: .main)
        MainActor.assumeIsolated { self.found(code) }
    }

    private func found(_ code: String) {
        guard !fired else { return }
        fired = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let s = session
        sessionQueue.async { if s.isRunning { s.stopRunning() } }
        onCode?(code)
    }
}
