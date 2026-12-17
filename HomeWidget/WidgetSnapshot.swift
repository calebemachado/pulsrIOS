import Foundation

// The Home Screen widget ("D · Smart") never reads Health: Health is encrypted while the phone is
// locked. The app computes this small summary, writes it as JSON into the App Group container and asks
// WidgetKit to reload; the widget only reads it. Compiled into the app, the widget extension and (through
// the app) the tests, so it must stay free of HealthKit, WatchConnectivity and the app's model types.

/// What the widget knows, as of `generatedAt`. Everything is optional: a missing value is unknown.
struct WidgetSnapshot: Codable, Equatable {
    static let currentVersion = 1

    enum Source: String, Codable { case health, demo }

    /// The recovery verdict; the widget localizes its English text.
    enum Verdict: String, Codable {
        case primed, maintaining, prioritize

        var text: String {
            switch self {
            case .primed: return L("Primed to perform")
            case .maintaining: return L("Maintaining")
            case .prioritize: return L("Prioritize recovery")
            }
        }
    }

    enum Zone: String, Codable { case green, yellow, red }

    struct Day: Codable, Equatable {
        /// Start of the calendar day these scores are for.
        var date: Date
        var recovery: Double?
        var zone: Zone?
        var verdict: Verdict?
        /// Strain so far today (0–21); nil when there is no heart rate yet (unknown, not zero).
        var strain: Double?
        var strainTargetLow: Double
        var strainTargetHigh: Double
        var sleepPerformance: Double?
        var hoursSlept: TimeInterval?
        var sleepNeeded: TimeInterval?
    }

    struct Body: Codable, Equatable {
        /// The most recent weigh-in (Health or a CSV import). Only the day is known for Health readings.
        var lastWeighIn: Date
        var weightKg: Double?
        var bodyFat: Double?           // 0...1
        var leanMassKg: Double?
        /// Latest minus the oldest reading within the 30 days before it.
        var weightChange30Kg: Double?
        var bodyFatChange30: Double?   // fraction, e.g. -0.006
        /// Up to 30 days of weights, oldest first, for the trend line.
        var recentWeightsKg: [Double]
    }

    struct BodyAge: Codable, Equatable {
        var bodyAge: Double
        var realAge: Double
    }

    struct Workout: Codable, Equatable {
        struct ExerciseProgress: Codable, Equatable {
            var name: String
            var done: Int
            var total: Int
        }
        var sessionID: UUID
        var routineName: String
        var start: Date
        var setsDone: Int
        var setsTotal: Int
        /// The first few exercises with their set counts (the medium widget lists four).
        var exercises: [ExerciseProgress]
        /// When the set counts were last changed in the app.
        var updatedAt: Date
    }

    var version = WidgetSnapshot.currentVersion
    /// When the data was read (the app's last load). The widget's "as of" time.
    var generatedAt: Date
    var source: Source
    /// Weights are shown in pounds where the region does not use the metric system (same rule as the app).
    var usesPounds: Bool
    /// Nil when the app has no days loaded yet.
    var day: Day?
    /// Tonight's recommended bedtime. Its time of day is reused for the following nights.
    var bedtime: Date?
    var tonightSleepNeed: TimeInterval?
    var body: Body?
    var bodyAge: BodyAge?
    var journalFilledToday: Bool
    var workout: Workout?
    /// A session finished today: its routine's name.
    var workoutDoneToday: String?
    /// The routine that comes after the last one trained.
    var nextRoutineName: String?

    // MARK: JSON

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }

    func encoded() throws -> Data { try Self.encoder().encode(self) }

    /// Nil for unreadable data or a snapshot written by another version of the app.
    static func decode(_ data: Data) -> WidgetSnapshot? {
        guard let s = try? decoder().decode(WidgetSnapshot.self, from: data), s.version == currentVersion else { return nil }
        return s
    }
}

// MARK: - Which state to show

/// The four states of the smart widget, in priority order, plus "nothing to show yet".
enum WidgetState: String, Codable, CaseIterable {
    case workout, body, evening, today, noData
}

