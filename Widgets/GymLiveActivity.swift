import ActivityKit
import SwiftUI
import WidgetKit

/// The gym session's Live Activity, design "A · Ring": the sets of the exercise as a segmented ring,
/// the rest as a ring that empties, mint as the only accent on the island's black.
struct GymLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GymActivityAttributes.self) { context in
            let m = IslandModel(context)
            GymLockScreenView(m: m)
                .environment(\.colorScheme, .dark)
                .activityBackgroundTint(Color.black.opacity(0.82))
                .activitySystemActionForegroundColor(Island.accent)
                .widgetURL(GymActivityLink.url(for: context.attributes.sessionID))
        } dynamicIsland: { context in
            let m = IslandModel(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { ExpandedTopLeading(m: m) }
                DynamicIslandExpandedRegion(.trailing) { ExpandedTopTrailing(m: m) }
                DynamicIslandExpandedRegion(.bottom) { ExpandedBody(m: m).padding(.top, 6) }
            } compactLeading: {
                PhaseGlyph(m: m, size: 24, lineWidth: 3.2, iconSize: 11)
            } compactTrailing: {
                HiddenWhenLimitedInWidth { CompactTrailing(m: m) }
            } minimal: {
                PhaseGlyph(m: m, size: 26, lineWidth: 3, iconSize: 11)
            }
            .keylineTint(Island.accent)
            .widgetURL(GymActivityLink.url(for: context.attributes.sessionID))
        }
    }
}

// MARK: - What to show

enum Island {
    static let accent = Palette.mint
    static let secondary = Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.62)
    static let track = Color.white.opacity(0.16)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// The content resolved for drawing. A rest whose end has passed without an update (the app is
/// suspended) is drawn as "Go" for the next set, and a "Go" that went stale as the plain set.
struct IslandModel {
    typealias State = GymActivityAttributes.ContentState
    enum Shown: Hashable { case working, resting, go, finished }

    var shown: Shown
    /// Working and go: the set to do now (nil when every set is done). Resting: the set just done.
    var set: State.SetInfo?
    var next: State.SetInfo?
    var rest: State.Rest?
    var summary: State.Summary?
    var sessionStart: Date
    var sessionID: UUID
    var routine: String

    init(_ context: ActivityViewContext<GymActivityAttributes>) {
        let s = context.state
        sessionStart = s.sessionStart
        sessionID = context.attributes.sessionID
        routine = context.attributes.routineName
        rest = s.rest
        next = s.next
        summary = s.summary
        switch s.phase {
        case .resting where context.isStale && s.next != nil:
            shown = .go
            set = s.next
        case .resting:
            shown = .resting
            set = s.current
        case .go:
            shown = context.isStale ? .working : .go
            set = s.current
        case .working:
            shown = .working
            set = s.current
        case .finished:
            shown = .finished
            set = nil
        }
    }

    /// "Set 3 of 4 · 10 × 80 kg", or the next exercise after the rest between exercises.
    var nextLabel: String {
        guard let next else { return L("Last: finish workout") }
        let what = rest?.kind == .betweenExercises ? next.exercise : L("Set %@ of %@", "\(next.number)", "\(next.count)")
        return "\(what) · \(next.target)"
    }
}

// MARK: - Compact and minimal

/// The leading element of the compact island, and the whole minimal one: the set ring, the rest ring,
/// the "Go" disc or the summary check.
struct PhaseGlyph: View {
    var m: IslandModel
    var size: CGFloat
    var lineWidth: CGFloat
    var iconSize: CGFloat
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Group {
            switch m.shown {
            case .working:
                if let set = m.set {
                    SetRing(done: set.done, current: set.index, size: size, lineWidth: lineWidth, gap: 3, iconSize: iconSize)
                } else {
                    CheckRing(size: size, lineWidth: lineWidth, iconSize: iconSize + 1)
                }
            case .resting:
                if let rest = m.rest { RestRing(rest: rest, size: size) }
            case .go:
                GoDisc(size: size, arrowSize: size * 0.56)
            case .finished:
                CheckRing(size: size, lineWidth: lineWidth, iconSize: iconSize + 1)
            }
        }
        .id(m.shown)
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
        .transaction { if dimmed { $0.disablesAnimations = true } }
    }
}

struct CompactTrailing: View {
    var m: IslandModel

