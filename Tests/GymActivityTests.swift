import XCTest
@testable import Pulsr

/// The pure parts of the workout Live Activity: which set is current, completing it, and the content
/// the island shows in each phase.
@MainActor
final class GymActivityTests: XCTestCase {
    typealias State = GymActivityAttributes.ContentState

    private let bench = ExerciseCatalog.all.first { $0.id == "bench_press" }!
    private let fly = ExerciseCatalog.all.first { $0.id == "dumbbell_fly" }!
    private let plank = ExerciseCatalog.all.first { $0.id == "plank" }!
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Bench 3 × 10 × 80 (rest 90), fly 2 × 12 × 16 (rest 60), 120 s between exercises.
    private func makeSession(start: Date? = nil) -> GymSession {
        GymSession(date: Calendar.current.startOfDay(for: start ?? t0), start: start ?? t0, routineID: nil, routineName: "Chest",
                   restBetweenExercisesSeconds: 120,
                   exercises: [SessionExercise(exercise: bench, sets: (0..<3).map { _ in PerformedSet(reps: 10, loadKg: 80) }, restSeconds: 90),
                               SessionExercise(exercise: fly, sets: (0..<2).map { _ in PerformedSet(reps: 12, loadKg: 16) }, restSeconds: 60)])
    }

    private func done(_ s: inout GymSession, _ e: Int, _ k: Int, at minutes: Double) {
        s.exercises[e].sets[k].done = true
        s.exercises[e].sets[k].completedAt = t0.addingTimeInterval(minutes * 60)
    }

    private func newStore(with s: GymSession) -> GymStore {
        let store = GymStore(url: nil, syncs: false, defaults: UserDefaults(suiteName: "GymActivityTests.\(UUID())")!)
        store.receive(s)
        return store
    }

    private func kg(_ reps: Int, _ load: Double) -> String { "\(reps) × \(GymFormat.loadWithUnit(load))" }

    // MARK: Current set

    func testCurrentSetFollowsTheLastCompletedSet() {
        var s = makeSession()
        XCTAssertEqual(s.currentSet, .init(exercise: 0, set: 0))
        done(&s, 0, 0, at: 1)
        XCTAssertEqual(s.currentSet, .init(exercise: 0, set: 1))
        done(&s, 0, 1, at: 3); done(&s, 0, 2, at: 5)
        XCTAssertEqual(s.currentSet, .init(exercise: 1, set: 0))
        done(&s, 1, 0, at: 7); done(&s, 1, 1, at: 9)
        XCTAssertNil(s.currentSet)
    }

    func testCurrentSetStaysInTheExerciseTheUserJumpedTo() {
        var s = makeSession()
        done(&s, 1, 1, at: 1)   // the second fly set, ticked out of order
        XCTAssertEqual(s.currentSet, .init(exercise: 1, set: 0))
        done(&s, 1, 0, at: 2)
        XCTAssertEqual(s.currentSet, .init(exercise: 0, set: 0), "wraps to the first exercise still to do")
        XCTAssertEqual(s.lastCompletedSet, .init(exercise: 1, set: 0))
    }

    // MARK: Completing the current set (the "Complete set" button)

    func testCompletingCurrentSetPlansTheRightRest() {
        let s = makeSession()
        let store = newStore(with: s)
        let first = store.completeCurrentSet(session: s.id, now: t0.addingTimeInterval(60))
        XCTAssertEqual(first, RestPlan(kind: .betweenSets, seconds: 90, next: nil))
        XCTAssertEqual(store.session(s.id)?.exercises[0].sets.map(\.done), [true, false, false])

        store.completeCurrentSet(session: s.id, now: t0.addingTimeInterval(180))
        let lastOfExercise = store.completeCurrentSet(session: s.id, now: t0.addingTimeInterval(300))
        XCTAssertEqual(lastOfExercise, RestPlan(kind: .betweenExercises, seconds: 120, next: fly))

        XCTAssertEqual(store.completeCurrentSet(session: s.id, now: t0.addingTimeInterval(500)), RestPlan(kind: .betweenSets, seconds: 60, next: nil))
        XCTAssertNil(store.completeCurrentSet(session: s.id, now: t0.addingTimeInterval(600)), "the last set of the session has no rest")
        XCTAssertEqual(store.session(s.id)?.doneSetCount, 5)
        XCTAssertNil(store.completeCurrentSet(session: s.id), "nothing left to complete")
        XCTAssertEqual(store.session(s.id)?.doneSetCount, 5)
    }

