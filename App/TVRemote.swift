import SwiftUI
import FavCore

// الجوال ريموت كامل للتلفزيون (`POST /v1/remote`، docs/PLAN-NEXT.md). ما يطلع إلا لتلفزيون قال إنه يدعمه.

extension TVSync {
    /// رد التلفزيون على أمر: [why] nil = تنفّذ. [note] شي نقوله حتى وهو متنفّذ.
    struct RemoteReply { var why: String?; var note = "" }

    /// nil = وصل وتنفّذ، وإلا سبب للمستخدم.
    func remote(_ c: TVRemoteCommand, to pair: TVPair? = nil) async -> String? { await remoteReply(c, to: pair).why }

    func remoteReply(_ c: TVRemoteCommand, to pair: TVPair? = nil) async -> RemoteReply {
        guard !DemoData.enabled, let p = pair ?? remotePair, let body = try? c.json.encoded() else { return RemoteReply(why: Self.openTVMessage) }
        func send(_ ep: TVWire.Endpoint) async throws -> TVPlayIn { try JSONDecoder().decode(TVPlayIn.self, from: await TVWire.post(p, ep, "/v1/remote", body, timeout: 4)) }
        do {
            let r: TVPlayIn
            do {
                guard let ep = endpoint(p) else { throw TVSyncError.notFound }
                r = try await send(ep)
            } catch let e as URLError where e.code != .cancelled {
                guard let ep = await findAgain(p) else { return RemoteReply(why: Self.openTVMessage) }
                r = try await send(ep)
            }
            if r.ok {
                guard c == .lock else { return RemoteReply() }
                return RemoteReply(note: r.reason == "noPin" ? "وقّفته وعتّمت الشاشة، بس التلفزيون ما عليه رمز. حطه من إعدادات التلفزيون عشان ينقفل فعلًا." : "انقفل التلفزيون")
            }
            return RemoteReply(why: Self.refusal(r.reason, c))
        } catch {
            if let t = error as? TVSyncError {
                if case .http(404) = t { dropRemote(p.id); return RemoteReply(why: "حدّث «المفضلة TV» عشان يشتغل الريموت") }
                if case .unauthorized = t { return RemoteReply(why: t.errorDescription) }
            }
            return RemoteReply(why: Self.openTVMessage)
        }
    }
    private static func refusal(_ reason: String, _ c: TVRemoteCommand) -> String {
        switch reason {
        case "locked": return "افتح القفل على التلفزيون أول"
        case "background": return openTVMessage
        default:
            if case .text = c { return "افتح خانة كتابة على التلفزيون أول" }
            return c == .lock ? "ما قدرت أقفل التلفزيون، جرّب مرة ثانية" : "ما ينفع هنا"
        }
    }
    func canLock(_ p: TVPair) -> Bool { feats[p.id]?.contains("lock") == true }
}

/// الأوامر بالترتيب، وحدة ورا وحدة. لو التلفزيون أبطأ من الأصابع ننسى الحركات القديمة بدل ما يكمل يتحرك بعد ما توقف.
@MainActor @Observable final class RemoteSender {
    private(set) var error = ""
    /// رسالة مو خطأ («انقفل التلفزيون»).
    private(set) var note = ""
    private(set) var sending = false
    @ObservationIgnored private var queue: [TVRemoteCommand] = []

    func send(_ c: TVRemoteCommand) {
        if case .seek = c { queue.removeAll { if case .seek = $0 { true } else { false } } }
        queue.append(c)
        if queue.count > 5 { queue.removeFirst(queue.count - 5) }
        guard !sending else { return }
        sending = true
        Task {
            while !queue.isEmpty {
                let next = queue.removeFirst()
                let r = await TVSync.shared.remoteReply(next)
                error = r.why ?? ""; note = r.note
                if !r.note.isEmpty { Haptic.success() }
                if r.why != nil { queue.removeAll(); Haptic.warn() } else { applied(next) }
            }
            sending = false
        }
    }
    private func applied(_ c: TVRemoteCommand) {
        switch c {
        case .seek(let s): TVSync.shared.adjustNowPlaying { $0.pos = s }
        case .blackout(let on): TVSync.shared.adjustNowPlaying { $0.blackout = on; if on { $0.playing = false } }
        case .lock: TVSync.shared.adjustNowPlaying { $0.playing = false; $0.blackout = true }
        case .key(.playPause): TVSync.shared.adjustNowPlaying { $0.playing.toggle() }
        default: break
        }
    }
}

