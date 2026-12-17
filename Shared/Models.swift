import Foundation

// MARK: - Raw data (what a data source delivers, one value per day)

enum SleepStage: String, CaseIterable, Codable, Hashable {
    case awake, rem, core, deep, asleep

    var title: String {
        switch self {
        case .awake: return "Awake"
        case .rem: return "REM"
        case .core: return "Light"
        case .deep: return "Deep"
        case .asleep: return "Asleep"
        }
    }

    /// Row in the hypnogram, top to bottom.
    var depth: Int {
        switch self {
        case .awake: return 0
        case .rem: return 1
        case .core, .asleep: return 2
        case .deep: return 3
        }
    }
}

struct SleepSegment: Hashable, Identifiable {
    var id: Date { start }
    var stage: SleepStage
    var start: Date
    var end: Date
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

struct SleepSession: Hashable {
    var segments: [SleepSegment]

    var start: Date { segments.map(\.start).min() ?? .distantPast }
    var end: Date { segments.map(\.end).max() ?? .distantPast }
    var inBed: TimeInterval { end.timeIntervalSince(start) }
    var asleep: TimeInterval { segments.filter { $0.stage != .awake }.map(\.duration).reduce(0, +) }
    var hasStages: Bool { segments.contains { [.rem, .core, .deep].contains($0.stage) } }

    func duration(of stage: SleepStage) -> TimeInterval {
        segments.filter { $0.stage == stage }.map(\.duration).reduce(0, +)
    }

    /// The main sleep period of a night: segments are split wherever more than `maxGap` passes with
    /// nothing recorded, and the block with the most sleep wins. Keeps a daytime nap from being
    /// merged into the previous night (which would stretch time in bed across the whole morning).
    static func mainBlock(_ segments: [SleepSegment], maxGap: TimeInterval = 90 * 60) -> [SleepSegment] {
        let sorted = segments.sorted { $0.start < $1.start }
        var blocks: [[SleepSegment]] = []
        var blockEnd = Date.distantPast
        for s in sorted {
            if blocks.isEmpty || s.start.timeIntervalSince(blockEnd) > maxGap {
                blocks.append([s])
                blockEnd = s.end
            } else {
                blocks[blocks.count - 1].append(s)
                blockEnd = max(blockEnd, s.end)
            }
        }
        return blocks.max { SleepSession(segments: $0).asleep < SleepSession(segments: $1).asleep } ?? []
    }

    /// Deep + REM share of total sleep.
    var restorativeShare: Double? {
        guard hasStages, asleep > 0 else { return nil }
        return (duration(of: .deep) + duration(of: .rem)) / asleep
    }
}

struct HeartRatePoint: Hashable {
    var date: Date
    var bpm: Double
}

struct WorkoutSummary: Hashable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var symbol: String
    var start: Date
    var end: Date
    var isStrength: Bool
    var energyKcal: Double?
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

struct RawDay: Hashable {
    var date: Date                    // start of the calendar day
    var sleep: SleepSession?          // the night that ended on this day's morning
    var hrv: Double?                  // ms, SDNN averaged over the night
    var restingHR: Double?            // bpm
    var respiratoryRate: Double?      // breaths / min, during sleep
    var wristTemperature: Double?     // °C, absolute sleeping wrist temperature
    var spo2: Double?                 // 0...1
    var heartRate: [HeartRatePoint] = []  // ~1 per minute; only loaded for recent days
    var steps: Double = 0
    var activeEnergy: Double = 0      // kcal
    var workouts: [WorkoutSummary] = []
    var vo2Max: Double?               // ml/kg/min, latest known value
}

// MARK: - Computed scores

enum RecoveryZone {
    case red, yellow, green

    init(_ recovery: Double) {
        self = recovery >= 67 ? .green : recovery >= 34 ? .yellow : .red
    }
}

struct StressPoint: Hashable, Identifiable {
    var id: Date { date }
    var date: Date
    var level: Double   // 0...3
}

enum StressLevel: String {
    case low = "Low", medium = "Medium", high = "High"
    init(_ value: Double) { self = value < 1 ? .low : value < 2 ? .medium : .high }
}

struct Baseline: Hashable {
    var mean: Double
    var sd: Double
    var samples: Int

