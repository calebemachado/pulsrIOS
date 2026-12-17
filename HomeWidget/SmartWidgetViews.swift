import SwiftUI
import WidgetKit

// The views of the Home Screen widget, design "D · Smart". Compiled into the widget extension, which
// draws them, and into the app, whose DEBUG-only gallery renders every state for checking. No Metal,
// no animation: static shapes, the system font and the system's content margins.

/// What one timeline entry draws.
struct SmartWidgetContent {
    var date: Date
    var snapshot: WidgetSnapshot?
    var state: WidgetState
    var isStale: Bool
    var isPlaceholder = false

    init(date: Date, snapshot: WidgetSnapshot?, state: WidgetState, isStale: Bool, isPlaceholder: Bool = false) {
        self.date = date
        self.snapshot = snapshot
        self.state = state
        self.isStale = isStale
        self.isPlaceholder = isPlaceholder
    }

    /// The state the pure rule picks for `date`.
    init(snapshot: WidgetSnapshot?, at date: Date, calendar: Calendar = .current) {
        self.init(date: date, snapshot: snapshot,
                  state: WidgetRule.state(snapshot, now: date, calendar: calendar),
                  isStale: WidgetRule.isStale(snapshot, now: date, calendar: calendar))
    }
}

// MARK: - Colours (the app's Theme values; Theme.swift itself is not in the extension)

enum WidgetColors {
    static let green = Palette.mint
    static let yellow = Color.adaptive(0xC98F00, 0xFFD84D)
    static let red = Color.adaptive(0xE0364F, 0xFF5A6E)
    static let none = Color(hex: 0x8A93A6)
    static let strain = Color.adaptive(0x0A8FD1, 0x2FD4FF)
    static let sleep = Color.adaptive(0x6B5CE6, 0xA9A0FF)
    static let training = Color.adaptive(0xE2572B, 0xFF8A5B)
    static let body = Color.adaptive(0x1E9BD7, 0x5AC8FA)
    static let gym = Palette.mint
    static let track = Color.primary.opacity(0.12)

    static func zone(_ z: WidgetSnapshot.Zone?) -> Color {
        switch z {
        case .green: return green
        case .yellow: return yellow
        case .red: return red
        case nil: return none
        }
    }
}

/// The widget's background, given to `containerBackground(for: .widget)` so the system can remove it
/// (StandBy) or replace it with glass (clear and tinted Home Screens).
struct SmartWidgetBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(colors: scheme == .dark
                       ? [Color(hex: 0x16213A), Color(hex: 0x0B1120), Color(hex: 0x05070D)]
                       : [Color(hex: 0xFFFFFF), Color(hex: 0xF4F6FA), Color(hex: 0xECEFF5)],
                       startPoint: UnitPoint(x: 0.3, y: 0), endPoint: UnitPoint(x: 0.7, y: 1))
    }
}

// MARK: - Formatting

