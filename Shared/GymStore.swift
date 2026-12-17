import Foundation
import Observation

/// Routines and logged gym sessions, stored as JSON in Application Support. The phone owns the
/// routines and pushes them to the watch; sessions logged on the watch come back to the phone.
@MainActor
@Observable
final class GymStore {
    private(set) var routines: [WorkoutRoutine] = []
    private(set) var sessions: [GymSession] = []          // oldest first
    private(set) var customExercises: [Exercise] = []
    /// Bumped whenever a session arrives from the watch, so the app can try to link it.
    private(set) var receivedFromWatch = 0
    /// Whether the end of a rest alerts (watch notification, haptics). One setting for both devices.
    private(set) var restAlertsEnabled = true

    private struct File: Codable {
        var routines: [WorkoutRoutine]
        var sessions: [GymSession]
        var customExercises: [Exercise]
    }

    @ObservationIgnored private let url: URL?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let syncs: Bool
    static let restAlertsKey = "gym.restAlerts"

    /// `url: nil` keeps everything in memory (tests).
    init(url: URL? = GymStore.defaultURL, syncs: Bool = true, defaults: UserDefaults = .standard) {
        self.url = url
        self.defaults = defaults
        self.syncs = syncs
        restAlertsEnabled = defaults.object(forKey: Self.restAlertsKey) as? Bool ?? true
        if let url, let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) {
            routines = file.routines
            sessions = file.sessions
            customExercises = file.customExercises
        }
        guard syncs else { return }
        #if os(iOS)
        WatchSync.shared.onSession = { [weak self] session in
            MainActor.assumeIsolated { self?.receive(session) }
        }
        WatchSync.shared.send(routines: routines)
        #else
        WatchSync.shared.onRoutines = { [weak self] routines in
            MainActor.assumeIsolated { self?.replaceRoutines(routines) }
        }
        #endif
        WatchSync.shared.onRestAlerts = { [weak self] enabled in
            MainActor.assumeIsolated { self?.applyRestAlerts(enabled, fromOtherDevice: true) }
        }
        #if os(iOS)
        WatchSync.shared.send(restAlerts: restAlertsEnabled)   // the watch never announces its default on launch
        #endif
    }

    /// The user changed the setting here: keep it and tell the other device.
    func setRestAlerts(_ enabled: Bool) { applyRestAlerts(enabled, fromOtherDevice: false) }

    private func applyRestAlerts(_ enabled: Bool, fromOtherDevice: Bool) {
        guard enabled != restAlertsEnabled else { return }
        restAlertsEnabled = enabled
        defaults.set(enabled, forKey: Self.restAlertsKey)
        if syncs && !fromOtherDevice { WatchSync.shared.send(restAlerts: enabled) }
    }

    nonisolated static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("gym.json")
    }

    private func save(routinesChanged: Bool = false) {
        if let url, let data = try? JSONEncoder().encode(File(routines: routines, sessions: sessions, customExercises: customExercises)) {
            try? data.write(to: url, options: .atomic)
        }
        #if os(iOS)
        if routinesChanged, url != nil { WatchSync.shared.send(routines: routines) }
        #endif
    }

    // MARK: Exercises

    var allExercises: [Exercise] { ExerciseCatalog.all + customExercises }

    /// The catalogue or custom exercise that already has this name (ignoring case, accents and spaces
    /// around it, in English or in the app's language), if any.
    func existingExercise(named name: String) -> Exercise? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return nil }
        func same(_ a: String) -> Bool { a.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        return allExercises.first { same($0.name) || same($0.displayName) }
    }

    /// Adds an exercise of your own, or returns the one that already has that name instead of a twin.
    @discardableResult
    func addCustomExercise(_ name: String, muscle: MuscleGroup) -> Exercise {
        if let existing = existingExercise(named: name) { return existing }
        let e = Exercise.custom(name.trimmingCharacters(in: .whitespacesAndNewlines), muscle: muscle)
        customExercises.append(e)
        save()
        return e
    }

    /// Routines and sessions keep their own copy of an exercise, so they are not affected.
    func deleteCustomExercise(_ id: String) {
        customExercises.removeAll { $0.id == id }
        save()
    }

    // MARK: Routines

    func routine(_ id: UUID) -> WorkoutRoutine? { routines.first { $0.id == id } }

    @discardableResult
    func newRoutine(named name: String) -> WorkoutRoutine {
        let r = WorkoutRoutine(name: name)
        routines.append(r)
        save(routinesChanged: true)
        return r
    }

    func updateRoutine(_ id: UUID, _ change: (inout WorkoutRoutine) -> Void) {
        guard let i = routines.firstIndex(where: { $0.id == id }) else { return }
        var r = routines[i]
        change(&r)
        guard r != routines[i] else { return }
        routines[i] = r
        save(routinesChanged: true)
    }

    @discardableResult
    func duplicateRoutine(_ id: UUID) -> WorkoutRoutine? {
        guard let i = routines.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = routines[i]
        copy.id = UUID()
        copy.name = L("%@ (copy)", copy.name)
        copy.exercises = copy.exercises.map { var p = $0; p.id = UUID(); return p }
        routines.insert(copy, at: i + 1)
        save(routinesChanged: true)
        return copy
    }

    func deleteRoutine(_ id: UUID) {
        routines.removeAll { $0.id == id }
        save(routinesChanged: true)
    }

    func moveRoutines(from source: IndexSet, to destination: Int) {
        routines.move(fromOffsets: source, toOffset: destination)
        save(routinesChanged: true)
    }

    private func replaceRoutines(_ new: [WorkoutRoutine]) {
        guard new != routines else { return }
        routines = new
        save()
    }

    // MARK: Sessions

    func session(_ id: UUID) -> GymSession? { sessions.first { $0.id == id } }

    /// The session currently being logged, if any (the most recent unfinished one).
    var activeSession: GymSession? { sessions.last { !$0.isFinished } }

    /// Starts a session for `day`. Today it starts now; on a past day, at the same time of day.
    @discardableResult
    func startSession(routineID: UUID?, on day: Date, now: Date = .now, calendar: Calendar = .current) -> GymSession {
        let routine = routineID.flatMap { self.routine($0) }
        let start: Date
        if calendar.isDate(day, inSameDayAs: now) {
            start = now
        } else {
            let t = calendar.dateComponents([.hour, .minute], from: now)
            start = calendar.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0, second: 0, of: day) ?? day
        }
        let previous = routineID.flatMap { GymSession.last(of: $0, in: sessions) }
        let s = GymSession.make(from: routine, day: day, start: start, previous: previous, calendar: calendar)
        sessions.append(s)
        sessions.sort { $0.start < $1.start }
        commit(s)
        return s
    }

    func updateSession(_ id: UUID, _ change: (inout GymSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        var s = sessions[i]
        change(&s)
        guard s != sessions[i] else { return }
        s.updatedAt = .now
        s.date = Calendar.current.startOfDay(for: s.start)
        sessions[i] = s
        sessions.sort { $0.start < $1.start }
        commit(s)
    }

    func updateSet(session id: UUID, exercise exerciseID: UUID, set setID: UUID, _ change: (inout PerformedSet) -> Void) {
        updateSession(id) { s in
            guard let e = s.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let k = s.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { return }
            change(&s.exercises[e].sets[k])
        }
    }

    /// Marks a set done (or not). Returns the exercise's own rest, in seconds, when the set became done.
    @discardableResult
    func toggleSet(session id: UUID, exercise exerciseID: UUID, set setID: UUID, now: Date = .now) -> Int? {
        var rest: Int?
        updateSession(id) { s in
            guard let e = s.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let k = s.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { return }
            s.exercises[e].sets[k].done.toggle()
            s.exercises[e].sets[k].completedAt = s.exercises[e].sets[k].done ? now : nil
            if s.exercises[e].sets[k].done { rest = s.exercises[e].restSeconds }
        }
        return rest
    }

    /// Marks a set done (or not) and returns the rest to take after it: between sets, or between
    /// exercises after the last set of an exercise (see `GymSession.restAfterCompletingSet`).
    @discardableResult
    func toggleSetPlanningRest(session id: UUID, exercise exerciseID: UUID, set setID: UUID, now: Date = .now) -> RestPlan? {
        guard toggleSet(session: id, exercise: exerciseID, set: setID, now: now) != nil else { return nil }
        return session(id)?.restAfterCompletingSet(inExercise: exerciseID)
    }

    /// Marks the session's current set done (see `GymSession.currentSet`) the way tapping its check does,
    /// and returns the rest to take after it. Nil when nothing is left to do or no rest follows.
    @discardableResult
    func completeCurrentSet(session id: UUID, now: Date = .now) -> RestPlan? {
        guard let s = session(id), !s.isFinished, let p = s.currentSet else { return nil }
        let e = s.exercises[p.exercise]
        return toggleSetPlanningRest(session: id, exercise: e.id, set: e.sets[p.set].id, now: now)
    }

    /// Ends a session. A session logged for a past day ends an hour after it started unless it has an end.
    func finish(_ id: UUID, now: Date = .now) {
        updateSession(id) { s in
            if Calendar.current.isDate(s.start, inSameDayAs: now), now > s.start {
                s.end = now
            } else {
                let lastSet = s.exercises.flatMap(\.sets).compactMap(\.completedAt).filter { $0 > s.start }.max()
                s.end = lastSet ?? s.start.addingTimeInterval(WorkoutMatcher.assumedDuration)
            }
        }
    }

    func deleteSession(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        save()
    }

    private func commit(_ s: GymSession) {
        save()
        #if os(watchOS)
        WatchSync.shared.send(session: s)
        #endif
    }

    func receive(_ incoming: GymSession) {
        let merged = GymSession.merging(sessions, with: incoming)
        guard merged != sessions else { return }
        sessions = merged
        save()
        receivedFromWatch += 1
    }

    // MARK: Apple Watch workout

    /// Tries to link finished sessions to the workouts in `days` and refreshes linked ones.
    func relink(days: [DayScores], isDemo: Bool) {
        let updated = WorkoutMatcher.relinked(sessions, days: days, isDemo: isDemo)
        guard updated != sessions else { return }
        sessions = updated
        save()
    }

    /// Links a session by hand to one of the day's workouts, or removes the link (`nil`).
    func link(_ id: UUID, to workout: WorkoutSummary?, day: DayScores?, isDemo: Bool) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        if let workout, let day {
            sessions[i].workout = WorkoutMatcher.link(workout, day: day, isDemo: isDemo, isManual: true)
            sessions[i].workoutUnlinked = false
        } else {
            sessions[i].workout = nil
            sessions[i].workoutUnlinked = true
        }
        save()
    }
}

