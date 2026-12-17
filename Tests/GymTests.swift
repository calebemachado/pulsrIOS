import XCTest
@testable import Pulsr

final class GymTests: XCTestCase {
    private let cal = Calendar.current
    private var day0: Date { cal.startOfDay(for: Date(timeIntervalSinceReferenceDate: 800_000_000)) }
    private func at(_ hour: Double, dayOffset: Int = 0) -> Date {
        cal.date(byAdding: .day, value: dayOffset, to: day0)!.addingTimeInterval(hour * 3600)
    }

    private let bench = ExerciseCatalog.all.first { $0.id == "bench_press" }!
    private let fly = ExerciseCatalog.all.first { $0.id == "dumbbell_fly" }!
    private let pushdown = ExerciseCatalog.all.first { $0.id == "triceps_pushdown" }!

    private func workout(_ from: Double, _ to: Double, strength: Bool = true, name: String = "Strength", dayOffset: Int = 0) -> WorkoutSummary {
        WorkoutSummary(name: name, symbol: "figure.strengthtraining.traditional", start: at(from, dayOffset: dayOffset),
                       end: at(to, dayOffset: dayOffset), isStrength: strength, energyKcal: 300)
    }

    private func session(_ from: Double, _ to: Double?, exercises: [SessionExercise] = []) -> GymSession {
        GymSession(date: day0, start: at(from), end: to.map { at($0) }, routineID: nil, routineName: "Chest", exercises: exercises)
    }

    private func sets(_ values: [(Int, Double?, Bool)]) -> [PerformedSet] {
        values.map { PerformedSet(reps: $0.0, loadKg: $0.1, done: $0.2) }
    }

    // MARK: Matching

    func testMatchPicksTheWorkoutThatOverlapsMost() {
        let walk = workout(17.5, 18.2, strength: false, name: "Walking")
        let lift = workout(18.0, 19.0)
        let match = WorkoutMatcher.bestMatch(for: session(18.1, 19.1), in: [walk, lift])
        XCTAssertEqual(match?.start, lift.start)
    }

    func testMatchPrefersOverlapEvenWhenItIsNotStrength() {
        let run = workout(7, 8, strength: false, name: "Running")
        let lift = workout(18, 19)
        XCTAssertEqual(WorkoutMatcher.bestMatch(for: session(7.2, 7.9), in: [run, lift])?.name, "Running")
    }

    func testMatchFallsBackToClosestStrengthWorkoutThatDay() {
        let morning = workout(6, 7)
        let evening = workout(19, 20)
        let run = workout(12, 12.5, strength: false, name: "Running")
        // Logged 14:00–15:00 but the watch recorded nothing overlapping: the evening lift is closer than the morning one.
        let match = WorkoutMatcher.bestMatch(for: session(14, 15), in: [morning, run, evening])
        XCTAssertEqual(match?.start, evening.start)
    }

    func testNoMatchWithoutOverlapOrStrengthOrOnAnotherDay() {
        XCTAssertNil(WorkoutMatcher.bestMatch(for: session(14, 15), in: [workout(7, 8, strength: false, name: "Running")]))
        XCTAssertNil(WorkoutMatcher.bestMatch(for: session(14, 15), in: [workout(14, 15, dayOffset: 1)]))
        XCTAssertNil(WorkoutMatcher.bestMatch(for: session(14, 15), in: []))
    }

    func testUnfinishedSessionIsAssumedToLastAnHour() {
        let lift = workout(18.5, 19.5)
        XCTAssertEqual(WorkoutMatcher.bestMatch(for: session(18, nil), in: [workout(6, 7), lift])?.start, lift.start)
    }

    func testRelinkCapturesHeartRateAndStrain() {
        let lift = workout(18, 19)
        var raw = RawDay(date: day0)
        raw.workouts = [lift]
        raw.heartRate = [HeartRatePoint(date: at(17.5), bpm: 180),     // before the workout: ignored
                         HeartRatePoint(date: at(18.2), bpm: 110),
                         HeartRatePoint(date: at(18.5), bpm: 150),
                         HeartRatePoint(date: at(18.8), bpm: 130)]
        var day = DayScores(raw: raw)
        day.workoutStrain[lift.id] = 9.4

        let linked = WorkoutMatcher.relinked([session(18, 19)], days: [day], isDemo: false)[0].workout
        XCTAssertEqual(linked?.averageHeartRate ?? 0, 130, accuracy: 0.001)
        XCTAssertEqual(linked?.maxHeartRate, 150)
        XCTAssertEqual(linked?.strain, 9.4)
        XCTAssertEqual(linked?.energyKcal, 300)
        XCTAssertEqual(linked?.duration, 3600)
    }