enum WidgetRule {
    /// A session older than this is treated as forgotten, not in progress (design D: "less than 3 h").
    static let workoutMaxAge: TimeInterval = 3 * 3600
    /// The body state shows on a weigh-in day until this hour.
    static let bodyUntilHour = 12
    /// A weigh-in is due again this many days after the last one (the weigh-in reminder's first tier).
    static let weighInDueDays = 3
    /// The evening state runs this long before and after the recommended bedtime.
    static let eveningMargin: TimeInterval = 2 * 3600
    /// Content older than this, or from a previous day, is shown dimmed with its date.
    static let staleAfter: TimeInterval = 6 * 3600

    /// The first state whose condition holds:
    /// 1. a gym session in progress, started less than 3 h ago;
    /// 2. a weigh-in day (weighed today, or the last weigh-in is 3+ days old) before 12:00;
    /// 3. within 2 h either side of the recommended bedtime;
    /// 4. otherwise the day's summary (or no data when nothing has been loaded).
    static func state(_ snapshot: WidgetSnapshot?, now: Date, calendar: Calendar) -> WidgetState {
        guard let s = snapshot else { return .noData }
        if isWorkoutInProgress(s, now: now) { return .workout }
        if isWeighInMorning(s, now: now, calendar: calendar) { return .body }
        if isEvening(s, now: now, calendar: calendar) { return .evening }
        return s.day == nil ? .noData : .today
    }

    static func isWorkoutInProgress(_ s: WidgetSnapshot, now: Date) -> Bool {
        guard let w = s.workout else { return false }
        let age = now.timeIntervalSince(w.start)
        return age >= -60 && age < workoutMaxAge
    }

    enum WeighInStatus: Equatable { case weighedToday, due(days: Int), notDue, unknown }

    static func weighInStatus(_ s: WidgetSnapshot, now: Date, calendar: Calendar) -> WeighInStatus {
        guard let last = s.body?.lastWeighIn else { return .unknown }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: min(last, now)),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return .weighedToday }
        return days >= weighInDueDays ? .due(days: days) : .notDue
    }

    static func isWeighInMorning(_ s: WidgetSnapshot, now: Date, calendar: Calendar) -> Bool {
        guard calendar.component(.hour, from: now) < bodyUntilHour else { return false }
        switch weighInStatus(s, now: now, calendar: calendar) {
        case .weighedToday, .due: return true
        case .notDue, .unknown: return false
        }
    }

    /// The recommended bedtime's time of day on the nights of the day before, of and after `now`.
    /// A bedtime after midnight (00:30) thereby also covers 22:30–02:30 across midnight.
    static func bedtimeOccurrences(_ bedtime: Date, around now: Date, calendar: Calendar) -> [Date] {
        let t = calendar.dateComponents([.hour, .minute], from: bedtime)
        let base = calendar.startOfDay(for: now)
        return (-1...1).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: base).flatMap {
                calendar.date(bySettingHour: t.hour ?? 22, minute: t.minute ?? 0, second: 0, of: $0)
            }
        }
    }

    /// From 2 h before until 2 h after the recommended bedtime (start included, end excluded).
    static func isEvening(_ s: WidgetSnapshot, now: Date, calendar: Calendar) -> Bool {
        guard let bedtime = s.bedtime else { return false }
        return bedtimeOccurrences(bedtime, around: now, calendar: calendar).contains {
            now >= $0.addingTimeInterval(-eveningMargin) && now < $0.addingTimeInterval(eveningMargin)
        }
    }

    /// Whether the content is old: from a previous day, or 6 h old or more.
    static func isStale(_ s: WidgetSnapshot?, now: Date, calendar: Calendar) -> Bool {
        guard let s else { return false }
        return !calendar.isDate(s.generatedAt, inSameDayAs: now) || now.timeIntervalSince(s.generatedAt) >= staleAfter
    }
}

// MARK: - Timeline

struct WidgetPlannedEntry: Equatable {
    var date: Date
    var state: WidgetState
    var isStale: Bool
}