struct TVRemoteView: View {
    @State private var tv = TVSync.shared
    @State private var out = RemoteSender()
    @State private var typing = false
    @State private var text = ""
    @FocusState private var field: Bool
    @State private var lockNote = false

    var body: some View {
        Group {
            if tv.pairs.isEmpty {
                EmptyStateView(icon: "tv", title: "ما فيه تلفزيون مربوط", message: "اربطه مرة من «ربط التلفزيون»، وبعدها جوالك يصير ريموت له.")
            } else if let p = tv.remotePair {
                ScrollView { content(p).padding(Space.l) }.scrollBounceBehavior(.basedOnSize)
            } else {
                EmptyStateView(icon: "appletvremote.gen4", title: "ما لقينا التلفزيون", message: "افتح «المفضلة TV» على نفس الواي فاي. وإذا هو مفتوح، حدّثه لآخر نسخة.", actionTitle: "دوّر عليه") { tv.resync() }
            }
        }
        .background(Theme.bg)
        .navigationTitle("الريموت").navigationBarTitleDisplayMode(.inline)
        .onAppear { if tv.remotePair == nil { tv.resync() } }
        .alert("حدّث «المفضلة TV»", isPresented: $lockNote) { Button("تمام", role: .cancel) {} } message: { Text("القفل من الجوال يحتاج آخر نسخة من تطبيق التلفزيون.") }
    }