    func testRelinkSkipsUnfinishedAndManuallyUnlinkedSessions() {
        var raw = RawDay(date: day0)
        raw.workouts = [workout(18, 19)]
        let day = DayScores(raw: raw)
        var unlinked = session(18, 19)
        unlinked.workoutUnlinked = true
        let out = WorkoutMatcher.relinked([session(18, nil), unlinked], days: [day], isDemo: false)
        XCTAssertNil(out[0].workout)
        XCTAssertNil(out[1].workout)
    }

    func testRelinkKeepsTheSnapshotWhenHealthNoLongerHasTheWorkout() {
        var s = session(18, 19)
        var raw = RawDay(date: day0)
        raw.workouts = [workout(18, 19)]
        s = WorkoutMatcher.relinked([s], days: [DayScores(raw: raw)], isDemo: false)[0]
        XCTAssertNotNil(s.workout)
        // Later the day is out of range (or Health is unavailable): the link and its numbers stay.
        XCTAssertEqual(WorkoutMatcher.relinked([s], days: [], isDemo: false)[0].workout, s.workout)
        XCTAssertEqual(WorkoutMatcher.relinked([s], days: [DayScores(raw: RawDay(date: day0))], isDemo: false)[0].workout, s.workout)
    }

    func testDemoLinksAreReplacedOnRealDataButRealLinksSurviveDemoMode() {
        var raw = RawDay(date: day0)
        raw.workouts = [workout(18, 19)]
        let day = DayScores(raw: raw)
        let demoLinked = WorkoutMatcher.relinked([session(18, 19)], days: [day], isDemo: true)[0]
        XCTAssertEqual(demoLinked.workout?.isDemo, true)
        XCTAssertEqual(WorkoutMatcher.relinked([demoLinked], days: [day], isDemo: false)[0].workout?.isDemo, false)

        let realLinked = WorkoutMatcher.relinked([session(18, 19)], days: [day], isDemo: false)[0]
        var otherRaw = RawDay(date: day0)
        otherRaw.workouts = [workout(18.5, 19.5)]
        XCTAssertEqual(WorkoutMatcher.relinked([realLinked], days: [DayScores(raw: otherRaw)], isDemo: true)[0].workout, realLinked.workout)
    }

    func testLinkIgnoresTheUnstableWorkoutID() {
        let original = workout(18, 19)
        let link = LinkedWorkout(original, heartRate: [], strain: nil)
        var reloaded = original
        reloaded.id = UUID()   // every Health read hands out a new id
        XCTAssertTrue(link.matches(reloaded))
        XCTAssertFalse(link.matches(workout(18, 19.5)))
    }

    // MARK: Volume

    func testVolumeCountsOnlyDoneSets() {
        let e = SessionExercise(exercise: bench, sets: sets([(10, 60, true), (8, 70, true), (8, 70, false)]), restSeconds: 90)
        XCTAssertEqual(e.volume, 1160)
        let s = session(18, 19, exercises: [e, SessionExercise(exercise: pushdown, sets: sets([(12, 25, true)]), restSeconds: 60)])
        XCTAssertEqual(s.volume, 1460)
        XCTAssertEqual(s.doneSetCount, 3)
        XCTAssertEqual(s.setCount, 4)
        XCTAssertEqual(s.totalReps, 30)
    }

    func testBodyweightSetsCountTowardSetsButNotVolume() {
        let pushUps = ExerciseCatalog.all.first { $0.id == "push_up" }!
        let s = session(18, 19, exercises: [SessionExercise(exercise: pushUps, sets: sets([(20, nil, true), (15, nil, true)]), restSeconds: 60)])
        XCTAssertEqual(s.volume, 0)
        XCTAssertEqual(s.muscleVolumes.first?.sets, 2)
    }

