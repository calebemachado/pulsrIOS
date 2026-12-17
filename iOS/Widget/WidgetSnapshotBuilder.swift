import Foundation
import Observation
import WidgetKit

/// Turns the app's models into the widget's snapshot. Pure: everything comes in as arguments.
enum WidgetSnapshotBuilder {
    struct Inputs {
        var generatedAt: Date
        var source: WidgetSnapshot.Source
        var usesPounds: Bool
        var days: [DayScores]               // oldest first
        var profile: UserProfile
        var body: [BodyMeasurement]         // oldest first, Health merged with CSV imports
        var importedWeighIns: [Date]        // exact times of CSV weigh-ins
        var bodyAge: BodyAgeResult?
        var journal: [String: [String: Bool]]
        var sessions: [GymSession]          // oldest first
        var routines: [WorkoutRoutine]
        /// Tonight's bedtime; nil computes it with `ScoreEngine.recommendedBedtime`.
        var bedtime: Date?? = nil
    }

    static func build(_ i: Inputs, now: Date, calendar: Calendar) -> WidgetSnapshot {
        let today = i.days.last
        let day = today.map { d -> WidgetSnapshot.Day in
            let target = ScoreEngine.strainTarget(recovery: d.recovery)
            return WidgetSnapshot.Day(
                date: d.date,
                recovery: d.recovery,
                zone: d.recovery.map { zone(RecoveryZone($0)) },
                verdict: d.recovery.map { verdict(RecoveryZone($0)) },
                strain: d.hasHeartRate ? d.strain : nil,
                strainTargetLow: target.lowerBound,
                strainTargetHigh: target.upperBound,
                sleepPerformance: d.sleepPerformance,
                hoursSlept: d.raw.sleep?.asleep,
                sleepNeeded: d.raw.sleep == nil ? nil : d.sleepNeed)
        }

        // Tonight, as the Today screen shows it.
        var need: TimeInterval?
        var bedtime: Date?
        if let today {
            need = ScoreEngine.sleepNeed(profile: i.profile, previousStrain: today.strain, recent: Array(i.days.suffix(3)))
            bedtime = i.bedtime ?? ScoreEngine.recommendedBedtime(days: i.days, need: need ?? 8 * 3600)
        }

        return WidgetSnapshot(
            generatedAt: i.generatedAt,
            source: i.source,
            usesPounds: i.usesPounds,
            day: day,
            bedtime: bedtime,
            tonightSleepNeed: need,
            body: body(i.body, imported: i.importedWeighIns),
            bodyAge: i.bodyAge.map { .init(bodyAge: $0.bodyAge, realAge: $0.chronological) },
            journalFilledToday: !(i.journal[ReminderPlanner.journalKey(now, calendar: calendar)] ?? [:]).isEmpty,
            workout: workout(i.sessions),
            workoutDoneToday: i.sessions.last { $0.isFinished && calendar.isDate($0.start, inSameDayAs: now) }?.displayName,
            nextRoutineName: nextRoutine(i.sessions, routines: i.routines)?.name)
    }

    static func zone(_ z: RecoveryZone) -> WidgetSnapshot.Zone {
        switch z {
        case .green: return .green
        case .yellow: return .yellow
        case .red: return .red
        }
    }

    /// The same three verdicts as `Insights.headline`.
    static func verdict(_ z: RecoveryZone) -> WidgetSnapshot.Verdict {
        switch z {
        case .green: return .primed
        case .yellow: return .maintaining
        case .red: return .prioritize
        }
    }

    /// The latest weigh-in is derived as for the weigh-in reminder: the newest Health day or CSV import.
    static func body(_ body: [BodyMeasurement], imported: [Date]) -> WidgetSnapshot.Body? {
        let health = body.last(where: { $0.weight != nil })?.date
        guard let last = ReminderPlanner.latestWeighIn(health: health, imported: imported) else { return nil }
        let weights = body.series(\.weight)
        let cutoff = (weights.last?.date ?? last).addingTimeInterval(-30 * 86400)
        return WidgetSnapshot.Body(
            lastWeighIn: last,
            weightKg: body.latest(\.weight)?.value,
            bodyFat: body.latest(\.bodyFat)?.value,
            leanMassKg: body.last(where: { $0.leanMassOrEstimate != nil })?.leanMassOrEstimate,
            weightChange30Kg: body.change(\.weight, over: 30)?.delta,
            bodyFatChange30: body.change(\.bodyFat, over: 30)?.delta,
            recentWeightsKg: Array(weights.filter { $0.date >= cutoff }.map(\.value).suffix(30)))
    }