    var body: some View {
        Group {
            switch m.shown {
            case .working:
                if let set = m.set { SetCount(set: set, size: 15) } else { Image(systemName: "checkmark").font(Island.rounded(14, .bold)).foregroundStyle(Island.accent) }
            case .resting:
                if let rest = m.rest {
                    Text(timerInterval: rest.start...rest.end, countsDown: true)
                        .font(Island.rounded(15)).monospacedDigit().foregroundStyle(Island.accent)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 44, alignment: .trailing)
                }
            case .go:
                Text(L("Go")).font(Island.rounded(15, .bold)).foregroundStyle(Island.accent)
            case .finished:
                if let summary = m.summary {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(summary.minutes)").font(Island.rounded(15)).monospacedDigit()
                        Text("min").font(Island.rounded(12)).foregroundStyle(Island.secondary)
                    }
                }
            }
        }
        .padding(.trailing, 2)
    }
}

/// "2/4": the set number in mint, the count in grey.
struct SetCount: View {
    var set: GymActivityAttributes.ContentState.SetInfo
    var size: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Text("\(set.number)").foregroundStyle(Island.accent).contentTransition(.numericText(value: Double(set.number)))
            Text("/\(set.count)").foregroundStyle(Island.secondary)
        }
        .font(Island.rounded(size)).monospacedDigit()
    }
}

/// Shows its content unless the island is limited in width (two activities side by side on iOS 27):
/// then only the leading ring remains, as the HIG asks.
struct HiddenWhenLimitedInWidth<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 27.0, *) {
            LimitedWidthReader(content: content)
        } else {
            content
        }
    }
}

@available(iOS 27.0, *)
private struct LimitedWidthReader<Content: View>: View {
    var content: Content
    @Environment(\.isDynamicIslandLimitedInWidth) private var limited

    var body: some View {
        if !limited { content }
    }
}

// MARK: - Rings

/// The sets of one exercise as a ring of segments: done in mint, the current one in faint mint, the
/// rest grey, with a dumbbell inside.
struct SetRing: View {
    var done: [Bool]
    var current: Int?
    var size: CGFloat
    var lineWidth: CGFloat
    var gap: CGFloat
    var iconSize: CGFloat

    var body: some View {
        let n = max(done.count, 1)
        let circumference = .pi * (size - lineWidth)
        let gapFraction = done.count > 1 ? min(gap / circumference, 0.4 / CGFloat(n)) : 0
        ZStack {
            ForEach(0..<n, id: \.self) { i in
                Circle()
                    .trim(from: CGFloat(i) / CGFloat(n) + gapFraction / 2, to: CGFloat(i + 1) / CGFloat(n) - gapFraction / 2)
                    .stroke(color(i), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: "dumbbell.fill")
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(.white)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
    }

    private func color(_ i: Int) -> Color {
        guard i < done.count else { return Island.track }
        if done[i] { return Island.accent }
        return i == current ? Island.accent.opacity(0.38) : Island.track
    }
}

/// The rest as a ring that empties on its own (system-driven, no updates needed).
struct RestRing: View {
    var rest: GymActivityAttributes.ContentState.Rest
    var size: CGFloat
    var icon: CGFloat?

    var body: some View {
        ZStack {
            ProgressView(timerInterval: rest.start...rest.end, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.circular)
            .tint(Island.accent)
            if let icon {
                Image(systemName: "timer").font(.system(size: icon, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
    }
}

struct CheckRing: View {
    var size: CGFloat
    var lineWidth: CGFloat
    var iconSize: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Island.accent, lineWidth: lineWidth).padding(lineWidth / 2)
            Image(systemName: "checkmark").font(.system(size: iconSize, weight: .heavy)).foregroundStyle(Island.accent)
        }
        .frame(width: size, height: size)
    }
}

/// A plain ring with a symbol: the volume and duration gauges of the summary.
struct SymbolRing: View {
    var symbol: String
    var size: CGFloat
    var lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.15), lineWidth: lineWidth).padding(lineWidth / 2)
            Image(systemName: symbol).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

/// "Go": a mint disc with an arrow.
struct GoDisc: View {
    var size: CGFloat
    var arrowSize: CGFloat
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Circle()
            .fill(Island.accent.opacity(dimmed ? 0.55 : 1))
            .overlay {
                Image(systemName: "arrow.right").font(.system(size: arrowSize, weight: .heavy)).foregroundStyle(.black)
            }
            .frame(width: size, height: size)
    }
}

// MARK: - Expanded and Lock Screen

struct ExpandedTopLeading: View {
    var m: IslandModel

    var body: some View {
        Group {
            switch m.shown {
            case .working:
                label(symbol: "dumbbell.fill", text: m.routine, color: Island.accent)
            case .resting:
                label(symbol: "timer", text: L("Rest"), color: Island.accent)
            case .go:
                Text(L("Go!")).font(Island.rounded(17, .bold)).foregroundStyle(Island.accent)
            case .finished:
                label(symbol: "checkmark", text: L("Workout complete"), color: .white)
            }
        }
        .lineLimit(1)
        .padding(.leading, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func label(symbol: String, text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(Island.accent)
            Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
        }
    }
}

struct ExpandedTopTrailing: View {
    var m: IslandModel

