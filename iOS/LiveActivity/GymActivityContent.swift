import Foundation

/// Turns a session and its rest into what the Live Activity shows. Pure, so it is unit tested.
enum GymActivityContent {
    typealias State = GymActivityAttributes.ContentState

    /// The rest countdown as the app knows it (`RestTimer`).
    struct RestSnapshot: Equatable {
        var plan: RestPlan?
        var end: Date
        var total: TimeInterval
    }

    /// - Parameters:
    ///   - rest: the rest running for this session, if any; one that already ended is ignored.
    ///   - showingGo: the rest just ended or was skipped, so the set to do now gets the "Go" emphasis.
    static func state(for s: GymSession, rest: RestSnapshot?, showingGo: Bool, now: Date) -> State {
        if s.isFinished {
            let duration = (s.end ?? now).timeIntervalSince(s.start)
            return State(phase: .finished, current: nil, next: nil, sessionStart: s.start, rest: nil,
                         summary: .init(setsDone: s.doneSetCount, setsTotal: s.setCount, volume: GymFormat.volume(s.volume),
                                        minutes: max(Int((duration / 60).rounded()), 0)))
        }
        let current = s.currentSet.map { info(s, $0) }
        if let rest, rest.end > now {
            let kind: State.RestKind = rest.plan?.kind == .betweenExercises ? .betweenExercises : .betweenSets
            return State(phase: .resting, current: s.lastCompletedSet.map { info(s, $0) } ?? current, next: current,
                         sessionStart: s.start,
                         rest: .init(start: rest.end.addingTimeInterval(-max(rest.total, 1)), end: rest.end, kind: kind),
                         summary: nil)
        }
        return State(phase: showingGo && current != nil ? .go : .working, current: current, next: nil,
                     sessionStart: s.start, rest: nil, summary: nil)
    }

    static func info(_ s: GymSession, _ p: GymSession.SetPosition) -> State.SetInfo {
        let e = s.exercises[p.exercise]
        return State.SetInfo(exercise: e.exercise.displayName, index: p.set, done: e.sets.map(\.done), target: target(e.sets[p.set]))
    }

    /// "10 × 80 kg", or "12 reps" without a load.
    static func target(_ set: PerformedSet) -> String {
        guard let kg = set.loadKg, kg > 0 else { return L("%@ reps", "\(set.reps)") }
        return "\(set.reps) × \(GymFormat.loadWithUnit(kg))"
    }

    /// The alert at the end of a rest: "Bench Press · set 3 of 4 · 10 × 80 kg".
    static func alertBody(_ state: State) -> String {
        guard let c = state.current else { return L("Rest finished") }
        return L("%@ · set %@ of %@ · %@", c.exercise, "\(c.number)", "\(c.count)", c.target)
    }

    /// When the system should treat the content as out of date: the end of a rest (the island then
    /// draws "Go" by itself) or the end of the "Go" emphasis.
    static func staleDate(for state: State, goUntil: Date?) -> Date? {
        switch state.phase {
        case .resting: state.rest?.end
        case .go: goUntil
        case .working, .finished: nil
        }
    }
}
