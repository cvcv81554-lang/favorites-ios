import ActivityKit
import AppIntents
import Foundation

// النشاط المباشر «يشتغل على التلفزيون»: الشكل المشترك بين التطبيق والويدجت. العرض في Widget/TVLiveWidget.swift والتشغيل في App/TVActivityCenter.swift.
// بلا إشعارات سيرفر: ما يتحدث والتطبيق مقفل، فالعدّاد يمشي لحاله على الجهاز، وبعد `staleDate` نقول صراحة إنه آخر ما نعرفه.

struct TVActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// فاضي = العنوان مخفي (الافتراضي).
        var title = ""
        var playing = true
        var blackout = false
        /// ثواني وقت [at].
        var pos: Double = 0
        var len: Double = 0
        var at = Date()

        /// مدى العدّاد وهو شغّال: من بداية الفيديو لنهايته بوقت الساعة.
        var span: ClosedRange<Date>? {
            guard playing, len > 0, pos < len else { return nil }
            let start = at.addingTimeInterval(-pos)
            return start...start.addingTimeInterval(len)
        }
        var fraction: Double { len > 0 ? min(1, max(0, pos / len)) : 0 }
    }
    var tvId: String
    var tvName: String
    var itemKey: String
    /// «تعتيم» يحتاج تلفزيون فيه الريموت.
    var canBlackout: Bool
    /// nil = نشاط بدا قبل هالنسخة.
    var canLock: Bool?
}

enum TVActivityAction: String { case pause, resume, blackout, light, lock }

/// أزرار النشاط: تشتغل داخل التطبيق نفسه (iOS يصحّيه في الخلفية). مخفية من «الاختصارات».
struct TVActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "تحكم بالتلفزيون"
    static let isDiscoverable = false
    @Parameter(title: "action") var action: String
    init() {}
    init(_ a: TVActivityAction) { action = a.rawValue }
    @MainActor func perform() async throws -> some IntentResult {
        if let a = TVActivityAction(rawValue: action) { await TVActivityActions.run?(a) }
        return .result()
    }
}

enum TVActivityActions {
    /// يحطه التطبيق وقت الإطلاق. في الويدجت يبقى nil (الأزرار ما تنفّذ هناك).
    @MainActor static var run: ((TVActivityAction) async -> Void)?
}