enum WidgetTimelinePlanner {
    static let horizon: TimeInterval = 24 * 3600
    /// The widget asks for a fresh timeline this often (keeps well inside the daily reload budget).
    static let refreshInterval: TimeInterval = 60 * 60

    /// One entry now, then one at every moment the shown state or the stale flag changes by itself,
    /// without new data: the end of a workout's 3 h, 12:00 and midnight (weigh-in mornings), the start and
    /// end of each evening window, and the moment the content becomes stale. Consecutive equal entries
    /// are merged.
    static func entries(_ snapshot: WidgetSnapshot?, now: Date, calendar: Calendar,
                        horizon: TimeInterval = WidgetTimelinePlanner.horizon) -> [WidgetPlannedEntry] {
        let end = now.addingTimeInterval(horizon)
        var moments: [Date] = [now]
        if let s = snapshot {
            let startOfToday = calendar.startOfDay(for: now)
            for offset in 0...2 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
                moments.append(day)   // midnight
                if let noon = calendar.date(bySettingHour: WidgetRule.bodyUntilHour, minute: 0, second: 0, of: day) {
                    moments.append(noon)
                }
            }
            if let w = s.workout { moments.append(w.start.addingTimeInterval(WidgetRule.workoutMaxAge)) }
            if let bedtime = s.bedtime {
                for offset in 0...2 {
                    guard let later = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
                    for b in WidgetRule.bedtimeOccurrences(bedtime, around: later, calendar: calendar) {
                        moments.append(b.addingTimeInterval(-WidgetRule.eveningMargin))
                        moments.append(b.addingTimeInterval(WidgetRule.eveningMargin))
                    }
                }
            }
            moments.append(s.generatedAt.addingTimeInterval(WidgetRule.staleAfter))
        }
        let sorted = Set(moments.filter { $0 >= now && $0 <= end }).sorted()
        var out: [WidgetPlannedEntry] = []
        for date in sorted {
            let entry = WidgetPlannedEntry(date: date,
                                           state: WidgetRule.state(snapshot, now: date, calendar: calendar),
                                           isStale: WidgetRule.isStale(snapshot, now: date, calendar: calendar))
            if let last = out.last, last.state == entry.state, last.isStale == entry.isStale { continue }
            out.append(entry)
        }
        return out
    }
}

// MARK: - Storage in the App Group

enum WidgetSnapshotStore {
    static let fileName = "widget-snapshot.json"
    /// Info.plist key filled from the build setting in both the app and the extension.
    static let infoKey = "PulsrAppGroup"
    /// The widget kind; the app reloads it by this name.
    static let widgetKind = "PulsrSmartWidget"

    /// `group.<bundle prefix>.pulsr`, from Info.plist so the prefix lives in one place (the xcconfig).
    static var groupID: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: infoKey) as? String,
              !id.isEmpty, !id.contains("$(") else { return nil }
        return id
    }

    /// Nil when the App Group is not available (for example a signing setup without the capability).
    static var url: URL? {
        guard let groupID,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else { return nil }
        return dir.appendingPathComponent(fileName)
    }

    static func load(from url: URL? = WidgetSnapshotStore.url) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return WidgetSnapshot.decode(data)
    }

    /// Readable after the first unlock, so the widget can draw while the phone is locked (StandBy).
    @discardableResult
    static func save(_ snapshot: WidgetSnapshot, to url: URL? = WidgetSnapshotStore.url) -> Bool {
        guard let url, let data = try? snapshot.encoded() else { return false }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Links

/// Where a tap on the widget opens the app: `pulsr://today`, `pulsr://body`, `pulsr://journal`…
/// The gym session keeps its own link (`GymActivityLink`, `pulsr://gym/session/<id>`).
enum WidgetLink: String, CaseIterable {
    case today, recovery, strain, sleep, body, journal, training

    static let scheme = "pulsr"

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host,
              url.pathComponents.filter({ $0 != "/" }).isEmpty else { return nil }
        self.init(rawValue: host)
    }
}