    private func content(_ p: TVPair) -> some View {
        VStack(spacing: Space.xl) {
            VStack(spacing: Space.xs) {
                Text(p.name).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                if !out.error.isEmpty { Text(out.error).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.rose).multilineTextAlignment(.center) }
                else if !out.note.isEmpty { Text(out.note).font(Theme.font(TextSize.note, .semibold)).foregroundStyle(Theme.ok).multilineTextAlignment(.center) }
            }
            if let np = tv.tvNowPlaying, tv.nowPlayingPair?.id == p.id { NowPlayingControls(np: np, received: tv.nowPlayingReceived, out: out) }
            RemotePad(out: out)
            HStack(spacing: Space.m) {
                key("رجوع", "arrow.uturn.backward", .back)
                key("الرئيسية", "house", .home)
                key("القائمة", "line.3.horizontal", .menu)
                Button { Haptic.tap(); typing.toggle(); field = typing } label: { RemoteKeyFace(text: "كيبورد", icon: "keyboard", on: typing) }.buttonStyle(PressScale())
            }
            Button { Haptic.tap(); if tv.canLock(p) { out.send(.lock) } else { lockNote = true } } label: { RemoteKeyFace(text: "اقفل التلفزيون", icon: "lock.fill") }
                .buttonStyle(PressScale()).accessibilityHint("يوقف الفيديو ويعتّم الشاشة ويطلب الرمز")
            if typing {
                HStack(spacing: Space.s) {
                    TextField("اكتب للتلفزيون", text: $text).focused($field).submitLabel(.send).onSubmit(sendText).autocorrectionDisabled()
                        .padding(.horizontal, Space.m).frame(minHeight: 44).background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
                    Button("أرسل", action: sendText).font(Theme.font(TextSize.body, .semibold)).frame(minHeight: 44).disabled(text.isEmpty)
                }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Text("افتح على التلفزيون").font(Theme.font(TextSize.small)).foregroundStyle(Theme.muted)
                HStack(spacing: Space.s) {
                    ForEach(TVRemoteRoute.allCases, id: \.self) { r in
                        Button { Haptic.tap(); out.send(.open(r)) } label: { MenuChip(text: r.title, chevron: false) }.buttonStyle(PressScale())
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func key(_ t: String, _ i: String, _ k: TVRemoteKey) -> some View {
        Button { Haptic.tap(); out.send(.key(k)) } label: { RemoteKeyFace(text: t, icon: i) }.buttonStyle(PressScale())
    }
    private func sendText() { guard !text.isEmpty else { return }; Haptic.tap(); out.send(.text(text)); text = ""; field = true }
}

private struct RemoteKeyFace: View {
    let text: String, icon: String
    var on = false
    var body: some View {
        VStack(spacing: Space.xs) {
            Image(systemName: icon).font(.system(size: 19, weight: .semibold)).frame(height: 24)
            Text(text).font(Theme.font(TextSize.small)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(on ? Theme.onWine : Theme.text)
        .frame(maxWidth: .infinity, minHeight: 62)
        .background(on ? Theme.wine : Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).stroke(Theme.line))
    }
}

/// اسحب للتحرك، اضغط للاختيار، وطوّل الضغط للقائمة. والأسهم على الأطراف لمن يفضّلها.
private struct RemotePad: View {
    let out: RemoteSender
    @State private var pad = SwipePad()
    @State private var held = false
    var body: some View {
        ZStack {
            Circle().fill(Theme.surface).overlay(Circle().stroke(Theme.line))
            VStack { arrow("chevron.up", "فوق", .up); Spacer(); arrow("chevron.down", "تحت", .down) }
            HStack { arrow("chevron.left", "يسار", .left); Spacer(); arrow("chevron.right", "يمين", .right) }
            Text("OK").font(Theme.font(TextSize.title, .bold)).foregroundStyle(Theme.gold)
                .frame(width: 116, height: 116).background(Theme.surface2, in: Circle()).contentShape(Circle())
                .scaleEffect(held ? 0.94 : 1).animation(.snappy(duration: 0.15), value: held)
                .onTapGesture { Haptic.tap(); out.send(.key(.ok)) }
                .onLongPressGesture(minimumDuration: 0.5) { Haptic.success(); out.send(.key(.okLong)) } onPressingChanged: { held = $0 }
                .accessibilityElement().accessibilityLabel("اختيار").accessibilityAddTraits(.isButton)
                .accessibilityAction { out.send(.key(.ok)) }
                .accessibilityAction(named: "ضغطة مطوّلة") { out.send(.key(.okLong)) }
        }
        .frame(maxWidth: 300).aspectRatio(1, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)   // يسار الجوال = يسار التلفزيون
        .contentShape(Circle())
        .highPriorityGesture(DragGesture(minimumDistance: 14)
            .onChanged { v in for k in pad.move(dx: v.translation.width, dy: v.translation.height) { Haptic.select(); out.send(.key(k)) } }
            .onEnded { _ in pad.reset() })
    }
    private func arrow(_ i: String, _ label: String, _ k: TVRemoteKey) -> some View {
        Button { Haptic.select(); out.send(.key(k)) } label: {
            Image(systemName: i).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text).frame(width: 72, height: 72).contentShape(Rectangle())
        }.buttonStyle(PressScale()).buttonRepeatBehavior(.enabled).accessibilityLabel(label)
    }
}

/// اللي يشتغل على التلفزيون: الوقت يمشي هنا بين رد ورد، والسحب يقدّم وقت ما ترفع إصبعك.
private struct NowPlayingControls: View {
    let np: TVNowPlaying
    let received: Date
    let out: RemoteSender
    @State private var drag: Double?
    var body: some View {
        VStack(spacing: Space.m) {
            Text(np.item.title).font(Theme.font(TextSize.body, .semibold)).lineLimit(2).multilineTextAlignment(.center)
            if np.len > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    let now = drag ?? livePosition(pos: np.pos, len: np.len, playing: np.playing, receivedAt: received, now: t.date)
                    VStack(spacing: 0) {
                        Slider(value: Binding(get: { now }, set: { drag = $0 }), in: 0...np.len) { editing in
                            if !editing, let d = drag { Haptic.tap(); out.send(.seek(d)); drag = nil }
                        }
                        .disabled(np.canSeek == false)
                        .accessibilityLabel("الموضع").accessibilityValue(fmtTime(now))
                        HStack { Text(fmtTime(now)); Spacer(); Text(fmtTime(np.len)) }.font(Theme.font(TextSize.small).monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            HStack(spacing: Space.xl) {
                button("moon.fill", np.blackout ? "رجّع الصورة" : "تعتيم", on: np.blackout) { out.send(.blackout(!np.blackout)) }
                button("gobackward", "ارجع شوي") { out.send(.key(.rewind)) }
                button(np.playing ? "pause.fill" : "play.fill", np.playing ? "إيقاف" : "تشغيل", big: true) { out.send(.key(.playPause)) }
                button("goforward", "قدّم شوي") { out.send(.key(.forward)) }
                button("forward.end.fill", "التالي") { out.send(.key(.next)) }
            }.environment(\.layoutDirection, .leftToRight)
        }
        .padding(Space.l).frame(maxWidth: .infinity)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).stroke(Theme.line))
    }
    private func button(_ i: String, _ label: String, big: Bool = false, on: Bool = false, _ f: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); f() } label: {
            Image(systemName: i).font(.system(size: big ? 24 : 18, weight: .semibold)).foregroundStyle(big ? .black : on ? Theme.gold : Theme.text)
                .frame(width: big ? 60 : 44, height: big ? 60 : 44).background(big ? Theme.gold : .clear, in: Circle()).contentShape(Rectangle())
        }.buttonStyle(PressScale()).accessibilityLabel(label)
    }
}
