import SwiftUI
import FavCore

// نقطة وحدة في التطبيق لتغيير تقييم ممثلة: تحسب (FavCore.rate)، تحفظ، تسجّل في السجل، وتقفل توقّع «الذكاء».
// كل الأماكن (النجوم فوق، قائمة الضغط المطوّل، الجلسات، التعديل، التقييم الجماعي، التلفزيون) تمشي من هنا.
extension AppModel {
    /// يرجع السجل الجديد لو تغيّر وانحفظ.
    @discardableResult
    func applyRating(_ p: Performer, _ ch: RatingChange, source: RatingSource, now: Int64 = nowMs()) -> Performer? {
        let cur = performer(p.id) ?? p
        let n = rate(cur, ch, source: source, now: now)
        guard n != cur, save(n, by: source == .tv ? .tv : source == .undo ? .undo : .me) else { return nil }
        resolvePrediction(n)
        return n
    }

    /// تقييم جماعي (مكتبة): سطر سجل لكل ممثلة.
    func applyRatingBatch(_ ids: [String], rating: Double) {
        let now = nowMs()
        let out = ids.compactMap { performer($0) }.map { rate($0, RatingChange(rating: rating), source: .batch, now: now) }
        if save(out) { out.forEach(resolvePrediction) }
    }

    /// تراجع عن آخر تعديل في التقييم.
    @discardableResult
    func undoLastRating(_ id: String) -> Bool {
        guard let p = performer(id), let n = undoRating(p) else { return false }
        return save(n, by: .undo)
    }

    /// استعادة لقطة من السجل.
    @discardableResult
    func restoreRatingEntry(_ id: String, _ e: RatingEntry) -> Bool {
        guard let p = performer(id) else { return false }
        return save(restoreRating(p, e), by: .restore)
    }

    private func resolvePrediction(_ p: Performer) {
        guard p.rating > 0 else { return }
        var log = PredictionLog(json: store.kv("intel_pred"))
        log.resolve(p.id, actual: p.rating)
        try? store.setKV("intel_pred", log.json)
    }
}