    func z(_ value: Double) -> Double { (value - mean) / max(sd, 0.0001) }
}

struct DayScores: Hashable, Identifiable {
    var id: Date { raw.date }
    var raw: RawDay
    var date: Date { raw.date }

    // Recovery
    var recovery: Double?
    var hrvBaseline: Baseline?
    var rhrBaseline: Baseline?
    var respBaseline: Baseline?
    var tempBaseline: Baseline?
    var isCalibrating = true

    // Sleep
    var sleepPerformance: Double?
    var sleepNeed: TimeInterval = 8 * 3600
    var hoursVsNeeded: Double?
    var sleepConsistency: Double?
    var sleepEfficiency: Double?

    // Strain
    var strain: Double = 0
    var zoneMinutes: [Double] = Array(repeating: 0, count: 6)   // index 0 = below zone 1
    var strengthMinutes: Double = 0
    var workoutStrain: [UUID: Double] = [:]
    /// Strain and zones need minute heart rate, which is only loaded for recent days.
    /// Without it `strain` is 0 because it is unknown, not because the day was restful.
    var hasHeartRate: Bool { !raw.heartRate.isEmpty }

    // Stress
    var stress: [StressPoint] = []
    var latestStress: Double? { stress.last?.level }
}

struct BodyAgeFactor: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var value: String
    var years: Double   // negative = younger
}

struct BodyAgeResult: Hashable {
    var chronological: Double
    var bodyAge: Double
    var factors: [BodyAgeFactor]
    var difference: Double { bodyAge - chronological }
}

// MARK: - Body composition (smart scale, read from Apple Health)

struct BodySample: Hashable {
    var date: Date
    var value: Double
}

/// One day's readings from a scale. Weigh-ins are sparse, so these live beside the daily scores
/// rather than inside them. Any value can be missing: a plain scale records weight only.
struct BodyMeasurement: Hashable, Identifiable {
    var id: Date { date }
    var date: Date            // start of the calendar day
    var weight: Double?       // kg
    var bodyFat: Double?      // 0...1
    var bmi: Double?
    var leanMass: Double?     // kg, as recorded by the scale

    // Only a CSV import from the scale's app fills these; Apple Health has no types for them.
    var muscleMass: Double?   // kg
    var water: Double?        // 0...1
    var boneMass: Double?     // kg
    var protein: Double?      // 0...1
    var bmr: Double?          // kcal / day
    var visceralFat: Double?  // rating
    var metabolicAge: Double?
    var score: Double?
    var isImported = false

    var fatMass: Double? {
        guard let weight, let bodyFat else { return nil }
        return weight * bodyFat
    }

    /// The scale's own lean mass, or weight minus fat when it did not record one.
    var leanMassOrEstimate: Double? {
        if let leanMass { return leanMass }
        guard let weight, let bodyFat else { return nil }
        return weight * (1 - bodyFat)
    }

    /// Collapses raw samples into one measurement per day; the last reading of a day wins.
    static func daily(weights: [BodySample], bodyFats: [BodySample], bmis: [BodySample], leanMasses: [BodySample],
                      calendar: Calendar = .current) -> [BodyMeasurement] {
        var byDay: [Date: BodyMeasurement] = [:]
        func merge(_ samples: [BodySample], into key: WritableKeyPath<BodyMeasurement, Double?>) {
            for s in samples.sorted(by: { $0.date < $1.date }) {
                let day = calendar.startOfDay(for: s.date)
                byDay[day, default: BodyMeasurement(date: day)][keyPath: key] = s.value
            }
        }
        merge(weights, into: \.weight)
        merge(bodyFats, into: \.bodyFat)
        merge(bmis, into: \.bmi)
        merge(leanMasses, into: \.leanMass)
        return byDay.values.sorted { $0.date < $1.date }
    }
}