    func testMuscleVolumesAggregateAndSortByVolume() {
        let s = session(18, 19, exercises: [
            SessionExercise(exercise: pushdown, sets: sets([(12, 30, true), (12, 30, true)]), restSeconds: 60),   // 720
            SessionExercise(exercise: bench, sets: sets([(10, 60, true)]), restSeconds: 90),                        // 600
            SessionExercise(exercise: fly, sets: sets([(12, 14, true), (12, 14, false)]), restSeconds: 60),         // 168
        ])
        let m = s.muscleVolumes
        XCTAssertEqual(m.map(\.muscle), [.chest, .triceps])
        XCTAssertEqual(m[0].volume, 768)
        XCTAssertEqual(m[0].sets, 2)
        XCTAssertEqual(m[1].volume, 720)
    }

    // MARK: Pre-fill

    func testNewSessionUsesRoutineTargets() {
        let routine = WorkoutRoutine(name: "Chest", exercises: [PlannedExercise(exercise: bench, sets: 4, reps: 8, loadKg: 70, restSeconds: 120)])
        let s = GymSession.make(from: routine, day: at(18), start: at(18), previous: nil)
        XCTAssertEqual(s.date, day0)
        XCTAssertEqual(s.routineID, routine.id)
        XCTAssertEqual(s.routineName, "Chest")
        XCTAssertEqual(s.exercises[0].sets.count, 4)
        XCTAssertTrue(s.exercises[0].sets.allSatisfy { $0.reps == 8 && $0.loadKg == 70 && !$0.done })
        XCTAssertEqual(s.exercises[0].restSeconds, 120)
    }

    func testNewSessionStartsFromWhatWasDoneLastTime() {
        let routine = WorkoutRoutine(name: "Chest", exercises: [PlannedExercise(exercise: bench, sets: 3, reps: 10, loadKg: 60),
                                                                PlannedExercise(exercise: fly, sets: 2, reps: 12, loadKg: 12)])
        // Last time: two bench sets done (the third skipped), fly not done at all.
        let previous = session(18, 19, exercises: [
            SessionExercise(exercise: bench, sets: sets([(10, 62.5, true), (8, 65, true), (6, 65, false)]), restSeconds: 90),
            SessionExercise(exercise: fly, sets: sets([(12, 14, false)]), restSeconds: 60),
        ])
        let s = GymSession.make(from: routine, day: at(18, dayOffset: 3), start: at(18, dayOffset: 3), previous: previous)
        XCTAssertEqual(s.exercises[0].sets.map(\.reps), [10, 8, 8])
        XCTAssertEqual(s.exercises[0].sets.map(\.loadKg), [62.5, 65, 65])
        XCTAssertEqual(s.exercises[1].sets.map(\.loadKg), [12, 12])
        XCTAssertEqual(s.exercises[1].sets.map(\.reps), [12, 12])
    }

    func testLastSessionIsTheMostRecentFinishedOneOfThatRoutine() {
        let id = UUID()
        var a = session(18, 19); a.routineID = id
        var b = session(18, 19); b.routineID = id; b.start = at(18, dayOffset: 2)
        var c = session(18, nil); c.routineID = id; c.start = at(18, dayOffset: 4)   // still in progress
        var other = session(18, 19); other.start = at(18, dayOffset: 5)
        XCTAssertEqual(GymSession.last(of: id, in: [a, c, b, other])?.id, b.id)
    }

    // MARK: Sessions from the watch

    func testMergingTheSameSessionTwiceDoesNotDuplicate() {
        let s = session(18, nil, exercises: [SessionExercise(exercise: bench, sets: sets([(10, 60, true)]), restSeconds: 90)])
        let once = GymSession.merging([], with: s)
        let twice = GymSession.merging(once, with: s)
        XCTAssertEqual(once.count, 1)
        XCTAssertEqual(twice, once)
    }

    func testNewerSnapshotWinsAndOlderIsIgnoredWhileThePhoneLinkIsKept() {
        var first = session(18, nil, exercises: [SessionExercise(exercise: bench, sets: sets([(10, 60, false)]), restSeconds: 90)])
        first.updatedAt = at(18.1)
        var phone = first
        phone.workout = LinkedWorkout(workout(18, 19), heartRate: [], strain: 8)
        phone.note = "Felt strong"

        var newer = first
        newer.exercises[0].sets[0].done = true
        newer.end = at(19)
        newer.updatedAt = at(19)
        let merged = GymSession.merging([phone], with: newer)
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(merged[0].exercises[0].sets[0].done)
        XCTAssertEqual(merged[0].workout, phone.workout)
        XCTAssertEqual(merged[0].note, "Felt strong")

        // A stale snapshot delivered late changes nothing.
        XCTAssertEqual(GymSession.merging(merged, with: first), merged)
    }

