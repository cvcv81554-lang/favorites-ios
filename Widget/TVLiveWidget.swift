import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private let gold = Color(red: 0.83, green: 0.69, blue: 0.42)
private let wine = Color(red: 0.08, green: 0.04, blue: 0.06)

/// «يشتغل على التلفزيون» على شاشة القفل والجزيرة.
struct TVLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TVActivityAttributes.self) { c in
            LockView(a: c.attributes, s: c.state, stale: c.isStale)
                .environment(\.layoutDirection, .rightToLeft)
                .activityBackgroundTint(wine)
                .activitySystemActionForegroundColor(gold)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: "tv").font(.title3).foregroundStyle(gold) }
                DynamicIslandExpandedRegion(.trailing) { Clock(s: c.state, stale: c.isStale).font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                DynamicIslandExpandedRegion(.center) { Text(heading(c.state, c.isStale)).font(.subheadline.weight(.semibold)).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) { Line(s: c.state, stale: c.isStale); Controls(a: c.attributes, s: c.state) }.environment(\.layoutDirection, .rightToLeft)
                }
            } compactLeading: {
                Image(systemName: c.state.playing && !c.isStale ? "tv" : "pause.fill").foregroundStyle(gold)
            } compactTrailing: {
                Clock(s: c.state, stale: c.isStale).font(.caption2.monospacedDigit()).frame(maxWidth: 48)
            } minimal: {
                Image(systemName: "tv").foregroundStyle(gold)
            }
            .keylineTint(gold)
        }
    }
}

private func heading(_ s: TVActivityAttributes.ContentState, _ stale: Bool) -> String {
    if stale { return "كان يشتغل على التلفزيون" }
    if !s.title.isEmpty { return s.title }
    return s.blackout ? "التلفزيون معتّم" : s.playing ? "يشتغل على التلفزيون" : "موقّف على التلفزيون"
}

private struct LockView: View {
    let a: TVActivityAttributes, s: TVActivityAttributes.ContentState, stale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(heading(s, stale), systemImage: "tv").font(.headline).foregroundStyle(.white).lineLimit(1)
                Spacer()
                Clock(s: s, stale: stale).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
            }
            Line(s: s, stale: stale)
            if stale { Text("ما نقدر نتابع والتطبيق مقفل. افتحه عشان يتحدث.").font(.caption).foregroundStyle(.white.opacity(0.7)) }
            Controls(a: a, s: s)
        }
        .padding(16)
    }
}

/// العدّاد يمشي لحاله وهو شغّال؛ موقّف أو قديم = رقم ثابت.
private struct Clock: View {
    let s: TVActivityAttributes.ContentState, stale: Bool
    var body: some View {
        if let r = s.span, !stale { Text(timerInterval: r, countsDown: false).multilineTextAlignment(.trailing) }
        else { Text(Duration.seconds(s.pos).formatted(.time(pattern: s.pos >= 3600 ? .hourMinuteSecond : .minuteSecond))) }
    }
}

private struct Line: View {
    let s: TVActivityAttributes.ContentState, stale: Bool
    var body: some View {
        Group {
            if let r = s.span, !stale { ProgressView(timerInterval: r, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }) }
            else if s.len > 0 { ProgressView(value: s.fraction) }
        }
        .tint(gold).environment(\.layoutDirection, .leftToRight)
    }
}

private struct Controls: View {
    let a: TVActivityAttributes, s: TVActivityAttributes.ContentState
    var body: some View {
        HStack(spacing: 12) {
            Button(intent: TVActivityIntent(s.playing ? .pause : .resume)) { face(s.playing ? "إيقاف" : "تشغيل", s.playing ? "pause.fill" : "play.fill") }
            if a.canBlackout { Button(intent: TVActivityIntent(s.blackout ? .light : .blackout)) { face(s.blackout ? "رجّع الصورة" : "تعتيم", s.blackout ? "sun.max.fill" : "moon.fill") } }
            if a.canLock == true {
                Button(intent: TVActivityIntent(.lock)) {
                    Image(systemName: "lock.fill").font(.subheadline.weight(.semibold)).foregroundStyle(gold).frame(width: 52).frame(minHeight: 40).background(.white.opacity(0.1), in: Capsule())
                }.accessibilityLabel("اقفل التلفزيون")
            }
        }
        .buttonStyle(.plain)
    }
    private func face(_ t: String, _ i: String) -> some View {
        Label(t, systemImage: i).font(.subheadline.weight(.semibold)).foregroundStyle(gold)
            .frame(maxWidth: .infinity, minHeight: 40).background(.white.opacity(0.1), in: Capsule())
    }
}