extension BodyMeasurement {
    /// Health readings completed by imported weigh-ins. On a day that has both, the import wins:
    /// it is the scale's own full report, while Health only receives part of it.
    static func merging(health: [BodyMeasurement], imported: [ScaleRecord], calendar: Calendar = .current) -> [BodyMeasurement] {
        var byDay = Dictionary(health.map { ($0.date, $0) }, uniquingKeysWith: { _, b in b })
        // Only the last weigh-in of a day is used, whole: values are never mixed across weigh-ins.
        var lastOfDay: [Date: ScaleRecord] = [:]
        for r in imported.sorted(by: { $0.time < $1.time }) { lastOfDay[calendar.startOfDay(for: r.time)] = r }
        for (day, r) in lastOfDay {
            var m = byDay[day] ?? BodyMeasurement(date: day)
            m.weight = r.weight
            m.bodyFat = r.bodyFat ?? m.bodyFat
            m.bmi = r.bmi ?? m.bmi
            m.leanMass = r.leanMass ?? m.leanMass
            m.muscleMass = r.muscleMass
            m.water = r.water
            m.boneMass = r.boneMass
            m.protein = r.protein
            m.bmr = r.bmr
            m.visceralFat = r.visceralFat
            m.metabolicAge = r.metabolicAge
            m.score = r.score
            m.isImported = true
            byDay[day] = m
        }
        return byDay.values.sorted { $0.date < $1.date }
    }
}

struct BodyChange: Hashable {
    var delta: Double
    var since: Date
}

extension Array where Element == BodyMeasurement {
    /// Most recent reading of one metric. Expects the array sorted oldest → newest.
    func latest(_ key: KeyPath<BodyMeasurement, Double?>) -> BodySample? {
        for m in reversed() { if let v = m[keyPath: key] { return BodySample(date: m.date, value: v) } }
        return nil
    }

    func series(_ key: KeyPath<BodyMeasurement, Double?>) -> [BodySample] {
        compactMap { m in m[keyPath: key].map { BodySample(date: m.date, value: $0) } }
    }

    /// Latest reading minus the oldest one within the `days` before it. Nil with a single reading.
    func change(_ key: KeyPath<BodyMeasurement, Double?>, over days: Int) -> BodyChange? {
        let values = series(key)
        guard let last = values.last else { return nil }
        let cutoff = last.date.addingTimeInterval(-Double(days) * 86400)
        guard let first = values.first(where: { $0.date >= cutoff }), first.date < last.date else { return nil }
        return BodyChange(delta: last.value - first.value, since: first.date)
    }
}

/// Weight is stored in kilograms and shown in the unit the user's region uses.
enum BodyUnits {
    static var usesPounds: Bool { Locale.current.measurementSystem != .metric }
    static var weightUnit: String { usesPounds ? "lb" : "kg" }
    static func display(kg: Double) -> Double { usesPounds ? kg * 2.2046226218 : kg }
    static func weight(_ kg: Double) -> String { String(format: "%.1f", locale: .current, display(kg: kg)) }
    static func signedWeight(_ kg: Double) -> String { String(format: "%+.1f %@", locale: .current, display(kg: kg), weightUnit) }
}

// MARK: - Profile

enum Sex: String, Codable, CaseIterable, Identifiable {
    case male, female, other
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct UserProfile: Codable, Hashable {
    var name: String = ""
    var age: Int = 30
    var sex: Sex = .male
    var sleepGoalHours: Double = 7.75
    var maxHeartRateOverride: Int?

    var maxHeartRate: Double {
        if let maxHeartRateOverride { return Double(maxHeartRateOverride) }
        return 208 - 0.7 * Double(age)   // Tanaka et al. 2001
    }

    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let s = parts.compactMap(\.first).map(String.init).joined()
        return s.isEmpty ? "ME" : s.uppercased()
    }

    private static let key = "pulsr.profile"

    /// False until a profile has been saved on this device (edited, read from Health, or synced).
    static var hasSaved: Bool { UserDefaults.standard.data(forKey: key) != nil }

    static func load() -> UserProfile {
        guard let data = UserDefaults.standard.data(forKey: key),
              let profile = try? JSONDecoder().decode(UserProfile.self, from: data) else { return UserProfile() }
        return profile
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