    static func workout(_ sessions: [GymSession]) -> WidgetSnapshot.Workout? {
        guard let s = sessions.last(where: { !$0.isFinished }) else { return nil }
        return WidgetSnapshot.Workout(
            sessionID: s.id, routineName: s.displayName, start: s.start,
            setsDone: s.doneSetCount, setsTotal: s.setCount,
            exercises: s.exercises.map { .init(name: $0.exercise.displayName, done: $0.doneSets.count, total: $0.sets.count) },
            updatedAt: s.updatedAt)
    }

    /// The routine after the one trained last, in the order of the routine list (wrapping); the first
    /// routine when none was trained yet.
    static func nextRoutine(_ sessions: [GymSession], routines: [WorkoutRoutine]) -> WorkoutRoutine? {
        guard !routines.isEmpty else { return nil }
        guard let lastID = sessions.last(where: { $0.routineID != nil })?.routineID,
              let i = routines.firstIndex(where: { $0.id == lastID }) else { return routines.first }
        return routines[(i + 1) % routines.count]
    }
}

/// Writes the widget's snapshot and reloads the widget when what it shows has changed: after every
/// load, a gym session change, a journal answer, a scale import or removal, and when the app goes to
/// the background. Changes are coalesced (2 s), and nothing is written or reloaded when the snapshot is
/// the same as the last one written.
@MainActor
final class WidgetRefresher {
    static let shared = WidgetRefresher()
    static let coalescing: Duration = .seconds(2)

    private weak var store: MetricsStore?
    private weak var journal: JournalStore?
    private weak var gym: GymStore?
    private var lastWritten: WidgetSnapshot?
    private var pending: Task<Void, Never>?
    private var attached = false

    private init() {}

    func attach(store: MetricsStore, journal: JournalStore, gym: GymStore) {
        self.store = store
        self.journal = journal
        self.gym = gym
        guard !attached else { return }
        attached = true
        lastWritten = WidgetSnapshotStore.load()
        observe()
        request()
    }

    private func observe() {
        withObservationTracking {
            _ = store?.loadedAt
            _ = store?.days
            _ = store?.body
            _ = store?.scaleRecords
            _ = store?.bodyAge
            _ = store?.source
            _ = journal?.entries
            _ = gym?.sessions
            _ = gym?.routines
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.request()
                self?.observe()
            }
        }
    }

    /// Writes after a short pause, so a burst of changes (sets ticked in a row) costs one reload.
    func request() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.coalescing)
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    /// Writes now (the app is going to the background).
    func flush() {
        pending?.cancel()
        pending = nil
        write()
    }

    private func write() {
        guard let snapshot = makeSnapshot(), snapshot != lastWritten else { return }
        // Without an App Group (a signing setup lacking the capability) there is nothing to write to;
        // the widget then shows its no-data state.
        guard WidgetSnapshotStore.save(snapshot) else { return }
        lastWritten = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshotStore.widgetKind)
    }

    private func makeSnapshot(now: Date = .now) -> WidgetSnapshot? {
        guard let store, store.hasOnboarded, let loadedAt = store.loadedAt else { return nil }
        let inputs = WidgetSnapshotBuilder.Inputs(
            generatedAt: loadedAt,
            source: store.source == .demo ? .demo : .health,
            usesPounds: BodyUnits.usesPounds,
            days: store.days,
            profile: store.profile,
            body: store.body,
            importedWeighIns: store.source == .demo ? [] : store.scaleRecords.map(\.time),
            bodyAge: store.bodyAge,
            journal: journal?.entries ?? [:],
            sessions: gym?.sessions ?? [],
            routines: gym?.routines ?? [])
        return WidgetSnapshotBuilder.build(inputs, now: now, calendar: .current)
    }
}
