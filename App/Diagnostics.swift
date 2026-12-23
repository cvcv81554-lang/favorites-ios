import SwiftUI
import MetricKit
import FavCore

// «الأداء والأعطال» — على جهازك فقط، بلا خدمات خارجية:
// • MetricKit من Apple: تقارير الانهيار والتجمّد واستهلاك المعالج تصل (عادة في اليوم التالي) وتُحفظ هنا.
// • مراقب تجمّد فوري: إن توقفت الواجهة أكثر من ثانية يُسجَّل كم توقفت وفي أي شاشة.
// • زمن فتح التطبيق، وآخر الشاشات التي فُتحت (للسياق).
// السجل في Documents/Diagnostics/log.json — يمكن مشاركته من الشاشة نفسها.

struct DiagEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    let at: Date
    /// crash | hang | freeze | cpu | disk | launch | info
    let kind: String
    let title: String
    var detail: String = ""
    var ms: Int = 0
    var screen: String = ""
}

final class DiagLog: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = DiagLog()
    private let q = DispatchQueue(label: "diag.log")
    private var entries: [DiagEntry] = []
    private var loaded = false
    /// آخر الشاشات (للسياق في كل تسجيل).
    private(set) var trail: [String] = []
    private var lastScreen = ""

    static var file: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("log.json")
    }

    func start() {
        MXMetricManager.shared.add(self)
        // تقارير سابقة لم تُعالج بعد
        didReceive(MXMetricManager.shared.pastDiagnosticPayloads)
        startWatchdog()
    }

    // MARK: السجل
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let d = try? Data(contentsOf: Self.file), let l = try? JSONDecoder().decode([DiagEntry].self, from: d) { entries = l }
    }
    func add(_ e: DiagEntry) {
        q.async {
            self.loadIfNeeded()
            var e = e; if e.screen.isEmpty { e.screen = self.lastScreen }
            self.entries.insert(e, at: 0)
            if self.entries.count > 300 { self.entries.removeLast(self.entries.count - 300) }
            if let d = try? JSONEncoder().encode(self.entries) { try? d.write(to: Self.file, options: .atomic) }
        }
    }
    func info(_ t: String) { add(DiagEntry(at: Date(), kind: "info", title: t)) }
    func all() -> [DiagEntry] { q.sync { loadIfNeeded(); return entries } }
    func clear() { q.sync { entries = []; try? FileManager.default.removeItem(at: Self.file) } }

    /// شاشة فُتحت (من وجهات التنقل).
    static func screen(_ name: String) {
        shared.q.async {
            shared.lastScreen = name
            shared.trail.append(name); if shared.trail.count > 8 { shared.trail.removeFirst() }
        }
    }

    // MARK: MetricKit
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            let at = p.timeStampEnd
            for c in p.crashDiagnostics ?? [] {
                let why = [c.exceptionType.map { "استثناء \($0)" }, c.signal.map { "إشارة \($0)" }, c.terminationReason].compactMap { $0 }.joined(separator: "، ")
                add(DiagEntry(at: at, kind: "crash", title: "انهيار", detail: why + "\n" + topFrames(c.callStackTree), screen: "—"))
            }
            for h in p.hangDiagnostics ?? [] {
                let ms = Int(h.hangDuration.converted(to: .milliseconds).value)
                add(DiagEntry(at: at, kind: "hang", title: "تجمّد (تقرير Apple)", detail: topFrames(h.callStackTree), ms: ms, screen: "—"))
            }
            for c in p.cpuExceptionDiagnostics ?? [] {
                add(DiagEntry(at: at, kind: "cpu", title: "استهلاك معالج مرتفع", detail: "\(c.totalCPUTime) خلال \(c.totalSampledTime)\n" + topFrames(c.callStackTree), screen: "—"))
            }
            for d in p.diskWriteExceptionDiagnostics ?? [] {
                add(DiagEntry(at: at, kind: "disk", title: "كتابة كثيرة على التخزين", detail: "\(d.totalWritesCaused)\n" + topFrames(d.callStackTree), screen: "—"))
            }
        }
    }
    /// أهم إطارات المكدس (أسماء الصور/الرموز) — مختصرة للقراءة.
    private func topFrames(_ tree: MXCallStackTree) -> String {
        guard let j = try? JSONSerialization.jsonObject(with: tree.jsonRepresentation()) as? [String: Any] else { return "" }
        var out: [String] = []
        func walk(_ f: [String: Any], depth: Int) {
            guard out.count < 12, depth < 40 else { return }
            let img = f["binaryName"] as? String ?? "?"
            let off = f["offsetIntoBinaryTextSegment"].map { "\($0)" } ?? ""
            out.append("\(img) +\(off)")
            if let subs = f["subFrames"] as? [[String: Any]], let first = subs.first { walk(first, depth: depth + 1) }
        }
        if let stacks = j["callStacks"] as? [[String: Any]],
           let main = stacks.first(where: { ($0["threadAttributed"] as? Bool) == true }) ?? stacks.first,
           let roots = main["callStackRootFrames"] as? [[String: Any]], let r = roots.first { walk(r, depth: 0) }
        return out.joined(separator: "\n")
    }

    // MARK: مراقب التجمّد الفوري
    /// التطبيق في المقدمة؟ (يُحدَّث من الخيط الرئيسي) — لا نقيس وهو معلّق في الخلفية.
    private let active = NSLock()
    private var isActive = true
    private func setActive(_ v: Bool) { active.lock(); isActive = v; active.unlock() }
    private func getActive() -> Bool { active.lock(); defer { active.unlock() }; return isActive }

    private func startWatchdog() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.setActive(true) }
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.setActive(false) }
        let t = Thread { [weak self] in
            while true {
                Thread.sleep(forTimeInterval: 2)
                guard let self, self.getActive() else { continue }
                let sem = DispatchSemaphore(value: 0)
                let t0 = Date()
                DispatchQueue.main.async { sem.signal() }
                if sem.wait(timeout: .now() + 1.0) == .timedOut {
                    sem.wait()   // ننتظر حتى تعود الواجهة لنعرف المدة كاملة
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    // أطول من 30 ث غالبًا تعليق من النظام (خلفية)، لا تجمّد حقيقي
                    if ms >= 1000 && ms < 30_000 && self.getActive() {
                        self.add(DiagEntry(at: t0, kind: "freeze", title: "الواجهة توقفت \(String(format: "%.1f", Double(ms) / 1000)) ث", ms: ms))
                    }
                }
            }
        }
        t.name = "diag.watchdog"; t.qualityOfService = .utility
        t.start()
    }

    // MARK: زمن الفتح
    /// من بدء العملية حتى أول ظهور للواجهة.
    static func markLaunch() {
        var kp = kinfo_proc(); var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &kp, &size, nil, 0) == 0 else { return }
        let st = kp.kp_proc.p_un.__p_starttime
        let start = Double(st.tv_sec) + Double(st.tv_usec) / 1e6
        let ms = Int((Date().timeIntervalSince1970 - start) * 1000)
        guard ms > 0, ms < 120_000 else { return }
        shared.add(DiagEntry(at: Date(), kind: "launch", title: "فتح التطبيق", ms: ms, screen: "الرئيسية"))
    }
}