    @MainActor
    func testStoreReceivesWatchSessionsIdempotently() {
        let store = GymStore(url: nil, syncs: false)
        let s = session(18, 19)
        store.receive(s)
        store.receive(s)
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(store.receivedFromWatch, 1)
    }

    func testSessionSurvivesAJSONRoundTrip() throws {
        var s = session(18, 19, exercises: [SessionExercise(exercise: Exercise.custom("Landmine Press", muscle: .shoulders),
                                                              sets: sets([(10, 20, true)]), restSeconds: 75)])
        s.workout = LinkedWorkout(workout(18, 19), heartRate: [HeartRatePoint(date: at(18.5), bpm: 120)], strain: 7.5)
        let decoded = try JSONDecoder().decode(GymSession.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
        XCTAssertTrue(decoded.exercises[0].exercise.isCustom)
    }

    // MARK: Store

    @MainActor
    func testRoutineDuplicateGetsNewIDs() {
        let store = GymStore(url: nil, syncs: false)
        let r = store.newRoutine(named: "Chest")
        store.updateRoutine(r.id) { $0.exercises = [PlannedExercise(exercise: bench), PlannedExercise(exercise: fly)] }
        store.updateRoutine(r.id) { $0.exercises.move(fromOffsets: [1], toOffset: 0) }
        XCTAssertEqual(store.routine(r.id)?.exercises.map(\.exercise.id), ["dumbbell_fly", "bench_press"])
        let copy = store.duplicateRoutine(r.id)!
        XCTAssertNotEqual(copy.id, r.id)
        XCTAssertEqual(copy.exercises.map(\.exercise.id), ["dumbbell_fly", "bench_press"])
        XCTAssertTrue(Set(copy.exercises.map(\.id)).isDisjoint(with: store.routine(r.id)!.exercises.map(\.id)))
        XCTAssertEqual(store.routines.map(\.id), [r.id, copy.id])
    }

    @MainActor
    func testSessionOnAPastDayFinishesAtItsLastSet() {
        let store = GymStore(url: nil, syncs: false)
        let now = at(12, dayOffset: 5)
        let s = store.startSession(routineID: nil, on: day0, now: now)
        XCTAssertEqual(s.start, at(12))   // same time of day, on the chosen day
        store.updateSession(s.id) { $0.exercises = [SessionExercise(exercise: bench, sets: sets([(10, 60, false)]), restSeconds: 90)] }
        let e = store.session(s.id)!.exercises[0]
        XCTAssertEqual(store.toggleSet(session: s.id, exercise: e.id, set: e.sets[0].id, now: at(12.75)), 90)
        store.finish(s.id, now: now)
        XCTAssertEqual(store.session(s.id)?.end, at(12.75))
    }

    @MainActor
    func testRestTimerAdjustsAndNeverGoesBelowOneSecond() {
        let timer = RestTimer()
        var scheduled: [Date?] = []
        timer.onSchedule = { scheduled.append($0) }
        let now = Date.now
        timer.start(seconds: 90, now: now)
        timer.adjust(by: 15, now: now)
        XCTAssertEqual(timer.remaining(at: now), 105, accuracy: 0.01)
        timer.adjust(by: -300, now: now)
        XCTAssertEqual(timer.remaining(at: now), 1, accuracy: 0.01)
        timer.cancel()
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(scheduled.count, 4)
        XCTAssertNil(scheduled.last!)
    }

    // MARK: Rest between exercises

    private func twoExerciseSession(betweenExercises: Int?) -> GymSession {
        var s = session(18, nil, exercises: [
            SessionExercise(exercise: bench, sets: sets([(10, 60, true), (10, 60, false)]), restSeconds: 90),
            SessionExercise(exercise: fly, sets: sets([(12, 14, false)]), restSeconds: 60),
        ])
        s.restBetweenExercisesSeconds = betweenExercises
        return s
    }

    func testRestAfterANonFinalSetIsTheExercisesOwn() {
        var s = twoExerciseSession(betweenExercises: 150)
        s.exercises[0].sets[1].done = false
        XCTAssertEqual(s.restAfterCompletingSet(inExercise: s.exercises[0].id), RestPlan(kind: .betweenSets, seconds: 90, next: nil))
    }

    func testRestAfterTheLastSetOfAnExerciseIsBetweenExercises() {
        var s = twoExerciseSession(betweenExercises: 150)
        s.exercises[0].sets[1].done = true
        let plan = s.restAfterCompletingSet(inExercise: s.exercises[0].id)
        XCTAssertEqual(plan, RestPlan(kind: .betweenExercises, seconds: 150, next: fly))
    }

    func testNoRestAfterTheLastExerciseOrWhenBetweenExercisesIsOff() {
        var s = twoExerciseSession(betweenExercises: 150)
        s.exercises[0].sets[1].done = true
        s.exercises[1].sets[0].done = true
        XCTAssertNil(s.restAfterCompletingSet(inExercise: s.exercises[1].id))      // nothing left to do
        s.exercises[1].sets[0].done = false
        s.restBetweenExercisesSeconds = 0
        XCTAssertNil(s.restAfterCompletingSet(inExercise: s.exercises[0].id))      // turned off
    }

    func testNextExerciseSkipsFinishedOnesAndWrapsAround() {
        var s = twoExerciseSession(betweenExercises: nil)
        s.exercises[0].sets[1].done = true
        s.exercises.append(SessionExercise(exercise: pushdown, sets: sets([(12, 25, true)]), restSeconds: 60))
        XCTAssertEqual(s.nextUnfinishedExercise(after: 0), 1)
        XCTAssertNil(s.nextUnfinishedExercise(after: 1))                          // 0 and 2 are done; 1 is where we start from
        s.exercises[1].sets[0].done = true
        XCTAssertNil(s.nextUnfinishedExercise(after: 2))
        s.exercises[0].sets[1].done = false
        XCTAssertEqual(s.nextUnfinishedExercise(after: 2), 0)                     // wraps to an earlier one
    }

    @MainActor
    func testStoreReturnsTheRestPlanAndKeepsTheOldToggleResult() {
        let store = GymStore(url: nil, syncs: false)
        let routine = store.newRoutine(named: "Chest")
        store.updateRoutine(routine.id) {
            $0.exercises = [PlannedExercise(exercise: bench, sets: 1, reps: 10, loadKg: 60, restSeconds: 90),
                            PlannedExercise(exercise: fly, sets: 1, reps: 10, loadKg: 14, restSeconds: 60)]
            $0.restBetweenExercises = 100
        }
        let s = store.startSession(routineID: routine.id, on: .now)
        XCTAssertEqual(s.restBetweenExercises, 100)
        let first = s.exercises[0], second = s.exercises[1]
        XCTAssertEqual(store.toggleSetPlanningRest(session: s.id, exercise: first.id, set: first.sets[0].id),
                       RestPlan(kind: .betweenExercises, seconds: 100, next: fly))
        XCTAssertNil(store.toggleSetPlanningRest(session: s.id, exercise: first.id, set: first.sets[0].id))   // un-checking
        XCTAssertEqual(store.toggleSet(session: s.id, exercise: second.id, set: second.sets[0].id), 60)
    }

    @MainActor
    func testRestTimerKeepsItsPlanUntilItStops() {
        let timer = RestTimer()
        let plan = RestPlan(kind: .betweenExercises, seconds: 120, next: fly)
        timer.start(plan)
        XCTAssertEqual(timer.plan, plan)
        timer.cancel()
        XCTAssertNil(timer.plan)
    }

    // MARK: Old files

    func testOldRoutineAndSessionJSONStillDecodeWithDefaults() throws {
        let exercise = #"{"id":"bench_press","name":"Bench Press","muscle":"chest"}"#
        let routineJSON = #"{"id":"6D6B0F0E-0000-4000-8000-000000000001","name":"Chest","exercises":[{"id":"6D6B0F0E-0000-4000-8000-000000000002","exercise":\#(exercise),"sets":3,"reps":10,"restSeconds":90}]}"#
        let routine = try JSONDecoder().decode(WorkoutRoutine.self, from: Data(routineJSON.utf8))
        XCTAssertNil(routine.restBetweenExercisesSeconds)
        XCTAssertEqual(routine.restBetweenExercises, 120)

        let sessionJSON = #"{"id":"6D6B0F0E-0000-4000-8000-000000000003","date":0,"start":0,"routineName":"Chest","exercises":[],"workoutUnlinked":false,"updatedAt":0}"#
        let session = try JSONDecoder().decode(GymSession.self, from: Data(sessionJSON.utf8))
        XCTAssertEqual(session.restBetweenExercises, 120)

        var changed = routine
        changed.restBetweenExercises = 0
        let again = try JSONDecoder().decode(WorkoutRoutine.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(again.restBetweenExercises, 0)   // 0 = off survives a round trip
    }

    func testSessionSnapshotsTheRoutinesRestBetweenExercises() {
        var routine = WorkoutRoutine(name: "Chest", exercises: [PlannedExercise(exercise: bench)])
        routine.restBetweenExercises = 45
        XCTAssertEqual(GymSession.make(from: routine, day: day0, start: at(18), previous: nil).restBetweenExercises, 45)
        XCTAssertEqual(GymSession.make(from: nil, day: day0, start: at(18), previous: nil).restBetweenExercises, 120)
    }

    // MARK: Custom exercises

    @MainActor
    func testCustomExerciseNamesAreNotDuplicated() {
        let store = GymStore(url: nil, syncs: false)
        let a = store.addCustomExercise("  Cable Woodchop ", muscle: .core)
        XCTAssertEqual(a.name, "Cable Woodchop")
        XCTAssertEqual(store.addCustomExercise("cable woodchop", muscle: .back).id, a.id)   // another muscle group: still the same one
        XCTAssertEqual(store.customExercises.count, 1)
        XCTAssertEqual(store.addCustomExercise("BENCH PRESS", muscle: .legs).id, "bench_press")   // the catalogue already has it
        XCTAssertEqual(store.customExercises.count, 1)
        XCTAssertNil(store.existingExercise(named: "   "))
        store.deleteCustomExercise(a.id)
        XCTAssertTrue(store.customExercises.isEmpty)
    }

    // MARK: Rest timer alerts

    @MainActor
    func testRestAlertsDefaultToOnAndPersist() throws {
        let suite = "gym.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GymStore(url: nil, syncs: false, defaults: defaults)
        XCTAssertTrue(store.restAlertsEnabled)
        store.setRestAlerts(false)
        XCTAssertFalse(store.restAlertsEnabled)
        XCTAssertFalse(GymStore(url: nil, syncs: false, defaults: defaults).restAlertsEnabled)   // survives a relaunch
        store.setRestAlerts(true)
        XCTAssertTrue(GymStore(url: nil, syncs: false, defaults: defaults).restAlertsEnabled)
    }

    func testCollapsedSummaries() {
        let uniform = SessionExercise(exercise: bench, sets: sets([(10, 80, true), (10, 80, true), (10, 80, true), (10, 80, true)]), restSeconds: 90)
        XCTAssertTrue(GymFormat.summary(uniform).hasPrefix("4"))
        XCTAssertTrue(GymFormat.summary(uniform).contains("10"))
        XCTAssertTrue(GymFormat.summary(uniform).contains("80"))
        let mixed = SessionExercise(exercise: bench, sets: sets([(10, 60, true), (8, 70, true)]), restSeconds: 90)
        XCTAssertTrue(GymFormat.summary(mixed).hasPrefix("2"))
        XCTAssertTrue(GymFormat.summary(mixed).contains("1"))   // total volume 1,160
    }

    // MARK: Localization

    func testEveryCatalogueExerciseAndMuscleGroupIsTranslated() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "pt-BR", ofType: "lproj"))
        let pt = try XCTUnwrap(Bundle(path: path))
        let names = ExerciseCatalog.all.map(\.name) + MuscleGroup.allCases.map(\.title)
        let missing = names.filter { pt.localizedString(forKey: $0, value: "\u{0}", table: nil) == "\u{0}" }
        XCTAssertEqual(missing, [])
        XCTAssertEqual(Set(ExerciseCatalog.all.map(\.id)).count, ExerciseCatalog.all.count)
    }
}