/// A rest countdown. It only keeps time; each platform decides how to alert (a haptic on the phone,
/// a local notification plus a haptic on the watch).
@MainActor
@Observable
final class RestTimer {
    private(set) var endDate: Date?
    private(set) var total: TimeInterval = 0
    /// Which rest this is (between sets or exercises, and what comes next); nil for a plain timer.
    private(set) var plan: RestPlan?
    /// Bumped when a rest runs out while the app is on screen; drives the in-app haptic.
    private(set) var finishedCount = 0
    /// Called with the new end date whenever the countdown starts, moves or stops (nil).
    @ObservationIgnored var onSchedule: ((Date?) -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { endDate != nil }

    func remaining(at now: Date = .now) -> TimeInterval { max(0, endDate?.timeIntervalSince(now) ?? 0) }

    func start(_ plan: RestPlan, now: Date = .now) {
        guard plan.seconds > 0 else { cancel(); return }
        self.plan = plan
        total = TimeInterval(plan.seconds)
        schedule(now.addingTimeInterval(total))
    }

    func start(seconds: Int, now: Date = .now) {
        guard seconds > 0 else { cancel(); return }
        plan = nil
        total = TimeInterval(seconds)
        schedule(now.addingTimeInterval(total))
    }

    /// Picks up a rest that was already running before the app was relaunched (it ends at `endDate`).
    func resume(_ plan: RestPlan?, total: TimeInterval, endDate: Date, now: Date = .now) {
        guard endDate > now else { return }
        self.plan = plan
        self.total = max(total, endDate.timeIntervalSince(now))
        schedule(endDate)
    }

    /// Moves a running countdown by `seconds` (±15 on the watch); never below one second left.
    func adjust(by seconds: Int, now: Date = .now) {
        guard let endDate else { return }
        let new = max(endDate.addingTimeInterval(TimeInterval(seconds)), now.addingTimeInterval(1))
        total = max(total + new.timeIntervalSince(endDate), 1)
        schedule(new)
    }

    func cancel() {
        task?.cancel()
        endDate = nil
        plan = nil
        onSchedule?(nil)
    }

    private func schedule(_ end: Date) {
        task?.cancel()
        endDate = end
        onSchedule?(end)
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled else { return }
            self?.finish(end)
        }
    }

    private func finish(_ end: Date) {
        guard endDate == end else { return }
        endDate = nil
        plan = nil
        // A task that wakes long after the end (the app was suspended) stays silent: the alarm was missed.
        if Date.now.timeIntervalSince(end) < 3 { finishedCount += 1 }
    }
}