/// «الأداء والأعطال»: ملخص + السجل + مشاركة.
struct DiagnosticsView: View {
    @State private var entries: [DiagEntry] = []
    @State private var filter = "all"
    @State private var confirmClear = false

    var shown: [DiagEntry] { filter == "all" ? entries : entries.filter { filter == "problems" ? $0.kind != "launch" && $0.kind != "info" : $0.kind == filter } }
    var week: [DiagEntry] { entries.filter { $0.at > Date().addingTimeInterval(-7 * 86400) } }

    var body: some View {
        FormList {
            Section {
                HStack(spacing: 8) {
                    tile("\(week.filter { $0.kind == "crash" }.count)", "انهيار", week.contains { $0.kind == "crash" } ? Theme.rose : Theme.ok)
                    tile("\(week.filter { $0.kind == "freeze" || $0.kind == "hang" }.count)", "تجمّد", week.contains { $0.kind == "freeze" || $0.kind == "hang" } ? Theme.gold : Theme.ok)
                    tile(launchText, "متوسط الفتح", Theme.gold)
                }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            } footer: { Text("آخر 7 أيام. على جهازك فقط — لا يُرسل شيء لأي جهة. تقارير Apple (MetricKit) تصل عادة بعد يوم.") }
            if let worst = week.filter({ $0.kind == "freeze" || $0.kind == "hang" }).max(by: { $0.ms < $1.ms }) {
                Section("أطول تجمّد هذا الأسبوع") { row(worst) }
            }
            Section {
                Picker("النوع", selection: $filter) {
                    Text("الكل").tag("all"); Text("المشاكل").tag("problems"); Text("الانهيار").tag("crash"); Text("التجمّد").tag("freeze"); Text("الفتح").tag("launch")
                }.pickerStyle(.segmented)
                if shown.isEmpty { Text("لا شيء مسجّل").foregroundStyle(Theme.muted) }
                ForEach(shown.prefix(150)) { row($0) }
            }
        }
        .navigationTitle("الأداء والأعطال")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ShareLink(item: DiagLog.file) { Label("مشاركة السجل", systemImage: "square.and.arrow.up") }
                    Button("مسح السجل", role: .destructive) { confirmClear = true }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .confirmationDialog("مسح كل السجل؟", isPresented: $confirmClear) { Button("مسح", role: .destructive) { DiagLog.shared.clear(); entries = [] } }
        .onAppear { entries = DiagLog.shared.all() }
    }

    var launchText: String {
        let l = entries.filter { $0.kind == "launch" }.prefix(10).map(\.ms)
        return l.isEmpty ? "—" : String(format: "%.1f ث", Double(l.reduce(0, +)) / Double(l.count) / 1000)
    }
    func tile(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(spacing: 2) { Text(v).font(Theme.font(22, .bold)).foregroundStyle(c); Text(l).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            .frame(maxWidth: .infinity).padding(.vertical, 12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    func row(_ e: DiagEntry) -> some View {
        let icon: (String, Color) = switch e.kind {
        case "crash": ("xmark.octagon.fill", Theme.rose)
        case "hang", "freeze": ("hourglass", Theme.gold)
        case "launch": ("bolt.fill", Theme.ok)
        default: ("info.circle", Theme.muted)
        }
        return DisclosureGroup {
            if !e.detail.isEmpty { Text(e.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted).textSelection(.enabled) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon.0).foregroundStyle(icon.1).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.kind == "launch" ? "فتح التطبيق، \(String(format: "%.1f", Double(e.ms) / 1000)) ث" : e.title).font(Theme.font(TextSize.body, .semibold))
                    Text([e.at.formatted(date: .abbreviated, time: .shortened), e.screen].filter { !$0.isEmpty && $0 != "—" }.joined(separator: "، "))
                        .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}