    var body: some View {
        Group {
            switch m.shown {
            case .working, .go:
                if let set = m.set {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        SetCount(set: set, size: 17)
                        Text(L("set")).font(.system(size: 12, weight: .medium)).foregroundStyle(Island.secondary)
                    }
                }
            case .resting:
                if let set = m.set {
                    Text(L("%@ · S%@ ✓", set.exercise, "\(set.number)"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Island.secondary)
                }
            case .finished:
                Text(m.routine).font(.system(size: 13, weight: .medium)).foregroundStyle(Island.secondary)
            }
        }
        .lineLimit(1)
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// Everything below the top row; the Lock Screen shows the same under the same top row.
struct ExpandedBody: View {
    var m: IslandModel
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Group {
            switch m.shown {
            case .working: setBody(go: false)
            case .go: setBody(go: true)
            case .resting: restBody
            case .finished: summaryBody
            }
        }
        .id(m.shown)
        .transition(.blurReplace)
        .transaction { if dimmed { $0.disablesAnimations = true } }
    }

    private var accentFill: Color { Island.accent.opacity(dimmed ? 0.55 : 1) }

    @ViewBuilder private func setBody(go: Bool) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                if go {
                    GoDisc(size: 62, arrowSize: 28).transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if let set = m.set {
                    SetRing(done: set.done, current: set.index, size: 62, lineWidth: 6, gap: 4, iconSize: 22)
                } else {
                    CheckRing(size: 62, lineWidth: 6, iconSize: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let set = m.set {
                        Text(set.exercise).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(set.target).font(Island.rounded(30)).lineLimit(1).minimumScaleFactor(0.6)
                            .contentTransition(.numericText())
                    } else {
                        Text(L("All sets done")).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Text(L("Finish the workout in Pulsr")).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Island.secondary).lineLimit(2)
                    }
                }
                .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if go {
                    Text(L("Rest finished")).font(.system(size: 13, weight: .medium)).foregroundStyle(Island.secondary)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "timer").font(.system(size: 12, weight: .semibold))
                        Text(L("Workout"))
                        Text(timerInterval: m.sessionStart...Date.distantFuture, countsDown: false)
                            .monospacedDigit().foregroundStyle(.white).fontWeight(.semibold)
                            .frame(maxWidth: 64, alignment: .leading)
                    }
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Island.secondary)
                }
                Spacer(minLength: 0)
                if m.set != nil {
                    Button(intent: CompleteSetIntent(sessionID: m.sessionID)) {
                        Label(L("Complete set"), systemImage: "checkmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(accentFill, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var restBody: some View {
        if let rest = m.rest {
            HStack(spacing: 14) {
                RestRing(rest: rest, size: 70, icon: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(timerInterval: rest.start...rest.end, countsDown: true)
                        .font(Island.rounded(40)).monospacedDigit().foregroundStyle(Island.accent)
                        .lineLimit(1).frame(maxWidth: 130, alignment: .leading)
                    Text(L("Next")).font(.system(size: 12, weight: .medium)).foregroundStyle(Island.secondary)
                    Text(m.nextLabel).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    Button(intent: AddRestTimeIntent(sessionID: m.sessionID)) {
                        Text(L("+15 s"))
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 100, height: 40)
                            .background(Color.white.opacity(0.16), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    Button(intent: SkipRestIntent(sessionID: m.sessionID)) {
                        Label(L("Skip"), systemImage: "forward.end.fill")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                            .frame(width: 100, height: 40)
                            .background(accentFill, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var summaryBody: some View {
        if let s = m.summary {
            HStack(spacing: 8) {
                stat(CheckRing(size: 46, lineWidth: 5, iconSize: 16), value: "\(s.setsDone)/\(s.setsTotal)", label: L("sets"))
                stat(SymbolRing(symbol: "dumbbell.fill", size: 46, lineWidth: 5), value: s.volume, label: L("volume"))
                stat(SymbolRing(symbol: "timer", size: 46, lineWidth: 5), value: L("%@ min", "\(s.minutes)"), label: L("duration"))
            }
            .padding(.bottom, 4)
        }
    }

    private func stat(_ gauge: some View, value: String, label: String) -> some View {
        VStack(spacing: 4) {
            gauge
            Text(value).font(Island.rounded(16)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Island.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The Lock Screen (and StandBy / banner) presentation: the expanded layout on a dark card.
struct GymLockScreenView: View {
    var m: IslandModel

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ExpandedTopLeading(m: m)
                ExpandedTopTrailing(m: m)
            }
            ExpandedBody(m: m)
        }
        .padding(16)
    }
}