    func testCompletingCurrentSetDoesNothingOnAFinishedSession() {
        var s = makeSession()
        s.end = t0.addingTimeInterval(3600)
        let store = newStore(with: s)
        XCTAssertNil(store.completeCurrentSet(session: s.id))
        XCTAssertEqual(store.session(s.id)?.doneSetCount, 0)
    }

    func testControllerStartsAndAdjustsTheSharedRest() {
        let s = makeSession(start: .now)
        let live = GymActivityController(gym: newStore(with: s), defaults: UserDefaults(suiteName: "GymActivityTests.\(UUID())")!,
                                         managesActivities: false)
        // The logging screen and the island share one path and one rest.
        let plan = live.completeCurrentSet(session: s.id)
        XCTAssertEqual(plan?.kind, .betweenSets)
        XCTAssertTrue(live.rest.isRunning)
        XCTAssertEqual(live.restSessionID, s.id)
        let end = live.rest.endDate!
        live.addToRest(15)
        XCTAssertEqual(live.rest.endDate!.timeIntervalSince(end), 15, accuracy: 0.001)
        live.skipRest()
        XCTAssertFalse(live.rest.isRunning)

        // Ticking the last bench set by hand starts the rest between exercises.
        let ex = live.gym.session(s.id)!.exercises[0]
        live.toggleSet(session: s.id, exercise: ex.id, set: ex.sets[1].id)
        live.toggleSet(session: s.id, exercise: ex.id, set: ex.sets[2].id)
        XCTAssertEqual(live.rest.plan?.kind, .betweenExercises)
        XCTAssertEqual(live.rest.plan?.next, fly)

        // The last set of the session starts no rest (the running one is left alone, as on screen).
        live.skipRest()
        live.completeCurrentSet(session: s.id)
        live.skipRest()
        XCTAssertNil(live.completeCurrentSet(session: s.id))
        XCTAssertFalse(live.rest.isRunning)
        XCTAssertEqual(live.content(for: live.gym.session(s.id)!, now: .now).phase, .working)
        XCTAssertNil(live.content(for: live.gym.session(s.id)!, now: .now).current, "every set done, not finished yet")
    }

    func testLiveActivitySettingDefaultsOnAndPersists() {
        let defaults = UserDefaults(suiteName: "GymActivityTests.\(UUID())")!
        let live = GymActivityController(gym: GymStore(url: nil, syncs: false, defaults: defaults), defaults: defaults, managesActivities: false)
        XCTAssertTrue(live.liveActivityEnabled)
        live.setLiveActivityEnabled(false)
        XCTAssertFalse(GymActivityController(gym: GymStore(url: nil, syncs: false, defaults: defaults), defaults: defaults,
                                             managesActivities: false).liveActivityEnabled)
    }

    func testOnlyTodaysSessionInProgressGetsAnActivity() {
        let defaults = UserDefaults(suiteName: "GymActivityTests.\(UUID())")!
        let past = makeSession(start: Calendar.current.date(byAdding: .day, value: -2, to: .now)!)
        let live = GymActivityController(gym: newStore(with: past), defaults: defaults, managesActivities: false)
        XCTAssertNil(live.liveSession)
        XCTAssertFalse(live.keepsRestRunning(for: past.id))
        let today = makeSession(start: .now)
        live.gym.receive(today)
        XCTAssertEqual(live.liveSession?.id, today.id)
        XCTAssertTrue(live.keepsRestRunning(for: today.id))
        live.setLiveActivityEnabled(false)
        XCTAssertFalse(live.keepsRestRunning(for: today.id))
    }

