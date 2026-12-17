import SwiftUI
import Charts

private let bodyAccent = Color.adaptive(0x0A8FD1, 0x5AC8FA)

/// Weight and body composition from a smart scale, read from Apple Health.
struct BodyView: View {
    @Environment(MetricsStore.self) private var store
    @State private var range = 30

    var body: some View {
        let all = store.body
        DetailScaffold(title: "Body", accent: bodyAccent) {
            if let weight = all.latest(\.weight) {
                hero(weight, change: all.change(\.weight, over: 30))
                composition(all)
                scaleReport(all)

                Picker("Range", selection: $range) {
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("180 days").tag(180)
                }
                .pickerStyle(.segmented)

                let recent = window(all)
                chart(L("Weight · %@", BodyUnits.weightUnit), recent.series(\.weight).map { TrendPoint(date: $0.date, value: BodyUnits.display(kg: $0.value)) },
                      color: bodyAccent, unit: BodyUnits.weightUnit)
                chart("Body fat · %", recent.series(\.bodyFat).map { TrendPoint(date: $0.date, value: $0.value * 100) },
                      color: Theme.hurts, unit: "%")
                chart(L("Muscle mass · %@", BodyUnits.weightUnit), recent.series(\.muscleMass).map { TrendPoint(date: $0.date, value: BodyUnits.display(kg: $0.value)) },
                      color: Theme.sleep[0], unit: BodyUnits.weightUnit)
                chart(L("Lean mass · %@", BodyUnits.weightUnit), recent.series(\.leanMassOrEstimate).map { TrendPoint(date: $0.date, value: BodyUnits.display(kg: $0.value)) },
                      color: Theme.green, unit: BodyUnits.weightUnit)

                Text("Read from Apple Health, where your scale's app saves each weigh-in, and from any CSV you imported in Settings. Body fat from a home scale is an estimate from bioimpedance: it shifts with hydration and time of day, so follow the trend rather than a single reading.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
            } else {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No weigh-ins yet").font(.title3.weight(.semibold))
                        Text("Turn on Apple Health in your scale's app, step on the scale, then pull to refresh on Today. You can also import the scale app's CSV export in Settings. If nothing appears, allow the body measurements for Pulsr in Settings → Health → Data Access & Devices.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 60)
            }
        }
    }

    private func window(_ all: [BodyMeasurement]) -> [BodyMeasurement] {
        guard let last = all.last else { return [] }
        let cutoff = last.date.addingTimeInterval(-Double(range) * 86400)
        return all.filter { $0.date >= cutoff }
    }

    private func hero(_ weight: BodySample, change: BodyChange?) -> some View {
        VStack(spacing: 6) {
            BigNumber(text: BodyUnits.weight(weight.value), unit: BodyUnits.weightUnit, size: 60)
            Text("WEIGHT").font(.headline).tracking(2).foregroundStyle(Color.primary.opacity(0.8))
            Text(BodyFormat.measured(weight.date)).font(.caption).foregroundStyle(.secondary)
            if let change {
                Text(L("%@ since %@", BodyUnits.signedWeight(change.delta), change.since.formatted(.dateTime.month(.abbreviated).day())))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    @ViewBuilder private func composition(_ all: [BodyMeasurement]) -> some View {
        let fat = all.latest(\.bodyFat), lean = all.latest(\.leanMassOrEstimate)
        let fatMass = all.latest(\.fatMass), bmi = all.latest(\.bmi)
        if fat != nil || lean != nil || bmi != nil {
            GlassCard {
                VStack(spacing: 0) {
                    Eyebrow(text: "Composition").frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
                    if let fat {
                        row("drop.halffull", "Body fat", "\((fat.value * 100).oneDecimal) %",
                            change: all.change(\.bodyFat, over: 30).map { L("%@ pts", String(format: "%+.1f", locale: .current, $0.delta * 100)) })
                    }
                    if let fatMass {
                        row("scalemass", "Fat mass", "\(BodyUnits.weight(fatMass.value)) \(BodyUnits.weightUnit)",
                            change: all.change(\.fatMass, over: 30).map { BodyUnits.signedWeight($0.delta) })
                    }
                    if let lean {
                        row("figure.strengthtraining.traditional", "Lean mass", "\(BodyUnits.weight(lean.value)) \(BodyUnits.weightUnit)",
                            change: all.change(\.leanMassOrEstimate, over: 30).map { BodyUnits.signedWeight($0.delta) })
                    }
                    if let bmi {
                        row("ruler", "BMI", bmi.value.oneDecimal, change: nil)
                    }
                }
            }
        }
    }

    /// The values only a CSV import provides. Hidden until one has been imported.
    @ViewBuilder private func scaleReport(_ all: [BodyMeasurement]) -> some View {
        if let report = all.last(where: \.isImported) {
            GlassCard {
                VStack(spacing: 0) {
                    HStack {
                        Eyebrow(text: "Scale report")
                        Spacer()
                        Text(BodyFormat.measured(report.date).uppercased()).font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 4)
                    if let v = report.muscleMass {
                        row("figure.arms.open", "Muscle mass", "\(BodyUnits.weight(v)) \(BodyUnits.weightUnit)",
                            change: all.change(\.muscleMass, over: 30).map { BodyUnits.signedWeight($0.delta) })
                    }
                    if let v = report.water {
                        row("drop", "Body water", "\((v * 100).oneDecimal) %",
                            change: all.change(\.water, over: 30).map { L("%@ pts", String(format: "%+.1f", locale: .current, $0.delta * 100)) })
                    }
                    if let v = report.boneMass { row("figure.stand", "Bone mass", "\(BodyUnits.weight(v)) \(BodyUnits.weightUnit)", change: nil) }
                    if let v = report.protein { row("fork.knife", "Protein", "\((v * 100).oneDecimal) %", change: nil) }
                    if let v = report.visceralFat { row("circle.dotted.circle", "Visceral fat", v.oneDecimal, change: nil) }
                    if let v = report.bmr { row("flame", "Basal metabolism", "\(Int(v.rounded())) kcal", change: nil) }
                    if let v = report.metabolicAge { row("hourglass", "Metabolic age", "\(Int(v.rounded()))", change: nil) }
                    if let v = report.score { row("star", "Scale score", v.oneDecimal, change: nil) }
                }
            }
        }
    }

    private func row(_ symbol: String, _ title: String, _ value: String, change: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 26).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.loc.uppercased()).font(.footnote.weight(.semibold)).tracking(1)
                if let change { Text(L("%@ in 30 days", change)).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private func chart(_ title: String, _ points: [TrendPoint], color: Color, unit: String) -> some View {
        if points.count >= 2 {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Eyebrow(text: title)
                    TrendLine(points: points, baseline: nil, color: color, unit: unit)
                        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                        .frame(height: 150)
                }
            }
        }
    }
}

/// Card on Today. Hidden until the first weigh-in arrives, so people without a scale never see it.
struct BodyTeaser: View {
    var measurements: [BodyMeasurement]

    var body: some View {
        if let weight = measurements.latest(\.weight) {
            NavigationLink(value: Route.body) {
                GlassCard(tint: bodyAccent) {
                    HStack(spacing: 16) {
                        Image(systemName: "scalemass").font(.title2).frame(width: 56, height: 56).foregroundStyle(bodyAccent)
                        VStack(alignment: .leading, spacing: 4) {
                            Eyebrow(text: "Body")
                            BigNumber(text: BodyUnits.weight(weight.value), unit: BodyUnits.weightUnit, size: 28)
                            Text(subtitle(weight)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func subtitle(_ weight: BodySample) -> String {
        var parts: [String] = []
        if let fat = measurements.latest(\.bodyFat) { parts.append(L("%@%% body fat", (fat.value * 100).oneDecimal)) }
        parts.append(BodyFormat.measured(weight.date))
        return parts.joined(separator: " · ")
    }
}

enum BodyFormat {
    static func measured(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L("Measured today") }
        if cal.isDateInYesterday(date) { return L("Measured yesterday") }
        return L("Measured %@", date.formatted(.dateTime.month(.abbreviated).day()))
    }
}