enum WidgetFormat {
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    static func one(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
    static func signedOne(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
    }
    static func whole(_ value: Double) -> String { "\(Int(value.rounded()))" }
    static func percent(_ value: Double) -> String { L("%@%%", whole(value)) }
    /// "7:42"
    static func hoursMinutes(_ t: TimeInterval) -> String {
        let total = Int((t / 60).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
    static func weightUnit(_ pounds: Bool) -> String { pounds ? "lb" : "kg" }
    static func weight(_ kg: Double, pounds: Bool) -> String { one(pounds ? kg * 2.2046226218 : kg) }
    static func signedWeight(_ kg: Double, pounds: Bool) -> String { signedOne(pounds ? kg * 2.2046226218 : kg) }

    /// "07:42", or for old content "Yesterday, 22:10" / "15 Dec, 22:10".
    static func asOf(_ generated: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(generated, inSameDayAs: now) { return time(generated) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(generated, inSameDayAs: yesterday) {
            return L("Yesterday, %@", time(generated))
        }
        return generated.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}

// MARK: - The widget

struct SmartWidgetView: View {
    var content: SmartWidgetContent
    var family: WidgetFamily

    var body: some View {
        Group {
            if family == .systemMedium {
                HStack(alignment: .top, spacing: 13) {
                    SmallSide(content: content).frame(width: 142)
                    Rectangle().fill(WidgetColors.track).frame(width: 1)
                    MediumSide(content: content).frame(maxWidth: .infinity)
                }
            } else {
                SmallSide(content: content)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .redacted(reason: content.isPlaceholder ? [.placeholder, .privacy] : [])
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .widgetURL(content.primaryURL)
    }
}

extension SmartWidgetContent {
    /// The single tap target of the small widget (and the medium one outside its rows).
    var primaryURL: URL {
        switch state {
        case .workout: return snapshot?.workout.map { GymActivityLink.url(for: $0.sessionID) } ?? WidgetLink.training.url
        case .body: return WidgetLink.body.url
        case .evening: return WidgetLink.sleep.url
        case .today, .noData: return WidgetLink.today.url
        }
    }

    var isDemo: Bool { snapshot?.source == .demo }
    var pounds: Bool { snapshot?.usesPounds ?? false }
}

// MARK: Shared pieces

/// "MORNING · 07:42", or a clock and "Yesterday, 22:10" when the content is old, plus the demo marker.
private struct Header: View {
    var content: SmartWidgetContent
    var label: String
    var showsTime = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(badge: Text(L("DEMO")).font(.system(size: 9, weight: .bold)), fixed: true)
            line(badge: Text(Image(systemName: "testtube.2")).font(.system(size: 9, weight: .bold)), fixed: true)
            line(badge: Text(Image(systemName: "testtube.2")).font(.system(size: 9, weight: .bold)), fixed: false)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func line(badge: Text, fixed: Bool) -> some View {
        HStack(spacing: 4) {
            if content.isStale, let s = content.snapshot {
                Image(systemName: "clock").imageScale(.small)
                Text(WidgetFormat.asOf(s.generatedAt, now: content.date))
            } else {
                Text(label.uppercased()).tracking(0.6).unredacted()
                if showsTime, let s = content.snapshot {
                    Text("·").unredacted()
                    Text(WidgetFormat.time(s.generatedAt))
                }
            }
            Spacer(minLength: 2)
            if content.isDemo {
                badge
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .overlay(Capsule().stroke(Color.secondary.opacity(0.6), lineWidth: 1))
                    .accessibilityLabel(L("Demo data"))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        // The first variants must fit at their natural size; the last one may shrink the text.
        .fixedSize(horizontal: fixed, vertical: false)
    }
}

/// Values fade when the content is old; they stay readable (Apple: do not hide old data).
private struct Dimmed: ViewModifier {
    var stale: Bool
    func body(content: Content) -> some View { content.opacity(stale ? 0.62 : 1) }
}

private extension View {
    func dimmed(_ stale: Bool) -> some View { modifier(Dimmed(stale: stale)) }
    /// Health values are hidden when the user hides sensitive widget data on the locked phone.
    func healthValue() -> some View { privacySensitive() }
}

/// A plain progress ring with a number in it.
private struct ValueRing: View {
    @Environment(\.redactionReasons) private var redaction
    var progress: Double?
    var color: Color
    var text: String
    var size: CGFloat = 58
    var lineWidth: CGFloat = 7

    var body: some View {
        ZStack {
            Circle().stroke(WidgetColors.track, lineWidth: lineWidth)
            if let progress, progress > 0, redaction.isEmpty {
                Circle()
                    .trim(from: 0, to: min(progress, 1))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
            }
            Text(text)
                .font(.system(size: size * 0.31, weight: .semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.horizontal, lineWidth + 2)
                .healthValue()
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
    }
}

/// The sets of the session as mint segments (the Live Activity's ring), or one arc when there are many.
private struct SetsRing: View {
    @Environment(\.redactionReasons) private var redaction
    var done: Int
    var total: Int
    var size: CGFloat = 62
    var lineWidth: CGFloat = 8

    var body: some View {
        let n = max(total, 1)
        let done = redaction.isEmpty ? self.done : 0
        ZStack {
            if n <= 12 {
                let circumference = .pi * (size - lineWidth)
                let gap = n > 1 ? min((lineWidth * 0.9) / circumference, 0.4 / CGFloat(n)) : 0
                ForEach(0..<n, id: \.self) { i in
                    Circle()
                        .trim(from: CGFloat(i) / CGFloat(n) + gap / 2, to: CGFloat(i + 1) / CGFloat(n) - gap / 2)
                        .stroke(i < done ? WidgetColors.gym : (i == done ? WidgetColors.gym.opacity(0.4) : WidgetColors.track),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                .widgetAccentable()
            } else {
                Circle().stroke(WidgetColors.track, lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: CGFloat(done) / CGFloat(n))
                    .stroke(WidgetColors.gym, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
            }
            Text("\(done)/\(total)")
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.horizontal, lineWidth + 2)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
    }
}

/// The 30-day weight line.
private struct Sparkline: View {
    var values: [Double]

    var body: some View {
        GeometryReader { geo in
            let lo = values.min() ?? 0, hi = values.max() ?? 1
            let span = max(hi - lo, 0.1)
            let w = geo.size.width - 6, h = geo.size.height - 6
            let points = values.enumerated().map { i, v in
                CGPoint(x: 3 + w * CGFloat(i) / CGFloat(max(values.count - 1, 1)), y: 3 + h * CGFloat((hi - v) / span))
            }
            ZStack {
                Path { p in
                    guard let first = points.first else { return }
                    p.move(to: first)
                    for pt in points.dropFirst() { p.addLine(to: pt) }
                }
                .stroke(WidgetColors.body, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle().fill(WidgetColors.body).frame(width: 6, height: 6).position(last)
                }
            }
            .widgetAccentable()
        }
    }
}

/// One line of the medium widget's right column: icon, label, value, optional note. A `Link` of its own.
private struct InfoRow: View {
    var symbol: String
    var color: Color
    var label: String
    var value: String
    var note: String? = nil
    var link: URL

    var body: some View {
        Link(destination: link) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .widgetAccentable()
                    .frame(width: 15)
                Text(label).lineLimit(1).unredacted()
                Spacer(minLength: 4)
                Text(value).fontWeight(.semibold).monospacedDigit().lineLimit(1).layoutPriority(1).healthValue()
                if let note {
                    Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1).healthValue()
                }
            }
            .font(.footnote)
            .foregroundStyle(Color.primary)
            .minimumScaleFactor(0.75)
        }
    }
}

// MARK: Left side (the whole small widget)

private struct SmallSide: View {
    var content: SmartWidgetContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch content.state {
            case .workout: workout
            case .body: body_
            case .evening: evening
            case .today, .noData: today
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var s: WidgetSnapshot? { content.snapshot }
    private var stale: Bool { content.isStale }

    // Default: recovery, verdict, strain so far against today's target.
    @ViewBuilder private var today: some View {
        let day = s?.day
        let hour = Calendar.current.component(.hour, from: content.date)
        Header(content: content, label: hour < 12 ? L("Morning") : L("Today"), showsTime: s != nil)
        Spacer(minLength: 4)
        HStack(spacing: 10) {
            ValueRing(progress: day?.recovery.map { $0 / 100 }, color: WidgetColors.zone(day?.zone),
                      text: day?.recovery.map(WidgetFormat.whole) ?? "—")
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Recovery")).font(.caption).foregroundStyle(.secondary).unredacted()
                Text(day?.recovery == nil ? L("no data") : L("of 100"))
                    .font(.footnote.weight(.semibold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .dimmed(stale)
        Spacer(minLength: 4)
        VStack(alignment: .leading, spacing: 3) {
            if s?.day == nil {
                Text(L("Open Pulsr to load your day"))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(verdict)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .healthValue()
                strainLine
            }
        }
        .dimmed(stale)
    }

    private var verdict: String { s?.day?.verdict?.text ?? L("No sleep data") }

    /// "Strain 2.5 / 14–18"; without the label when the text is large.
    @ViewBuilder private var strainLine: some View {
        ViewThatFits(in: .horizontal) {
            strainLine(labelled: true).fixedSize()
            strainLine(labelled: false)
        }
    }

    private func strainLine(labelled: Bool) -> some View {
        let day = s?.day
        let target = day.map { "\(Int($0.strainTargetLow))–\(Int($0.strainTargetHigh))" } ?? "—"
        return HStack(spacing: 4) {
            Image(systemName: "bolt.fill").foregroundStyle(WidgetColors.strain).widgetAccentable()
            if let strain = day?.strain {
                if labelled { Text(L("Strain")).foregroundStyle(.secondary).unredacted() }
                Text(WidgetFormat.one(strain)).fontWeight(.semibold).healthValue()
                Text("/ \(target)").foregroundStyle(.secondary)
            } else {
                if labelled { Text(L("Strain target")).foregroundStyle(.secondary).unredacted() }
                Text(target).fontWeight(.semibold)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    // Evening: bedtime, sleep need, today's journal.
    @ViewBuilder private var evening: some View {
        Header(content: content, label: L("Tonight"))
        Spacer(minLength: 4)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "moon.fill")
                    .font(.title3)
                    .foregroundStyle(WidgetColors.sleep)
                    .widgetAccentable()
                Text(s?.bedtime.map(WidgetFormat.time) ?? "—")
                    .font(.system(size: 34, weight: .light))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            if let need = s?.tonightSleepNeed {
                Text(L("Sleep %@ h", WidgetFormat.hoursMinutes(need)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .healthValue()
            }
        }
        .dimmed(stale)
        Spacer(minLength: 4)
        let filled = s?.journalFilledToday ?? false
        HStack(spacing: 5) {
            Image(systemName: filled ? "checkmark" : "pencil").foregroundStyle(Color.primary).widgetAccentable()
            Text(filled ? L("Journal done") : L("Journal pending")).lineLimit(1)
        }
        .font(.caption)
        .minimumScaleFactor(0.7)
    }

    // Weigh-in morning: the weigh-in of today, or a prompt when one is due.
    @ViewBuilder private var body_: some View {
        let b = s?.body
        let status = s.map { WidgetRule.weighInStatus($0, now: content.date, calendar: .current) } ?? .unknown
        let pounds = content.pounds
        Header(content: content, label: L("Body"))
        Spacer(minLength: 2)
        if case .due(let days) = status {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Time to weigh in"))
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let w = b?.weightKg {
                    Text(L("Last: %@ %@ · %@ days ago", WidgetFormat.weight(w, pounds: pounds), WidgetFormat.weightUnit(pounds), "\(days)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .healthValue()
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(b?.weightKg.map { WidgetFormat.weight($0, pounds: pounds) } ?? "—")
                        .font(.system(size: 32, weight: .light))
                        .monospacedDigit()
                        .healthValue()
                    Text(WidgetFormat.weightUnit(pounds)).font(.subheadline)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                if let fat = b?.bodyFat {
                    Text(L("%@%% body fat", WidgetFormat.one(fat * 100)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .healthValue()
                }
            }
            .dimmed(stale)
        }
        Spacer(minLength: 4)
        VStack(alignment: .leading, spacing: 4) {
            if let values = b?.recentWeightsKg, values.count >= 2 {
                Sparkline(values: values).frame(height: 22).healthValue()
            }
            if let change = b?.weightChange30Kg {
                Text(L("%@ %@ in 30 days", WidgetFormat.signedWeight(change, pounds: pounds), WidgetFormat.weightUnit(pounds)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .healthValue()
            }
        }
        .dimmed(stale)
    }

    // A gym session in progress: what is reliably known, plus the system-driven timer.
    @ViewBuilder private var workout: some View {
        let w = s?.workout
        let name = w?.routineName ?? ""
        Header(content: content, label: name.isEmpty ? L("Workout") : L("Workout · %@", name), showsTime: false)
        Spacer(minLength: 4)
        HStack(spacing: 10) {
            SetsRing(done: w?.setsDone ?? 0, total: w?.setsTotal ?? 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Sets")).font(.caption).foregroundStyle(.secondary).unredacted()
                Text(L("%@ of %@", "\(w?.setsDone ?? 0)", "\(w?.setsTotal ?? 0)")).font(.footnote.weight(.semibold))
                if let w {
                    Text(L("at %@", WidgetFormat.time(w.updatedAt))).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        Spacer(minLength: 4)
        VStack(alignment: .leading, spacing: 2) {
            Text(L("Workout in progress"))
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let start = w?.start {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                    Text(start, style: .timer).monospacedDigit()
                    Text(L("· since %@", WidgetFormat.time(start)))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
    }
}

// MARK: Right side (medium only): new information, one Link per row

private struct MediumSide: View {
    var content: SmartWidgetContent

    private var s: WidgetSnapshot? { content.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased())
                .tracking(0.6)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .unredacted()
            Spacer(minLength: 2)
            if rows.isEmpty {
                Text(L("Open Pulsr once to load your day. The widget then follows your recovery, workouts, bedtime and weigh-ins."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if i > 0 { Spacer(minLength: 2) }
                    row
                }
            }
        }
        .dimmed(content.isStale && content.state != .workout)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var title: String {
        switch content.state {
        case .workout: return L("Exercises")
        case .body: return L("Composition")
        case .evening: return L("Your day")
        case .today, .noData: return L("Today")
        }
    }

    private var rows: [InfoRow] {
        guard let s, content.state != .noData else { return [] }
        let pounds = s.usesPounds
        let day = s.day
        let recovery = InfoRow(symbol: "heart.fill", color: WidgetColors.zone(day?.zone), label: L("Recovery"),
                               value: day?.recovery.map(WidgetFormat.percent) ?? "—", link: WidgetLink.recovery.url)
        switch content.state {
        case .workout:
            guard let w = s.workout else { return [] }
            let url = GymActivityLink.url(for: w.sessionID)
            let current = w.exercises.firstIndex { $0.done < $0.total }
            return w.exercises.prefix(4).enumerated().map { i, e in
                let symbol = e.done >= e.total ? "checkmark" : (i == current ? "circle.fill" : "circle")
                return InfoRow(symbol: symbol, color: WidgetColors.gym, label: e.name, value: "\(e.done)/\(e.total)", link: url)
            }
        case .body:
            var out: [InfoRow] = []
            if let fat = s.body?.bodyFat {
                out.append(InfoRow(symbol: "scalemass.fill", color: WidgetColors.body, label: L("Fat"),
                                   value: L("%@%%", WidgetFormat.one(fat * 100)),
                                   note: s.body?.bodyFatChange30.map { WidgetFormat.signedOne($0 * 100) },
                                   link: WidgetLink.body.url))
            }
            if let lean = s.body?.leanMassKg {
                out.append(InfoRow(symbol: "figure.strengthtraining.traditional", color: WidgetColors.body, label: L("Lean mass"),
                                   value: "\(WidgetFormat.weight(lean, pounds: pounds)) \(WidgetFormat.weightUnit(pounds))",
                                   link: WidgetLink.body.url))
            }
            if let age = s.bodyAge {
                out.append(InfoRow(symbol: "person.fill", color: Color.primary, label: L("Body Age"),
                                   value: WidgetFormat.whole(age.bodyAge), link: WidgetLink.body.url))
            }
            out.append(recovery)
            return Array(out.prefix(4))
        case .evening:
            var out: [InfoRow] = []
            if let strain = day?.strain, let day {
                let note = strain < day.strainTargetLow ? L("below target") : strain > day.strainTargetHigh ? L("above target") : L("on target")
                out.append(InfoRow(symbol: "bolt.fill", color: WidgetColors.strain, label: L("Strain"),
                                   value: WidgetFormat.one(strain), note: note, link: WidgetLink.strain.url))
            }
            out.append(recovery)
            if let done = s.workoutDoneToday {
                out.append(InfoRow(symbol: "dumbbell.fill", color: WidgetColors.training, label: L("Workout done"),
                                   value: done, link: WidgetLink.training.url))
            }
            out.append(InfoRow(symbol: "book.closed.fill", color: Color.primary, label: L("Journal"),
                               value: s.journalFilledToday ? L("Filled") : L("Pending"), link: WidgetLink.journal.url))
            return out
        case .today, .noData:
            var out: [InfoRow] = [
                InfoRow(symbol: "moon.fill", color: WidgetColors.sleep, label: L("Sleep"),
                        value: day?.sleepPerformance.map(WidgetFormat.percent) ?? "—",
                        note: day?.hoursSlept.map { L("%@ h", WidgetFormat.hoursMinutes($0)) }, link: WidgetLink.sleep.url),
                InfoRow(symbol: "bolt.fill", color: WidgetColors.strain, label: L("Strain now"),
                        value: day?.strain.map(WidgetFormat.one) ?? "—", link: WidgetLink.strain.url),
            ]
            if let done = s.workoutDoneToday {
                out.append(InfoRow(symbol: "dumbbell.fill", color: WidgetColors.training, label: L("Workout done"),
                                   value: done, link: WidgetLink.training.url))
            } else if let next = s.nextRoutineName {
                out.append(InfoRow(symbol: "dumbbell.fill", color: WidgetColors.training, label: L("Next workout"),
                                   value: next, link: WidgetLink.training.url))
            }
            if let bed = s.bedtime {
                out.append(InfoRow(symbol: "moon.zzz.fill", color: WidgetColors.sleep, label: L("Bedtime"),
                                   value: WidgetFormat.time(bed), link: WidgetLink.sleep.url))
            }
            return out
        }
    }
}

// MARK: - Sample content (placeholder, gallery preview, previews and the DEBUG gallery)

extension WidgetSnapshot {
    /// Example numbers: the placeholder (drawn redacted) and the widget gallery's preview.
    static func sample(now: Date = .now, calendar: Calendar = .current) -> WidgetSnapshot {
        let today = calendar.startOfDay(for: now)
        return WidgetSnapshot(
            generatedAt: now.addingTimeInterval(-10 * 60), source: .demo, usesPounds: false,
            day: Day(date: today, recovery: 83, zone: .green, verdict: .primed, strain: 2.5,
                     strainTargetLow: 14, strainTargetHigh: 18, sleepPerformance: 90, hoursSlept: 7 * 3600 + 180,
                     sleepNeeded: 7 * 3600 + 50 * 60),
            bedtime: calendar.date(bySettingHour: 22, minute: 40, second: 0, of: today),
            tonightSleepNeed: 7 * 3600 + 50 * 60,
            body: Body(lastWeighIn: today, weightKg: 92.0, bodyFat: 0.217, leanMassKg: 72.0, weightChange30Kg: -1.4,
                       bodyFatChange30: -0.006,
                       recentWeightsKg: [93.4, 93.5, 93.2, 93.3, 93.1, 93.2, 93.0, 92.9, 93.1, 92.8, 92.9, 92.7, 92.8, 92.6, 92.7,
                                         92.5, 92.6, 92.4, 92.5, 92.3, 92.4, 92.2, 92.3, 92.1, 92.2, 92.1, 92.0, 92.1, 91.9, 92.0]),
            bodyAge: BodyAge(bodyAge: 31, realAge: 34),
            journalFilledToday: false,
            workout: nil, workoutDoneToday: nil, nextRoutineName: L("Chest"))
    }
}

#if DEBUG
/// Every state the widget can show, for previews and the app's DEBUG gallery.
enum SmartWidgetSamples {
    static func at(_ hour: Int, _ minute: Int = 0, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: .now)!
    }

    static func all(calendar: Calendar = .current) -> [(name: String, content: SmartWidgetContent)] {
        var morning = WidgetSnapshot.sample(now: at(7, 42))
        morning.generatedAt = at(7, 42)
        morning.body?.lastWeighIn = calendar.date(byAdding: .day, value: -1, to: at(7))!

        var workout = morning
        workout.generatedAt = at(18, 21)
        workout.day?.strain = 9.4
        workout.workout = .init(sessionID: UUID(), routineName: L("Chest"), start: at(18, 2), setsDone: 7, setsTotal: 16,
                                exercises: [.init(name: L("Incline bench press"), done: 4, total: 4),
                                            .init(name: L("Bench press"), done: 3, total: 4),
                                            .init(name: L("Cable crossover"), done: 0, total: 4),
                                            .init(name: L("Triceps pushdown"), done: 0, total: 4)],
                                updatedAt: at(18, 19))

        var evening = morning
        evening.generatedAt = at(21, 15)
        evening.day?.strain = 15.8
        evening.workoutDoneToday = L("Chest")

        var weighIn = morning
        weighIn.generatedAt = at(7, 5)
        weighIn.body?.lastWeighIn = at(7, 5)

        var due = morning
        due.body?.lastWeighIn = calendar.date(byAdding: .day, value: -4, to: at(7))!

        var stale = morning
        stale.generatedAt = calendar.date(byAdding: .day, value: -1, to: at(22, 10))!
        stale.day?.recovery = 61
        stale.day?.zone = .yellow
        stale.day?.verdict = .maintaining
        stale.day?.strain = 14.2
        stale.day?.strainTargetLow = 10
        stale.day?.strainTargetHigh = 14
        stale.day?.sleepPerformance = 78

        var noSleep = morning
        noSleep.day?.recovery = nil
        noSleep.day?.zone = nil
        noSleep.day?.verdict = nil
        noSleep.day?.sleepPerformance = nil
        noSleep.day?.hoursSlept = nil
        noSleep.day?.strain = 0.8

        func c(_ s: WidgetSnapshot?, _ date: Date) -> SmartWidgetContent { SmartWidgetContent(snapshot: s, at: date, calendar: calendar) }
        return [
            ("morning", c(morning, at(7, 42))),
            ("workout", c(workout, at(18, 21))),
            ("evening", c(evening, at(21, 15))),
            ("weighin", c(weighIn, at(7, 5))),
            ("weighin-due", c(due, at(7, 42))),
            ("stale", c(stale, at(9, 30))),
            ("nosleep", c(noSleep, at(7, 42))),
            ("nodata", c(nil, at(7, 42))),
            ("placeholder", SmartWidgetContent(date: at(7, 42), snapshot: .sample(now: at(7, 42)), state: .today,
                                               isStale: false, isPlaceholder: true)),
        ]
    }
}
#endif