    // MARK: Content in each phase

    func testWorkingState() {
        var s = makeSession()
        done(&s, 0, 0, at: 2)
        let state = GymActivityContent.state(for: s, rest: nil, showingGo: false, now: t0.addingTimeInterval(200))
        XCTAssertEqual(state.phase, .working)
        XCTAssertEqual(state.current, State.SetInfo(exercise: bench.displayName, index: 1, done: [true, false, false], target: kg(10, 80)))
        XCTAssertEqual(state.current?.number, 2)
        XCTAssertEqual(state.current?.count, 3)
        XCTAssertNil(state.rest)
        XCTAssertEqual(state.sessionStart, t0)
        XCTAssertNil(GymActivityContent.staleDate(for: state, goUntil: nil))
    }

    func testRestingBetweenSets() {
        var s = makeSession()
        done(&s, 0, 0, at: 2)
        let end = t0.addingTimeInterval(120 + 90)
        let rest = GymActivityContent.RestSnapshot(plan: RestPlan(kind: .betweenSets, seconds: 90, next: nil), end: end, total: 90)
        let state = GymActivityContent.state(for: s, rest: rest, showingGo: false, now: t0.addingTimeInterval(150))
        XCTAssertEqual(state.phase, .resting)
        XCTAssertEqual(state.current?.index, 0, "the set just done")
        XCTAssertEqual(state.next?.index, 1, "the set after the rest")
        XCTAssertEqual(state.next?.exercise, bench.displayName)
        XCTAssertEqual(state.rest, State.Rest(start: t0.addingTimeInterval(120), end: end, kind: .betweenSets))
        XCTAssertEqual(GymActivityContent.staleDate(for: state, goUntil: nil), end, "the island turns to Go by itself at the end")
    }

    func testRestingBetweenExercises() {
        var s = makeSession()
        done(&s, 0, 0, at: 1); done(&s, 0, 1, at: 3); done(&s, 0, 2, at: 5)
        let rest = GymActivityContent.RestSnapshot(plan: RestPlan(kind: .betweenExercises, seconds: 120, next: fly),
                                                   end: t0.addingTimeInterval(300 + 135), total: 135)   // +15 s
        let state = GymActivityContent.state(for: s, rest: rest, showingGo: false, now: t0.addingTimeInterval(310))
        XCTAssertEqual(state.phase, .resting)
        XCTAssertEqual(state.rest?.kind, .betweenExercises)
        XCTAssertEqual(state.rest?.start, t0.addingTimeInterval(300))
        XCTAssertEqual(state.current, State.SetInfo(exercise: bench.displayName, index: 2, done: [true, true, true], target: kg(10, 80)))
        XCTAssertEqual(state.next, State.SetInfo(exercise: fly.displayName, index: 0, done: [false, false], target: kg(12, 16)))
    }

    func testRestThatAlreadyEndedIsIgnored() {
        var s = makeSession()
        done(&s, 0, 0, at: 1)
        let rest = GymActivityContent.RestSnapshot(plan: nil, end: t0.addingTimeInterval(150), total: 90)
        XCTAssertEqual(GymActivityContent.state(for: s, rest: rest, showingGo: false, now: t0.addingTimeInterval(151)).phase, .working)
    }

    func testGoState() {
        var s = makeSession()
        done(&s, 0, 0, at: 1)
        let state = GymActivityContent.state(for: s, rest: nil, showingGo: true, now: t0.addingTimeInterval(200))
        XCTAssertEqual(state.phase, .go)
        XCTAssertEqual(state.current?.index, 1)
        let until = t0.addingTimeInterval(204)
        XCTAssertEqual(GymActivityContent.staleDate(for: state, goUntil: until), until)
        XCTAssertEqual(GymActivityContent.alertBody(state), L("%@ · set %@ of %@ · %@", bench.displayName, "2", "3", kg(10, 80)))

        // Nothing left to do: no Go, just the finished-sets view.
        for e in s.exercises.indices { for k in s.exercises[e].sets.indices { done(&s, e, k, at: 2) } }
        let allDone = GymActivityContent.state(for: s, rest: nil, showingGo: true, now: t0.addingTimeInterval(200))
        XCTAssertEqual(allDone.phase, .working)
        XCTAssertNil(allDone.current)
    }

    func testFinishedState() {
        var s = makeSession()
        done(&s, 0, 0, at: 1); done(&s, 0, 1, at: 3); done(&s, 1, 0, at: 9)
        s.end = t0.addingTimeInterval(52 * 60 + 20)
        let state = GymActivityContent.state(for: s, rest: nil, showingGo: true, now: t0.addingTimeInterval(4000))
        XCTAssertEqual(state.phase, .finished)
        XCTAssertEqual(state.summary, State.Summary(setsDone: 3, setsTotal: 5, volume: GymFormat.volume(10 * 80 * 2 + 12 * 16), minutes: 52))
        XCTAssertNil(state.current)
        XCTAssertNil(state.rest)
    }

    func testBodyweightTargetShowsReps() {
        let s = GymSession(date: t0, start: t0, routineID: nil, routineName: "",
                           exercises: [SessionExercise(exercise: plank, sets: [PerformedSet(reps: 12, loadKg: nil)], restSeconds: 60)])
        XCTAssertEqual(GymActivityContent.state(for: s, rest: nil, showingGo: false, now: t0).current?.target, L("%@ reps", "12"))
    }

    func testRingSegmentsFollowTheDoneFlags() {
        var s = makeSession()
        done(&s, 0, 2, at: 1)   // the third bench set first
        let state = GymActivityContent.state(for: s, rest: nil, showingGo: false, now: t0.addingTimeInterval(100))
        XCTAssertEqual(state.current?.done, [false, false, true])
        XCTAssertEqual(state.current?.index, 0, "the first set still to do is the current segment")
    }

    // MARK: Size and link

    func testEncodedStateStaysWellUnderActivityKitLimit() throws {
        var s = makeSession()
        done(&s, 0, 0, at: 1)
        let rest = GymActivityContent.RestSnapshot(plan: RestPlan(kind: .betweenSets, seconds: 90, next: nil), end: t0.addingTimeInterval(200), total: 90)
        let typical = try JSONEncoder().encode(GymActivityContent.state(for: s, rest: rest, showingGo: false, now: t0.addingTimeInterval(100)))
        XCTAssertLessThan(typical.count, 1024)

        // A worst case: long custom names and 20 sets.
        let long = Exercise.custom(String(repeating: "Very long exercise name ", count: 5), muscle: .other)
        let big = GymSession(date: t0, start: t0, routineID: nil, routineName: "",
                             exercises: [SessionExercise(exercise: long, sets: (0..<20).map { _ in PerformedSet(reps: 12, loadKg: 102.5) }, restSeconds: 90),
                                         SessionExercise(exercise: long, sets: (0..<20).map { _ in PerformedSet(reps: 12, loadKg: 102.5) }, restSeconds: 90)])
        var b = big
        for k in 0..<20 { b.exercises[0].sets[k].done = true; b.exercises[0].sets[k].completedAt = t0 }
        let worst = try JSONEncoder().encode(GymActivityContent.state(for: b, rest: rest, showingGo: false, now: t0.addingTimeInterval(100)))
        XCTAssertLessThan(worst.count, 2048)
    }

    func testLinkRoundTrip() {
        let id = UUID()
        XCTAssertEqual(GymActivityLink.sessionID(from: GymActivityLink.url(for: id)), id)
        XCTAssertNil(GymActivityLink.sessionID(from: URL(string: "file:///tmp/scale.csv")!))
        XCTAssertNil(GymActivityLink.sessionID(from: URL(string: "pulsr://gym/other/\(id)")!))
    }
}
